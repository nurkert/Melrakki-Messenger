// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// As the list does it, where nothing but chats is kept.
extension Pinning on ChatAccount {
  Future<void> pin(String chatId, {required String? after}) =>
      _keep(KeptPlace.top, chatId, after);

  Future<void> putAtEnd(String chatId, {required String? after}) =>
      _keep(KeptPlace.end, chatId, after);

  Future<void> _keep(KeptPlace place, String chatId, String? after) =>
      keep(place, orderAt(place).place(chatId, after: after));

  Future<void> unpin(String chatId) => letGo(chatId);
}
