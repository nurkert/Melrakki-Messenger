// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';
import 'message_index.dart';
import 'quiet.dart';
import 'server_events.dart';
import 'untrusted.dart';

/// A thread that somebody reads on its own.
final class _Open {
  _Open(this.root);

  final String root;

  /// What the server has named, in its order, newest first.
  final named = <Event>[];

  /// The same of the load that is running.
  List<Event> fresh = const [];

  /// What this device had, newest first. Those that are not [sure] can have been
  /// deleted meanwhile, without a word to this device.
  List<Event> stored = const [];
  Set<String> sure = const {};

  /// The first message, and edits and reactions, by their IDs.
  final others = <String, Event>{};

  /// Edits and reactions that the server has not named any more.
  final takenBack = <String>{};

  ThreadReach reach = ThreadReach.loading;
  AccountFailure? failure;
  bool hasAllChanges = true;

  /// Where the server goes on, after a load that was ended here.
  String? next;

  /// Counts up, so that an older load notices that it is over.
  int load = 0;
  int failures = 0;
  Timer? pause;

  void endPause() {
    pause?.cancel();
    pause = null;
  }
}

/// Reads threads whole, each on its own.
///
/// They are kept in memory only, as long as somebody looks at them. The tables
/// of the SDK have one order for a chat and one place where older messages go
/// on. What lies somewhere in between has no place there, and a workplace device
/// could not tell when it has to go.
///
/// What is asked: the messages by their relation to the first one, then the
/// changes and reactions to them. Everything is checked as if the server lied.
final class ThreadLoader {
  ThreadLoader(
    this._client,
    this._room,
    this._index,
    this._publish, {
    required this._loadOlder,
    required this._hasOlder,
    required this._isOffline,
  });

  /// So often the server is asked for one load, whatever it answers.
  static const mostRequests = 20;
  static const pageSize = 50;

  /// Of these so many are for what changes the messages.
  static const _forChanges = 2;

  /// No more messages are shown at once.
  static const mostMessages = 5000;

  /// Nor kept of one load, in characters.
  static const _mostText = 16 * 1000 * 1000;

  /// So many stored messages that the server does not name are asked for.
  static const _mostDoubted = 10;

  /// For so many keys at most the backup is asked.
  static const _mostKeys = 20;

  final MatrixClient _client;
  final Room _room;
  final MessageIndex _index;
  final void Function() _publish;

  /// Loads a page of the chat, for a server that cannot name a thread.
  final Future<void> Function() _loadOlder;
  final bool Function() _hasOlder;
  final bool Function() _isOffline;

  final _open = <String, _Open>{};
  var _isClosed = false;

  /// The server has asked for a rest, whichever thread is opened meanwhile.
  ({Stopwatch since, Duration time})? _rest;

  Map<String, ThreadHistory> get threads => {
    for (final open in _open.values)
      if (_index.threadOn(open.root) case final thread?)
        open.root: ThreadHistory(
          rootId: open.root,
          root: thread.root,
          messages: thread.messages,
          hasOlder: open.reach != ThreadReach.whole,
          reach: open.reach,
          hasAllChanges: open.hasAllChanges,
          failure: open.failure,
        ),
  };

  bool get isLoading =>
      _open.values.any((open) => open.reach == ThreadReach.loading);

  bool _isOver(_Open open, int load) =>
      _isClosed || _open[open.root] != open || open.load != load;

  Future<void> load(String root, {required bool further}) async {
    if (_isClosed) return;
    var open = _open[root];
    final isNew = open == null;
    if (open == null) {
      open = _open[root] = _Open(root);
      _index.setThread(root);
    } else if (open.reach != ThreadReach.stored &&
        (!further || open.reach != ThreadReach.more)) {
      return;
    }
    await _load(open, isNew: isNew, goesOn: further && open.next != null);
  }

  void close(String root) {
    _open.remove(root)?.endPause();
    _index.dropThread(root);
    if (!_isClosed) _publish();
  }

  void closeAll() {
    _isClosed = true;
    for (final open in _open.values) {
      open.endPause();
    }
  }

  /// Messages can be missing between now and what was here.
  void onGap() {
    for (final open in [..._open.values]) {
      open.sure = {
        for (final event in open.stored)
          if (event.redacted) event.eventId,
      };
      // Also after a failure it begins at the newest message again.
      open.next = null;
      unawaited(_load(open, isNew: false, goesOn: false));
    }
  }

  void onOnline() {
    for (final open in [..._open.values]) {
      if (open.reach != ThreadReach.stored) continue;
      if (open.failure == AccountFailure.tooManyAttempts) continue;
      open.failures = 0;
      unawaited(_load(open, isNew: false, goesOn: open.next != null));
    }
  }

  /// The key [sessionId] has arrived.
  Future<void> onKey(String sessionId) async {
    for (final open in [..._open.values]) {
      final (:messages, :others) = _index.eventsOfThread(open.root);
      final locked = [
        for (final event in messages.followedBy(others))
          if (event.type == EventTypes.Encrypted &&
              event.content['session_id'] == sessionId)
            event,
      ];
      if (locked.isEmpty) continue;
      try {
        await quietly(() => _openAgain(open, locked));
        if (_isClosed) return;
        _publish();
      } catch (_) {
        return; // closed meanwhile
      }
    }
  }

  /// Opens those of [locked] whose key is here by now, wherever they are kept.
  Future<void> _openAgain(_Open open, List<Event> locked) async {
    if (locked.isEmpty) return;
    final (:opened, missing: _) = await openHere(_client, locked);
    if (_isClosed || _open[open.root] != open) return;
    final byId = {
      for (final event in opened)
        if (event.type != EventTypes.Encrypted) event.eventId as String: event,
    };
    if (byId.isEmpty) return;
    Event now(Event event) => event.type == EventTypes.Encrypted
        ? byId[event.eventId] ?? event
        : event;
    List<Event> read(List<Event> events) => [...events.map(now)];
    final named = read(open.named);
    open
      ..named.clear()
      ..named.addAll(named)
      ..fresh = read(open.fresh)
      ..stored = read(open.stored);
    open.others.updateAll((_, event) => now(event));
    final (:messages, :others) = _index.eventsOfThread(open.root);
    _index.setThread(open.root, messages: read(messages), others: read(others));
  }

  Future<void> _load(
    _Open open, {
    required bool isNew,
    required bool goesOn,
  }) async {
    final load = ++open.load;
    open
      ..endPause()
      ..failure = null
      ..reach = ThreadReach.loading;
    _publish();
    Object? error;
    final missing = <Object, Event>{};
    try {
      await quietly(() async {
        try {
          if (_isWholeHere(open)) {
            open
              ..reach = ThreadReach.whole
              ..hasAllChanges = true;
            return;
          }
          if (isNew) {
            final isWhole = await _readStored(open, load, missing);
            if (_isOver(open, load)) return;
            if (isWhole) open.reach = ThreadReach.whole;
            _take(open);
            if (isWhole) return _askForKeys(missing.values);
            _publish();
          }
          if (_isOffline()) throw const _Offline();
          if (_rest case (:final since, :final time)?) {
            final left = time - since.elapsed;
            if (left > Duration.zero) throw _Resting(left);
            _rest = null;
          }
          await _ask(open, load, missing, goesOn: goesOn);
          if (!_isOver(open, load)) _askForKeys(missing.values);
        } catch (e) {
          error = e;
          rethrow;
        }
      });
      if (_isOver(open, load)) return;
      open.failures = 0;
    } catch (_) {
      if (_isOver(open, load)) return;
      _onFailure(open, error!);
    }
    _publish();
  }

  void _onFailure(_Open open, Object error) {
    open
      ..reach = ThreadReach.stored
      ..failure = switch (error) {
        _Offline() => AccountFailure.unreachable,
        _Resting() => AccountFailure.tooManyAttempts,
        _ => failureOf(error),
      };
    final asked = limitOf(error);
    if (asked != null) _rest = (since: Stopwatch()..start(), time: asked);
    final limit = error is _Resting ? error.left : asked;
    if (error is _Offline || limit == null && _isFinal(error)) return;
    open.pause = Timer(limit ?? waitAfter(++open.failures), () {
      open.pause = null;
      if (_isClosed || _open[open.root] != open) return;
      unawaited(_load(open, isNew: false, goesOn: open.next != null));
    });
  }

  /// Whether asking again would not help.
  static bool _isFinal(Object error) =>
      failureOf(error) == AccountFailure.refused;

  /// The conversation is loaded back to the first message, without a gap.
  bool _isWholeHere(_Open open) => _index.has(open.root);

  // What is on this device.

  /// Whether that is all of the thread: the database has everything since its
  /// first message.
  Future<bool> _readStored(
    _Open open,
    int load,
    Map<Object, Event> missing,
  ) async {
    final store = _client.store;
    final inThread = await store.threads.messagesIn(_room.id, open.root);
    final ids = await store.eventIds(_room);
    final places = <String, int>{
      for (final (i, id) in ids.indexed)
        if (id == open.root || inThread.contains(id)) id: i,
    };
    // In the order of the server as far as that is known, and the others behind.
    final inOrder = [...places.keys.where((id) => id != open.root)];
    final loose = [...inThread.where((id) => !places.containsKey(id))];
    final all = await store.eventsNamed(_room, [
      open.root,
      ...inOrder.take(mostMessages),
      ...loose.take(mostMessages),
    ]);
    if (_isOver(open, load)) return false;
    bool isShown(Event event) =>
        !(_client.limits?.isOver(event) ?? false) && event.status.isSynced;
    final apart = [
      for (final id in loose)
        if (all[id] case final event? when isShown(event)) event,
    ]..sort((a, b) => b.originServerTs.compareTo(a.originServerTs));
    final messages = [
      for (final id in inOrder)
        if (all[id] case final event? when isShown(event)) event,
      ...apart,
    ].take(mostMessages).toList();
    final root = all[open.root];
    final changes = await store.changesOf(_room, {
      open.root,
      for (final event in messages) event.eventId,
    });
    final (:opened, missing: locked) = await openHere(_client, messages);
    missing.addAll(locked);
    final (opened: others, missing: _) = await openHere(_client, [
      if (root != null && isShown(root)) root,
      for (final event in changes)
        if (event.status.isSent && !event.redacted) event,
    ]);
    if (_isOver(open, load)) return false;
    open
      ..stored = opened
      ..sure = {
        ...places.keys,
        for (final event in opened)
          if (event.redacted) event.eventId,
      };
    for (final event in others) {
      open.others[event.eventId] = event;
    }
    return places.containsKey(open.root) && inOrder.length <= mostMessages;
  }

  // What the server has.

  String _path(_Open open, String type) => [
    'v1/rooms',
    Uri.encodeComponent(_room.id),
    'relations',
    Uri.encodeComponent(open.root),
    type,
  ].join('/');

  Future<void> _ask(
    _Open open,
    int load,
    Map<Object, Event> missing, {
    required bool goesOn,
  }) async {
    var left = mostRequests;
    var isKept = false;
    if (!open.others.containsKey(open.root) || !open.sure.contains(open.root)) {
      left--;
      final (:event, :edit, :isOver) = await _askOne(open.root);
      if (_isOver(open, load)) return;
      isKept = isOver;
      open.others.remove(open.root);
      if (event != null) {
        final (:opened, missing: locked) = await openHere(_client, [
          event,
          ?edit,
        ]);
        missing.addAll(locked);
        for (final event in opened) {
          open.others[event.eventId] = event;
        }
      }
    }
    // Those from before stay in sight until the new ones are here.
    open
      ..fresh = [if (goesOn) ...open.named]
      ..takenBack.clear();
    final before = {
      if (!goesOn)
        for (final event in open.named) event.eventId as String,
    };
    final seen = {for (final event in open.fresh) event.eventId as String};
    var from = goesOn ? open.next : null;
    var text = 0;
    var isEnd = false;
    while (left > _forChanges && open.fresh.length < mostMessages) {
      left--;
      final Map<String, Object?> answer;
      try {
        answer = await _client.ask(
          _path(open, RelationshipTypes.thread),
          query: {'dir': 'b', 'limit': '$pageSize', 'from': ?from},
        );
      } on MatrixException catch (e) {
        if (from != null || !_isUnknown(e)) rethrow;
        return _askChat(open, load);
      }
      if (_isOver(open, load)) return;
      final chunk = answer['chunk'];
      if (chunk is! List<Object?>) {
        throw const AccountException(AccountFailure.unexpected);
      }
      final page = <Event>[], edits = <Event>[];
      for (final json in chunk.take(_mostOnPage)) {
        final size = sizeOf(json);
        if (size > mostEventSize) continue;
        final event = eventIn(json, _room);
        if (event == null ||
            event.stateKey != null ||
            threadOf(event) != open.root ||
            !seen.add(event.eventId)) {
          continue;
        }
        text += size;
        if (_client.limits?.isOver(event) ?? false) {
          isKept = true;
          continue;
        }
        page.add(event);
        if (editBeside(json, event) case final edit?) edits.add(edit);
      }
      final (:opened, missing: locked) = await openHere(_client, page);
      final (opened: changes, missing: _) = await openHere(_client, edits);
      if (_isOver(open, load)) return;
      missing.addAll(locked);
      open.fresh = [...open.fresh, ...opened].take(mostMessages).toList();
      for (final edit in changes) {
        open.others[edit.eventId] = edit;
      }
      final rest = [
        for (final event in open.named)
          if (before.contains(event.eventId) && !seen.contains(event.eventId))
            event,
      ];
      open.named
        ..clear()
        ..addAll(open.fresh)
        ..addAll(rest);
      _take(open);
      _publish();
      final next = answer['next_batch'];
      from = next is String && next.isNotEmpty ? next : null;
      isEnd = from == null;
      // A page without anything new says that there is no end, such as in a
      // circle.
      if (isEnd || isKept || page.isEmpty || text > _mostText) break;
    }
    // Those from before that are not named any more can be deleted by now, like
    // stored ones.
    final unnamed = {
      for (final event in open.named)
        if (!seen.contains(event.eventId)) event.eventId as String: event,
    };
    open.stored = [
      ...unnamed.values,
      for (final event in open.stored)
        if (!unnamed.containsKey(event.eventId)) event,
    ];
    open.named
      ..clear()
      ..addAll(open.fresh);
    open.next = from;
    left = await _askChanges(open, load, left, missing);
    if (_isOver(open, load)) return;
    await _askDoubted(open, load, left, isEnd: isEnd);
    if (_isOver(open, load)) return;
    // Their keys can have come after they were looked at.
    await _openAgain(open, [
      for (final events in [open.named, open.stored, open.others.values])
        for (final event in events)
          if (event.type == EventTypes.Encrypted) event,
    ]);
    if (_isOver(open, load)) return;
    _take(open);
    open.reach = isKept
        ? ThreadReach.kept
        : isEnd
        ? ThreadReach.whole
        : open.fresh.length >= mostMessages
        ? ThreadReach.tooLong
        : ThreadReach.more;
  }

  /// Asks the backup, once for each key. See [onKey].
  void _askForKeys(Iterable<Event> locked) {
    for (final event in locked.take(_mostKeys)) {
      unawaited(
        quietly(() async {
          await _client.encryption?.decryptRoomEvent(event);
        }).onError((_, _) {}),
      );
    }
  }

  /// A server may put more on a page than it was asked for.
  static const _mostOnPage = 500;

  /// Whether the server does not know such a question.
  static bool _isUnknown(MatrixException e) =>
      reasonOf(e) == RefusalReason.notSupported;

  /// For a server that cannot name a thread: the chat is loaded back to its
  /// first message, as if somebody scrolled there.
  Future<void> _askChat(_Open open, int load) async {
    var asked = 0;
    // What is stored comes first and asks nobody.
    for (var i = 0; i < 1000 && asked < mostRequests; i++) {
      if (_isWholeHere(open) || !_hasOlder()) break;
      final from = _room.prev_batch;
      await _loadOlder();
      if (_isOver(open, load)) return;
      if (_room.prev_batch != from) asked++;
    }
    open
      ..next = null
      ..hasAllChanges = true
      ..reach = _isWholeHere(open)
          ? ThreadReach.whole
          : _hasOlder()
          ? ThreadReach.more
          : _client.limits != null
          ? ThreadReach.kept
          : ThreadReach.whole;
  }

  /// The event [id] as the server has it now, also a deleted one.
  Future<({Event? event, Event? edit, bool isOver})> _askOne(String id) async {
    const nothing = (event: null, edit: null, isOver: false);
    final Map<String, Object?> json;
    try {
      json = await _client.ask(
        'v3/rooms/${Uri.encodeComponent(_room.id)}'
        '/event/${Uri.encodeComponent(id)}',
      );
    } on MatrixException catch (e) {
      if (limitOf(e) != null) rethrow;
      return nothing;
    }
    if (json['event_id'] != id || isTooLarge(json)) return nothing;
    final event = eventIn(json, _room) ?? deletedIn(json, _room);
    if (event == null || event.stateKey != null) return nothing;
    if (_client.limits?.isOver(event) ?? false) {
      return (event: null, edit: null, isOver: true);
    }
    return (event: event, edit: editBeside(json, event), isOver: false);
  }

  /// Edits of these messages and reactions to them. A server that looks only at
  /// the first message says so by leaving out how deep it went. Returns how many
  /// requests are left.
  Future<int> _askChanges(
    _Open open,
    int load,
    int requests,
    Map<Object, Event> missing,
  ) async {
    var left = requests;
    final targets = {
      open.root,
      for (final events in [open.named, open.stored])
        for (final event in events) event.eventId as String,
      for (final message in _index.threadOn(open.root)?.messages ?? <Message>[])
        message.id,
    };
    final found = <String, Event>{};
    var isAll = true;
    for (final (type, spare) in [
      (RelationshipTypes.edit, 1),
      (RelationshipTypes.reaction, 0),
    ]) {
      String? from;
      final asked = <String>{};
      var hasMore = true;
      while (hasMore && left > spare) {
        left--;
        final answer = await _client.ask(
          _path(open, type),
          query: {
            'dir': 'b',
            'limit': '$_changesOnPage',
            'recurse': 'true',
            'from': ?from,
          },
        );
        if (_isOver(open, load)) return left;
        final chunk = answer['chunk'];
        if (chunk is! List<Object?>) {
          throw const AccountException(AccountFailure.unexpected);
        }
        final page = <Event>[];
        for (final json in chunk.take(_mostOnPage)) {
          if (isTooLarge(json)) continue;
          final event = eventIn(json, _room);
          if (event == null ||
              event.stateKey != null ||
              !targets.contains(relatedTo(event, type)) ||
              (_client.limits?.isOver(event) ?? false)) {
            continue;
          }
          page.add(event);
        }
        final (:opened, missing: locked) = await openHere(_client, page);
        if (_isOver(open, load)) return left;
        missing.addAll(locked);
        for (final event in opened) {
          found[event.eventId] = event;
        }
        if (answer['recursion_depth'] case final int depth when depth > 0) {
          final next = answer['next_batch'];
          from = next is String && next.isNotEmpty ? next : null;
          hasMore = from != null;
          if (hasMore && (page.isEmpty || !asked.add(from))) break;
        } else {
          break;
        }
      }
      isAll = isAll && !hasMore;
    }
    if (isAll) {
      // The others were taken back meanwhile.
      open.takenBack.addAll([
        for (final id in open.others.keys.followedBy(
          _index.eventsOfThread(open.root).others.map((e) => e.eventId),
        ))
          if (id != open.root && !found.containsKey(id)) id,
      ]);
      open.others.removeWhere((id, _) => id != open.root);
    }
    open.others.addAll(found);
    open.hasAllChanges = isAll;
    return left;
  }

  static const _changesOnPage = 100;

  /// What this device had and the server does not name was probably deleted. Then
  /// its words must not come back, so whoever cannot be asked for is left out.
  Future<void> _askDoubted(
    _Open open,
    int load,
    int requests, {
    required bool isEnd,
  }) async {
    final named = {for (final event in open.named) event.eventId};
    final last = open.named.lastOrNull?.originServerTs;
    final gone = <String>{};
    var left = min(requests, _mostDoubted);
    for (final event in [...open.stored]) {
      final id = event.eventId as String;
      if (named.contains(id) || open.sure.contains(id)) continue;
      // Further back than the server was asked.
      if (!isEnd && last != null && event.originServerTs.isBefore(last)) {
        continue;
      }
      final now = left-- > 0 ? (await _askOne(id)).event : null;
      if (_isOver(open, load)) return;
      if (now == null || !now.redacted && threadOf(now) != open.root) {
        gone.add(id);
        continue;
      }
      final (:opened, missing: _) = await openHere(_client, [now]);
      if (_isOver(open, load)) return;
      open
        ..sure = {...open.sure, id}
        ..stored = [
          for (final other in open.stored)
            other.eventId == id ? opened.single : other,
        ];
    }
    _drop(open, gone);
  }

  /// Also out of what the index has kept by itself.
  void _drop(_Open open, Set<String> gone) {
    if (gone.isEmpty) return;
    final now = _index.eventsOfThread(open.root);
    List<Event> left(List<Event> events) => [
      for (final event in events)
        if (!gone.contains(event.eventId)) event,
    ];
    open.stored = left(open.stored);
    _index.setThread(
      open.root,
      messages: left(now.messages),
      others: left(now.others),
    );
  }

  /// Gives the index what is known, with what the timeline has dropped after a
  /// gap.
  void _take(_Open open) {
    final now = _index.eventsOfThread(open.root);
    final named = {for (final event in open.named) event.eventId};
    final known = {...named, for (final event in open.stored) event.eventId};
    open.stored = [
      for (final event in now.messages)
        if (!known.contains(event.eventId)) event,
      ...open.stored,
    ];
    for (final event in now.others) {
      if (open.takenBack.contains(event.eventId)) continue;
      open.others.putIfAbsent(event.eventId, () => event);
    }
    _index.setThread(
      open.root,
      messages: _merged(open.named, [
        for (final event in open.stored)
          if (!named.contains(event.eventId)) event,
      ]),
      others: [...open.others.values]
        ..sort((a, b) => b.originServerTs.compareTo(a.originServerTs)),
    );
  }

  /// The [named] ones keep their order. Only the [others], which the server did
  /// not name, are placed by their time.
  static List<Event> _merged(List<Event> named, List<Event> others) {
    if (named.isEmpty || others.isEmpty) return [...named, ...others];
    final byTime = [...others.indexed]
      ..sort((a, b) {
        final order = b.$2.originServerTs.compareTo(a.$2.originServerTs);
        return order != 0 ? order : a.$1.compareTo(b.$1);
      });
    final result = <Event>[];
    var i = 0;
    for (final event in named) {
      while (i < byTime.length &&
          byTime[i].$2.originServerTs.isAfter(event.originServerTs)) {
        result.add(byTime[i++].$2);
      }
      result.add(event);
    }
    return result..addAll(byTime.skip(i).map((e) => e.$2));
  }

  // The threads of the chat.

  static const _listed = 20;
  static const _mostListed = 200;

  /// Whose messages are looked at to say who takes part.
  static const _mostLooked = 20;

  Future<ThreadPage> list(String? after) async {
    AccountFailure? failure;
    if (_isOffline()) {
      failure = AccountFailure.unreachable;
    } else {
      try {
        final answer = await quietly(
          () => _client.ask(
            'v1/rooms/${Uri.encodeComponent(_room.id)}/threads',
            query: {'include': 'all', 'limit': '$_listed', 'from': ?after},
          ),
        );
        return await _named(answer, after);
      } on AccountException catch (e) {
        failure = e.failure;
      }
    }
    if (after != null) throw AccountException(failure);
    return _stored(failure);
  }

  Future<ThreadPage> _named(Map<String, Object?> answer, String? after) async {
    final chunk = answer['chunk'];
    if (chunk is! List<Object?>) {
      throw const AccountException(AccountFailure.unexpected);
    }
    final events = <Event>[];
    final found = <({String id, String? last, int? answers, bool isMine})>[];
    final seen = <String>{};
    for (final json in chunk.take(_mostListed)) {
      if (json is! Map<String, Object?> ||
          // With the newest answer and its edit beside it.
          sizeOf(json, most: 4 * mostEventSize) > 4 * mostEventSize) {
        continue;
      }
      final id = json['event_id'];
      if (!isEventId(id) ||
          json['room_id'] != null && json['room_id'] != _room.id) {
        continue;
      }
      final Map<String, Object?> about;
      switch (json) {
        case {
          'unsigned': {
            'm.relations': {'m.thread': final Map<String, Object?> thread},
          },
        }:
          about = thread;
        default:
          continue; // no thread
      }
      if (!seen.add(id! as String)) continue;
      final root = eventIn(json, _room) ?? deletedIn(json, _room);
      var last = eventIn(about['latest_event'], _room);
      final isInIt = last != null && threadOf(last) == id;
      final limits = _client.limits;
      if (limits != null && (!isInIt || limits.isOver(last))) continue;
      final isShown =
          root != null &&
          root.stateKey == null &&
          threadOf(root) == null &&
          !(limits?.isOver(root) ?? false);
      if (isShown) {
        if (editBeside(json, root) case final edit?) events.add(edit);
        events.add(root);
      }
      if (isInIt && await _client.isOnlyWord(last)) {
        last = await _beforeWord(id as String);
        if (last != null) events.add(last);
      } else if (isInIt) {
        final edit = editBeside(about['latest_event'], last);
        if (edit != null) events.add(edit);
        events.add(last);
      }
      found.add((
        id: id as String,
        last: isInIt ? last?.eventId : null,
        answers: switch (about['count']) {
          final int count when count > 0 && count < 1000000 => count,
          _ => null,
        },
        isMine: about['current_user_participated'] == true,
      ));
    }
    final next = answer['next_batch'];
    final threads = await quietly(() async {
      final known = <String, Set<String>>{};
      final all = await _client.store.threads.allIn(_room.id);
      for (final MapEntry(key: id, value: root) in all.entries) {
        if (seen.contains(root)) (known[root] ??= {}).add(id);
      }
      return _summaries(found, events, known);
    });
    return ThreadPage(
      threads,
      next:
          next is String && next.isNotEmpty && next != after && seen.isNotEmpty
          ? next
          : null,
    );
  }

  /// From the notes on every stored message.
  Future<ThreadPage> _stored(AccountFailure failure) => quietly(() async {
    final store = _client.store;
    final known = <String, Set<String>>{};
    final all = await store.threads.allIn(_room.id);
    for (final MapEntry(key: id, value: root) in all.entries) {
      if (isEventId(root)) (known[root] ??= {}).add(id);
    }
    // In one piece with now, newest first.
    final last = <String, String>{};
    for (final id in await store.eventIds(_room)) {
      if (all[id] case final root? when known.containsKey(root)) {
        last.putIfAbsent(root, () => id);
      }
    }
    final loose = [...known.keys.where((root) => !last.containsKey(root))];
    final older = await store.eventsNamed(_room, [
      for (final root in loose.take(_mostListed)) ...known[root]!.take(50),
    ]);
    final newest = <String, Event>{};
    for (final event in older.values) {
      final root = all[event.eventId]!;
      final other = newest[root];
      if (other == null || event.originServerTs.isAfter(other.originServerTs)) {
        newest[root] = event;
      }
    }
    final byTime = [
      ...newest.entries,
    ]..sort((a, b) => b.value.originServerTs.compareTo(a.value.originServerTs));
    for (final MapEntry(key: root, value: event) in byTime) {
      last[root] = event.eventId;
    }
    final shown = [...last.entries.take(_mostListed)];
    final events = await store.eventsNamed(_room, [
      for (final MapEntry(key: root, value: id) in shown) ...[root, id],
    ]);
    for (final (i, MapEntry(key: root, value: id)) in shown.indexed) {
      final event = events[id];
      if (event == null || !await _client.isOnlyWord(event)) continue;
      final before = await _beforeWord(root);
      if (before == null) continue;
      events[before.eventId] = before;
      shown[i] = MapEntry(root, before.eventId);
    }
    final limits = _client.limits;
    events.removeWhere((_, event) => limits?.isOver(event) ?? false);
    return ThreadPage(
      await _summaries(
        [
          for (final MapEntry(key: root, value: id) in shown)
            if (events.containsKey(id))
              (id: root, last: id, answers: null, isMine: false),
        ],
        [
          ...await store.changesOf(_room, {...events.keys}),
          ...events.values,
        ],
        known,
      ),
      isStored: true,
      failure: failure,
    );
  });

  /// The newest message of the thread [root] here, if its last event is only what
  /// a bridge says about one.
  Future<Event?> _beforeWord(String root) async {
    final id = await _client.newestInThread(_room, root);
    return id == null ? null : _client.store.getEventById(EventId(id), _room);
  }

  Future<List<ThreadSummary>> _summaries(
    List<({String id, String? last, int? answers, bool isMine})> found,
    List<Event> events,
    Map<String, Set<String>> known,
  ) async {
    final (:opened, missing: _) = await openHere(_client, events);
    final looked = await _client.store.eventsNamed(_room, [
      for (final thread in found) ...?known[thread.id]?.take(_mostLooked),
    ]);
    await _client.loadMembers(_room, {
      for (final event in opened.followedBy(looked.values)) event.senderId,
    });
    // One for all, so that the names are looked at only once.
    final index = MessageIndex(_client, _room)..update(opened, inRow: 0);
    return [
      for (final thread in found)
        () {
          final root = index.message(thread.id);
          final last = thread.last == null ? null : index.message(thread.last!);
          final here = known[thread.id] ?? const <String>{};
          final people = {
            ?root?.senderId,
            for (final id in here.take(_mostLooked)) ?looked[id]?.senderId,
            ?last?.senderId,
            if (thread.isMine) _client.userID!,
          }..removeWhere(_client.ignored.contains);
          return ThreadSummary(
            rootId: thread.id,
            root: root,
            last: last,
            answers: thread.answers,
            people: [for (final id in people) index.person(id)],
            hasMorePeople:
                here.length > _mostLooked ||
                thread.answers == null ||
                thread.answers! > here.length,
          );
        }(),
    ];
  }

  /// The thread in which a stored message stands.
  Future<String?> threadOfStored(String messageId) async {
    if (_index.message(messageId) case final message?) return message.threadId;
    if (!isEventId(messageId)) return null;
    final store = _client.store;
    final event = (await store.eventsNamed(_room, [messageId]))[messageId];
    if (event == null) return null;
    return threadOf(event) ??
        (event.redacted ? store.threads.ofDeleted(_room.id, messageId) : null);
  }
}

final class _Offline implements Exception {
  const _Offline();
}

final class _Resting implements Exception {
  const _Resting(this.left);

  final Duration left;
}
