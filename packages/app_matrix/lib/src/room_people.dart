// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';

/// Everybody of a room whom this device knows.
final class RoomPeople {
  RoomPeople._({required this.isWhole, required this.wasWhole});

  /// Whether that is really everybody, also those who have left. The server
  /// names only the people who write, and after a gap in the sync it can leave
  /// out who came and went.
  final bool isWhole;

  /// Whether that was everybody until a gap in the sync, since which nobody has
  /// said who is there now. Also true after a restart in between.
  final bool wasWhole;

  /// The names, as they are, of those who are in it or invited, by their ID.
  final present = <String, Object?>{};

  /// The names of those of whom only older messages have told. They were in it
  /// then, and nobody has said whether they still are.
  final seen = <String, Object?>{};

  /// Who is not in it any more, was put out, or asks to be let in.
  final former = <String>{};
}

/// Of which rooms this device knows everybody, in the database of the messages.
///
/// A room is noted once the server was asked for all of its people, and that is
/// taken back before a sync with a gap is stored. So a note is never there too
/// long, whenever the program ends. A second table keeps those rooms until the
/// server has said again who is there. Both hold IDs of rooms alone.
final class KnownPeople {
  KnownPeople(this._open);

  /// The database, as long as the session may use it.
  final Database Function() _open;

  /// Stands in the part of a membership that says nothing to others.
  static const ofHistory = 'of_history';

  static const _table = 'known_people';

  /// Those of [_table] until a gap in the sync.
  static const _before = 'people_before_gap';

  Future<void> install() async {
    for (final table in [_table, _before]) {
      await _open().execute(
        'CREATE TABLE IF NOT EXISTS $table '
        '(room TEXT PRIMARY KEY NOT NULL) WITHOUT ROWID',
      );
    }
  }

  static Future<void> remove(DatabaseExecutor db) async {
    for (final table in [_table, _before]) {
      await db.execute('DROP TABLE IF EXISTS $table');
    }
  }

  /// Belongs into the transaction [batch] that stores these people.
  static void note(Batch batch, String room) => batch
    ..insert(_table, {
      'room': room,
    }, conflictAlgorithm: ConflictAlgorithm.replace)
    ..delete(_before, where: 'room = ?', whereArgs: [room]);

  /// After a gap in the sync. Counts at once, so before whatever makes it
  /// necessary is stored.
  Future<void> drop(String room) async {
    final db = _open();
    await db.execute(
      'INSERT OR IGNORE INTO $_before SELECT room FROM $_table WHERE room = ?',
      [room],
    );
    await db.delete(_table, where: 'room = ?', whereArgs: [room]);
  }

  /// The user is not in [room] any more.
  Future<void> forget(String room) async {
    final db = _open();
    for (final table in [_table, _before]) {
      await db.delete(table, where: 'room = ?', whereArgs: [room]);
    }
  }

  /// Those of [rooms] whose people were asked for before, so that it is worth
  /// reading them however many they are.
  Future<Set<String>> noted(Iterable<String> rooms) async => {
    for (final row in await _open().rawQuery(
      'SELECT room FROM (SELECT room FROM $_table UNION '
      'SELECT room FROM $_before) '
      'WHERE room IN (SELECT value FROM json_each(?))',
      [
        jsonEncode([...rooms]),
      ],
    ))
      row['room']! as String,
  };

  /// Asks nobody. Every one of [rooms] is in the answer.
  Future<Map<String, RoomPeople>> of(Iterable<String> rooms) async {
    final wanted = jsonEncode([...rooms]);
    Future<Set<String>> namedIn(String table) async => {
      for (final row in await _open().rawQuery(
        'SELECT room FROM $table '
        'WHERE room IN (SELECT value FROM json_each(?))',
        [wanted],
      ))
        row['room']! as String,
    };
    final whole = await namedIn(_table);
    final before = await namedIn(_before);
    final result = {
      for (final room in rooms)
        room: RoomPeople._(
          isWhole: whole.contains(room),
          wasWhole: !whole.contains(room) && before.contains(room),
        ),
    };
    const membership = r'$.content.membership';
    const name = r'$.content.displayname';
    final rows = await _open().rawQuery(
      '''
      SELECT wanted.value AS room, substr(k, length(wanted.value) + 2) AS user,
        json_extract(v, '$membership') AS membership,
        json_extract(v, '\$.unsigned.$ofHistory') AS of_history,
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
        case 'join' || 'invite' when row['of_history'] != null:
          people.seen[user] = row['name'];
        case 'join' || 'invite':
          people.present[user] = row['name'];
        default:
          people.former.add(user);
      }
    }
    return result;
  }
}
