// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart' show Protection;

import 'bot_profile.dart';
import 'bridge_registry.dart';

/// What is known of the key that has opened a message. Whatever is null is not
/// known, and then nothing is proven.
///
/// All of it is what the encryption library and the list of devices say. The
/// words of a message about its own sender are not among it.
final class KeyFacts {
  const KeyFacts({
    this.isOfChat,
    this.isStraight,
    this.owner,
    this.isVouched,
    this.hasOtherVouched,
  });

  /// Whether it belongs to the chat in which the message stands.
  final bool? isOfChat;

  /// Whether it came from the device that has made it. False for one that was
  /// passed on, and for one from the backup: whoever runs the server can put
  /// keys there.
  final bool? isStraight;

  /// Whose device that is, by the list of the devices of the bot. Null if it is
  /// none of these.
  final String? owner;

  /// Whether the known identity of [owner] has signed this device, or the user
  /// has compared it by hand.
  final bool? isVouched;

  /// Whether that is so for another device of [owner].
  final bool? hasOtherVouched;
}

/// How sure it is who has written a message. [isUnsigned] is true if nothing is
/// missing but that the bridge identifies itself: none of its devices is signed
/// or compared. The level is as low as without a bridge then.
typedef WhoWrote = ({Protection protection, bool isUnsigned});

/// Whether a message that [sender] is said to have written has come through the
/// bridge that made the chat. The one place where this is decided.
///
/// A bridge encrypts what it brings with the device of its bot, whoever has
/// written it. So the device does not belong to the sender, and [now] is
/// [Protection.unconfirmed]. All of this together makes it
/// [Protection.bridged]:
///
/// - The user has confirmed [bridge], and it [holds] at this moment.
/// - It has made the chat, by the marks that count (`BridgeRegistry.madeBy`).
/// - The key came straight from a device of its bot, which is vouched for.
/// - It may write for [sender]: a person that it has made, by the pattern of its
///   [profile] and on its own server, or the user themself.
///
/// If anything of this is missing or not known, [now] stays. No level but
/// unconfirmed ever changes. So a bot never speaks for a real person of Matrix,
/// nor one bridge for the people of another.
WhoWrote whoWrote({
  required Protection now,
  required String sender,
  required ConfirmedBridge? bridge,
  required bool? holds,
  required BotProfile? profile,
  required KeyFacts? key,
}) {
  final before = (protection: now, isUnsigned: false);
  if (now != Protection.unconfirmed ||
      bridge == null ||
      holds != true ||
      key == null ||
      key.isOfChat != true ||
      key.isStraight != true ||
      key.owner != bridge.bot ||
      sender != bridge.account && !isGhostOf(profile, bridge.bot, sender)) {
    return before;
  }
  return switch (key) {
    KeyFacts(isVouched: true) => (
      protection: Protection.bridged,
      isUnsigned: false,
    ),
    KeyFacts(isVouched: false, hasOtherVouched: false) => (
      protection: now,
      isUnsigned: true,
    ),
    _ => before,
  };
}
