// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'mail_conversations.dart';

/// Where the list holds a conversation, and its number there.
typedef Kept = ({KeptPlace place, int number});

/// The conversations of one account that the user keeps at the top or at the
/// end of the list. That stays in the vault: no server learns of it, neither
/// that for mail nor that for chats.
///
/// All methods throw only [AccountException].
final class KeptTalks {
  KeptTalks(this._read, this._write);

  final BoxRead _read;
  final BoxWrite _write;

  /// By the conversation that the list shows. Also those that show no mail at
  /// the moment: their place waits for the next one.
  Future<Map<int, Kept>> all() => _read(
    (db) async => shown([
      // Where several conversations are one in the list, `shown` is that one.
      for (final row in await db.rawQuery(
        'SELECT conversation_id AS shown, place, number FROM kept',
      ))
        if (KeptPlace.values.asNameMap()[row['place']] case final place?)
          (
            shown: row['shown']! as int,
            place: place,
            number: row['number']! as int,
          ),
    ]),
  );

  /// One place for each conversation that is shown. Of several that have become
  /// one, the top counts before the end, and then the first place.
  static Map<int, Kept> shown(
    Iterable<({int shown, KeptPlace place, int number})> rows,
  ) {
    final result = <int, Kept>{};
    for (final (:shown, :place, :number) in rows) {
      final other = result[shown];
      if (other == null ||
          place.index < other.place.index ||
          place == other.place && number < other.number) {
        result[shown] = (place: place, number: number);
      }
    }
    return result;
  }

  /// Gives conversations their [numbers] at [place], and takes them from the
  /// other one. What is gone is left out.
  Future<void> keep(KeptPlace place, Map<int, int> numbers) =>
      _write((t, changes) async {
        for (final MapEntry(key: id, value: number) in numbers.entries) {
          await t.rawInsert(
            'INSERT OR REPLACE INTO kept (conversation_id, place, number) '
            'SELECT id, ?, ? FROM conversations WHERE id = ?',
            [place.name, number, id],
          );
          changes.conversations.add(id);
        }
      });

  Future<void> letGo(int id) => _write((t, changes) async {
    await t.delete('kept', where: 'conversation_id = ?', whereArgs: [id]);
    // Perhaps only its place had kept it.
    await t.rawDelete(
      'DELETE FROM conversations WHERE id = ? AND name IS NULL '
      'AND NOT EXISTS (SELECT 1 FROM filed '
      'WHERE conversation_id = conversations.id) '
      'AND NOT EXISTS (SELECT 1 FROM topics '
      'WHERE conversation_id = conversations.id)',
      [id],
    );
    changes.conversations.add(id);
  });
}
