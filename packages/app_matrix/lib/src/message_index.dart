// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart'
    show
        CallKind,
        ConfirmedBridge,
        MessageWord,
        RoomWord,
        WhoWrote,
        whatBecameOf;
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'attachment_event.dart';
import 'bridge_reach.dart';
import 'delayed_events.dart' show delayIdOf;
import 'formatted_body.dart';
import 'link_preview_event.dart';
import 'matrix_client.dart';
import 'place_event.dart';
import 'poll_event.dart';
import 'sticker_event.dart';
import 'untrusted.dart';
import 'whose_name.dart';
import 'whose_picture.dart';
import 'work_store.dart';

/// What can be the last message of a chat. Of calls only that there is
/// something: servers tell the user about them, so they must not be missing.
const newsTypes = {
  EventTypes.Message,
  EventTypes.Encrypted,
  EventTypes.Sticker,
  EventTypes.CallInvite,
  ...pollTypes,
  'm.rtc.notification',
  'org.matrix.msc4075.rtc.notification',
};

/// What is a message to the user. Votes are none: they belong to their poll.
const shownTypes = {...newsTypes, ...pollEndTypes};
const _textTypes = {MessageTypes.Text, MessageTypes.Notice, MessageTypes.Emote};

/// How much text of an answered or pinned message is passed on.
const _maxReferenceText = 500;

/// Different symbols on one message. Further ones are left out.
const _maxSymbols = 50;

/// The names in one chat at one moment. Members the server has not told about
/// yet are missing.
final class RoomNames {
  RoomNames(this._room);

  final Room _room;
  final _known = <String, Person>{};
  final _pictures = <String, String?>{};
  final _shared = <String, bool>{};

  Iterable<String> get _members =>
      _room.states[EventTypes.RoomMember]?.keys ?? const [];

  late final _tails = PersonTails(_members);

  /// How many members have a name that looks the same. The user and those who
  /// stand for them at the service are one person.
  ///
  /// So are the two that WhatsApp has made of many people: one by their number,
  /// who has left since, and one by an ID that says nothing. Whoever has left
  /// counts otherwise, as their messages are still there.
  late final _counts = () {
    final client = _room.client as MatrixClient;
    final look = client.bridged?[_room.id];
    final own = look == null ? const <String>{} : client.bridged!.ownOf(look);
    final counts = <String, int>{};
    final replaced = <String, int>{};
    for (final id in _members) {
      if (own.contains(id) || standsFor(id) != id) continue;
      (_isLeftNumber(client, id) ? replaced : counts).update(
        comparableName(of(id)),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
    for (final MapEntry(:key, :value) in replaced.entries) {
      counts.putIfAbsent(key, () => value);
    }
    return counts;
  }();

  /// Somebody at the service of a confirmed bridge, by their number, who is not
  /// in the chat any more.
  bool _isLeftNumber(MatrixClient client, String id) =>
      _room.getState(EventTypes.RoomMember, id)?.content['membership'] ==
          'leave' &&
      (client.bridged?.nameOf(id, const [], chatId: _room.id)?.isByNumber ??
          false);

  String of(String userId) => _personOf(userId).name;

  Person _personOf(String userId) => _known[userId] ??=
      (_room.client as MatrixClient).personIn(_room, userId, tails: _tails);

  final _persons = <String, String>{};

  /// Who [userId] is here: themself, or the person whom they stood for, see
  /// [BridgedChats.standsFor].
  String standsFor(String userId) => _persons[userId] ??=
      (_room.client as MatrixClient).bridged?.standsFor(_room.id, userId) ??
      userId;

  /// See [Person.mark].
  PersonMark? markOf(String userId) => _personOf(userId).mark;

  /// See [WhosePicture.pictureIn].
  String? pictureOf(String userId) => _pictures.putIfAbsent(
    userId,
    () => (_room.client as MatrixClient).pictureIn(_room, userId),
  );

  /// Whether the name does not say who [userId] is: somebody else has it too,
  /// or it poses as an ID.
  bool isShared(String userId) => _shared[userId] ??= () {
    final name = of(userId);
    return name.isNotEmpty && (_counts[comparableName(name)] ?? 0) > 1 ||
        posesAsId(name, userId: userId);
  }();

  /// Whether nothing that was asked of these names is different in [other].
  bool isSameIn(RoomNames other) =>
      _persons.entries.every((e) => other.standsFor(e.key) == e.value) &&
      _known.entries.every((e) => other._personOf(e.key) == e.value) &&
      _pictures.entries.every((e) => other.pictureOf(e.key) == e.value) &&
      _shared.entries.every((e) => other.isShared(e.key) == e.value);
}

enum _Kind { message, edit, reaction, other }

_Kind _kindOf(Event event) {
  if (event.type == EventTypes.Reaction) return _Kind.reaction;
  if (event.unsigned?[deletedNoMessage] == true) return _Kind.other;
  // The first step of a comparison comes as a message.
  if (event.messageType == EventTypes.KeyVerificationRequest) {
    return _Kind.other;
  }
  if (isLivePlace(event)) return _Kind.message;
  if (!shownTypes.contains(event.type) || event.stateKey != null) {
    return _Kind.other;
  }
  final isUnreadable = event.type == EventTypes.Encrypted;
  if (relatedTo(event, RelationshipTypes.edit) != null &&
      // The relation is not encrypted. Without new content the sender did not
      // mean an edit, and the server wants to hide a message.
      (isUnreadable || _newContent(event) != null)) {
    return _Kind.edit;
  }
  // Something about another message. Only votes and the steps of a comparison
  // name one by reference, and a poll must not become a row for each vote.
  return isUnreadable &&
          (relatedTo(event, RelationshipTypes.reaction) != null ||
              relatedTo(event, RelationshipTypes.reference) != null)
      ? _Kind.other
      : _Kind.message;
}

/// The poll that [event] says is over.
String? _endedBy(Event event) =>
    pollEndTypes.contains(event.type) && !event.redacted
    ? switch (relatedTo(event, RelationshipTypes.reference)) {
        final id? when id.length <= 255 && id != event.eventId => id,
        _ => null,
      }
    : null;

/// The poll to which [event] adds a vote or an end. What cannot be opened may be
/// either of them: the relation is not encrypted.
String? _polledBy(Event event) =>
    event.stateKey == null &&
        !event.redacted &&
        (voteTypes.contains(event.type) ||
            pollEndTypes.contains(event.type) ||
            event.type == EventTypes.Encrypted)
    ? switch (relatedTo(event, RelationshipTypes.reference)) {
        final id? when id.length <= 255 && id != event.eventId => id,
        _ => null,
      }
    : null;

/// Whether [event] gives another message a new text.
bool isEdit(Event event) => _kindOf(event) == _Kind.edit;

/// Whether [event] would look like a message once it is deleted, but is none.
bool isHiddenMessage(Event event) =>
    shownTypes.contains(event.type) && _kindOf(event) != _Kind.message;

Map<String, Object?>? _newContent(Event event) =>
    event.content.tryGetMap<String, Object?>('m.new_content');

/// Our own note in the database at an event that was deleted and was no message
/// before: an edit, or something about another message that could not be opened.
/// The server cannot set it: the client removes everything it does not know. The
/// name is from when it was for edits only.
const deletedNoMessage = 'deleted_edit';

/// An event as it was when it was looked at last. The SDK changes some in
/// place.
final class _Entry {
  _Entry(this.event, {_Kind? kind, String? wasIn, this.word})
    : status = event.status,
      isRedacted = event.redacted,
      kind = kind ?? _kindOf(event),
      target =
          relatedTo(event, RelationshipTypes.edit) ??
          relatedTo(event, RelationshipTypes.reaction),
      answers = answeredBy(event),
      ends = _endedBy(event),
      poll = _polledBy(event),
      thread = threadOf(event) ?? wasIn,
      about = aboutWhat(event),
      symbol = event.type == EventTypes.Reaction ? symbolOf(event) : null;

  final Event event;
  final EventStatus status;
  final bool isRedacted;

  /// What the bridge says with it about an own message.
  final MessageWord? word;
  final _Kind kind;

  /// The message an edit or a reaction belongs to.
  final String? target;
  final String? answers;

  /// The poll that it ends.
  final String? ends;

  /// The poll that it is a vote for, or an end, or perhaps one of them.
  final String? poll;
  late final List<String>? choice = event.type == EventTypes.Encrypted
      ? null
      : voteIn(event.content);

  /// Whether everything that came after it is here too, up to the newest event.
  bool isInRow = false;

  /// Whether it came with a thread that is read on its own. Then it has no place
  /// among the events, and says nothing about what is read.
  bool isApart = false;

  /// The first message of its thread. Edits and reactions name none that
  /// counts: they are where their message is.
  final String? thread;

  /// The event it says something about and stands beside, see
  /// [MessageIndex._laneOf].
  final String? about;
  final String? symbol;

  int position = 0;
  int round = 0;
  WhoWrote? origin;
  _Shown? shown;
  Message? message;
  List<ReadReceipt> readBy = const [];
  List<PendingChange> actions = const [];

  bool isStill(Event other) =>
      identical(event, other) &&
      status == other.status &&
      isRedacted == other.redacted;
}

/// What an event and its edits make of a message.
typedef _Shown = ({
  MessageContent content,
  Protection protection,
  MessageEdit? edit,
  bool mentionsMe,
});

/// What is known of the votes for a poll. After [closedAt] its author cannot
/// change it any more.
typedef _Ballot = ({
  List<PollVote> votes,
  List<PollEnd> ends,
  DateTime? closedAt,
});

/// A lane of a chat, by the first message of its thread. Null in the main lane.
typedef _Lane = ({String? root});

/// A thread that is read on its own.
final class _Apart {
  _Apart(this.messages, this.others);

  /// Newest first, without the first message of the thread.
  List<Event> messages;

  /// The first message, and what changes or reacts to one of them, newest first.
  List<Event> others;

  Message? root;
  List<Message> shown = const [];
}

/// Who has read how far, by the place among the events.
typedef _Read = ({int position, DateTime time});

/// How far the user has read each lane, as far as the events go.
///
/// A message is read at or before a position for everything, or one for its own
/// lane. Whoever writes in a lane has read what is above in it, but nothing in
/// the others.
final class Reading {
  Reading._();

  /// The unread messages of others, newest first.
  final unread = <Message>[];

  /// How many unread events of others are no messages, such as votes, or were
  /// written by the user at a service, and cannot be told from messages by a
  /// server. Edits are not among them: their
  /// relation is not encrypted, and the usual rules leave them out. Nor is what
  /// was deleted: a server takes it off its number, but Synapse only until it
  /// sums up, after half a minute at most. So the number can stay too high until
  /// the lane is read, and is never too low.
  int others = 0;

  /// Whether the events go down to where everything is read.
  bool isAll = false;

  /// The lanes in which nothing older is unread, by the first message of the
  /// thread, null for the main lane. True if the server knows it: it goes on
  /// counting what is above an own message, and knows no lane of the mark for
  /// everything read.
  final ended = <String?, bool>{};

  /// By lane the last message that the user has read by answering below it on
  /// this device, without a receipt that says so.
  final answered = <String?, String>{};

  /// The newest message of which, and of all older ones, none is unread in any
  /// lane. Null if it is not among the events.
  String? upTo;

  /// The same for each lane that was read further on its own.
  final upToOf = <String?, String>{};
}

/// Turns the events of a chat into messages, and only those again of which
/// something has changed.
final class MessageIndex {
  MessageIndex(
    this._client,
    this._room, [
    this._queue,
    this._withIgnored = false,
  ]) : _countsVotes = false;

  /// For an open conversation: its polls come with their result.
  MessageIndex.counting(this._client, this._room, this._queue)
    : _withIgnored = false,
      _countsVotes = true;

  final MatrixClient _client;
  final Room _room;
  final ActionQueue? _queue;

  /// Also what people wrote who are ignored. Never for something to be shown.
  final bool _withIgnored;
  final bool _countsVotes;

  final _entries = <String, _Entry>{};
  final _edits = <String, Set<String>>{};
  final _reactions = <String, Set<String>>{};

  /// What shows something of a message: its answers, and the ends of a poll.
  final _answers = <String, Set<String>>{};
  final _threads = <String, Set<String>>{};

  /// The votes for each poll among the events, with its ends.
  final _polled = <String, Set<String>>{};

  /// The same from [addVotes], which are not among the events or were not.
  final _fetchedVotes = <String, Map<String, _Entry>>{};
  final _pollOfFetched = <String, String>{};

  /// What the user chooses at this moment, see [choose].
  final _chosen = <String, PollVote>{};
  final _voteStates = <String, PollVotesState>{};

  /// Edits of polls that were in time when all votes were here. A gap does not
  /// take them back; one that comes after it has to wait for the votes.
  final _inTime = <String>{};

  /// Polls with an edit that came with a sync that is not read to its end.
  final _undecided = <String>{};
  final _dirtyPolls = <String>{};
  final _ballots = <String, _Ballot>{};

  /// The symbols of each message in the order they are shown.
  final _symbols = <String, List<String>>{};
  late var _names = RoomNames(_room);

  /// Of how many members the SDK had the names when they were read.
  late var _memberCount = _membersHere;

  /// Own events under the ID they had before the server accepted them.
  final _sentIds = <String, String>{};

  /// What the bridge has said, by the event it speaks of.
  final _said = <String, Set<String>>{};

  /// Events of its bot that are no messages, because they stand at one.
  final _onlyWords = <String>{};

  /// The bridge by which that was read. It is asked for anew each time, and this
  /// only tells whether it is still the same.
  ConfirmedBridge? _readBy;
  var _isOtherBridge = false;

  /// Of which events its bot has said by a receipt that they have arrived.
  var _taken = const <String, MessageWord>{};

  /// Messages with which the bridge says it tries again, and until when that is
  /// believed.
  final _trying = <String, DateTime>{};

  /// When the next one of them has to be looked at again, by this device.
  DateTime? get nextEnd => _trying.values
      .fold<DateTime?>(
        null,
        (first, time) => first == null || time.isBefore(first) ? time : first,
      )
      ?.subtract(_client.clockError);

  /// The other way round. The SDK forgets it when an event is deleted.
  final _firstIds = <String, String>{};
  final _fetched = <String, FetchedMessage?>{};
  final _deleted = <String, Event>{};

  /// Without its content a deleted edit looks like a deleted message, and so
  /// does a vote that could not be opened.
  final _deletedOthers = <String>{};

  /// How sure each fetched message and its fetched edits were when they were
  /// shown.
  final _fetchedOrigins = <String, List<WhoWrote>>{};

  /// Fetched polls that were changed. Only their votes tell whether in time.
  final doubtedPolls = <String>{};
  final _dirty = <String>{};
  var _round = 0;
  var _events = const <Event>[];

  /// The events of people who are ignored, each with the place of the next
  /// older one among [_events]. The user, or somebody else, can have read up to
  /// one of them.
  final _hidden = <String, int>{};

  /// Newest first. A new list if something has changed.
  List<Message> messages = const [];

  /// The threads that are read on their own, by their first message.
  final _apart = <String, _Apart>{};
  var _hasNewApart = false;

  /// Messages that are answered or pinned and neither among the events nor
  /// passed to [addFetched].
  final wanted = <String>{};

  /// The same for the threads that are read on their own. One of them brings
  /// hundreds of messages at once, so not all of these are asked for.
  final _wantedApart = <String>{};

  /// People whose membership the SDK has not loaded.
  final unknownPeople = <String>{};

  String get _me => _client.userID!;

  String _now(String id) => _sentIds[id] ?? id;

  String _name(String userId) {
    if (_room.getState(EventTypes.RoomMember, userId) == null) {
      unknownPeople.add(userId);
    }
    return _names.of(userId);
  }

  /// Nobody has to be told apart from the user, whose own messages stand on
  /// the other side.
  bool _isNameShared(String userId) =>
      userId != _me && !_isAtService(userId) && _names.isShared(userId);

  Person person(String userId) => _member(_names.standsFor(userId));

  Person _member(String userId) => Person(
    userId,
    _name(userId),
    mark: _names.markOf(userId),
    pictureId: _names.pictureOf(userId),
  );

  int get _membersHere => _room.states[EventTypes.RoomMember]?.length ?? 0;

  /// Reads the names again.
  void refreshNames() {
    final old = _names;
    _names = RoomNames(_room);
    _memberCount = _membersHere;
    // Somebody ignored may be known to be here now.
    if (_client.ignored.isNotEmpty) _dirtyPolls.addAll(_polled.keys);
    if (old.isSameIn(_names)) return;
    _dirty.addAll(_entries.keys);
    _hasNewReceipts = true;
  }

  /// Other people may delete messages now, and with that end polls.
  void refreshRights() {
    for (final MapEntry(key: id, value: entry) in _entries.entries) {
      if (entry.ends != null) _touch(id, entry);
    }
    for (final MapEntry(key: poll, value: votes) in _fetchedVotes.entries) {
      if (votes.values.any((e) => e.ends != null)) _dirtyPolls.add(poll);
    }
    for (final MapEntry(key: id, value: fetched) in _fetched.entries) {
      if (fetched != null && _endedBy(fetched.event) != null) _touchShowing(id);
    }
  }

  /// Looks again at messages of which nothing showed who wrote them, and at
  /// what a bridge has brought. A key can still come from the device of the
  /// sender, and a bridge can stop at any time.
  void refreshProtection() {
    const open = {
      Protection.unconfirmed,
      Protection.restored,
      Protection.bridged,
    };
    final seen = <(Object?, String), WhoWrote>{};
    for (final MapEntry(key: id, value: entry) in <MapEntry<String, _Entry>>[
      ..._entries.entries,
      for (final votes in _fetchedVotes.values) ...votes.entries,
    ]) {
      final source = entry.event.originalSource;
      if (!open.contains(entry.origin?.protection) || source == null) {
        continue;
      }
      final key = (source.content['session_id'], entry.event.senderId);
      if ((seen[key] ??= _client.whoWrote(entry.event)) != entry.origin) {
        entry.origin = null;
        _touch(id, entry);
      }
    }
    final now = _dueUntil(_client);
    _early.removeWhere((id, time) {
      if (time.isAfter(now)) return false;
      _dirty.add(id);
      _touchShowing(id);
      return true;
    });
    for (final MapEntry(key: id, value: fetched) in _fetched.entries) {
      final before = _fetchedOrigins[id];
      if (before != null &&
          fetched != null &&
          !sameItems(before, _originsOf(fetched))) {
        _touchShowing(id);
      }
    }
  }

  /// Messages with a change that is dated into the future, and until when.
  final _early = <String, DateTime>{};

  List<WhoWrote> _originsOf(FetchedMessage fetched) => [
    _client.whoWrote(fetched.event),
    for (final edit in fetched.edits) _client.whoWrote(edit),
  ];

  /// Those who stand for the user in this chat, among those who write here. Has
  /// to be asked again when the bridge or the user says something else.
  final _atService = <String, bool>{};

  /// Whether [userId] is the user themself, under the ID that a bridge has made
  /// for them.
  bool _isAtService(String userId) => _atService[userId] ??=
      _client.bridged?.isOwnIn(_room.id, userId) ?? false;

  /// The bridge of this chat is another one, has stopped, or says something else
  /// about who the user is.
  void refreshBridge() {
    refreshProtection();
    final before = {..._atService};
    _atService.clear();
    if (before.entries.any((e) => _isAtService(e.key) != e.value)) {
      _dirty.addAll(_entries.keys);
      for (final id in _fetched.keys) {
        _touchShowing(id);
      }
    }
  }

  /// Reads the thread [root] on its own from now on, with these events beside
  /// those that are here. They never get among [messages]. Both newest first.
  void setThread(
    String root, {
    List<Event> messages = const [],
    List<Event> others = const [],
  }) {
    if (_apart[root] case final apart?) {
      apart
        ..messages = [...messages]
        ..others = [...others];
    } else {
      _apart[root] = _Apart([...messages], [...others]);
    }
    _hasNewApart = true;
  }

  /// What is answered in these threads and is nowhere here.
  Iterable<String> get wantedApart =>
      _wantedApart..removeWhere(_entries.containsKey);

  void dropThread(String root) {
    if (_apart.remove(root) != null) _hasNewApart = true;
  }

  /// The thread [root] as of the last [update]: its messages newest first,
  /// without the first one.
  ({Message? root, List<Message> messages})? threadOn(String root) =>
      switch (_apart[root]) {
        null => null,
        final apart => (root: apart.root, messages: apart.shown),
      };

  /// What was given to [setThread], and what the timeline has dropped since.
  ({List<Event> messages, List<Event> others}) eventsOfThread(String root) =>
      switch (_apart[root]) {
        null => (messages: const [], others: const []),
        final apart => (messages: apart.messages, others: apart.others),
      };

  void addFetched(String id, FetchedMessage? message) {
    _fetched[id] = message;
    wanted.remove(id);
    _wantedApart.remove(id);
    // An end that is only quoted changes with its poll too.
    if (message != null) {
      if (_endedBy(message.event) case final poll?) {
        (_answers[_now(poll)] ??= {}).add(id);
      }
    }
    _touchShowing(id);
  }

  /// Takes in votes and ends of the poll [id] that the server has named.
  void addVotes(String id, Iterable<Event> events) {
    final votes = _fetchedVotes[id] ??= {};
    for (final event in events) {
      final entry = _Entry(event);
      if (entry.poll != id) {
        // Once it was opened it turned out to be something else.
        votes.remove(event.eventId);
        continue;
      }
      // Here, where they come in parts, and not all in one frame at the end.
      entry
        ..origin = _client.whoWrote(event)
        ..choice;
      votes[event.eventId] = entry;
      _pollOfFetched[event.eventId] = id;
    }
    _dirtyPolls.add(id);
  }

  /// The server has named all votes for the poll [id], and only [named]. Others
  /// that it had named before were deleted meanwhile.
  void keepVotes(String id, Set<String> named) =>
      _fetchedVotes[id]?.removeWhere((vote, _) => !named.contains(vote));

  /// Fetched votes that the key [sessionId] may open, by their poll.
  Map<String, List<Event>> unreadableVotes(String sessionId) => {
    for (final MapEntry(key: poll, value: votes) in _fetchedVotes.entries)
      poll: [
        for (final entry in votes.values)
          if (entry.event.type == EventTypes.Encrypted &&
              entry.event.content['session_id'] == sessionId)
            entry.event,
      ],
  };

  /// Whether all votes for the poll [id] are here. One that is not sent has
  /// none.
  PollVotesState votesOf(String id) =>
      _voteStates[_now(id)] ??
      (isEventId(_now(id)) ? PollVotesState.waiting : PollVotesState.complete);

  void setVotes(String id, PollVotesState state) {
    if (votesOf(id) == state) return;
    _voteStates[id] = state;
    _dirtyPolls.add(id);
  }

  /// The user has chosen [optionIds] in the poll [id], and that is no event yet.
  /// Until it is null again it counts as their newest vote.
  void choose(String id, List<String>? optionIds) {
    final poll = _now(id);
    optionIds == null
        ? _chosen.remove(poll)
        : _chosen[poll] = PollVote(
            id: '',
            senderId: _me,
            time: DateTime.now(),
            optionIds: optionIds,
            isSent: false,
          );
    _dirtyPolls.add(poll);
  }

  /// Own votes for the poll [id] that the server has not accepted.
  List<Event> unsentVotes(String id) => [
    for (final entry in _ownRelations(_polled[_now(id)]))
      if (!entry.status.isSent && entry.ends == null) entry.event,
  ];

  /// The own word that the poll [id] is over, if the server has not accepted it.
  Event? unsentEnd(String id) =>
      _ownRelations(_polled[_now(id)])
          .where((e) => !e.status.isSent && e.ends != null)
          .firstOrNull
          ?.event;

  /// What the own votes say that the server has. Null if nobody here can tell:
  /// newer ones can be missing, or the newest one does not count.
  Set<String>? sentChoice(String id) {
    final (event, poll) = _pollAt(id);
    if (event == null || poll == null || !_knowsVotes(id)) return null;
    final protection = _entries[_now(id)]!.shown!.protection;
    final (:votes, :ends, closedAt: _) = _ballotOf(event, protection);
    final tally = countPoll(
      poll,
      ownId: _me,
      ofPoll: protection,
      votes: votes.where((v) => v.isSent && v.senderId == _me),
      ends: ends,
    );
    return tally.ownProblem == null ? tally.ownOptionIds : null;
  }

  /// What stands against another version of the poll [id].
  PollBarrier? changeBarrier(String id) {
    final (event, poll) = _pollAt(id);
    if (event == null || poll == null) return PollBarrier.unknown;
    final protection = _entries[_now(id)]!.shown!.protection;
    final (:votes, :ends, :closedAt) = _ballotOf(event, protection);
    if (ends.any((end) => end.counts(protection))) return PollBarrier.ended;
    // An own one that waits will be there before the change.
    if (closedAt != null || votes.any((vote) => !vote.isSent)) {
      return PollBarrier.voted;
    }
    return _knowsVotes(id) ? null : PollBarrier.unknown;
  }

  (Event?, PollContent?) _pollAt(String id) {
    final entry = _entries[_now(id)];
    return switch (entry?.message?.content) {
      final PollContent poll => (entry!.event, poll),
      _ => (null, null),
    };
  }

  /// Whether no vote is known to be missing: everything is here that came after
  /// the poll [id], or the server has named all. While a sync is read there can
  /// be a gap that nobody knows of yet; a vote can come before a change at any
  /// moment anyway.
  bool _knowsVotes(String id) =>
      (_entries[_now(id)]?.isInRow ?? false) ||
      votesOf(id) == PollVotesState.complete;

  /// Votes may have been left out since they were asked for.
  void doubtVotes() {
    _dirtyPolls.addAll(_voteStates.keys);
    _voteStates.clear();
  }

  /// Keys have arrived that may open fetched messages.
  void forgetUnreadable() {
    _fetched.removeWhere((id, message) {
      final isUnreadable =
          message?.event.type == EventTypes.Encrypted && !_isDeleted(id);
      if (isUnreadable) _touchShowing(id);
      return isUnreadable;
    });
  }

  /// Takes in [events], newest first, and what is stored to be done. Between
  /// the first [inRow] of them none is missing, which are all without it.
  void update(List<Event> events, {int? inRow}) {
    if (!_client.isReadingSync) {
      _dirtyPolls.addAll(_undecided);
      _undecided.clear();
    }
    // The SDK also loads members without a word, and one of them can have the
    // name of somebody who is shown.
    if (_memberCount != _membersHere) refreshNames();
    final now = _serverNow;
    _trying.removeWhere((id, end) {
      if (end.isAfter(now)) return false;
      _dirty.add(id);
      return true;
    });
    final hasNewOrder = _read(events, inRow ?? events.length);
    if (_hasNewReceipts) _readTaken();
    if (hasNewOrder || _hasNewReceipts) _readReceipts();
    _readActions();
    // Once for all votes that came together.
    for (final poll in _dirtyPolls) {
      _dirty.add(poll);
      _touchShowing(poll);
    }
    _dirtyPolls.clear();
    if (_dirty.isEmpty && !hasNewOrder && !_hasNewApart) return;
    _ballots.clear();
    // Both steps for all of them, because messages show each other.
    for (final id in _dirty) {
      _entries[id]?.shown = null;
    }
    var hasChanged = hasNewOrder;
    var hasChangedApart = _hasNewApart || hasNewOrder;
    _hasNewApart = false;
    for (final id in _dirty) {
      final entry = _entries[id];
      if (entry == null || entry.kind != _Kind.message) continue;
      final next = _build(id, entry);
      if (next == entry.message) continue;
      entry.message = next;
      hasChangedApart = true;
      if (!entry.isApart) hasChanged = true;
    }
    _dirty.clear();
    if (hasChanged) {
      messages = [
        for (final event in _events) ?_entries[event.eventId]?.message,
      ];
    }
    if (hasChangedApart) _apart.forEach(_showThread);
  }

  /// The events have the order of the server from now on back to a gap. What was
  /// read apart is older, or so new that no sync has brought it yet: then it
  /// stands before the next older one that is here.
  void _showThread(String root, _Apart apart) {
    final now = _now(root);
    final first = _entries[now];
    apart.root = first == null || first.thread != null ? null : first.message;
    final newer = <String, List<Message>>{};
    var waiting = <Message>[];
    for (final event in apart.messages) {
      final entry = _entries[event.eventId];
      if (entry == null) continue;
      if (entry.isApart) {
        if (entry.message case final message?) waiting.add(message);
      } else if (waiting.isNotEmpty) {
        newer[event.eventId] = waiting;
        waiting = [];
      }
    }
    final shown = [
      for (final message in messages)
        if (message.threadId == now && message.id != now) ...[
          ...?newer.remove(message.id),
          message,
        ],
      // Their neighbour is not shown any more.
      for (final left in newer.values) ...left,
      ...waiting,
    ];
    if (shown.length == apart.shown.length &&
        shown.indexed.every((m) => identical(m.$2, apart.shown[m.$1]))) {
      return;
    }
    apart.shown = List.unmodifiable(shown);
  }

  /// What an ignored moderator deletes stays deleted.
  bool _isIgnored(Event event) =>
      !_withIgnored &&
      _client.ignored.contains(event.senderId) &&
      (event.stateKey == null || livePlaceTypes.contains(event.type)) &&
      event.type != EventTypes.Redaction;

  /// The user ignores other people than before.
  void refreshIgnored() {
    _dirty.addAll(_entries.keys);
    _hasNewReceipts = true;
  }

  DateTime get _serverNow => DateTime.now().add(_client.clockError);

  /// What the bridge says about a message with [event].
  MessageWord? _wordOf(Event event) {
    final bridge = _readBy;
    if (bridge == null || event.redacted) return null;
    return _client.bridged?.reader?.messageWord(
      bridge,
      RoomWord(
        type: event.type,
        sender: event.senderId,
        content: event.content,
        stateKey: event.stateKey,
      ),
      time: event.originServerTs,
      isCorrection: relatedTo(event, RelationshipTypes.edit) != null,
    );
  }

  /// The own messages that are here, with their changes and deletions. Only
  /// there a word of the bridge can be shown.
  Set<String>? _ownHere;

  bool _isAboutOwn(String? id) =>
      id != null &&
      (_ownHere ??= () {
        final own = <String>{};
        for (final event in [
          for (final apart in _apart.values) ...apart.messages.reversed,
          ..._events.reversed,
        ]) {
          if (event.senderId != _me) continue;
          if (event.type == EventTypes.Redaction
              ? own.contains(event.redacts)
              : const {_Kind.message, _Kind.edit}.contains(_kindOf(event))) {
            own.add(event.eventId);
          }
        }
        return own;
      }()).contains(id);

  /// What the bridge says about a message is no message itself, once it stands
  /// there. Nor is what its bot has taken back again.
  bool _isOnlyWord(Event event, MessageWord? word) {
    if (_readBy == null || event.senderId != _readBy!.bot) return false;
    if (!event.redacted) {
      return _isAboutOwn(word?.about) && !_saysMore(event.eventId);
    }
    final because = event.unsigned?['redacted_because'];
    return because is Map && because['sender'] == event.senderId;
  }

  /// Whether the bot has made something else of its notice [id] later. Newer
  /// events are read first.
  bool _saysMore(String id) {
    _Entry? newest;
    for (final later in _edits[id] ?? const <String>{}) {
      if (_entries[later] case final entry?
          when entry.event.senderId == _readBy?.bot &&
              !entry.isRedacted &&
              !_isDeleted(later) &&
              (newest == null || _isNewer(entry, newest))) {
        newest = entry;
      }
    }
    return newest != null && newest.word == null;
  }

  /// The message at which something about the event [id] is shown.
  String? _ownerOf(String id) => switch (_entries[_now(id)]) {
    null => null,
    _Entry(:final event) when event.type == EventTypes.Redaction =>
      event.redacts,
    _Entry(kind: _Kind.edit, :final target?) => _now(target),
    _ => _now(id),
  };

  /// The message of which [entry] says something has to be built again.
  void _touchSaid(_Entry entry) {
    final target = entry.kind == _Kind.edit ? entry.target : null;
    final about =
        entry.word?.about ??
        (target == null ? null : _entries[_now(target)]?.word?.about);
    if (about == null) return;
    if (_ownerOf(about) case final owner?) _dirty.add(owner);
  }

  /// All that the bridge has said about the event [id].
  ({ServiceReport report, DateTime? until})? _becameOf(String id) =>
      whatBecameOf([
        for (final said in _said[id] ?? const <String>{})
          if (_entries[said]?.word case final word? when !_isDeleted(said)) ...[
            word,
            for (final later in _edits[said] ?? const <String>{})
              if (!_isDeleted(later)) ?_entries[later]?.word,
          ],
        ?_taken[id],
      ], now: _serverNow);

  /// What is [said] at the message [id], which is built again at its end.
  ServiceReport? _lookAt(
    String id,
    ({ServiceReport report, DateTime? until})? said,
  ) {
    if (said?.until case final end?) _trying[id] = end;
    return said?.report;
  }

  void _readTaken() {
    final bridged = _client.bridged;
    final (bridge, reader) = (_readBy, bridged?.reader);
    if (bridged == null || bridge == null || reader == null) return;
    final state = _room.receiptState;
    for (final receipts in [state.global, ?state.mainThread]) {
      final receipt = receipts.otherUsers[bridge.bot];
      if (receipt == null) continue;
      final word = reader.receiptWord(bridge, bridge.bot, receipt.timestamp);
      if (word == null) continue;
      bridged.addTaken(_room.id, bridge.bot, receipt.eventId, word);
    }
    final all = bridged.takenIn(_room.id, bridge.bot);
    for (final id in all.keys) {
      if (_taken.containsKey(id)) continue;
      if (_ownerOf(id) case final owner?) _dirty.add(owner);
    }
    _taken = {...all};
  }

  void _touchOwn() {
    for (final MapEntry(:key, :value) in _entries.entries) {
      if (value.event.senderId == _me && value.kind == _Kind.message) {
        _dirty.add(key);
      }
    }
  }

  /// What the bridge says about an own message, or about its deletion.
  ServiceReport? _reportOf(String id, _Entry entry, {required bool isDeleted}) {
    if (_readBy == null ||
        entry.event.senderId != _me ||
        !entry.status.isSent) {
      return null;
    }
    final own = _becameOf(id);
    if (isDeleted) {
      final deletion = _deleted[id];
      // What was not there has not stayed there either.
      if (deletion?.senderId != _me || (own?.report.isFailure ?? false)) {
        return null;
      }
      final said = _lookAt(id, _becameOf(deletion!.eventId));
      return said != null &&
              said.isFailure &&
              said.fault != ServiceFault.notThere
          ? said
          : null;
    }
    if (own?.report.answer == ServiceAnswer.arrived && _isCommand(entry)) {
      return null;
    }
    return _lookAt(id, own);
  }

  bool _isCommand(_Entry entry) => switch (entry.event.content['body']) {
    final String text =>
      _client.bridged?.reader?.isCommand(_readBy!, text) ?? false,
    _ => false,
  };

  /// The newest own change of the message [id], if the bridge says that the
  /// service has not taken it.
  PendingChange? _refusedEdit(String id) {
    if (_readBy == null || _entries[id]?.event.senderId != _me) return null;
    final newest = _newestOwnEdit(id);
    if (newest == null || _client.unreachedOf(newest.event) != null) {
      return null;
    }
    final change = newest.event;
    final report = _lookAt(id, _becameOf(change.eventId));
    // Of a message that is not there itself, that is all there is to say.
    final isNowhere = switch (_becameOf(id)?.report) {
      final own? when own.isFailure =>
        own.answer == ServiceAnswer.refused ||
            report?.fault == ServiceFault.notThere,
      _ => false,
    };
    return report == null || !report.isFailure || isNowhere
        ? null
        : PendingChange(
            id: change.eventId,
            kind: ChangeKind.edit,
            delivery: Delivery.failed,
            text: _wordsOf(_newContent(change) ?? {}),
            report: report,
          );
  }

  _Entry? _newestOwnEdit(String id) {
    _Entry? newest;
    for (final edit in _edits[id] ?? const <String>{}) {
      if (_entries[edit] case final entry?
          when entry.event.senderId == _me &&
              !entry.isRedacted &&
              !_isDeleted(edit) &&
              entry.status.isSent &&
              (newest == null || _isNewer(entry, newest))) {
        newest = entry;
      }
    }
    return newest;
  }

  /// The message and the words of the change [id], if the bridge says that its
  /// service has not taken it.
  ({String messageId, String text})? refusedChange(String id) {
    final target = _entries[id]?.target;
    if (target == null) return null;
    final change = _entries[_now(target)]?.message?.pending
        .where((one) => one.id == id && one.report != null)
        .firstOrNull;
    return change == null
        ? null
        : (messageId: _now(target), text: change.text ?? '');
  }

  bool _read(List<Event> events, int inRow) {
    _round++;
    _ownHere = null;
    final bridge = _client.bridged?.madeBy(_room.id);
    _isOtherBridge = !identical(bridge, _readBy);
    if (_isOtherBridge) {
      _readBy = bridge;
      _taken = const {};
      _trying.clear();
      _hasNewReceipts = true;
      _touchOwn();
    }
    final before = _events;
    _hidden.clear();
    _events = <Event>[];
    var shownInRow = 0;
    for (final (i, event) in events.indexed) {
      if (i == inRow) shownInRow = _events.length;
      if (_client.isCancelled(event)) continue;
      if (_isIgnored(event)) {
        _hidden[event.eventId] = _events.length;
      } else {
        _events.add(event);
      }
    }
    if (inRow >= events.length) shownInRow = _events.length;
    var hasNewOrder = before.length != _events.length;
    for (final (i, event) in _events.indexed) {
      hasNewOrder = hasNewOrder || before[i].eventId != event.eventId;
      final old = _entries[event.eventId];
      final entry = _take(event);
      if (old != null && old.kind != entry.kind) hasNewOrder = true;
      // What it answers is asked for like that of all others now.
      if (entry.isApart) _dirty.add(event.eventId);
      entry
        ..position = i
        ..isInRow = i < shownInRow
        ..isApart = false
        ..round = _round;
    }
    final apart = _readApart();
    if (_entries.length > _events.length + apart) {
      _entries.removeWhere((id, entry) {
        if (entry.round == _round) return false;
        _unlink(entry);
        return true;
      });
    }
    return hasNewOrder;
  }

  _Entry _take(Event event, {String? thread}) {
    final old = _entries[event.eventId];
    final isStill = old != null && old.isStill(event);
    final isKnownWord = _onlyWords.contains(event.eventId);
    if (isStill &&
        old.word == null &&
        !isKnownWord &&
        event.senderId != _readBy?.bot) {
      return old;
    }
    final word = isStill && !_isOtherBridge ? old.word : _wordOf(event);
    // Its message can also have come later than the word about it.
    final isOnlyWord = _isOnlyWord(event, word);
    if (isStill && identical(word, old.word) && isOnlyWord == isKnownWord) {
      return old;
    }
    isOnlyWord
        ? _onlyWords.add(event.eventId)
        : _onlyWords.remove(event.eventId);
    if (old != null) _unlink(old);
    if (const {_Kind.edit, _Kind.other}.contains(old?.kind) && event.redacted) {
      _deletedOthers.add(event.eventId);
    }
    final entry = _entries[event.eventId] = _Entry(
      event,
      word: word,
      kind: _deletedOthers.contains(event.eventId) || isOnlyWord
          ? _Kind.other
          : null,
      wasIn: event.redacted
          ? old?.thread ?? thread ?? _threadOfDeleted(event)
          : null,
    );
    if (old != null) {
      entry
        ..readBy = old.readBy
        ..actions = old.actions
        // Kept, so that an equal one is not a new object.
        ..message = entry.kind == _Kind.message ? old.message : null;
    }
    _link(entry);
    return entry;
  }

  /// The events of the threads that are read on their own, as far as they are
  /// not among the others. Returns how many.
  int _readApart() {
    var count = 0;
    for (final MapEntry(key: root, value: apart) in _apart.entries) {
      _keepDropped(root, apart);
      for (final (isOther, events) in [
        (false, apart.messages),
        (true, apart.others),
      ]) {
        for (final event in events) {
          final id = event.eventId as String;
          if (_entries[id]?.round == _round ||
              _client.isCancelled(event) ||
              _isIgnored(event)) {
            continue;
          }
          if (_deleted[id] case final deletion? when !event.redacted) {
            // Nothing is left of what was no message.
            if (_kindOf(event) != _Kind.message) continue;
            // ignore: invalid_use_of_internal_member, as the SDK's own timeline
            event.setRedactionEvent(deletion);
          }
          _take(event, thread: isOther ? null : root)
            ..position = _events.length + count
            ..isInRow = false
            ..isApart = true
            ..round = _round;
          count++;
        }
      }
    }
    return count;
  }

  /// After a gap the timeline begins anew. What it had of the thread stays.
  void _keepDropped(String root, _Apart apart) {
    final now = _now(root);
    bool isIn(String? id) =>
        id != null &&
        (_now(id) == now || _nowThread(_entries[_now(id)]?.thread) == now);
    final dropped = [
      for (final entry in _entries.values)
        if (entry.round != _round && !entry.isApart && entry.status.isSent)
          entry,
    ]..sort((a, b) => a.position.compareTo(b.position));
    if (dropped.isEmpty) return;
    final known = {
      for (final event in apart.messages.followedBy(apart.others))
        event.eventId as String,
    };
    final messages = <Event>[], others = <Event>[];
    for (final entry in dropped) {
      final id = entry.event.eventId as String;
      if (known.contains(id)) continue;
      if (id == now || entry.kind != _Kind.message && isIn(entry.target)) {
        others.add(entry.event);
      } else if (entry.kind == _Kind.message &&
          _nowThread(entry.thread) == now) {
        messages.add(entry.event);
      }
    }
    if (messages.isNotEmpty) apart.messages = [...messages, ...apart.messages];
    if (others.isNotEmpty) apart.others = [...others, ...apart.others];
  }

  void _link(_Entry entry) {
    final event = entry.event;
    final id = event.eventId as String;
    final transaction = event.transactionId;
    if (transaction != null &&
        transaction != id &&
        event.senderId == _me &&
        // The server could give the same one to several.
        (_sentIds[transaction] == id ||
            !_entries.containsKey(_sentIds[transaction]))) {
      _sentIds[transaction] = id;
      _firstIds[id] = transaction;
      for (final relations in [
        _edits,
        _reactions,
        _answers,
        _threads,
        _polled,
      ]) {
        final early = relations.remove(transaction);
        if (early != null) (relations[id] ??= {}).addAll(early);
      }
      if (_chosen.remove(transaction) case final vote?) _chosen[id] = vote;
      // Else an own correction is judged anew, and the former words come back
      // for a moment.
      if (_inTime.remove(transaction)) _inTime.add(id);
      for (final other in _threads[id] ?? const <String>{}) {
        _dirty.add(other);
        _touchShowing(other);
      }
      if (_symbols.remove(transaction) case final order?) _symbols[id] = order;
    }
    if (event.type == EventTypes.Redaction && event.redacts != null) {
      _deleted[event.redacts!] = event;
      _dirty.add(event.redacts!);
      if (_entries[event.redacts!] case final gone?) _touchSaid(gone);
      _touchShowing(event.redacts!);
      if (_pollOfFetched[event.redacts] case final poll?) _dirtyPolls.add(poll);
    }
    _relations(entry)?.add(id);
    if (entry.word?.about case final about?) (_said[about] ??= {}).add(id);
    if (entry.poll case final poll?) (_polled[_now(poll)] ??= {}).add(id);
    for (final other in _shownIn(entry)) {
      (_answers[_now(other)] ??= {}).add(id);
    }
    if (entry.thread case final root?) (_threads[_now(root)] ??= {}).add(id);
    _touch(id, entry);
  }

  void _unlink(_Entry entry) {
    final id = entry.event.eventId as String;
    _relations(entry)?.remove(id);
    if (entry.word?.about case final about?) _said[about]?.remove(id);
    if (entry.poll case final poll?) _polled[_now(poll)]?.remove(id);
    for (final other in _shownIn(entry)) {
      _answers[_now(other)]?.remove(id);
    }
    if (entry.thread case final root?) _threads[_now(root)]?.remove(id);
    _touch(id, entry);
  }

  /// The messages of which [entry] shows something, or their lane.
  Set<String> _shownIn(_Entry entry) => {
    ?entry.answers,
    ?entry.ends,
    if (entry.kind == _Kind.message) ?entry.about,
  };

  /// The lane of an event. What is about another one stands beside it, at most
  /// three steps away, as on the server. Null if nobody here can tell.
  _Lane? _laneOf(String id) {
    var next = id;
    for (var steps = 0; steps < 4; steps++) {
      final entry = _entries[next];
      if (entry == null) return null;
      if (entry.thread case final root?) return (root: _now(root));
      final about = entry.about;
      if (about == null) {
        // What was no message says nothing any more once it is deleted.
        final isForgotten = entry.isRedacted && entry.kind != _Kind.message;
        return isForgotten ? null : (root: null);
      }
      next = _now(about);
    }
    return null;
  }

  /// Where the event [id] is or, if it is not shown, the next older one. Null
  /// if it is not here.
  int? _placeOf(String id) => switch (_entries[id]) {
    final entry? when !entry.isApart => entry.position,
    _ => _hidden[id],
  };

  /// Whether the sender of [entry] has read what is above it in its lane. Only
  /// who writes there has: old messages are changed, deleted and reacted to
  /// anywhere, polls ended, and a scheduled one goes out when nobody is there.
  /// Without its content nobody can tell in which lane it was.
  static bool _showsReading(_Entry entry) =>
      entry.kind == _Kind.message &&
      entry.ends == null &&
      entry.status.isSent &&
      !entry.isRedacted &&
      delayIdOf(entry.event) == null;

  Set<String>? _relations(_Entry entry) => entry.target == null
      ? null
      : switch (entry.kind) {
          _Kind.edit => _edits[_now(entry.target!)] ??= {},
          _Kind.reaction => _reactions[_now(entry.target!)] ??= {},
          _ => null,
        };

  /// Everything that shows [entry] has to be built again.
  void _touch(String id, _Entry entry) {
    if (entry.poll case final poll?) _dirtyPolls.add(_now(poll));
    final shownBy = switch (entry.kind) {
      _Kind.edit || _Kind.reaction => _now(entry.target ?? id),
      _ => id,
    };
    _dirty.add(shownBy);
    _touchShowing(shownBy);
    _touchSaid(entry);
  }

  /// What shows something of the message [id] has to be built again: its
  /// answers, and the ends of a poll with the answers to them. Nothing goes
  /// further than that.
  void _touchShowing(String id) {
    for (final other in _answers[id] ?? const <String>{}) {
      _dirty.add(other);
      final fetched = _fetched[other]?.event;
      final ends =
          _entries[other]?.ends ?? (fetched == null ? null : _endedBy(fetched));
      if (ends != null) _dirty.addAll(_answers[other] ?? const {});
    }
  }

  String? _threadOfDeleted(Event event) =>
      _client.store.threads.ofDeleted(_room.id, event.eventId);

  bool _isDeleted(String id) => _deleted.containsKey(id);

  Protection _protectionOf(_Entry entry) =>
      (entry.origin = _client.whoWrote(entry.event)).protection;

  _Shown _shownOf(String id, _Entry entry) {
    final deletion = entry.actions
        .where((a) => a.kind == ChangeKind.delete)
        .where((a) => a.delivery == Delivery.sending)
        .firstOrNull;
    return entry.shown ??= deletion != null && !entry.isRedacted
        ? _deletedBy(_me, deletion.text)
        : _show(entry.event, _protectionOf(entry), [
            for (final edit in _edits[id] ?? const <String>{}) ?_entries[edit],
          ]);
  }

  /// The votes for the poll [event], from the events and from the server.
  _Ballot _ballotOf(Event event, Protection ofPoll) =>
      _ballots[event.eventId] ??= () {
        final id = event.eventId as String;
        final entries = {
          ...?_fetchedVotes[id],
          for (final vote in _polled[id] ?? const <String>{})
            vote: ?_entries[vote],
        };
        final votes = <PollVote>[];
        final ends = <PollEnd>[];
        for (final MapEntry(key: id, value: entry) in entries.entries) {
          final vote = entry.event;
          if (_isDeleted(id) || entry.status.isError || _isIgnored(vote)) {
            continue;
          }
          // What is being chosen takes the place of what waits.
          if (_chosen.containsKey(event.eventId) &&
              !entry.status.isSent &&
              entry.ends == null) {
            continue;
          }
          final (:protection, isUnsigned: _) = entry.origin ??= _client
              .whoWrote(vote);
          if (!pollEndTypes.contains(vote.type)) {
            votes.add(
              PollVote(
                id: id,
                senderId: vote.senderId,
                time: vote.originServerTs,
                optionIds: entry.choice,
                protection: protection,
                isSent: entry.status.isSent,
              ),
            );
          } else if (entry.status.isSent) {
            ends.add(
              PollEnd(
                id: id,
                time: vote.originServerTs,
                isAllowed: _mayEnd(vote.senderId, event.senderId),
                protection: protection,
              ),
            );
          }
        }
        if (_chosen[id] case final vote?) votes.add(vote);
        return (
          votes: votes,
          ends: ends,
          closedAt: lastChangeOfPoll(ofPoll: ofPoll, votes: votes, ends: ends),
        );
      }();

  /// Whether the author may still have changed the [poll] with [edit]. Null if
  /// that is not known, because votes can be missing: then the first version
  /// stays.
  ///
  /// Where all is here that came after the poll, no vote is missing. The server
  /// is asked all the same once somebody looks at it.
  bool? _isInTime(Event edit, Event poll, Protection ofPoll) {
    final id = poll.eventId as String;
    final closedAt = _ballotOf(poll, ofPoll).closedAt;
    if (closedAt != null && !edit.originServerTs.isBefore(closedAt)) {
      return false;
    }
    if (_inTime.contains(edit.eventId)) return true;
    // The events of a sync come before the word that there is a gap.
    if (_countsVotes && _client.isReadingSync) {
      _undecided.add(id);
      return null;
    }
    final entry = _entries[id];
    if (entry != null && entry.isInRow ||
        votesOf(id) == PollVotesState.complete) {
      _inTime.add(edit.eventId as String);
      return true;
    }
    if (_fetched.containsKey(id)) doubtedPolls.add(id);
    return null;
  }

  /// Somebody ignored was here and may have voted. Their membership is asked
  /// for if it is not loaded.
  bool get _hasIgnored {
    var result = false;
    for (final id in _client.ignored) {
      final member = _room.getState(EventTypes.RoomMember, id);
      if (member == null) {
        unknownPeople.add(id);
      } else if (member.content['membership'] != 'invite') {
        result = true;
      }
    }
    return result;
  }

  MessageContent _withResult(Event event, _Shown shown) {
    final poll = shown.content;
    if (!_countsVotes || poll is! PollContent) return poll;
    final (:votes, :ends, closedAt: _) = _ballotOf(event, shown.protection);
    final tally = countPoll(
      poll,
      ownId: _me,
      ofPoll: shown.protection,
      votes: votes,
      ends: ends,
      leavesOutIgnored: _hasIgnored,
      isEnding: switch (unsentEnd(event.eventId)) {
        final end? => !end.status.isError,
        null => false,
      },
      state: votesOf(event.eventId),
    );
    return poll.withVotes(tally, wasChangedLate: poll.wasChangedLate);
  }

  _Shown _deletedBy(String userId, Object? reason) => (
    content: _redacted({
      'sender': userId,
      'content': {'reason': reason},
    }),
    protection: Protection.unconfirmed,
    edit: null,
    mentionsMe: false,
  );

  /// Only the sender can change a message, and only as safely as it was
  /// written, see [Protection.mayReplace].
  _Shown _show(Event event, Protection protection, List<_Entry> edits) {
    if (event.redacted) {
      return (
        content: _redacted(event.unsigned?['redacted_because']),
        protection: protection,
        edit: null,
        mentionsMe: false,
      );
    }
    _Entry? newest;
    _Entry? hidden;
    var wasChangedLate = false;
    final isPoll = pollTypes.contains(event.type);
    final isOwnText = _isOwnText(event);
    if (shownTypes.contains(event.type) && event.type != EventTypes.Encrypted) {
      for (final edit in edits) {
        final isReadable = edit.event.type != EventTypes.Encrypted;
        if (edit.event.senderId != event.senderId ||
            edit.isRedacted ||
            edit.status.isError ||
            isReadable && edit.event.type != event.type) {
          continue;
        }
        final isAllowed =
            isReadable &&
            _protectionOf(edit).mayReplace(protection, isOwnText: isOwnText) &&
            _isDue(edit.event, _protectionOf(edit)) &&
            _keepsKind(edit.event, event);
        final isInTime = isPoll && isAllowed
            ? _isInTime(edit.event, event, protection)
            : isAllowed;
        if (isAllowed && isInTime == false) {
          wasChangedLate = true;
        } else if (isInTime ?? false) {
          if (newest == null || _isNewer(edit, newest)) newest = edit;
        } else {
          if (hidden == null || _isNewer(edit, hidden)) hidden = edit;
          if (isReadable &&
              edit.event.originServerTs.isAfter(_dueUntil(_client))) {
            _early[event.eventId] = edit.event.originServerTs;
          }
        }
      }
    }
    final hidesNewer =
        hidden != null && (newest == null || _isNewer(hidden, newest));
    final last = hidesNewer ? hidden : newest;
    final content = newest == null ? event.content : _newContent(newest.event)!;
    final isAnswer = answeredBy(event) != null;
    // What is shown is no safer than its newest words.
    final isBridged =
        newest?.origin?.protection == Protection.bridged &&
        protection != Protection.bridged;
    return (
      content: event.type == EventTypes.Encrypted
          ? _client.lockedContent(event)
          : switch (_contentOf(
              event,
              isAnswer: isAnswer,
              edited: newest == null ? null : content,
              source: newest?.event ?? event,
            )) {
              final PollContent poll when wasChangedLate => poll.withVotes(
                null,
                wasChangedLate: true,
              ),
              final other => other,
            },
      protection: isBridged && protection == Protection.confirmed
          ? Protection.bridged
          : protection,
      edit: last == null
          ? null
          : MessageEdit(
              last.event.originServerTs,
              hidesNewer: hidesNewer,
              isBridged: isBridged,
              count: edits
                  .where(
                    (edit) =>
                        edit.event.senderId == event.senderId &&
                        !edit.isRedacted &&
                        !edit.status.isError,
                  )
                  .length,
            ),
      mentionsMe: _mentionsMe(event, content),
    );
  }

  /// Whether the user has written it, and it can be changed at a service.
  static bool _isOwnText(Event event) =>
      event.senderId == event.room.client.userID &&
      event.type == EventTypes.Message;

  /// Whether the time has come that a bridge gives its change of what the user
  /// has written. It chooses that time itself. A later one would put its words
  /// above everything that the user changes here until then, however safe the
  /// first version is: on a new device its key comes from the backup.
  static bool _isDue(Event edit, Protection ofEdit) =>
      ofEdit != Protection.bridged ||
      !_isOwnText(edit) ||
      !edit.originServerTs.isAfter(_dueUntil(edit.room.client as MatrixClient));

  /// By the clock of the server, which can be a little wrong. So this holds
  /// against a bridge, and not against whoever runs the server.
  static DateTime _dueUntil(MatrixClient client) =>
      DateTime.now().add(client.clockError).add(const Duration(minutes: 1));

  /// By the server's clock, which orders edits for every app. One that is not
  /// sent yet is the newest.
  static bool _isNewer(_Entry a, _Entry b) {
    if (a.status.isSent != b.status.isSent) return !a.status.isSent;
    final order = a.event.originServerTs.compareTo(b.event.originServerTs);
    return order > 0 ||
        order == 0 && a.event.eventId.compareTo(b.event.eventId) > 0;
  }

  /// Whether [edit] gives [event] a new text, by the same rules as [_show].
  static bool _counts(
    Event edit,
    Event event,
    Protection Function() ofEdit,
    Protection ofEvent,
  ) =>
      edit.senderId == event.senderId &&
      !edit.redacted &&
      edit.type == event.type &&
      !edit.status.isError &&
      ofEdit().mayReplace(ofEvent, isOwnText: _isOwnText(event)) &&
      _isDue(edit, ofEdit()) &&
      _keepsKind(edit, event);

  /// Whether an edit leaves what the message is: a poll stays one, and the same
  /// file. An own message has its file under another name until it comes back
  /// from the server.
  static bool _keepsKind(Event edit, Event event) {
    if (!edit.status.isSynced || !event.status.isSynced) return true;
    final (before, after) = (event.content, _newContent(edit)!);
    if (pollTypes.contains(event.type)) return pollIn(after) != null;
    if (event.type != EventTypes.Message) return false;
    return hasSameFile(before, after) &&
        isPlace(before) == isPlace(after) &&
        (!isPlace(after) || placeIn(after) != null);
  }

  /// Somebody who may end the poll of [author]: they, or whoever may delete the
  /// messages of others. Only the rights of now are known.
  bool _mayEnd(String userId, String author) =>
      userId == author ||
      _room.getPowerLevelByUserId(UserId(userId)) >=
          PowerLevel(
            _room
                    .getState(EventTypes.RoomPowerLevels)
                    ?.content
                    .tryGet<int>('redact') ??
                PowerLevel.defaultModeratorLevel,
          );

  /// The server cannot end an encrypted poll, and no bystander any. The text
  /// that comes with an end is not shown: it names a winner.
  MessageContent _endOf(Event event) {
    final pollId = _endedBy(event);
    if (pollId == null) return const UnsupportedContent();
    final id = _now(pollId);
    // Only a poll is built. Ends can name each other, also in a circle.
    final known = _entries[id]?.event ?? _fetched[id]?.event;
    if (known != null && !pollTypes.contains(known.type)) {
      return PollEndedContent(pollId: id);
    }
    final poll = reference(
      pollId,
      isApart: _entries[event.eventId]?.isApart ?? false,
    );
    return switch (poll.message) {
      Message(
        content: PollContent(:final question),
        :final senderId,
        :final protection,
      ) =>
        PollEndedContent(
          pollId: poll.id,
          question: question,
          isConfirmed:
              _mayEnd(event.senderId, senderId) &&
              _client.protectionOf(event).index >= protection.index,
        ),
      _ => PollEndedContent(pollId: poll.id),
    };
  }

  /// Of an attachment only the caption can be [edited]. A preview of a link is
  /// looked for only with the [source] of these words, the message or an edit.
  MessageContent _contentOf(
    Event event, {
    required bool isAnswer,
    Map<String, Object?>? edited,
    Event? source,
  }) {
    final eventType = event.type;
    var content = event.content;
    // Others name people as their app or a bridge calls them.
    String named(String text) => event.senderId == _me
        ? text
        : _client.withNames(_room, text, (edited ?? content)['m.mentions']);
    if (isLivePlace(event)) return const LivePlaceContent();
    if (pollEndTypes.contains(eventType)) return _endOf(event);
    if (pollTypes.contains(eventType)) {
      return pollIn(edited ?? content)?.withWords(named) ??
          const UnsupportedContent();
    }
    if (eventType == EventTypes.Sticker) {
      return stickerIn(content, isChatEncrypted: _client.isEncrypted(_room)) ??
          const UnsupportedContent();
    }
    if (eventType == EventTypes.Message) {
      final attachment = attachmentIn(
        content,
        isChatEncrypted: _client.isEncrypted(_room),
        isAnswer: isAnswer,
      );
      if (attachment != null) {
        return attachment.withCaption(
          named(edited == null ? attachment.caption : captionIn(edited)),
        );
      }
    }
    content = edited ?? content;
    if (placeIn(content) case final place?) {
      return switch (place.description) {
        null => place,
        final description => place.withDescription(named(description)),
      };
    }
    final type = content['msgtype'];
    if (eventType != EventTypes.Message ||
        type is String && !_textTypes.contains(type)) {
      return const UnsupportedContent();
    }
    final all = cleanText(content['body']);
    if (_callIn(event, content, all) case final call?) return call;
    final text = named(isAnswer ? withoutQuote(all) : all);
    final found = source == null
        ? null
        : _previewIn(event, content, text, source);
    return TextContent(
      text,
      formatted: formattedIn(content, named: named),
      preview: found?.preview,
    );
  }

  /// What the bridge of this chat says about a call there, in its words [said].
  CallContent? _callIn(Event event, Map<String, Object?> content, String said) {
    final bridged = _client.bridged;
    final bridge = bridged?.madeBy(_room.id);
    if (bridge == null) return null;
    final word = bridged!.reader?.callWord(
      bridge,
      RoomWord(type: event.type, sender: event.senderId, content: content),
    );
    return word == null
        ? null
        : CallContent(
            step: switch (word.kind) {
              null => null,
              CallKind.incoming => CallStep.incoming,
              CallKind.started => CallStep.started,
              CallKind.missed => CallStep.missed,
              CallKind.ended => CallStep.ended,
            },
            isVideo: word.isVideo,
            length: word.length,
            service: bridged.serviceOf(bridge),
            said: said,
          );
  }

  /// None on a workplace device. If the message or the edit was encrypted, so
  /// has to be the picture.
  FoundPreview? _previewIn(
    Event event,
    Map<String, Object?> content,
    String text,
    Event source,
  ) => _client.limits != null
      ? null
      : linkPreviewIn(
          content,
          text,
          source: source.eventId,
          isChatEncrypted:
              event.originalSource != null ||
              source.originalSource != null ||
              _client.isEncrypted(_room),
        );

  /// The preview that is shown now and came with [source], looked at again:
  /// the chat can be encrypted by now.
  FoundPreview? previewFrom(String source) {
    final entry = _entries[_now(source)];
    if (entry == null) return null;
    final isEdit = entry.kind == _Kind.edit;
    final id = isEdit ? entry.target! : source;
    final event = messageEvent(id);
    final shown = message(id)?.content;
    if (event == null ||
        shown is! TextContent ||
        shown.preview?.source != entry.event.eventId) {
      return null;
    }
    final content = isEdit ? _newContent(entry.event)! : entry.event.content;
    return _previewIn(event, content, shown.text, entry.event);
  }

  RedactedContent _redacted(Object? because) {
    if (because is! Map) return const RedactedContent();
    final by = because['sender'];
    final content = because['content'];
    // On one line: it stands beside our own words.
    final reason = cleanLines(
      content is Map ? content['reason'] : null,
      maxReason,
    )?.replaceAll('\n', ' ');
    final byId = by is String && by.isNotEmpty ? _names.standsFor(by) : null;
    return RedactedContent(
      byId: byId,
      byName: byId == null ? null : _name(byId),
      byMark: byId == null ? null : _names.markOf(byId),
      reason: reason,
    );
  }

  bool _mentionsMe(Event event, Map<String, Object?> content) {
    if (event.senderId == _me) return false;
    final mentions = content['m.mentions'];
    if (mentions is! Map) return false;
    final people = mentions['user_ids'];
    return people is List && people.contains(_me) ||
        mentions['room'] == true && _room.canSendNotification(event.senderId);
  }

  Message _build(String id, _Entry entry) {
    final event = entry.event;
    final shown = _shownOf(id, entry);
    final isDeleted = shown.content is RedactedContent;
    final answered = entry.answers;
    final unreached = isDeleted ? null : _unreachedOf(id, event);
    final sender = _names.standsFor(event.senderId);
    return Message(
      id: id,
      key: _keyOf(event),
      senderId: sender,
      senderName: _name(sender),
      senderMark: _names.markOf(sender),
      senderPictureId: _names.pictureOf(sender),
      isNameShared: _isNameShared(sender),
      writer: sender == event.senderId ? null : _member(event.senderId),
      time: event.originServerTs,
      content: _withResult(event, shown),
      protection: shown.protection,
      isBridgeUnsigned: entry.origin?.isUnsigned ?? false,
      isAtService: _isAtService(event.senderId),
      delivery: _isAtService(event.senderId)
          ? Delivery.sent
          : event.senderId != _me
          ? null
          : _deliveryOf(entry.status),
      edit: shown.edit,
      mentionsMe: shown.mentionsMe,
      replyTo: isDeleted || answered == null || _now(answered) == id
          ? null
          : reference(answered, isApart: entry.isApart),
      threadId: _laneOf(id)?.root,
      reactions: isDeleted ? const [] : _reactionsOn(id),
      readBy: entry.readBy,
      pending: isDeleted ? entry.actions : _pendingOn(id, entry),
      unreached: unreached,
      report: unreached == null
          ? _reportOf(id, entry, isDeleted: isDeleted)
          : null,
    );
  }

  /// Also if only the newest words of an own message did not arrive.
  Unreached? _unreachedOf(String id, Event event) {
    if (event.senderId != _me) return null;
    if (_client.unreachedOf(event) case final missed?) return missed;
    final newest = _newestOwnEdit(id);
    return newest == null || _client.unreachedOf(newest.event) == null
        ? null
        : Unreached.change;
  }

  String? _nowThread(String? root) => root == null ? null : _now(root);

  /// The first ID of an own message, unless another one has it.
  String _keyOf(Event event) => _firstIds[event.eventId] ?? event.eventId;

  static Delivery _deliveryOf(EventStatus status) => status.isError
      ? Delivery.failed
      : status.isSending
      ? Delivery.sending
      : Delivery.sent;

  /// The message [id] for one that answers it, or as a pinned one. It names no
  /// answered message itself, and an end looks only at a poll, see [_endOf]. So
  /// there is no circle. With [isWanted] it is fetched if it is not here.
  MessageReference reference(
    String id, {
    bool isWanted = true,
    bool isApart = false,
  }) {
    final now = _now(id);
    final entry = _entries[now];
    if (entry != null) {
      return entry.kind != _Kind.message
          ? MessageReference(now, ReferenceState.missing)
          : _found(now, entry.event, _shownOf(now, entry), _laneOf(now)?.root);
    }
    if (!isEventId(now)) return MessageReference(now, ReferenceState.missing);
    if (!_fetched.containsKey(now)) {
      if (isWanted) (isApart ? _wantedApart : wanted).add(now);
      return MessageReference(now, ReferenceState.notLoaded);
    }
    final fetched = _fetched[now];
    if (fetched == null ||
        _isIgnored(fetched.event) ||
        _kindOf(fetched.event) != _Kind.message) {
      return MessageReference(now, ReferenceState.missing);
    }
    final event = fetched.event;
    final origins = _fetchedOrigins[now] = _originsOf(fetched);
    final (:protection, isUnsigned: _) = origins.first;
    final deletion = _deleted[now];
    return _found(
      now,
      event,
      deletion != null && !event.redacted
          ? _deletedBy(deletion.senderId, deletion.content['reason'])
          : _show(event, protection, [
              for (final edit in fetched.edits)
                if (relatedTo(edit, RelationshipTypes.edit) == now &&
                    _kindOf(edit) == _Kind.edit &&
                    !_isDeleted(edit.eventId))
                  _Entry(edit),
              for (final edit in _edits[now] ?? const <String>{})
                ?_entries[edit],
            ]),
      threadOf(event) ?? (event.redacted ? _threadOfDeleted(event) : null),
    );
  }

  MessageReference _found(
    String id,
    Event event,
    _Shown shown,
    String? thread,
  ) {
    final sender = _names.standsFor(event.senderId);
    return MessageReference(
      id,
      ReferenceState.found,
      Message(
        id: id,
        key: _keyOf(event),
        senderId: sender,
        senderName: _name(sender),
        senderMark: _names.markOf(sender),
        senderPictureId: _names.pictureOf(sender),
        isNameShared: _isNameShared(sender),
        writer: sender == event.senderId ? null : _member(event.senderId),
        time: event.originServerTs,
        content: switch (shown.content) {
          TextContent(:final words) => TextContent(
            cleanText(words, _maxReferenceText),
          ),
          final AttachmentContent file => file.withCaption(
            cleanText(file.caption, _maxReferenceText),
          ),
          final other => other,
        },
        protection: shown.protection,
        isAtService: _isAtService(event.senderId),
        delivery: _isAtService(event.senderId)
            ? Delivery.sent
            : event.senderId != _me
            ? null
            : _deliveryOf(event.status),
        edit: shown.edit,
        mentionsMe: shown.mentionsMe,
        threadId: _nowThread(thread),
      ),
    );
  }

  List<Reaction> _reactionsOn(String id) {
    final entries = [
      for (final reaction in _reactions[id] ?? const <String>{})
        ?_entries[reaction],
    ]..sort((a, b) => b.position.compareTo(a.position));
    final groups = <String, (String, Map<String, Person>)>{};
    for (final entry in entries) {
      final symbol = entry.symbol;
      if (symbol == null || entry.isRedacted || entry.status.isError) continue;
      if (_isTakenBack(entry)) continue;
      final (_, people) = groups[sameSymbol(symbol)] ??= (symbol, {});
      final sender = _names.standsFor(entry.event.senderId);
      people[sender] ??= person(sender);
    }
    final order = _symbols[id] ??= []
      ..removeWhere((symbol) => !groups.containsKey(symbol));
    for (final symbol in groups.keys) {
      if (order.length >= _maxSymbols) break;
      if (!order.contains(symbol)) order.add(symbol);
    }
    return List.unmodifiable([
      for (final symbol in order)
        if (groups[symbol] case (final shown, final people))
          Reaction(
            shown,
            [...people.values],
            isMine: people.containsKey(_me),
            ownAtService: {...people.keys.where(_isAtService)},
          ),
    ]);
  }

  bool _isTakenBack(_Entry reaction) =>
      reaction.event.senderId == _me &&
      (_queue?.of(_room.id) ?? const []).any(
        (a) =>
            a.kind == ActionKind.takeBackReaction &&
            !a.hasFailed &&
            a.target == reaction.event.eventId,
      );

  List<PendingChange> _pendingOn(String id, _Entry entry) => List.unmodifiable([
    for (final (kind, ids) in [
      (ChangeKind.edit, _edits[id]),
      (ChangeKind.reaction, _reactions[id]),
      // Another choice takes the place of one that failed.
      if (!_chosen.containsKey(id)) (ChangeKind.vote, _polled[id]),
    ])
      for (final own in ids ?? const <String>{})
        if (_entries[own] case final change?
            when change.event.senderId == _me &&
                // An end is a message of its own and says it itself.
                change.kind != _Kind.message &&
                !change.isRedacted &&
                !change.status.isSent)
          PendingChange(
            id: own,
            kind: kind,
            delivery: _deliveryOf(change.status),
            text: kind == ChangeKind.vote
                ? null
                : change.symbol ?? _wordsOf(_newContent(change.event) ?? {}),
          ),
    ?_refusedEdit(id),
    ...entry.actions,
  ]);

  static String _wordsOf(Map<String, Object?> content) => hasAttachment(content)
      ? captionIn(content)
      : pollIn(content)?.question ?? cleanText(content['body']);

  void _readActions() {
    final actions = <String, List<PendingChange>>{};
    for (final action in _queue?.of(_room.id) ?? const <StoredAction>[]) {
      final kind = switch (action.kind) {
        ActionKind.delete => ChangeKind.delete,
        ActionKind.takeBackReaction => ChangeKind.takeBackReaction,
        ActionKind.pin => ChangeKind.pin,
        ActionKind.unpin => ChangeKind.unpin,
        ActionKind.read || ActionKind.markUnread || ActionKind.vote => null,
      };
      if (kind == null) continue;
      final entry = _entries[action.target];
      final message = entry?.kind == _Kind.message
          ? action.target
          : entry?.target;
      if (message == null) continue;
      (actions[_now(message)] ??= []).add(
        PendingChange(
          id: action.id,
          kind: kind,
          delivery: action.hasFailed ? Delivery.failed : Delivery.sending,
          text: entry?.symbol ?? action.value,
        ),
      );
    }
    for (final id in {..._withActions, ...actions.keys}) {
      final entry = _entries[id];
      final next = actions[id] ?? const <PendingChange>[];
      if (entry == null || sameItems(entry.actions, next)) continue;
      entry.actions = List.unmodifiable(next);
      _touch(id, entry);
    }
    _withActions = {...actions.keys};
  }

  var _withActions = <String>{};

  var _withReceipts = <String>{};
  var _hasNewReceipts = true;

  /// The server has said how far somebody has read.
  void refreshReceipts() => _hasNewReceipts = true;

  /// Each person stands at the last message they have seen. A receipt for one
  /// lane says nothing about the others, so somebody who reads them one by one
  /// stands in each.
  void _readReceipts() {
    _hasNewReceipts = false;
    _seen = null;
    final read = <String, List<ReadReceipt>>{};
    final users = _readByOthers();
    if (users.isNotEmpty) {
      final shown = _shownAt({
        for (final lanes in users.values)
          for (final MapEntry(key: lane, value: at) in lanes.entries)
            (at.position, lane),
      });
      users.forEach((user, lanes) {
        final all = lanes.remove(null);
        var last = all == null ? null : shown[(all.position, null)];
        var time = all?.time;
        lanes.forEach((lane, at) {
          final id = shown[(at.position, lane)];
          if (id == null) return;
          if (last != null && _laneOf(last!) == lane) {
            // Further in the lane where the other one stands.
            last = id;
            time = at.time;
            return;
          }
          if (all != null && _entries[id]!.position >= all.position) return;
          (read[id] ??= []).add(ReadReceipt(person(user), at.time));
        });
        if (last case final id?) {
          (read[id] ??= []).add(ReadReceipt(person(user), time!));
        }
      });
    }
    for (final id in {..._withReceipts, ...read.keys}) {
      final next = read[id] ?? const <ReadReceipt>[];
      next.length < 2
          ? null
          : next.sort((a, b) {
              final order = a.time.compareTo(b.time);
              return order != 0 ? order : a.person.id.compareTo(b.person.id);
            });
      final entry = _entries[id];
      if (entry == null || sameItems(entry.readBy, next)) continue;
      entry.readBy = List.unmodifiable(next);
      _dirty.add(id);
    }
    _withReceipts = {...read.keys};
  }

  /// How far others have read, by person and lane. Null is for all lanes. Those
  /// of single lanes that say no more than the one for all are left out.
  Map<String, Map<_Lane?, _Read>> _readByOthers() {
    final state = _room.receiptState;
    // That the bot of a bridge has handed a message on says nothing about the
    // people who are shown.
    final unseen = _client.bridged?[_room.id]?.hidden ?? const <String>{};
    final users = <String, Map<_Lane?, _Read>>{};
    for (final (lane, receipts) in <(_Lane?, LatestReceiptStateForTimeline)>[
      (null, state.global),
      if (state.mainThread case final main?) ((root: null), main),
      for (final MapEntry(:key, :value) in state.byThread.entries)
        ((root: _now(key)), value),
    ]) {
      for (final MapEntry(key: user, value: receipt)
          in receipts.otherUsers.entries) {
        final position = _placeOf(receipt.eventId);
        if (position == null || user == _me) continue;
        if (_client.ignored.contains(user) || unseen.contains(user)) continue;
        final before = users[user]?[lane];
        if (before == null || position < before.position) {
          (users[user] ??= {})[lane] = (
            position: position,
            time: receipt.timestamp,
          );
        }
      }
    }
    if (users.isEmpty) return users;
    // Whoever writes has read what is above in that lane, but their app may not
    // say so.
    final last = [
      for (final lanes in users.values) lanes[null]?.position ?? _events.length,
    ].reduce(max);
    for (final (i, event) in _events.take(last).indexed) {
      final lanes = users[event.senderId];
      if (lanes == null || !_showsReading(_entries[event.eventId]!)) continue;
      final lane = _laneOf(event.eventId);
      if (lane != null && i < (lanes[lane]?.position ?? _events.length)) {
        lanes[lane] = (position: i, time: event.originServerTs);
      }
    }
    for (final lanes in users.values) {
      final all = lanes[null];
      if (all == null) continue;
      lanes.removeWhere(
        (lane, at) => lane != null && at.position >= all.position,
      );
    }
    return users;
  }

  /// For each of [places] the message that somebody has seen last who has read
  /// up to there, in that lane or in all of them.
  Map<(int, _Lane?), String> _shownAt(Set<(int, _Lane?)> places) {
    final byPosition = <int, List<_Lane?>>{};
    for (final (position, lane) in places) {
      (byPosition[position] ??= []).add(lane);
    }
    final result = <(int, _Lane?), String>{};
    final last = <_Lane?, String>{};
    for (var i = _events.length - 1; i >= 0; i--) {
      final id = _events[i].eventId as String;
      if (_entries[id]?.kind == _Kind.message) {
        last[null] = id;
        last[_laneOf(id) ?? (root: null)] = id;
      }
      for (final lane in byPosition[i] ?? const <_Lane?>[]) {
        if (last[lane] case final id?) result[(i, lane)] = id;
      }
    }
    return result;
  }

  /// What [seenBy] has said about somebody.
  (String, Map<String?, String>)? _seen;

  /// The last message of each lane that [user] has seen, by the first message of
  /// its thread. Only what their app has reported counts, for the lane or for
  /// the whole chat: not even what they wrote themselves.
  Map<String?, String> seenBy(String user) {
    if (_seen case (final of, final seen)? when of == user) return seen;
    final seen = <String?, String>{};
    _seen = (user, seen);
    if (_client.ignored.contains(user)) return seen;
    final state = _room.receiptState;
    int? placeIn(LatestReceiptStateForTimeline? receipts) =>
        switch (receipts?.otherUsers[user]) {
          null => null,
          final receipt => _placeOf(receipt.eventId),
        };
    final all = placeIn(state.global);
    final lanes = <String?, int?>{
      null: placeIn(state.mainThread),
      for (final MapEntry(:key, :value) in state.byThread.entries)
        _now(key): placeIn(value),
    };
    final places = [?all, ...lanes.values.nonNulls];
    if (places.isEmpty) return seen;
    for (var i = places.reduce(min); i < _events.length; i++) {
      final id = _events[i].eventId as String;
      if (_entries[id]?.kind != _Kind.message) continue;
      final root = _laneOf(id)?.root;
      final from = [?all, ?lanes[root]];
      if (from.isEmpty || i < from.reduce(min)) continue;
      seen[root] ??= id;
    }
    return seen;
  }

  static Set<String> _ownIn(LatestReceiptStateForTimeline? receipts) => {
    ?receipts?.ownPrivate?.eventId,
    ?receipts?.ownPublic?.eventId,
  };

  /// The events up to which the own account has read everything, on any device.
  Set<String> get ownPositions => {
    ..._ownIn(_room.receiptState.global),
    ?_queue?.readHere(_room.id)[null],
  };

  /// The same for each lane on its own, by the first message of its thread. The
  /// mark for everything read knows no threads: other apps move it when only the
  /// main lane was read.
  Map<String?, Set<String>> get ownPositionsOf {
    final state = _room.receiptState;
    final result = <String?, Set<String>>{
      null: {..._ownIn(state.mainThread), _room.fullyRead},
    };
    for (final MapEntry(:key, :value) in state.byThread.entries) {
      final own = _ownIn(value);
      if (own.isNotEmpty) (result[_now(key)] ??= {}).addAll(own);
    }
    final here = _queue?.readHere(_room.id) ?? const <String?, String>{};
    for (final MapEntry(key: lane, value: id) in here.entries) {
      if (lane == null) continue;
      final root = lane == StoredAction.mainLane ? null : _now(lane);
      (result[root] ??= {}).add(id);
    }
    return result;
  }

  /// How far the user has read, on any device.
  Reading get reading {
    final result = Reading._();
    final all = ownPositions
        .map(_placeOf)
        .nonNulls
        .fold<int?>(
          null,
          (first, place) => first == null ? place : min(first, place),
        );
    final state = _room.receiptState;
    final known = <String?, Set<String>>{
      null: _ownIn(state.mainThread),
      for (final MapEntry(:key, :value) in state.byThread.entries)
        _now(key): _ownIn(value),
    };
    // Whether the server knows it, by lane.
    final lanesAt = <int, Map<String?, bool>>{};
    ownPositionsOf.forEach((root, ids) {
      for (final id in ids) {
        final place = _placeOf(id);
        if (place == null) continue;
        final isKnown = known[root]?.contains(id) ?? false;
        (lanesAt[place] ??= {}).update(
          root,
          (other) => other || isKnown,
          ifAbsent: () => isKnown,
        );
      }
    });
    final reached = <String?>{};
    final searched = <String?>{};
    int? first;
    var oldestUnread = -1;
    // One further, because everything that was read can be hidden.
    for (var i = 0; i <= _events.length; i++) {
      result.isAll = i == all;
      final here = lanesAt[i] ?? const <String?, bool>{};
      if (result.isAll || here.isNotEmpty) first ??= i;
      if (result.isAll) break;
      for (final MapEntry(key: root, value: isKnown) in here.entries) {
        reached.add(root);
        searched.remove(root);
        result.ended[root] ??= isKnown;
      }
      if (i == _events.length) break;
      final event = _events[i];
      final id = event.eventId as String;
      if (_isEntry(event)) {
        // The server counts an invitation too.
        result.isAll = true;
        first ??= i;
        break;
      }
      final lane = _laneOf(id);
      final message = _entries[id]?.message;
      if (lane != null && message != null && reached.contains(lane.root)) {
        result.upToOf[lane.root] ??= id;
      }
      final isNews =
          message != null &&
          !message.isMine &&
          message.content is! RedactedContent &&
          message.content.isNews;
      if (lane != null && result.ended.containsKey(lane.root)) {
        if (isNews && searched.remove(lane.root)) {
          result.answered[lane.root] = id;
        }
        continue;
      }
      if (event.senderId == _me) {
        if (lane != null && _showsReading(_entries[id]!)) {
          result.ended[lane.root] = false;
          if (event.transactionId != null) searched.add(lane.root);
        }
        continue;
      }
      if (isNews) {
        result.unread.add(message);
        oldestUnread = i;
      } else if (message?.isAtService ?? false) {
        result.others++;
      }
      if (_onlyLooksLikeNews(event)) result.others++;
    }
    if (first != null) {
      result.upTo = _events
          .skip(max(first, oldestUnread + 1))
          .map((e) => _entries[e.eventId])
          .where((e) => e?.kind == _Kind.message)
          .firstOrNull
          ?.event
          .eventId;
    }
    return result;
  }

  /// Whether nothing before [event] is news to the user: they were invited with
  /// it, or came in without an invitation. What was written while the invitation
  /// waited is new to them, such as the message for which a bridge made the chat.
  bool _isEntry(Event event) {
    if (event.type != EventTypes.RoomMember || event.stateKey != _me) {
      return false;
    }
    final before = event.prevContent?['membership'];
    return switch (event.content['membership']) {
      'invite' => before != 'invite',
      // A server that does not say what was before can mean a new name.
      'join' =>
        before is String &&
            before != 'join' &&
            (before != 'invite' ||
                // Then the server shows nothing from before.
                _room.historyVisibility == HistoryVisibility.joined),
      _ => false,
    };
  }

  /// Whether the event [id] is among the events.
  bool has(String id) => switch (_entries[_now(id)]) {
    null => false,
    final entry => !entry.isApart,
  };

  /// The ID that the server gave to an own message, which has had another one
  /// before.
  String nowOf(String id) => _now(id);

  bool _onlyLooksLikeNews(Event event) =>
      event.senderId != _me &&
      !event.redacted &&
      (event.type == EventTypes.Encrypted ||
          event.originalSource != null ||
          // The server counts it, and here it stands at its message.
          event.type == EventTypes.Message &&
              _onlyWords.contains(event.eventId)) &&
      relatedTo(event, RelationshipTypes.edit) == null &&
      !(_entries[event.eventId]?.message?.content.isNews ?? false);

  /// The event to name to the server when the user has read up to [messageId]:
  /// also the edits and reactions that follow it.
  String readTarget(String messageId) {
    final entry = _entries[_now(messageId)];
    if (entry == null || entry.isApart) return messageId;
    var i = entry.position;
    while (i > 0 &&
        _events[i - 1].status.isSent &&
        _entries[_events[i - 1].eventId]?.kind != _Kind.message) {
      i--;
    }
    // An own one that is not sent has no place on the server.
    while (i < _events.length && !_events[i].status.isSent) {
      i++;
    }
    return i < _events.length ? _events[i].eventId : messageId;
  }

  /// The event to name to the server when only the lane [root] was read, up to
  /// [messageId]: the last message that is not deleted, or an edit or a reaction
  /// that follows it. The server refuses everything of another lane, and so
  /// deleted messages: it has forgotten their thread. Null if there is none.
  ///
  /// Fails if the message stands in another lane.
  String? readTargetIn(String? root, String messageId) {
    final entry = _entries[_now(messageId)]!;
    bool isHere(String id) => _laneOf(id) == (root: root);
    final lane = _laneOf(entry.event.eventId);
    if (entry.kind != _Kind.message || lane != null && lane.root != root) {
      throw const AccountException(AccountFailure.refused);
    }
    bool isUsable(_Entry other) =>
        other.status.isSent &&
        !other.isRedacted &&
        !_isDeleted(other.event.eventId) &&
        other.event.type != EventTypes.Redaction &&
        isHere(other.event.eventId);
    var i = entry.position;
    while (i < _events.length) {
      final other = _entries[_events[i].eventId]!;
      if (other.kind == _Kind.message && isUsable(other)) break;
      i++;
    }
    if (i == _events.length) return null;
    for (var next = i - 1; next >= 0; next--) {
      final other = _entries[_events[next].eventId]!;
      if (other.kind == _Kind.message) {
        // Those between were seen and are deleted, or of another lane.
        if (next < entry.position && isHere(other.event.eventId)) break;
      } else if (isUsable(other)) {
        i = next;
      }
    }
    return _events[i].eventId;
  }

  String? get newestSent =>
      _events.where((e) => e.status.isSent).firstOrNull?.eventId;

  /// The event of a message that is here.
  Event? messageEvent(String id) {
    final entry = _entries[_now(id)];
    return entry?.kind == _Kind.message ? entry!.event : null;
  }

  Message? message(String id) => _entries[_now(id)]?.message;

  /// The event of a message that can be answered, also a pinned one that is
  /// not among the events.
  Event? answerable(String id) {
    final now = _now(id);
    final event = messageEvent(now) ?? _fetched[now]?.event;
    return event == null || event.redacted || _isDeleted(now) ? null : event;
  }

  /// Whether [event], which can be answered, stands in the thread [root] or
  /// begins it.
  bool isInThread(Event event, String root) =>
      event.eventId == root ||
      _nowThread(threadOf(event)) == root ||
      _laneOf(event.eventId)?.root == root;

  /// The ID that a new message in the thread of [id] names. Null if no thread
  /// can begin there: the server refuses one below an edit, a reaction or a
  /// message that is in a thread itself. One that is not here can be right.
  String? threadRoot(String id) {
    final now = _now(id);
    final entry = _entries[now];
    if (entry == null) {
      final known = _fetched[now]?.event;
      final isWrong =
          known != null &&
          (_kindOf(known) != _Kind.message ||
              threadOf(known) != null ||
              aboutWhat(known) != null);
      return isEventId(now) && !isWrong ? now : null;
    }
    return entry.kind == _Kind.message &&
            entry.thread == null &&
            entry.about == null
        ? now
        : null;
  }

  /// Own reactions with [symbol] on a message, sent or not. Those that are
  /// being taken back only with [takenBack].
  List<Event> ownReactions(
    String id,
    String symbol, {
    bool takenBack = false,
  }) => [
    for (final entry in _ownRelations(_reactions[_now(id)]))
      if (entry.symbol case final other?
          when sameSymbol(other) == sameSymbol(symbol) &&
              _isTakenBack(entry) == takenBack)
        entry.event,
  ];

  /// Those with any symbol that still count, the oldest first.
  List<Event> allOwnReactions(String id) => [
    for (final entry in _ownRelations(_reactions[_now(id)]))
      if (entry.symbol != null && !_isTakenBack(entry)) entry.event,
  ]..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));

  /// Own changes of a message that the server has not accepted, and what was
  /// said about a poll.
  List<Event> unsentRelations(String id, {bool onlyEdits = false}) => [
    for (final ids in [
      _edits[_now(id)],
      if (!onlyEdits) ...[_reactions[_now(id)], _polled[_now(id)]],
    ])
      for (final entry in _ownRelations(ids))
        if (!entry.status.isSent) entry.event,
  ];

  /// Own messages in the thread that [id] begins which the server has not
  /// accepted, oldest first, each with its own changes.
  List<Event> unsentInThread(String id) {
    final waiting = [
      for (final entry in _ownRelations(_threads[_now(id)]))
        if (!entry.status.isSent) entry,
    ]..sort((a, b) => b.position.compareTo(a.position));
    return [
      for (final entry in waiting) ...[
        entry.event,
        ...unsentRelations(entry.event.eventId),
      ],
    ];
  }

  Iterable<_Entry> _ownRelations(Set<String>? ids) => (ids ?? const {})
      .map((id) => _entries[id])
      .nonNulls
      .where((e) => e.event.senderId == _me && !e.isRedacted);

  List<MessageVersion> versionsOf(String id) {
    final now = _now(id);
    final entry = _entries[now];
    if (entry == null || entry.kind != _Kind.message || entry.isRedacted) {
      return const [];
    }
    final protection = _protectionOf(entry);
    final edits = [
      for (final edit in _edits[now] ?? const <String>{})
        if (_entries[edit] case final edit?
            when _counts(
                  edit.event,
                  entry.event,
                  () => _protectionOf(edit),
                  protection,
                ) &&
                (!pollTypes.contains(entry.event.type) ||
                    (_isInTime(edit.event, entry.event, protection) ?? false)))
          edit,
    ]..sort((a, b) => _isNewer(a, b) ? 1 : -1);
    return [
      MessageVersion(
        _show(entry.event, protection, const []).content,
        entry.event.originServerTs,
        protection,
      ),
      for (final edit in edits)
        MessageVersion(
          _contentOf(
            entry.event,
            isAnswer: false,
            edited: _newContent(edit.event),
          ),
          edit.event.originServerTs,
          _protectionOf(edit),
        ),
    ];
  }
}

/// A single event without the others around it. Null if it is not a message.
Message? messageOf(MatrixClient client, Event event) =>
    (MessageIndex(client, event.room)..update([event])).messages.firstOrNull;

/// Whether [edit] gives the message [event] a new text. Both are opened. Of a
/// poll it cannot be told here, as only its votes say until when it can change.
bool isEditOf(MatrixClient client, Edited pair) =>
    !pollTypes.contains(pair.message.type) &&
    MessageIndex._counts(
      pair.edit,
      pair.message,
      () => client.protectionOf(pair.edit),
      client.protectionOf(pair.message),
    );

typedef Edited = ({Event edit, Event message});

/// What the message [event] says without its edits. Null if it is none.
MessageContent? contentOf(MatrixClient client, Event event) =>
    _kindOf(event) != _Kind.message || event.redacted
    ? null
    : event.type == EventTypes.Encrypted
    ? client.lockedContent(event)
    : MessageIndex(
        client,
        event.room,
      )._contentOf(event, isAnswer: answeredBy(event) != null);

/// Whether the last message of a chat can only be told with those before
/// [event].
bool needsOthers(Event event) =>
    event.redacted ||
    !newsTypes.contains(event.type) ||
    _kindOf(event) != _Kind.message;
