// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_message.dart';
import 'bot_room.dart';
import 'bridge_text.dart';
import 'secret_cover.dart';

/// What a sign-in leaves in the chat and what has to go from there: entries,
/// codes, and messages of the bot that repeat an entry.
final class SecretSweep {
  SecretSweep(this._room);

  final BotRoom _room;
  final _cover = SecretCover();
  final _open = <String>{};

  void remember(Secret entry, {bool isName = false}) =>
      _cover.remember(entry, isName: isName);

  /// [id] has to go once [flush] is called, or after a restart.
  void add(String id) {
    if (_open.add(id)) _room.noteForDeletion(id);
  }

  void flush() {
    _open.forEach(_room.delete);
    _open.clear();
  }

  /// Deletes the message [id] at once.
  void drop(String id) => _room
    ..noteForDeletion(id)
    ..delete(id);

  /// Deletes the message [id] at once if it repeats an entry, or if nobody can
  /// tell whether it does.
  void check(String id, BotMessage message) {
    if (_cover.isEmpty) return;
    final body = message.body;
    if (body == null || _cover.isIn(withoutInvisible(body))) drop(id);
  }

  /// Whether a command repeats an entry, such as the number by which a bridge
  /// calls an account.
  bool isIn(Secret line) =>
      line.use((text) => _cover.isIn(withoutInvisible(text)));

  String clean(String text) => _cover.clean(text);
  String cleanName(String text) => _cover.cleanName(text);

  void forget() {
    flush();
    _cover.forget();
  }
}
