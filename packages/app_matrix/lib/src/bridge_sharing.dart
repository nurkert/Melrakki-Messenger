// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show BridgeShares, SharedBridges;
import 'package:app_core/app_core.dart';
import 'package:vodozemac/vodozemac.dart' show CryptoUtils;

/// Lets the bridges that the user has confirmed travel with everything else
/// that their devices share.
final class BridgeSharing implements BridgeShares {
  BridgeSharing(this._sharing);

  final StateSharing _sharing;

  @override
  String get device => _sharing.device;

  @override
  Map<String, Map<String, Object?>> get values =>
      _sharing.valuesOf(SharedKind.services);

  @override
  Future<void> write(String key, Map<String, Object?> value) =>
      _sharing.setValue(SharedKind.services, key, value);

  @override
  Stream<void> get changes => _sharing.changes
      .where((change) => change.kind == SharedKind.services)
      .map((_) {});

  @override
  String fingerprint(String text) =>
      base64Encode(CryptoUtils.sha256(input: utf8.encode(text)));

  /// The chat with [bot] that another device uses, to look at first.
  String? chatWith(String bot) => SharedBridges.chatWith(values, bot);

  /// Tells the others that [chatId] is the chat with [bot].
  void useChat(String bot, String chatId) {
    if (chatWith(bot) == chatId) return;
    final (key, value) = SharedBridges.writeChat(bot, chatId);
    write(key, value).ignore();
  }
}
