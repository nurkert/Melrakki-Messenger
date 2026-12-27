// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show BridgeMark, ServiceMembers;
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

  /// By room, only of [rooms] if they are named. The marks of an invitation are
  /// left out: the server of whoever invites can put any sender into them. They
  /// have no ID of an event.
  Future<Map<String, List<BridgeMark>>> read([Set<String>? rooms]) async {
    final types = [for (final type in BridgeMark.types) "'$type'"].join(', ');
    final keys = [for (final type in BridgeMark.types) "k GLOB '*|$type|*'"]
        .join(' OR ');
    const bot = r'$.content.bridgebot';
    const protocol = r'$.content.protocol.id';
    const name = r'$.content.protocol.displayname';
    const type = '\$.content."${BridgeMark.typeKey}"';
    const olderType = '\$.content."${BridgeMark.olderTypeKey}"';
    const account = '\$.content.channel."${BridgeMark.accountKey}"';
    const sender = r'$.sender';
    String isText(String path) => "json_type(v, '$path') = 'text'";
    // Cut to a length at which the parts are refused: that says nothing false.
    String part(String path) => "substr(json_extract(v, '$path'), 1, 300)";
    // All keys of a room, as below.
    const isIn = "k > wanted.value || '|' AND k < wanted.value || '}' AND ";
    final from = rooms == null ? '' : 'json_each(?) AS wanted JOIN ';
    final on = rooms == null ? '' : isIn;
    final rows = await _open().rawQuery(
      """
      SELECT room, sender, bot, protocol, name, type, older_type, account
      FROM (
        SELECT *, row_number() OVER (PARTITION BY room, sender) AS place FROM (
          SELECT substr(k, 1, instr(k, '|') - 1) AS room,
            ${part(sender)} AS sender,
            ${part(bot)} AS bot,
            ${part(protocol)} AS protocol,
            CASE WHEN ${isText(name)} THEN ${part(name)} END AS name,
            ${part(type)} AS type,
            ${part(olderType)} AS older_type,
            ${part(account)} AS account
          FROM ${from}box_non_preload_room_states
          WHERE $on($keys)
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
    """,
      [
        ?rooms == null ? null : jsonEncode([...rooms]),
      ],
    );
    final marks = <String, List<BridgeMark>>{};
    for (final row in rows) {
      final mark = BridgeMark.of(
        sender: row['sender'],
        bot: row['bot'],
        protocol: row['protocol'],
        name: row['name'],
        type: row['type'],
        olderType: row['older_type'],
        account: row['account'],
      );
      if (mark == null) continue;
      (marks['${row['room']}'] ??= []).add(mark);
    }
    return marks;
  }

  /// Whom each of [rooms] calls its service members, only the first two of them.
  Future<Map<String, ServiceMembers>> service(Iterable<String> rooms) async {
    const users =
        r'$.content.'
        '${ServiceMembers.usersKey}';
    String text(String path) =>
        "CASE WHEN json_type(v, '$path') = 'text' "
        "THEN substr(json_extract(v, '$path'), 1, 300) END";
    final rows = await _open().rawQuery(
      '''
      SELECT wanted.value AS room, ${text(r'$.sender')} AS sender,
        ${text('$users[0]')} AS first, ${text('$users[1]')} AS second
      FROM json_each(?) AS wanted JOIN box_non_preload_room_states
        ON k = wanted.value || '|${ServiceMembers.type}|'
      WHERE CASE WHEN json_valid(v) THEN
        json_type(v, '\$.event_id') = 'text'
      ELSE 0 END
    ''',
      [
        jsonEncode([...rooms]),
      ],
    );
    return {
      for (final row in rows)
        if (row case {
          'room': final String room,
          'sender': final String sender,
          'first': final String first,
          'second': final String second,
        })
          room: ServiceMembers(sender, [first, second]),
    };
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
