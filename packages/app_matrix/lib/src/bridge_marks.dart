// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show BridgeMark;
import 'package:sqflite_common/sqlite_api.dart';

/// Reads the marks of bridges in all rooms from the database, also in those
/// that were not opened since the start.
///
/// The SDK could keep them in memory with its list of important state, and
/// would then read every mark at each start, whether somebody needs it or not.
/// SQLite takes the few words out of them on its own thread instead. Measured
/// in `benchmark/bridge_marks_test.dart`.
final class BridgeMarks {
  const BridgeMarks(this._open);

  /// The database, as long as the session may use it.
  final Database Function() _open;

  /// How many marks of one sender in one room are read. Whoever writes more
  /// than that hides only their own.
  static const mostOfOne = 10;

  /// Far more than an account has rooms.
  static const _most = 50000;

  /// By room. It is not said that the user is in it: the marks of an invitation
  /// are left out here, because the server of whoever invites can put any
  /// sender into them, and they stay where they are when the user joins.
  Future<Map<String, List<BridgeMark>>> read() async {
    final types = [for (final type in BridgeMark.types) "'$type'"].join(', ');
    final keys = [for (final type in BridgeMark.types) "k GLOB '*|$type|*'"]
        .join(' OR ');
    const bot = r'$.content.bridgebot';
    const protocol = r'$.content.protocol.id';
    const name = r'$.content.protocol.displayname';
    const sender = r'$.sender';
    String isText(String path) => "json_type(v, '$path') = 'text'";
    // Cut to a length at which the parts are refused: that says nothing false.
    String part(String path) => "substr(json_extract(v, '$path'), 1, 300)";
    final rows = await _open().rawQuery("""
      SELECT room, sender, bot, protocol, name FROM (
        SELECT *, row_number() OVER (PARTITION BY room, sender) AS place FROM (
          SELECT substr(k, 1, instr(k, '|') - 1) AS room,
            ${part(sender)} AS sender,
            ${part(bot)} AS bot,
            ${part(protocol)} AS protocol,
            CASE WHEN ${isText(name)} THEN ${part(name)} END AS name
          FROM box_non_preload_room_states
          WHERE ($keys)
            -- The order within AND is not promised, and broken JSON would raise.
            AND CASE WHEN json_valid(v) THEN
              json_extract(v, '\$.type') IN ($types)
              -- No other sign of its key belongs to the name of a room.
              AND k = substr(k, 1, instr(k, '|')) || json_extract(v, '\$.type')
                || '|' || json_extract(v, '\$.state_key')
              AND ${isText(r'$.event_id')}
              AND ${isText(sender)}
              AND ${isText(bot)}
              AND ${isText(protocol)}
            ELSE 0 END
        )
      ) WHERE place <= $mostOfOne LIMIT $_most
    """);
    final marks = <String, List<BridgeMark>>{};
    for (final row in rows) {
      final mark = BridgeMark.of(
        sender: row['sender'],
        bot: row['bot'],
        protocol: row['protocol'],
        name: row['name'],
      );
      if (mark == null) continue;
      (marks['${row['room']}'] ??= []).add(mark);
    }
    return marks;
  }

  /// Who is in each of [rooms] or invited, as far as this device was told. The
  /// server names only those who have written there, so whoever uses this has to
  /// compare it with the number of people.
  Future<Map<String, Set<String>>> people(List<String> rooms) async {
    final rows = await _open().rawQuery(
      '''
      SELECT wanted.value AS room, substr(k, length(wanted.value) + 2) AS user
      FROM json_each(?) AS wanted JOIN box_room_members
        -- All keys of the room: the sign after this one is the next.
        ON k > wanted.value || '|' AND k < wanted.value || '}'
      WHERE CASE WHEN json_valid(v) THEN
        json_extract(v, '\$.content.membership') IN ('join', 'invite')
        -- As above, for what came with an invitation.
        AND json_type(v, '\$.event_id') = 'text'
      ELSE 0 END
    ''',
      [jsonEncode(rooms)],
    );
    final people = <String, Set<String>>{};
    for (final row in rows) {
      (people['${row['room']}'] ??= {}).add('${row['user']}');
    }
    return people;
  }
}
