// SPDX-License-Identifier: AGPL-3.0-or-later
import 'abilities.dart';
import 'account.dart';
import 'attachment.dart';
import 'message.dart';
import 'message_change.dart';
import 'names.dart';
import 'send_target.dart';
import 'thread.dart';
import 'values.dart';

enum RecipientProblem {
  /// The identity is not the known one. Nothing is sent to the chat until it
  /// is confirmed.
  identityChanged,

  /// No device with keys: this person cannot read encrypted messages.
  noKeys,

  /// Devices this person has not confirmed, and no other. These get no message
  /// keys.
  unconfirmedDevices,

  /// This person reads along, but not on a device they have not confirmed.
  someDevices,
}

/// Why somebody in an encrypted chat cannot read what is sent now.
final class RecipientIssue {
  const RecipientIssue(
    this.userId,
    this.problem, {
    this.name,
    this.mark,
    this.pictureId,
    this.identity,
  });

  final String userId;

  /// What this person calls themselves.
  final String? name;

  /// See [Person.mark].
  final PersonMark? mark;

  Person get person =>
      Person(userId, name ?? '', mark: mark, pictureId: pictureId);

  /// See [Person.pictureId].
  final String? pictureId;
  final RecipientProblem problem;

  /// The new identity key with [RecipientProblem.identityChanged].
  final String? identity;

  @override
  bool operator ==(Object other) =>
      other is RecipientIssue &&
      other.userId == userId &&
      other.name == name &&
      other.mark == mark &&
      other.pictureId == pictureId &&
      other.problem == problem &&
      other.identity == identity;

  @override
  int get hashCode => Object.hash(userId, problem, identity);
}

/// Whether the bridge of an encrypted chat gets the keys for what is written.
enum BridgeTrust {
  /// Its device is signed, as everybody's has to be.
  signed,

  /// The user has compared its device by hand.
  compared,

  /// Its device is not signed, so it gets no keys.
  unsigned,

  /// Its bot has no device for encrypted messages, or is not in the chat.
  noDevice;

  bool get getsKeys => this == signed || this == compared;
}

/// A device of a bridge, to be compared by hand.
final class BridgeDevice {
  const BridgeDevice(this.id, this.fingerprint);

  final String id;
  final String fingerprint;

  @override
  bool operator ==(Object other) =>
      other is BridgeDevice &&
      other.id == id &&
      other.fingerprint == fingerprint;

  @override
  int get hashCode => Object.hash(id, fingerprint);
}

/// The bridge of a chat, as far as encryption goes.
///
/// Without [service] the user has not confirmed it: an account calls itself the
/// bot of a bridge here, and nothing may look safer because of that.
final class BridgeCheck {
  BridgeCheck({
    required this.bot,
    this.service,
    this.trust,
    List<BridgeDevice> unsigned = const [],
    this.encrypts,
    this.startsEncryption = false,
    this.refusesOldKeys = false,
  }) : unsigned = List.unmodifiable(unsigned);

  final Person bot;

  /// What people call the service. Null if the user has not confirmed the
  /// bridge.
  final String? service;

  /// Null while it is not known, and in a chat without encryption.
  final BridgeTrust? trust;

  /// Its devices that get no keys, with [BridgeTrust.unsigned].
  final List<BridgeDevice> unsigned;

  /// Whether the newest message from the service came encrypted. Null if there
  /// is none.
  final bool? encrypts;

  /// Whether the bridge itself has turned on the encryption of the chat.
  final bool startsEncryption;

  /// It was asked for the keys of old messages, and gives them only to people
  /// with more rights than the user has there.
  final bool refusesOldKeys;

  /// It cannot read what is written here now.
  bool get isDeaf => !(trust?.getsKeys ?? true);

  @override
  bool operator ==(Object other) =>
      other is BridgeCheck &&
      other.bot == bot &&
      other.service == service &&
      other.trust == trust &&
      sameItems(other.unsigned, unsigned) &&
      other.encrypts == encrypts &&
      other.startsEncryption == startsEncryption &&
      other.refusesOldKeys == refusesOldKeys;

  @override
  int get hashCode => Object.hash(bot, service, trust, encrypts);
}

/// What the user may do in a chat now. Nothing once they have left it or were
/// removed. After coming back the timeline has to be opened again.
final class ChatRights {
  const ChatRights({
    this.canSend = false,
    this.canSendStickers = false,
    this.canReact = false,
    this.canDeleteOwn = false,
    this.canDeleteOthers = false,
    this.canPin = false,
    this.canStartThread = false,
    this.sendsThreads = false,
    this.canStartPoll = false,
    this.canVote = false,
    this.canEndPoll = false,
  });

  final bool canSend;

  /// A chat can allow messages without stickers. Not if it is encrypted: then
  /// its server cannot tell them apart.
  final bool canSendStickers;
  final bool canReact;
  final bool canDeleteOwn;
  final bool canDeleteOthers;
  final bool canPin;

  /// Whether a message of the main lane can become the first one of a thread.
  final bool canStartThread;

  /// Whether a new message can stand in a thread that is there. Otherwise
  /// sending with [SendTarget.threadId] is refused.
  final bool sendsThreads;

  final bool canStartPoll;
  final bool canVote;

  /// Whether the end of a poll would be accepted. Whose poll somebody may end
  /// is said by [TimelineState.canEndPoll].
  final bool canEndPoll;

  @override
  bool operator ==(Object other) =>
      other is ChatRights &&
      other.canSend == canSend &&
      other.canSendStickers == canSendStickers &&
      other.canReact == canReact &&
      other.canDeleteOwn == canDeleteOwn &&
      other.canDeleteOthers == canDeleteOthers &&
      other.canPin == canPin &&
      other.canStartThread == canStartThread &&
      other.sendsThreads == sendsThreads &&
      other.canStartPoll == canStartPoll &&
      other.canVote == canVote &&
      other.canEndPoll == canEndPoll;

  @override
  int get hashCode => Object.hash(
    canSend,
    canSendStickers,
    canReact,
    canDeleteOwn,
    canDeleteOthers,
    canPin,
    canStartThread,
    sendsThreads,
    canStartPoll,
    canVote,
    canEndPoll,
  );
}

/// A pinned message.
final class Pin {
  const Pin(this.message, {this.pending});

  final MessageReference message;

  /// Pinning or taking it off, if the server has not accepted that yet.
  final PendingChange? pending;

  @override
  bool operator ==(Object other) =>
      other is Pin && other.message == message && other.pending == pending;

  @override
  int get hashCode => Object.hash(message, pending);
}

final class TimelineState {
  TimelineState({
    required List<Message> messages,
    required this.hasOlder,
    required List<RecipientIssue> issues,
    List<MessageChange> changes = const [],
    List<Person> typing = const [],
    List<Pin> pins = const [],
    this.rights = const ChatRights(),
    this.readUpTo,
    Map<String?, String> readUpToOf = const {},
    Map<String?, int> unreadOf = const {},
    Map<String?, String> seenUpToOf = const {},
    Map<String, ThreadHistory> threads = const {},
    this.isMember = true,
    this.bridge,
    this.unreached,
    this.abilities = ChatAbilities.all,
    this.clockError = Duration.zero,
  }) : messages = List.unmodifiable(messages),
       issues = List.unmodifiable(issues),
       changes = List.unmodifiable(changes),
       typing = List.unmodifiable(typing),
       pins = List.unmodifiable(pins),
       readUpToOf = Map.unmodifiable(readUpToOf),
       unreadOf = Map.unmodifiable(unreadOf),
       seenUpToOf = Map.unmodifiable(seenUpToOf),
       threads = Map.unmodifiable(threads);

  TimelineState._next(
    TimelineState before, {
    required List<Message>? messages,
    required this.hasOlder,
    required List<RecipientIssue> issues,
    required List<Person> typing,
    required List<Pin> pins,
    required this.rights,
    required this.readUpTo,
    required Map<String?, String> readUpToOf,
    required Map<String?, int> unreadOf,
    required Map<String?, String> seenUpToOf,
    required Map<String, ThreadHistory> threads,
    required this.isMember,
    required this.bridge,
    required this.unreached,
    required this.abilities,
    required this.clockError,
  }) : messages = messages == null
           ? before.messages
           : List.unmodifiable(messages),
       changes = messages == null
           ? const []
           : List.unmodifiable(changesBetween(before.messages, messages)),
       issues = List.unmodifiable(issues),
       typing = List.unmodifiable(typing),
       pins = List.unmodifiable(pins),
       readUpToOf = Map.unmodifiable(readUpToOf),
       unreadOf = Map.unmodifiable(unreadOf),
       seenUpToOf = Map.unmodifiable(seenUpToOf),
       threads = Map.unmodifiable(threads);

  /// Newest first. The same list as before if no message changed, and in a new
  /// list the same objects for all messages that did not.
  final List<Message> messages;

  /// The steps from the messages of the state before to these.
  final List<MessageChange> changes;
  final bool hasOlder;
  final List<RecipientIssue> issues;

  /// Others who are writing now.
  final List<Person> typing;

  /// The one pinned last comes last.
  final List<Pin> pins;
  final ChatRights rights;

  /// The newest message up to which none of [messages] is unread in any lane,
  /// on any device. Null if it is not among them. Further up a thread can still
  /// have some: only [unreadOf] tells.
  final String? readUpTo;

  /// The last read message of each lane that was read on its own, by
  /// [Message.threadId]. Null is the main lane. So a message is read if it lies
  /// at or before [readUpTo] or the one of its lane.
  final Map<String?, String> readUpToOf;

  /// Unread messages of others by [Message.threadId], only where there are
  /// some. Null is the main lane. Also of those that are not among [messages]
  /// yet, as far as they were looked for on this device: some can be missing in
  /// a chat with very many.
  final Map<String?, int> unreadOf;

  /// In a chat with one other person: the last message of each lane that this
  /// person has seen, by [Message.threadId]. Only where their app has reported
  /// it, for that lane or for the whole chat, and never a guess. Empty in all
  /// other chats.
  final Map<String?, String> seenUpToOf;

  /// Threads that were loaded on their own, by their first message. Theirs are
  /// not among [messages].
  final Map<String, ThreadHistory> threads;

  /// False once the user has left the chat or was put out of it. Who did it is
  /// in `ChatDirectory.entries`.
  final bool isMember;

  /// The bridge of this chat. Null if there is none.
  final BridgeCheck? bridge;

  /// Whom nothing reaches that is written now. Null if everything is in order
  /// or not known yet.
  final Unreached? unreached;

  /// What the service behind the bridge takes. Everything in all other chats.
  /// The rights and all questions below know it already.
  final ChatAbilities abilities;

  /// How far the clock of this device is behind the one of the server, by which
  /// the time of messages goes. Zero if both agree, if it is not known, and
  /// where no service limits anything.
  final Duration clockError;

  /// The time of the server at [now] of this device.
  DateTime serverTime([DateTime? now]) =>
      (now ?? DateTime.now()).add(clockError);

  /// The state that follows this one. Without [messages] none has changed. What
  /// else is left out is empty, not as before.
  TimelineState next({
    List<Message>? messages,
    required bool hasOlder,
    required List<RecipientIssue> issues,
    required List<Person> typing,
    required List<Pin> pins,
    required ChatRights rights,
    required String? readUpTo,
    Map<String?, String> readUpToOf = const {},
    Map<String?, int> unreadOf = const {},
    Map<String?, String> seenUpToOf = const {},
    Map<String, ThreadHistory> threads = const {},
    bool isMember = true,
    BridgeCheck? bridge,
    Unreached? unreached,
    ChatAbilities abilities = ChatAbilities.all,
    Duration clockError = Duration.zero,
  }) => TimelineState._next(
    this,
    messages: messages,
    hasOlder: hasOlder,
    issues: issues,
    typing: typing,
    pins: pins,
    rights: rights,
    readUpTo: readUpTo,
    readUpToOf: readUpToOf,
    unreadOf: unreadOf,
    seenUpToOf: seenUpToOf,
    threads: threads,
    isMember: isMember,
    bridge: bridge,
    unreached: unreached,
    abilities: abilities,
    clockError: clockError,
  );

  /// Whether [message] can go out once more, for those it has not reached.
  /// Nobody has read it, so nobody gets it twice. Not the first one of a
  /// thread, which would be left without its beginning, and not one that is
  /// already on its way again and could only not be deleted.
  bool canSendAgain(Message message) =>
      message.unreached == Unreached.everybody && _canGoAgain(message);

  /// The same for what others here can have read, but its service has not taken.
  /// The first one goes, so that it does not stand here twice. With
  /// [ServiceAnswer.unsure] it may stand there twice for a moment. Not while the
  /// bridge gets no keys: that would only repeat it.
  bool canTryAgain(Message message) =>
      message.unreached == null &&
      (message.report?.helpsAgain ?? false) &&
      _canGoAgain(message);

  bool _canGoAgain(Message message) =>
      unreached == null &&
      rights.canSend &&
      rights.canDeleteOwn &&
      message.delivery == Delivery.sent &&
      switch (message.content) {
        TextContent() ||
        AttachmentContent() ||
        StickerContent() ||
        PlaceContent() => true,
        _ => false,
      } &&
      message.pending.every((change) => change.kind != ChangeKind.delete) &&
      !threads.containsKey(message.id) &&
      !messages.any((other) => other.threadId == message.id);

  bool canReply(Message message) => mayReply(message) && abilities.takesReplies;

  /// The same without the service behind the chat: an answer that was begun
  /// stays, and says that it arrives as a plain message.
  bool mayReply(Message message) =>
      rights.canSend && message.content is! RedactedContent;

  /// Whether an answer to [message] can go into its thread, or begin one there.
  /// The end of a poll belongs to the poll: the server refuses a thread on what
  /// belongs to something else.
  bool canReplyInThread(Message message) =>
      mayReply(message) &&
      (message.threadId != null
          ? rights.sendsThreads
          : rights.canStartThread && message.content is! PollEndedContent);

  bool canEdit(Message message, {DateTime? now}) =>
      mayEdit(message) && editBarrier(message, now: now) == null;

  /// Why the service behind the chat would not take a change of [message]. By
  /// the clock of this device it is [now].
  EditBarrier? editBarrier(Message message, {DateTime? now}) =>
      abilities.editBarrier(message, serverTime(now));

  /// Whether [message] stays at that service, though it is deleted here.
  bool keepsDeleted(Message message, {DateTime? now}) =>
      abilities.keepsDeleted(message, serverTime(now));

  /// Whether an own [message] is one that can be changed at all.
  bool mayEdit(Message message) =>
      rights.canSend &&
      message.isMine &&
      !message.isAtService &&
      switch (message.content) {
        TextContent() || AttachmentContent() => true,
        _ => false,
      };

  /// Whether the poll [message] is open, and here in a way that a vote can name.
  static bool _isOpenPoll(Message message) => switch (message.content) {
    PollContent(:final tally?) =>
      !tally.isEnded &&
          !tally.isEnding &&
          message.delivery != Delivery.failed &&
          !message.pending.any(
            (c) =>
                c.kind == ChangeKind.delete && c.delivery == Delivery.sending,
          ),
    _ => false,
  };

  /// Whether the user can choose in the poll [message], or take the vote back.
  bool canVote(Message message) =>
      rights.canVote && abilities.poll.works && _isOpenPoll(message);

  /// Whether the user can end the poll [message]: their own, or as somebody who
  /// may delete the messages of others.
  bool canEndPoll(Message message) =>
      rights.canEndPoll &&
      abilities.poll.end.works &&
      (message.isMine && !message.isAtService || rights.canDeleteOthers) &&
      _isOpenPoll(message);

  /// Whether the user may change the poll [message]. Votes can still stand
  /// against it, see [ChatPolls.changeBarrier]. This says nothing of them, or a
  /// hidden poll would tell that somebody has voted.
  ///
  /// No bridge passes such a change on.
  bool canChangePoll(Message message) =>
      rights.canStartPoll &&
      (message.delivery == Delivery.failed ||
          abilities.source == AbilitySource.chat ||
          abilities.source == AbilitySource.unsaid) &&
      message.isMine &&
      !message.isAtService &&
      (_isOpenPoll(message) ||
          message.content is PollContent &&
              message.delivery == Delivery.failed);

  bool canReact(Message message) =>
      rights.canReact &&
      abilities.reaction.works &&
      message.content is! RedactedContent;

  bool canPin(Message message) =>
      rights.canPin &&
      message.content is! RedactedContent &&
      (message.delivery ?? Delivery.sent) == Delivery.sent;

  /// Messages of others that the server has, also deleted ones.
  bool canReport(Message message) => !message.isMine;

  bool canDelete(Message message) =>
      message.content is! RedactedContent &&
      !message.isAtService &&
      (message.isMine ? rights.canDeleteOwn : rights.canDeleteOthers);
}

/// Why a poll stays as it is, although its author wants to change it.
enum PollBarrier {
  /// Somebody has voted. What was a yes could become a no.
  voted,
  ended,

  /// Votes may be missing here.
  unknown,
}

/// The polls of one chat. Their results are in [PollContent.tally], and a new
/// one starts with [ChatTimeline.sendNew].
///
/// As with every message, what is done is stored first, also while offline.
abstract interface class ChatPolls {
  /// Chooses exactly these answers. None takes the vote back.
  ///
  /// It shows at once as [PollTally.isOwnSending], and leaves once nothing more
  /// was chosen for a second, or when the conversation is closed: whoever looks
  /// for their answer sends one vote and not five. If the program ends before, it
  /// leaves at the next start. Completes when it is an event, or when another
  /// choice has taken its place. Refused if the words of the poll have changed
  /// meanwhile.
  Future<void> vote(String pollId, Set<String> optionIds);

  /// Ends a poll for everybody. That cannot be taken back once it is sent.
  Future<void> end(String pollId);

  /// Null if the poll can still be changed.
  PollBarrier? changeBarrier(String pollId);

  /// Gives an own poll other words. Refused where [changeBarrier] says why. A
  /// vote can come first on the way: then everybody keeps the version before.
  Future<void> edit(String pollId, NewPoll poll);

  /// The people whose votes count now, by their ID and with their names, which
  /// may have to be read first.
  Future<Map<String, Person>> votersOf(String pollId);

  /// Asks the server for all votes of a poll that somebody looks at, and tries
  /// again by itself until they are here. [PollTally.votes] says how far it is.
  void loadVotes(String pollId);
}

/// The open messages of one chat.
///
/// What is done with a message is stored first, also while offline, and shows
/// as [Message.pending] or as the delivery of a new message until the server
/// has accepted it. It fails with [AccountFailure.refused] if the user may not
/// do it or the message is not one it can be done with.
abstract interface class ChatTimeline {
  TimelineState get state;

  /// Only when something has changed. Ends when the timeline or its account is
  /// closed.
  Stream<TimelineState> get states;

  Future<void> loadOlder();

  /// Loads what is stored here up to [messageId] and shows it at once. No
  /// server is asked. False if the message is not here in one piece with now,
  /// or once [isStopped] says so; what was loaded stays.
  Future<bool> loadUntil(String messageId, {bool Function()? isStopped});

  /// Reads the thread that [rootId] begins whole and on its own, into
  /// [TimelineState.threads]. What this device has comes first, then the server
  /// is asked, at most a fixed number of times. With [further] it goes on where
  /// that ended.
  ///
  /// Completes when it is done, and never fails: [ThreadHistory.reach] says what
  /// came of it. From then on it follows what happens, until [closeThread].
  /// Nothing of it is stored, and [TimelineState.messages] stays as it is.
  Future<void> loadThread(String rootId, {bool further = false});
  void closeThread(String rootId);

  /// The threads of this chat, the one with the newest message first. [after] is
  /// [ThreadPage.next]. Without the server the ones that this device knows.
  Future<ThreadPage> threads({String? after});

  /// The first message of the thread in which a stored message stands. Null in
  /// the main lane, and for one that is not on this device.
  Future<String?> threadOf(String messageId);

  /// The files of this chat, and how new ones are sent.
  ChatAttachments get attachments;

  ChatPolls get polls;

  /// Completes once [text] is stored; its delivery shows in [states].
  Future<void> send(String text, {SendTarget target = SendTarget.main});

  /// The same for everything that is neither text nor file.
  Future<void> sendNew(
    NewContent content, {
    SendTarget target = SendTarget.main,
  });

  /// Gives an own message a new text, or an attachment a new caption, which can
  /// be empty. The file itself stays. A second change replaces the first one if
  /// that was not sent.
  Future<void> edit(String messageId, String text);

  /// All versions of an edited message, the first one first.
  List<MessageVersion> versionsOf(String messageId);

  /// Deletes a message and its earlier versions for everybody. Others may keep
  /// copies. One that is not sent yet is taken back like with [cancel]. The
  /// message need not be loaded, as long as it is stored on this device.
  ///
  /// The [reason] is not encrypted.
  Future<void> delete(String messageId, {String? reason});

  /// Adds an emoji to a message. It is not encrypted, so only a single symbol
  /// is accepted and no text.
  Future<void> react(String messageId, String symbol);

  Future<void> takeBackReaction(String messageId, String symbol);

  Future<void> pin(String messageId);
  Future<void> unpin(String messageId);

  /// Points out a message of somebody else to whoever runs the user's server.
  /// They see the [reason], who wrote it and when, but cannot read it if it is
  /// encrypted. Needs a connection.
  Future<void> report(String messageId, {String? reason});

  /// Fetches the pinned messages that are not here. The one pinned last comes
  /// by itself.
  Future<void> loadPins();

  /// Tells the others that the user is writing. It can be called for every
  /// letter, ends by itself after a while and with [send], and is lost while
  /// offline.
  Future<void> setTyping(bool isTyping);

  /// Sends a failed message again, or does a failed [PendingChange] again.
  Future<void> retry(String id);

  /// Sends a message again that has reached nobody or not the service, and
  /// deletes the first one.
  /// Refused unless [TimelineState.canSendAgain] or
  /// [TimelineState.canTryAgain].
  Future<void> sendAgain(String messageId);

  /// The user has compared [device] of the bridge of this chat with what the
  /// bridge itself says, and it is the same. From the next message on it gets
  /// the keys in every chat. Refused if it is not there any more.
  Future<void> trustBridge(BridgeDevice device);

  /// Takes that back for every device of the bridge of this chat. From the next
  /// message on they get no keys any more.
  Future<void> distrustBridge();

  /// Blocks the other person at the service of this chat, or takes that back.
  /// Refused unless [ChatAbilities.standing] offers it.
  ///
  /// The bridge is told once, and never again by itself. True as soon as the
  /// bridge says that it is so, false if it has not said that for a while: then
  /// nobody knows, and the service itself has to be looked at.
  Future<bool> blockThere({required bool isBlocked});

  /// Lets somebody in who has asked at the service. As [blockThere].
  Future<bool> acceptThere();

  /// Takes back a message that is not sent, or a [PendingChange]. If the server
  /// got a message in the same moment, it stays and shows as sent.
  Future<void> cancel(String id);

  Future<void> close();
}
