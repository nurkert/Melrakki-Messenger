// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../start/local_store.dart';

/// Words that somebody has typed for a scheduled message and not saved yet. They
/// lie in the vault, so that they are still there after a lock.
final newWordsProvider = Provider<NewWords>((ref) {
  ref.watch(userIdProvider);
  return NewWords(ref.watch(localStoreProvider));
});

typedef _Entry = ({String id, int time, String before, String words});

final class NewWords {
  NewWords(this._store);

  static const _name = 'new_words:';

  final LocalStore _store;

  List<_Entry> _in(String chatId) => switch (_store['$_name$chatId']) {
    null => const [],
    final text => [
      for (final entry
          in (jsonDecode(text) as List).cast<Map<String, Object?>>())
        (
          id: entry['id']! as String,
          time: entry['time']! as int,
          before: entry['before']! as String,
          words: entry['words']! as String,
        ),
    ],
  };

  void _write(String chatId, List<_Entry> entries) {
    _store['$_name$chatId'] = entries.isEmpty
        ? null
        : jsonEncode([
            for (final (:id, :time, :before, :words) in entries)
              {'id': id, 'time': time, 'before': before, 'words': words},
          ]);
    // The next moment can be the last one of the app.
    unawaited(_store.flush());
  }

  /// What [message] says now, if that can be changed here.
  static String? wordsOf(ScheduledMessage message) => switch (message.content) {
    TextContent(:final text) => text,
    AttachmentContent(:final caption) => caption,
    _ => null,
  };

  /// One of another device has another ID here after each start.
  static bool _isAbout(_Entry entry, ScheduledMessage message) =>
      entry.id == message.id ||
      !message.isFromHere &&
          entry.time == message.time.millisecondsSinceEpoch &&
          entry.before == wordsOf(message);

  String? of(ScheduledMessage message) =>
      _in(message.chatId)
          .where((entry) => _isAbout(entry, message))
          .firstOrNull
          ?.words;

  /// Null forgets them, as do the words that the message has already.
  void keep(ScheduledMessage message, String? words) {
    final before = wordsOf(message) ?? '';
    _write(message.chatId, [
      for (final entry in _in(message.chatId))
        if (!_isAbout(entry, message)) entry,
      if (words != null && words != before)
        (
          id: message.id,
          time: message.time.millisecondsSinceEpoch,
          before: before,
          words: words,
        ),
    ]);
  }

  /// Takes out those whose message is not among [all] any more, by their chats.
  List<({String chatId, String words})> takeLeft(List<ScheduledMessage> all) {
    final left = <({String chatId, String words})>[];
    for (final name in _store.namesWith(_name)) {
      final chatId = name.substring(_name.length);
      final entries = _in(chatId);
      final kept = [
        for (final entry in entries)
          if (all.any((m) => m.chatId == chatId && _isAbout(entry, m))) entry,
      ];
      if (kept.length == entries.length) continue;
      left.addAll([
        for (final entry in entries)
          if (!kept.contains(entry) && entry.words.trim().isNotEmpty)
            (chatId: chatId, words: entry.words.trim()),
      ]);
      _write(chatId, kept);
    }
    return left;
  }
}
