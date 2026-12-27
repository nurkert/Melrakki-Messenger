// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';

/// Everybody of a room whom this device knows.
final class RoomPeople {
  RoomPeople._({required this.isWhole});

  /// Whether that is really everybody, also those who have left. The server
  /// names only the people who write, and after a gap in the sync it can leave
  /// out who came and went.
  final bool isWhole;

  /// The names, as they are, of those who are in it or invited, by their ID.
  final present = <String, Object?>{};

  /// Who is not in it any more, was put out, or asks to be let in.
  final former = <String>{};
}

/// Of which rooms this device knows everybody, in the database of the messages.
///
/// A room is noted once the server was asked for all of its people, and that is
/// taken back before a sync with a gap is stored. So a note is never there too
/// long, whenever the program ends. The table holds IDs of rooms alone.
final class KnownPeople {
  KnownPeople(this._open);

  /// The database, as long as the session may use it.
  final Database Function() _open;

  static const _table = 'known_people';

  Future<void> install() => _open().execute(
    'CREATE TABLE IF NOT EXISTS $_table '
    '(room TEXT PRIMARY KEY NOT NULL) WITHOUT ROWID',
  );

  static Future<void> remove(DatabaseExecutor db) =>
      db.execute('DROP TABLE IF EXISTS $_table');

  /// Belongs into the transaction [batch] that stores these people.
  static void note(Batch batch, String room) => batch.insert(_table, {
    'room': room,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// Counts at once, so before whatever makes it necessary is stored.
  Future<void> drop(String room) =>
      _open().delete(_table, where: 'room = ?', whereArgs: [room]);

  /// Asks nobody. Every one of [rooms] is in the answer.
  Future<Map<String, RoomPeople>> of(Iterable<String> rooms) async {
    final wanted = jsonEncode([...rooms]);
    final whole = {
      for (final row in await _open().rawQuery(
        'SELECT room FROM $_table '
        'WHERE room IN (SELECT value FROM json_each(?))',
        [wanted],
      ))
        row['room']! as String,
    };
    final result = {
      for (final room in rooms)
        room: RoomPeople._(isWhole: whole.contains(room)),
    };
    const membership = r'$.content.membership';
    const name = r'$.content.displayname';
    final rows = await _open().rawQuery(
      '''
      SELECT wanted.value AS room, substr(k, length(wanted.value) + 2) AS user,
        json_extract(v, '$membership') AS membership,
        CASE WHEN json_type(v, '$name') = 'text'
          THEN substr(json_extract(v, '$name'), 1, 300) END AS name
      FROM json_each(?) AS wanted JOIN box_room_members
        -- All keys of the room: the sign after this one is the next.
        ON k > wanted.value || '|' AND k < wanted.value || '}'
      WHERE CASE WHEN json_valid(v) THEN
        -- What came with an invitation has none, and proves nothing.
        json_type(v, '\$.event_id') = 'text'
      ELSE 0 END
    ''',
      [wanted],
    );
    for (final row in rows) {
      final people = result[row['room']]!;
      final user = row['user']! as String;
      switch (row['membership']) {
        case 'join' || 'invite':
          people.present[user] = row['name'];
        default:
          people.former.add(user);
      }
    }
    return result;
  }
}
