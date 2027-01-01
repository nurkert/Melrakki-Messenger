// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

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
    final entering = <String, List<Row>>{};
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
        own = hands[before] ?? await _newSide();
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
      // One that is new belongs to where the others are.
      if (together != null &&
          together != row['together'] &&
          row['talk_id'] != null) {
        (entering[together] ??= []).add(row);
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
    for (final MapEntry(key: group, value: some) in entering.entries) {
      await _bringFromEnd(group, some);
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

  /// Before [entering] join [group]: if the user keeps only some of them at the
  /// end of the list, nothing stays there. What stood in the middle of the list
  /// would seem gone otherwise, and what he joins he wants to see.
  Future<void> _bringFromEnd(String group, List<Row> entering) async {
    final there = await _t.rawQuery(
      'SELECT id, talk_id FROM conversations WHERE together = ?',
      [group],
    );
    final all = [...entering, ...there];
    final ends = {
      for (final row in await _t.rawQuery(
        'SELECT DISTINCT c.talk_id FROM kept k '
        "JOIN conversations c ON c.id = k.conversation_id AND k.place = 'end' "
        'WHERE c.talk_id $_in',
        [idList(all.map((row) => row['talk_id']! as int))],
      ))
        row['talk_id'],
    };
    if (ends.isEmpty || all.every((row) => ends.contains(row['talk_id']))) {
      return;
    }
    await _t.rawDelete(
      "DELETE FROM kept WHERE place = 'end' AND conversation_id $_in",
      [idList(all.map((row) => row['id']! as int))],
    );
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

  /// Makes one of the groups of [ids], and of all that will have the same bond as
  /// any of them. What the user has said of a bond before stays. With [name] he
  /// calls it so. Otherwise it has the name that he has given the oldest of them,
  /// and the other names come back with [part].
  Future<HandsBefore> join(Iterable<int> ids, {String? name}) async {
    final talks = <int, List<Row>>{};
    for (final id in ids) {
      final (:talk, :rows) = await _membersOf(id);
      talks[talk] = rows;
    }
    if (talks.length < 2) refuse();
    final members = [for (final rows in talks.values) ...rows];
    final before = await _before(members);
    final side = await _newSide();
    await _t.rawUpdate('UPDATE hands SET side = ? WHERE side $_in', [
      side,
      idList(before.sides.values.nonNulls),
    ]);
    // Others with the same bond stand somewhere else because he wanted it so.
    final elsewhere = {
      for (final row in await _t.rawQuery(
        'SELECT DISTINCT bond FROM conversations '
        'WHERE bond $_in AND NOT id $_in',
        [
          jsonEncode([...before.bonds]),
          idList(before.sides.keys),
        ],
      ))
        row['bond'],
    };
    for (final row in members) {
      if (row['bond'] case final bond? when !elsewhere.contains(bond)) {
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
    if (name != null) {
      // Of several names that of the oldest counts. The others wait.
      await _t.rawUpdate('UPDATE conversations SET name = ? WHERE id = ?', [
        name,
        talks.keys.reduce(min),
      ]);
    }
    await _touch(before);
    return before;
  }

  /// The user calls the group of [id] so, or not by a name of his any more. With
  /// several addresses it is with the oldest, whatever comes or goes.
  Future<HandsBefore> rename(int id, String? name) async {
    final (:talk, :rows) = await _membersOf(id);
    final before = await _before(rows);
    await _t.rawUpdate(
      'UPDATE conversations SET name = CASE id WHEN ? THEN ? END '
      'WHERE talk_id = ?',
      [talk, name, talk],
    );
    _changes.conversations.add(talk);
    return before;
  }

  /// Takes back what the user has joined, or else what the rule has. So if the
  /// rule holds a part of it together, that part stays and can be parted next.
  Future<HandsBefore> part(int id) async {
    final (:rows, talk: _) = await _membersOf(id);
    if (rows.length < 2) refuse();
    final before = await _before(rows);
    // Or the next look would propose the same again.
    final likeness = likenessesOf(rows).values.expand((some) => some).toSet();
    for (final one in likeness) {
      await _t.insert('apart', {
        'likeness': one,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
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

  /// A number that no group had before, also none that an undo could bring back.
  Future<int> _newSide() async {
    final id = await _t.insert('sides', {'id': null});
    await _t.delete('sides', where: 'id = ?', whereArgs: [id]);
    return id;
  }

  /// Takes one address out of its group. It stands alone from then on.
  Future<HandsBefore> leave(int id, String key) async {
    final (:rows, talk: _) = await _membersOf(id);
    final one = rows.where((row) => row['key'] == key).firstOrNull;
    if (one == null || rows.length < 2) refuse(RefusalReason.notFound);
    final before = await _before(rows);
    final leaving = one['id']! as int;
    final rest = [
      for (final row in rows)
        if (row['id'] != leaving) row['id']! as int,
    ];
    await _t.rawUpdate('UPDATE conversations SET side = ? WHERE id = ?', [
      await _newSide(),
      leaving,
    ]);
    // What the user calls the group stays with the group.
    if (one['name'] case final name?
        when before.names.values.nonNulls.length < 2) {
      await _t.rawUpdate(
        'UPDATE conversations SET name = CASE id WHEN ? THEN ? END '
        'WHERE id $_in',
        [rest.reduce(min), name, idList(before.sides.keys)],
      );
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
    for (final MapEntry(key: id, value: name) in before.names.entries) {
      await _t.rawUpdate('UPDATE conversations SET name = ? WHERE id = ?', [
        name,
        id,
      ]);
    }
    await _t.rawDelete('DELETE FROM kept WHERE conversation_id $_in', [
      idList(before.sides.keys),
    ]);
    for (final row in before.kept) {
      await _t.insert('kept', row);
    }
    await _t.rawDelete('DELETE FROM apart WHERE likeness $_in', [
      jsonEncode([...before.wasNotApart]),
    ]);
    await _touch(before);
  }

  // What could belong together

  /// By what each of [rows] could be taken for another one: its name, if that
  /// says enough, and for the house itself the part of its domain that the owner
  /// has chosen. Two different people are never alike by their company.
  static Map<int, Set<String>> likenessesOf(Iterable<Row> rows) => {
    for (final row in rows)
      if (row['kind'] == ConversationKind.person.name)
        row['id']! as int: likenessOf(
          row['key']! as String,
          caller: row['caller'] as String?,
          bond: row['bond'] as String?,
        ),
  };

  /// Groups of conversations, by the numbers that stand for them, that could
  /// belong together and that the user has not kept apart.
  static Future<List<({Set<String> likeness, List<int> talks})>> alike(
    Database db,
  ) async {
    final apart = {
      for (final row in await db.query('apart')) row['likeness']! as String,
    };
    final rows = await db.rawQuery(
      'SELECT id, talk_id, kind, key, caller, bond FROM conversations c '
      "WHERE kind = 'person' AND EXISTS "
      '(SELECT 1 FROM conversation_counts WHERE conversation_id = c.id)',
    );
    final likeness = likenessesOf(rows);
    final groups = Groups();
    final numbers = <int, int>{}, firstWith = <String, int>{};
    for (final row in rows) {
      final at = numbers[row['talk_id']! as int] ??= groups.add();
      for (final one in likeness[row['id']]!.difference(apart)) {
        groups.join(at, firstWith.putIfAbsent(one, () => at));
      }
    }
    final result = <int, ({Set<String> likeness, List<int> talks})>{};
    for (final MapEntry(key: talk, value: at) in numbers.entries) {
      result
          .putIfAbsent(groups.of(at), () => (likeness: {}, talks: []))
          .talks
          .add(talk);
    }
    for (final MapEntry(key: one, value: at) in firstWith.entries) {
      result[groups.of(at)]!.likeness.add(one);
    }
    return [
      for (final one in result.values)
        if (one.talks.length > 1) one,
    ]..sort((a, b) => b.talks.length.compareTo(a.talks.length));
  }

  /// Does not propose anything by [likeness] again.
  Future<HandsBefore> keepApart(Set<String> likeness) async {
    final known = {
      for (final row in await _t.query('apart')) row['likeness']! as String,
    };
    for (final one in likeness.difference(known)) {
      await _t.insert('apart', {'likeness': one});
    }
    return HandsBefore._(const {}, const {}, const {}, const {}, {
      ...likeness.difference(known),
    }, const []);
  }

  Future<({int talk, List<Row> rows})> _membersOf(int id) async {
    final rows = await _t.rawQuery(
      'SELECT id, kind, key, caller, name, side, bond, talk_id '
      'FROM conversations WHERE talk_id = '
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
    final apart = {
      for (final row in await _t.query('apart')) row['likeness']! as String,
    };
    return HandsBefore._(
      sides,
      {...bonds, ...hands.keys},
      hands,
      {for (final row in members) row['id']! as int: row['name'] as String?},
      likenessesOf(members).values
          .expand((some) => some)
          .toSet()
          .difference(apart),
      await _t.rawQuery(
        'SELECT conversation_id, place, number FROM kept '
        'WHERE conversation_id $_in',
        [idList(sides.keys)],
      ),
    );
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
  const HandsBefore._(
    this.sides,
    this.bonds,
    this.hands,
    this.names,
    this.wasNotApart,
    this.kept,
  );

  final Map<int, int?> sides;

  /// All that it is about. Those that are not in [hands] were not there.
  final Set<String> bonds;
  final Map<String, int?> hands;

  /// What he called each conversation.
  final Map<int, String?> names;

  /// By what he had not kept any apart yet.
  final Set<String> wasNotApart;

  /// Where he kept them in the list.
  final List<Row> kept;
}
