// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart' show RefusalReason;
import 'package:sqflite_common/sqlite_api.dart';

import '../store/mail_limits.dart';
import '../store/mail_mirror.dart';
import '../store/mail_rows.dart';
import 'filing_rules.dart';
import 'hidden_senders.dart';
import 'sender_names.dart';

/// Which addresses the user sees as one conversation.
///
/// `Filing` puts the mails of each address into a conversation of its own, with
/// its lanes. Nothing of that ever moves because addresses join or part: here
/// each conversation only gets the number of the one that stands for all of its
/// group, the oldest of them. So joining loses nothing, and parting brings back
/// what was there before.
///
/// To which group one belongs follows from its own mails and from what the user
/// wants, never from another address. So the order in which mails come plays no
/// part, and no chain of names can bring strangers together:
///
/// 1. `side`: the user has joined it with others.
/// 2. `hands`: the user has joined or parted all that have the same bond, also
///    those that come later.
/// 3. `bond`: see [bondOf].
///
/// SQLite itself notes in `unsettled` of which conversations a mail has come,
/// gone or changed.
final class Together {
  const Together(this._t, this._changes, this._own);

  final Transaction _t;
  final Changes _changes;

  /// The addresses of the user in all accounts, see [ownIn].
  final Set<String> _own;

  static const _in = 'IN (SELECT value FROM json_each(?))';
  static const _portion = 500;

  /// Works out anew what has changed. Ends every step that changes mails.
  Future<void> settle() async {
    // Not every one that is noted is different in the end.
    final touched = {..._changes.conversations};
    while (true) {
      final rows = await _t.query('unsettled', limit: _portion);
      if (rows.isEmpty) break;
      final ids = [for (final row in rows) row['conversation_id']! as int];
      await _t.rawDelete('DELETE FROM unsettled WHERE conversation_id $_in', [
        idList(ids),
      ]);
      touched.addAll(await _settle(ids));
    }
    // Whoever listens knows a conversation by the number of its group.
    _changes.conversations.addAll([
      for (final row in await _t.rawQuery(
        'SELECT DISTINCT talk_id FROM conversations WHERE id $_in '
        'AND talk_id IS NOT NULL',
        [idList(touched)],
      ))
        row['talk_id']! as int,
    ]);
  }

  /// Returns those that stand for another group now.
  Future<Set<int>> _settle(List<int> ids) async {
    final houses = {for (final address in _own) ?houseOf(address)};
    final hands = <String, int?>{};
    final rows = await _t.rawQuery(
      'SELECT c.id, c.kind, c.key, c.side, c.bond, c.caller, c.together, '
      'c.talk_id, '
      '${_caller()} AS newest FROM conversations c WHERE c.id $_in',
      [idList(ids)],
    );
    final said = await _saidIn([
      for (final row in rows)
        if (row['kind'] == ConversationKind.person.name) row['id']! as int,
    ]);
    final bonds = <int, String?>{
      for (final row in rows)
        row['id']! as int: row['kind'] == ConversationKind.person.name
            ? bondOf(row['key']! as String, said[row['id']]!, own: houses)
            : null,
    };
    for (final row in await _t.rawQuery(
      'SELECT bond, side FROM hands WHERE bond $_in',
      [
        jsonEncode([
          ...{
            ...bonds.values.nonNulls,
            for (final row in rows) ?row['bond'] as String?,
          },
        ]),
      ],
    )) {
      hands[row['bond']! as String] = row['side'] as int?;
    }
    final updates = _t.batch();
    final groups = <String>{};
    final moved = <int>{};
    // Also those that are gone, and the former ones of those that move.
    final stale = {...ids};
    for (final row in rows) {
      final id = row['id']! as int;
      final bond = bonds[id];
      final before = row['bond'] as String?;
      var own = row['side'] as int?;
      // What the user has said of it by its former bond still holds.
      if (own == null && before != bond && hands.containsKey(before)) {
        own = hands[before] ?? id;
      }
      final side = own ?? hands[bond];
      final together = side != null
          ? 'hand $side'
          : bond == null || hands.containsKey(bond)
          ? null
          : 'bond $bond';
      final caller = row['newest'] as String?;
      if (row['talk_id'] case final int talk) stale.add(talk);
      groups.addAll([?together, ?row['together'] as String?]);
      if (bond == row['bond'] &&
          caller == row['caller'] &&
          own == row['side'] &&
          together == row['together'] &&
          row['talk_id'] != null &&
          (together != null || row['talk_id'] == id)) {
        continue;
      }
      updates.update(
        'conversations',
        {
          'bond': bond,
          'side': own,
          'caller': caller,
          'together': together,
          // That of a group comes below.
          'talk_id': id,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      moved.addAll([id, ?row['talk_id'] as int?]);
    }
    await updates.commit(noResult: true);
    for (final group in groups) {
      final led = await _lead(group);
      stale.addAll(led);
      if (led.length > 1) moved.addAll(led);
    }
    await _count(stale);
    return moved;
  }

  /// Its newest name, for the search and for what is alike.
  static String _caller() =>
      '(SELECT f.caller FROM filed f WHERE f.conversation_id = c.id '
      'AND f.state = 0 AND f.is_own = 0 AND f.caller IS NOT NULL '
      'ORDER BY f.received_at DESC, f.caller LIMIT 1)';

  /// What the first mails of each address say. Of those that came in the same
  /// moment none is the first, so their words decide.
  Future<Map<int, List<SaidByMail>>> _saidIn(List<int> ids) async {
    final lookups = _t.batch();
    for (final id in ids) {
      lookups.rawQuery(
        'SELECT caller, is_plain FROM filed WHERE conversation_id = ? '
        'AND state = 0 AND is_own = 0 '
        'ORDER BY received_at, caller, is_plain LIMIT $mailsForBond',
        [id],
      );
    }
    return {
      for (final (i, rows) in (await lookups.commit()).indexed)
        ids[i]: [
          for (final row in (rows! as List<Object?>).cast<Row>())
            (caller: row['caller'] as String?, isPlain: row['is_plain'] == 1),
        ],
    };
  }

  /// The oldest of [group] stands for all of it. Returns the numbers that stood
  /// for any of them.
  Future<Set<int>> _lead(String group) async {
    final [row] = await _t.rawQuery(
      'SELECT min(id) AS id FROM conversations WHERE together = ?',
      [group],
    );
    final first = row['id'] as int?;
    if (first == null) return const {};
    final others = {
      for (final (sign, _) in [('<', 0), ('>', 1)])
        for (final row in await _t.rawQuery(
          'SELECT DISTINCT talk_id FROM conversations '
          'WHERE together = ? AND talk_id $sign ?',
          [group, first],
        ))
          row['talk_id']! as int,
    };
    for (final other in others) {
      await _t.rawUpdate(
        'UPDATE conversations SET talk_id = ? '
        'WHERE together = ? AND talk_id = ?',
        [first, group, other],
      );
    }
    return {first, ...others};
  }

  Future<void> _count(Set<int> talks) async {
    final list = idList(talks);
    await _t.rawDelete('DELETE FROM talk_counts WHERE talk_id $_in', [list]);
    await _t.rawInsert(
      'INSERT INTO talk_counts (talk_id, mails, unread, newest_at, newest_id) '
      'SELECT c.talk_id, sum(n.mails), sum(n.unread), max(n.newest_at), '
      '(SELECT o.newest_id FROM conversations d '
      'JOIN conversation_counts o ON o.conversation_id = d.id '
      'WHERE d.talk_id = c.talk_id '
      'ORDER BY o.newest_at DESC, o.newest_id DESC LIMIT 1) '
      'FROM conversations c JOIN conversation_counts n '
      'ON n.conversation_id = c.id WHERE c.talk_id $_in GROUP BY c.talk_id',
      [list],
    );
  }

  /// At those who have written [mails], though nothing of these has changed.
  Future<void> lookAgainAt(List<int> mails) => _t.rawInsert(
    'INSERT OR IGNORE INTO unsettled '
    'SELECT DISTINCT conversation_id FROM filed WHERE mail_id $_in',
    [idList(mails)],
  );

  /// At the houses of [changed] colleagues write now, or not any more.
  Future<void> ownChanged(Set<String> changed) => _t.rawInsert(
    'INSERT OR IGNORE INTO unsettled SELECT id FROM conversations '
    "WHERE kind = 'person' AND domain IS NOT NULL "
    '${changed.contains('') ? '' : 'AND domain $_in'}',
    [
      if (!changed.contains(''))
        jsonEncode([for (final address in changed) ?ownerOf(address)]),
    ],
  );

  // What the user wants

  /// Makes one of two groups, and of all that will have the same bond as any of
  /// them. What the user has said of a bond before stays.
  Future<HandsBefore> join(int id, int otherId) async {
    final one = await _membersOf(id), other = await _membersOf(otherId);
    if (one.talk == other.talk) refuse();
    final members = [...one.rows, ...other.rows];
    final before = await _before(members);
    final side = one.talk < other.talk ? one.talk : other.talk;
    await _t.rawUpdate('UPDATE hands SET side = ? WHERE side $_in', [
      side,
      idList(before.sides.values.nonNulls),
    ]);
    for (final row in members) {
      if (row['bond'] case final bond?) {
        await _t.insert('hands', {
          'bond': bond,
          'side': side,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
    await _t.rawUpdate('UPDATE conversations SET side = ? WHERE id $_in', [
      side,
      idList(before.sides.keys),
    ]);
    await _touch(before);
    return before;
  }

  /// Takes back what the user has joined, or else what the rule has. So if the
  /// rule holds a part of it together, that part stays and can be parted next.
  Future<HandsBefore> part(int id) async {
    final (:rows, talk: _) = await _membersOf(id);
    if (rows.length < 2) refuse();
    final before = await _before(rows);
    final sides = {...before.sides.values.nonNulls};
    for (final row in rows) {
      if (before.hands[row['bond']] case final side?) sides.add(side);
    }
    await _t.rawUpdate('UPDATE conversations SET side = NULL WHERE id $_in', [
      idList(before.sides.keys),
    ]);
    await _t.rawDelete('DELETE FROM hands WHERE side $_in', [idList(sides)]);
    final bonds = {for (final row in rows) row['bond'] as String?};
    // Otherwise nothing would happen.
    if (bonds.length == 1 && bonds.single != null) {
      await _t.insert('hands', {
        'bond': bonds.single,
        'side': null,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await _touch(before);
    return before;
  }

  /// Everything is again as it was [before].
  Future<void> restore(HandsBefore before) async {
    for (final MapEntry(key: id, value: side) in before.sides.entries) {
      await _t.rawUpdate('UPDATE conversations SET side = ? WHERE id = ?', [
        side,
        id,
      ]);
    }
    await _t.rawDelete('DELETE FROM hands WHERE bond $_in', [
      jsonEncode([...before.bonds]),
    ]);
    for (final MapEntry(key: bond, value: side) in before.hands.entries) {
      await _t.insert('hands', {'bond': bond, 'side': side});
    }
    await _touch(before);
  }

  Future<({int talk, List<Row> rows})> _membersOf(int id) async {
    final rows = await _t.rawQuery(
      'SELECT id, kind, side, bond, talk_id FROM conversations WHERE talk_id = '
      '(SELECT talk_id FROM conversations WHERE id = ?) ORDER BY id',
      [id],
    );
    if (rows.isEmpty) refuse(RefusalReason.notFound);
    if (rows.any((row) => !canJoin.contains(row['kind']))) refuse();
    return (talk: rows.first['talk_id']! as int, rows: rows);
  }

  Future<HandsBefore> _before(List<Row> members) async {
    final sides = {
      for (final row in members) row['id']! as int: row['side'] as int?,
    };
    final bonds = {for (final row in members) ?row['bond'] as String?};
    final hands = <String, int?>{
      for (final row in await _t.rawQuery(
        'SELECT bond, side FROM hands WHERE bond $_in OR side $_in',
        [
          jsonEncode([...bonds]),
          idList(sides.values.nonNulls),
        ],
      ))
        row['bond']! as String: row['side'] as int?,
    };
    return HandsBefore._(sides, {...bonds, ...hands.keys}, hands);
  }

  /// Everybody of whom [before] says something.
  Future<void> _touch(HandsBefore before) => _t.rawInsert(
    'INSERT OR IGNORE INTO unsettled SELECT id FROM conversations '
    'WHERE id $_in OR bond $_in',
    [
      idList(before.sides.keys),
      jsonEncode([...before.bonds]),
    ],
  );

  /// Kinds of conversations that can be one with others.
  static final canJoin = {
    ConversationKind.person.name,
    ConversationKind.list.name,
  };
}

/// What the user wanted before he joined or parted something, to take that back.
final class HandsBefore {
  const HandsBefore._(this.sides, this.bonds, this.hands);

  final Map<int, int?> sides;

  /// All that it is about. Those that are not in [hands] were not there.
  final Set<String> bonds;
  final Map<String, int?> hands;
}
