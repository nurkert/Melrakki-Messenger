// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_registry.dart';

/// What becomes of an invitation.
enum InvitationWay {
  /// It is a question for the user, like every other one.
  ask,

  /// It only follows from the yes to a bridge, so the chat is simply there.
  join,

  /// A collection of chats that a bridge has made for itself. Nobody has to be
  /// asked about it, and nothing is joined.
  leaveOut,
}

/// The one place that decides about invitations of bridges and about what is
/// news in the chats behind them. The list asks it, the notices do, and so will
/// push.
abstract final class BridgeInvitation {
  /// Only who invites counts, by the word of the user's own server: exactly the
  /// bot of a bridge that holds at this moment, on that same server. Whatever
  /// else an invitation says was written by the server of the inviter, so marks
  /// are looked at after joining.
  static InvitationWay wayOf(
    BridgeRegistry? registry, {
    required String? inviter,
    required bool isSpace,
  }) {
    final isOwn =
        registry != null &&
        registry.bridges.any(
          (known) =>
              known.bridge.bot == inviter &&
              !known.bridge.isElsewhere &&
              registry.holds(known.bridge),
        );
    return !isOwn
        ? InvitationWay.ask
        : isSpace
        ? InvitationWay.leaveOut
        : InvitationWay.join;
  }

  /// Whether something [written] then is news in a chat that the user was
  /// [added] to without a question. What the bridge brings along from before is
  /// none, however late it arrives. Both times are those of the server.
  static bool isNews({required DateTime? added, required DateTime written}) =>
      added == null || !written.isBefore(added);
}
