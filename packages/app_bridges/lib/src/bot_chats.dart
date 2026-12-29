// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_message.dart';
import 'bot_room.dart';
import 'connector.dart' show BridgeFailure;

/// Why there is no talk with a bot.
enum ContactProblem {
  /// The bot does not come into the chat. It does not exist or the bridge is
  /// not running: from outside this looks the same.
  notThere,

  /// It is there and says nothing. The bridge probably cannot read encrypted
  /// chats.
  silent,

  /// It cannot read encrypted chats: it has no device that could.
  cannotRead,

  /// It takes nothing that is not encrypted, so a readable chat is of no use.
  wantsEncryption,

  /// It reads encrypted messages and answers with readable ones, as the Discord
  /// bridge 0.7.7 does. Nobody can tell whether those are from the bot, and the
  /// server could read every code, so they are left out.
  answersReadable,

  /// The server does not allow this user to use the bridge.
  declined,

  /// The bot does not trust this device, so the user has to confirm it first.
  deviceNotTrusted,

  /// No device of the bot is signed, so nothing is sent to it until the user
  /// has compared one by hand, see [BotChats.checkByHand].
  botNotChecked,

  /// Somebody else is in the chat or was invited.
  notAlone,

  /// The bridge is not what the user has confirmed any more.
  notConfirmed,

  /// There is a talk with this bot already.
  isOpen,

  /// This device never writes to a bot, since somebody else manages it.
  notAllowedHere,

  /// What the bot said was not understood, or it reported a fault.
  notUnderstood,
  unreachable,
}

/// A device of a bot, as the server names it.
final class BotDevice {
  const BotDevice({
    required this.id,
    required this.fingerprint,
    required this.isSigned,
    required this.mayRead,
  });

  final String id;

  /// Its public key, which the user compares with what the bridge says itself.
  final String fingerprint;

  /// Whether the known identity of the bot has signed it.
  final bool isSigned;

  /// Whether it gets the keys of what the user sends: it is signed or was
  /// compared by hand.
  final bool mayRead;
}

sealed class BotChatOpening {
  const BotChatOpening();
}

final class BotChatOpened extends BotChatOpening {
  const BotChatOpened(
    this.room, {
    required this.isNew,
    this.greeting,
    this.hasSpoken = false,
    this.answersReadable = _never,
  });

  static bool _never() => false;

  final BotRoom room;

  /// Whether the bot has just come in. Then it should greet.
  final bool isNew;

  /// What it said first, if that could be read.
  final BotMessage? greeting;

  /// Whether it has said anything, also if that could not be read.
  final bool hasSpoken;

  /// Whether something has come until now that was left out because it was not
  /// encrypted, although the chat is.
  final bool Function() answersReadable;
}

final class BotChatNotOpened extends BotChatOpening {
  const BotChatNotOpened(this.problem, {this.devices = const []});

  final ContactProblem problem;

  /// With [ContactProblem.botNotChecked], what can be compared.
  final List<BotDevice> devices;
}

/// A room that was made for a group and becomes its chat.
abstract interface class GroupRoom {
  String get chat;

  /// For the one command that makes the group. A line leaves only while exactly
  /// the user, the bot and the chosen people are there; see [BotRoom.send].
  BotRoom get talk;

  /// The group is there. Takes the command and the answer out of the chat.
  void keep();

  /// Nobody can tell whether it is there. The room stays as it is.
  void leaveOpen();

  /// There is no group. The user leaves the room.
  Future<void> giveUp();
}

/// Makes the rooms for groups. Whoever implements it knows Matrix.
abstract interface class GroupRooms {
  /// An encrypted room with the user, [bot] and [people] alone, which is called
  /// [name]. Invites nobody unless [holds] says yes. Fails with a
  /// [BridgeFailure] and leaves nothing behind.
  Future<GroupRoom> makeGroupRoom(
    String bot,
    Set<String> people, {
    required String? name,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  });
}

/// Opens the chat with a bot. Whoever implements it knows Matrix.
abstract interface class BotChats {
  /// The chat with [bot], an encrypted one unless the user has agreed that it
  /// [mayBeReadable]. One from before is used only if nobody else is in it and
  /// both may delete; otherwise a new one is made. Writes to nobody unless
  /// [holds] says yes. [isComplaint] tells the messages in which a bot says that
  /// it cannot read or trust what was sent: those come unencrypted.
  Future<BotChatOpening> open(
    String bot, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  });

  Future<List<BotDevice>> botDevices(String bot);

  /// The user has compared the fingerprint of [device] with what the bridge
  /// says about itself. False if it is not there any more as it was shown.
  Future<bool> checkByHand(String bot, BotDevice device);
}
