// SPDX-License-Identifier: AGPL-3.0-or-later
import 'account.dart';
import 'attachment.dart';
import 'message.dart';
import 'send_target.dart';
import 'values.dart';

/// What the server allows for messages that it sends later.
final class ScheduleLimits {
  const ScheduleLimits({
    required this.longest,
    required this.most,
    required this.isListed,
  });

  /// How far ahead.
  final Duration longest;

  /// How many can wait at once, whichever app has scheduled them.
  final int most;

  /// Whether the server names them to all devices of the user. Otherwise a
  /// message can be changed and cancelled only on the device it is from.
  final bool isListed;

  @override
  bool operator ==(Object other) =>
      other is ScheduleLimits &&
      other.longest == longest &&
      other.most == most &&
      other.isListed == isListed;

  @override
  int get hashCode => Object.hash(longest, most, isListed);
}

enum ScheduleState {
  /// Stored here, not with the server yet. It goes there by itself once there
  /// is a connection.
  waitingForServer,

  /// With the server, which sends it at its time.
  scheduled,

  /// The server was asked to take it and did not answer, and it cannot say what
  /// it has. That shows once its time has come. Until then nothing can be done:
  /// it could go out twice.
  unclear,

  /// Is being taken back, to be scheduled again with what the user has changed.
  replacing,

  /// Is being taken back, to be sent at once as a usual message.
  sending,

  /// The user has cancelled it, and the server has not answered yet.
  cancelling,

  /// Its time has come, and nothing is known yet.
  checking,

  /// Its time passed before the server had it. Nothing is sent unasked.
  missed,

  /// It did not go out, see [ScheduledMessage.problem].
  notSent,

  /// The server had it, and does not any more before its time. Another device of
  /// the user has cancelled or changed it, or the server has lost it. Nobody can
  /// tell which.
  gone,

  /// The server has sent it before its time.
  sentEarly;

  /// Whether the user has to know and decide something. The message stays until
  /// then.
  bool get needsUser =>
      this == missed || this == notSent || this == gone || this == sentEarly;
}

/// Why somebody may not be able to read a waiting message, or still could.
enum StaleReason {
  /// It was encrypted for the devices of their former identity.
  identityChanged,

  /// They came into the chat later.
  joined,

  /// They have left, but hold the key.
  left,

  /// They have a new device, which can read it only if another one helps.
  newDevice,
}

/// Somebody for whom a waiting message was not encrypted as it would be now.
final class StaleRecipient {
  const StaleRecipient(this.person, this.reason);

  final Person person;
  final StaleReason reason;

  @override
  bool operator ==(Object other) =>
      other is StaleRecipient &&
      other.person == person &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(person, reason);
}

/// A message that goes out later.
final class ScheduledMessage {
  ScheduledMessage({
    required this.id,
    required this.chatId,
    required this.time,
    required this.state,
    required this.isFromHere,
    this.content,
    this.target = SendTarget.main,
    this.canChange = false,
    this.chosenOffset,
    this.problem,
    this.isChangeLost = false,
    this.isStillPlain = false,
    this.isTold = false,
    bool? mayGoOut,
    List<StaleRecipient> staleRecipients = const [],
  }) : mayGoOut =
           mayGoOut ??
           !state.needsUser && state != ScheduleState.waitingForServer,
       staleRecipients = List.unmodifiable(staleRecipients);

  /// Of this device, never the one of the server.
  final String id;
  final String chatId;

  /// A moment, by the clock of the server.
  final DateTime time;
  final ScheduleState state;

  /// Whether the server may have it, and so sends it also without this device.
  /// It can have it before it has said so.
  final bool mayGoOut;

  /// Whether this device has scheduled it, and so says if it did not go out.
  final bool isFromHere;

  /// Null if it cannot be read here. Then it can only be cancelled.
  final MessageContent? content;

  /// Its thread, and what it answers.
  final SendTarget target;

  /// Whether [ScheduledMessages.change] and [ScheduledMessages.sendNow] can do
  /// something now. Not while it is on its way, and not for one of which nobody
  /// can tell that it is from the user.
  final bool canChange;

  /// How far the clocks here were ahead of UTC at [time] by the zone in which it
  /// was chosen. Null if this device does not know that.
  final Duration? chosenOffset;

  /// Why it did not go out with [ScheduleState.notSent], or why it still waits
  /// here. Null if nobody knows.
  final AccountException? problem;

  /// With [ScheduleState.notSent]: [content] is a change that came too late. The
  /// message has gone out as it was before.
  final bool isChangeLost;

  /// It waits readable for the server, although the chat is encrypted by now.
  final bool isStillPlain;

  /// Whether the user was told about it, see [ScheduledMessages.markTold].
  final bool isTold;

  /// For whom it should be encrypted again. Only known for one from here.
  final List<StaleRecipient> staleRecipients;

  @override
  bool operator ==(Object other) =>
      other is ScheduledMessage &&
      other.id == id &&
      other.chatId == chatId &&
      other.time == time &&
      other.state == state &&
      other.mayGoOut == mayGoOut &&
      other.isFromHere == isFromHere &&
      other.content == content &&
      other.target == target &&
      other.canChange == canChange &&
      other.chosenOffset == chosenOffset &&
      other.problem?.failure == problem?.failure &&
      other.problem?.reason == problem?.reason &&
      other.isChangeLost == isChangeLost &&
      other.isStillPlain == isStillPlain &&
      other.isTold == isTold &&
      sameItems(other.staleRecipients, staleRecipients);

  @override
  int get hashCode => Object.hash(id, time, state, content);
}

/// What waits in all chats of an account, to be sent later by the server, also
/// while every device of the user is off.
///
/// A message goes out at most once, and one that did not go out stays here with
/// a state that [ScheduleState.needsUser]. Nothing that waits is changed
/// without the user, also not when people join or leave.
///
/// The methods throw only [AccountException]. After [AccountFailure.offline]
/// nothing has happened.
abstract interface class ScheduledMessages {
  /// Null while the server cannot do it, or that is not known. Then nothing of
  /// this is offered, but what is in [all] stays.
  ScheduleLimits? get limits;

  /// The next one first.
  List<ScheduledMessage> get all;

  /// After each change of [all] or [limits].
  Stream<List<ScheduledMessage>> get updates;

  /// How far the clock of this device is behind the one of the server. Null if
  /// that is not known.
  Duration? get clockError;

  /// How long before its time a message with the server can still be changed.
  static const leastToChange = Duration(minutes: 2);

  /// When [count] messages that belong together can go out, from [wish] on and
  /// in their order. A server takes only a few in one minute, and loses others.
  List<DateTime> freeTimes(DateTime wish, {int count = 1});

  /// Schedules [text]. Completes with its ID once it is stored here, also
  /// without a connection.
  ///
  /// Fails with [RefusalReason.timePassed] if [time] is over, with
  /// [RefusalReason.invalidInput] if it is too far away, with
  /// [RefusalReason.timeTaken] if too many go out in that minute, and with
  /// [RefusalReason.tooManyWaiting] if the server takes no more.
  Future<String> add(
    String chatId,
    DateTime time,
    String text, {
    SendTarget target = SendTarget.main,
  });

  /// Schedules [files], each as a message of its own and in this order, from
  /// [time] on. Completes with their IDs once all of them are stored here, or
  /// fails and then stores none, for the same reasons as [add]. Where the
  /// service behind the chat takes no words with a file, those are one more
  /// message.
  ///
  /// The files go to the server as soon as there is a connection, and each only
  /// once: a change of its words or its time leaves it where it is. They stay
  /// here until the message was sent, cancelled or put away. The server cannot
  /// be asked to delete one that it has.
  Future<List<String>> addFiles(
    String chatId,
    DateTime time,
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  });

  /// Gives it another text or time, and encrypts it anew for those who are in
  /// the chat now. With neither it does only that. With a file, [text] is what
  /// stands below it and may be empty.
  ///
  /// Completes once the former one is cancelled for sure and the new one is
  /// stored. If it is with the server this fails instead of waiting: with
  /// [AccountFailure.offline], and with [AccountFailure.wrongState] if less than
  /// [leastToChange] is left, or if it was sent or cancelled meanwhile. In the
  /// last case it stays with the new words as [ScheduleState.gone]. After
  /// [AccountFailure.unreachable] nobody knows yet, and it goes on by itself.
  Future<void> change(String id, {String? text, DateTime? time});

  /// Sends it now, as a usual message. Fails with [AccountFailure.wrongState] if
  /// it was sent or cancelled meanwhile.
  Future<void> sendNow(String id);

  /// Takes it back for good and returns what it said, to put it back into the
  /// field. Also puts away one that [ScheduleState.needsUser].
  ///
  /// Fails with [AccountFailure.wrongState] if it has just been sent. After
  /// [AccountFailure.unreachable] it is [ScheduleState.cancelling]: nobody knows
  /// yet, and it goes on by itself.
  Future<MessageContent?> cancel(String id);

  /// Reads again what the server has. That also happens by itself after each
  /// start and connection, and now and then.
  Future<void> refresh();

  /// The user has seen a notice about these.
  Future<void> markTold(Iterable<String> ids);
}
