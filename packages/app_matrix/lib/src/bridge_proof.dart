// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' show Protection;
import 'package:matrix/encryption/utils/session_key.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';

/// Brings the rule about bridged messages, `whoWrote` in `app_bridges`, what
/// the SDK knows of keys and devices. Nothing is decided here.
extension BridgeProof on MatrixClient {
  /// How sure it is that [senderId] wrote what the key [sessionId] opens, if no
  /// device of theirs did. The key has to be loaded.
  WhoWrote whoWroteThrough(RoomId roomId, String sessionId, String senderId) {
    final bot = bridged?.madeBy(roomId)?.bot;
    final session = bot == null
        ? null
        : encryption?.keyManager.getInboundGroupSession(roomId, sessionId);
    if (session == null) {
      return (protection: Protection.unconfirmed, isUnsigned: false);
    }
    final devices = userDeviceKeys[bot]?.deviceKeys.values ?? const [];
    final maker = devices
        .where((device) => device.curve25519Key == session.senderKey)
        .firstOrNull;
    return bridged!.proofIn(
      roomId,
      sender: senderId,
      now: Protection.unconfirmed,
      key: KeyFacts(
        isOfChat: session.roomId == roomId,
        isStraight: _isStraight(session),
        owner: maker?.userId,
        isVouched: maker == null ? null : getsRoomKeys(maker),
        hasOtherVouched: devices.any(
          (device) => !identical(device, maker) && getsRoomKeys(device),
        ),
      ),
    );
  }

  /// See `MatrixClient.protectionBy`. One that was passed on names everybody
  /// through whom it went. That list is read here and not by the SDK, which
  /// throws if a stranger has put anything else in its place.
  bool _isStraight(SessionKey session) =>
      switch (session.content['forwarding_curve25519_key_chain']) {
        null || <Object?>[] => true,
        _ => false,
      } &&
      (limits != null || '${session.content['session_key']}'.startsWith('Ag'));

  /// The devices of [bot] that are signed or were compared, by their keys.
  Iterable<String> vouchedDevicesOf(String bot) =>
      (userDeviceKeys[bot]?.deviceKeys.values ?? const <DeviceKeys>[])
          .where(getsRoomKeys)
          .map((device) => '${device.curve25519Key}');
}
