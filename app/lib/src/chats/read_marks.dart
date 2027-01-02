// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'timeline_rows.dart';

/// The keys of the own messages at which it still says something that they are
/// out: nobody has read them or anything after them, and nobody has answered.
///
/// Further up the conversation has gone on, and a sign at every message would
/// only repeat that. Each lane counts for itself: who has read one thread can
/// have missed another. [rows] begin with the newest. [seenUpTo] is a message
/// that somebody has seen although it does not say so itself.
Set<String> unreadOwn(List<MessageRow> rows, Chat? chat, {String? seenUpTo}) {
  final keys = <String>{};
  final passed = <String?>{};
  for (final row in rows) {
    for (final message in row.messages.reversed) {
      final lane = message.threadId;
      if (passed.contains(lane)) continue;
      final isRead = message.readBy.isNotEmpty || message.id == seenUpTo;
      if (isRead || !message.isMine && _isSomebody(message.senderId, chat)) {
        passed.add(lane);
      } else if (message.isMine) {
        keys.add(message.key);
      }
    }
  }
  return keys;
}

/// The bot of a bridge writes without anybody having read, and so does the user
/// at the service.
bool _isSomebody(String userId, Chat? chat) =>
    userId != chat?.bridge?.bot.id &&
    !(chat?.bridge?.own.contains(userId) ?? false);
