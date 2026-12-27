// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../store/mail_limits.dart';
import '../store/mail_mirror.dart';
import '../store/mail_rows.dart';
import '../store/mail_values.dart';
import 'conversation_values.dart';
import 'filing.dart';
import 'filing_rules.dart';
import 'personal_domains.g.dart';

typedef BoxRead = Future<T> Function<T>(Future<T> Function(Database db) work);
typedef BoxWrite = Future<T> Function<T>(
  Future<T> Function(Transaction t, Changes changes) work,
);

/// The mails of one account as conversations with people and lists, each with
/// its threads as lanes. `Filing` keeps them right with every change.
///
/// All methods throw only [AccountException].
final class MailConversations {
  @internal
  MailConversations(this._read, this._write, this._own);

  final BoxRead _read;
  final BoxWrite _write;

  /// The addresses of the user in all accounts, see [ownIn].
  final Set<String> Function() _own;

  static const _in = 'IN (SELECT value FROM json_each(?))';
  static const _shows =
      'id IN (SELECT conversation_id FROM conversation_counts)';

  /// Those that show a mail, the one with the newest first, or those [after] the
  /// last one of the page before.
  Future<ConversationPage> page({
    ConversationCursor? after,
    int limit = 50,
  }) => _read((db) async {
    final count = limit.clamp(1, MailLimits.page);
    final rows = await db.rawQuery(
      'SELECT c.*, n.mails, n.unread, n.newest_at, n.newest_id '
      'FROM conversation_counts n '
      'JOIN conversations c ON c.id = n.conversation_id '
      '${after == null ? '' : 'WHERE (n.newest_at, n.conversation_id) < (?, ?) '}'
      'ORDER BY n.newest_at DESC, n.conversation_id DESC LIMIT ?',
      [
        if (after != null) ...[after.time, after.id],
        count + 1,
      ],
    );
    final shown = rows.take(count).toList();
    return (
      conversations: await _conversations(db, shown),
      next: rows.length > count
          ? (
              time: shown.last['newest_at']! as int,
              id: shown.last['id']! as int,
            )
          : null,
    );
  });

  /// Null if it is gone.
  Future<MailConversation?> conversation(int id) =>
      _read((db) => _conversation(db, 'c.id = ?', [id]));

  /// The one with this person, if there is one. For the search and whoever
  /// writes a mail.
  Future<MailConversation?> withPerson(String address) => _read(
    (db) async => switch (Identities().of(address)) {
      null => null,
      final identity => await _conversation(db, 'c.kind = ? AND c.key = ?', [
        ConversationKind.person.name,
        identity,
      ]),
    },
  );

  static Future<MailConversation?> _conversation(
    Database db,
    String where,
    List<Object?> arguments,
  ) async => (await _conversations(
    db,
    await db.rawQuery(
      'SELECT c.*, n.mails, n.unread, n.newest_at, n.newest_id '
      'FROM conversations c '
      'LEFT JOIN conversation_counts n ON n.conversation_id = c.id '
      'WHERE $where',
      arguments,
    ),
  )).firstOrNull;

  /// So many of the newest mails are looked at for a name.
  static const _forName = 20;

  static Future<List<MailConversation>> _conversations(
    Database db,
    List<Row> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final newest = await _mails(db, [
      for (final row in rows)
        if (row['newest_id'] case final int id) id,
    ]);
    final lookups = db.batch();
    for (final row in rows) {
      lookups.rawQuery(
        'SELECT f.is_own, m.from_name, l.list_name, m.to_people, m.cc_people '
        'FROM (SELECT mail_id, is_own, received_at FROM filed '
        'WHERE conversation_id = ? AND state = ${FiledState.shown} '
        'ORDER BY received_at DESC, mail_id DESC LIMIT $_forName) f '
        'JOIN mails m ON m.id = f.mail_id JOIN links l ON l.mail_id = f.mail_id '
        'ORDER BY f.received_at DESC, f.mail_id DESC',
        [row['id']],
      );
    }
    final named = await lookups.commit();
    final identities = Identities();
    final addresses = await _addressesOf(db, rows, identities);
    return [
      for (final (i, row) in rows.indexed)
        MailConversation(
          id: row['id']! as int,
          kind: ConversationKind.values.byName(row['kind']! as String),
          key: row['key']! as String,
          address: addresses[row['id']] ?? '',
          name: row['name'] as String?,
          claimedNames: _namesIn(
            ConversationKind.values.byName(row['kind']! as String),
            row['key']! as String,
            [
              for (final one in named[i]! as List<Object?>)
                one! as Map<Object?, Object?>,
            ],
            identities,
          ),
          count: row['mails'] as int? ?? 0,
          unread: row['unread'] as int? ?? 0,
          newest: newest[row['newest_id']],
        ),
    ];
  }

  /// How to write to each person, see [MailConversation.address]. Of mails that
  /// came in the same moment none is the newest, so the letters decide, and the
  /// order in which this device has got them does not matter.
  static Future<Map<int, String>> _addressesOf(
    Database db,
    List<Row> rows,
    Identities identities,
  ) async {
    final people = {
      for (final row in rows)
        if (row['kind'] == ConversationKind.person.name)
          row['id']! as int: row['key']! as String,
    };
    final result = <int, String>{};
    for (final isOwn in [0, 1, 2]) {
      final ids = [
        for (final id in people.keys)
          if (!result.containsKey(id)) id,
      ];
      if (ids.isEmpty) break;
      final lookups = db.batch();
      for (final id in ids) {
        lookups.rawQuery(
          'SELECT DISTINCT m.from_address, m.to_people, m.cc_people '
          'FROM filed f JOIN mails m ON m.id = f.mail_id '
          'WHERE f.state = ${FiledState.shown} AND f.conversation_id = ?1 '
          'AND f.is_own = ?2 AND f.received_at = (SELECT max(received_at) '
          'FROM filed WHERE state = ${FiledState.shown} '
          'AND conversation_id = ?1 AND is_own = ?2)',
          [id, isOwn],
        );
      }
      for (final (i, found) in (await lookups.commit()).indexed) {
        final written = [
          for (final row in (found! as List<Object?>).cast<Row>())
            if (isOwn == 0)
              row['from_address']! as String
            else
              for (final person in peopleIn(
                row['to_people'],
              ).followedBy(peopleIn(row['cc_people'])))
                if (identities.of(person.address) == people[ids[i]])
                  person.address,
        ]..sort();
        if (written.firstOrNull case final first?) result[ids[i]] = first;
      }
    }
    return {...people, ...result};
  }

  static List<String> _namesIn(
    ConversationKind kind,
    String key,
    List<Map<Object?, Object?>> mails,
    Identities identities,
  ) {
    final names = <String>{};
    switch (kind) {
      case ConversationKind.list:
        names.addAll([for (final mail in mails) mail['list_name']! as String]);
      case ConversationKind.person:
        names.addAll([
          for (final mail in mails)
            if (mail['is_own'] == 0) ?mail['from_name'] as String?,
        ]);
        if (names.every((name) => name.isEmpty) && mails.isNotEmpty) {
          // What the user has written there last.
          final newest = mails.first;
          for (final column in ['to_people', 'cc_people']) {
            for (final person in peopleIn(newest[column])) {
              if (identities.of(person.address) == key) names.add(person.name);
            }
          }
        }
      case ConversationKind.self || ConversationKind.unclear:
        break;
    }
    return List.unmodifiable(names.where((name) => name.isNotEmpty));
  }

  static Future<Map<int, StoredMail>> _mails(
    Database db,
    Iterable<int> ids,
  ) async => {
    for (final row in await db.rawQuery('SELECT * FROM mails WHERE id $_in', [
      idList(ids),
    ]))
      row['id']! as int: mailIn(row),
  };

  /// The lanes of a conversation, the one with the newest mail first.
  Future<LanePage> lanes(
    int conversationId, {
    ConversationCursor? after,
    int limit = 50,
  }) => _read((db) async {
    final count = limit.clamp(1, MailLimits.page);
    final rows = await db.rawQuery(
      'SELECT * FROM lane_counts WHERE conversation_id = ? '
      '${after == null ? '' : 'AND (newest_at, lane_id) < (?, ?) '}'
      'ORDER BY newest_at DESC, lane_id DESC LIMIT ?',
      [
        conversationId,
        if (after != null) ...[after.time, after.id],
        count + 1,
      ],
    );
    final shown = rows.take(count).toList();
    return (
      lanes: await _lanes(db, shown),
      next: rows.length > count
          ? (
              time: shown.last['newest_at']! as int,
              id: shown.last['lane_id']! as int,
            )
          : null,
    );
  });

  /// The lane with this number, or the one that it has become a part of: its ID
  /// is another one then. Null if all its mails are gone or hidden.
  Future<MailLane?> lane(int id) => _read((db) async {
    final now = await _laneNow(db, id);
    if (now == null) return null;
    final rows = await db.query(
      'lane_counts',
      where: 'lane_id = ?',
      whereArgs: [now],
    );
    return (await _lanes(db, rows)).firstOrNull;
  });

  static Future<int?> _laneNow(DatabaseExecutor db, int id) async {
    final rows = await db.rawQuery(
      'SELECT f.lane_id FROM topics t JOIN filed f ON f.mail_id = t.mail_id '
      'WHERE t.id = ?',
      [id],
    );
    return rows.firstOrNull?['lane_id'] as int?;
  }

  static Future<List<MailLane>> _lanes(Database db, List<Row> rows) async {
    if (rows.isEmpty) return const [];
    final ids = [for (final row in rows) row['lane_id']! as int];
    final subjects = db.batch(), names = db.batch();
    for (final id in ids) {
      subjects.rawQuery(
        'SELECT m.subject FROM filed f JOIN mails m ON m.id = f.mail_id '
        'WHERE f.lane_id = ? AND f.state = ${FiledState.shown} '
        'ORDER BY f.received_at, f.mail_id LIMIT 1',
        [id],
      );
      names.rawQuery(
        // Its own name counts first, then those of the lanes that joined it.
        'SELECT t.name FROM filed f JOIN topics t ON t.mail_id = f.mail_id '
        'AND t.conversation_id = f.conversation_id WHERE f.lane_id = ? AND t.name IS NOT NULL ORDER BY t.id LIMIT 1',
        [id],
      );
    }
    Object? first(Object? found, String column) =>
        ((found! as List<Object?>).firstOrNull
            as Map<Object?, Object?>?)?[column];
    final subject = await subjects.commit(), name = await names.commit();
    return [
      for (final (i, row) in rows.indexed)
        MailLane(
          id: ids[i],
          conversationId: row['conversation_id']! as int,
          name: first(name[i], 'name') as String?,
          subject: first(subject[i], 'subject') as String? ?? '',
          count: row['mails']! as int,
          unread: row['unread']! as int,
          newest: timeOf(row['newest_at']! as int),
        ),
    ];
  }

  /// The newest mails of a conversation, or of one [lane] of it, also under a
  /// number that it had before it became part of another one, or those that
  /// are [older] or [newer] than one of them. The newest first in any case.
  Future<FiledPage> mails(
    int conversationId, {
    int? lane,
    MailCursor? older,
    MailCursor? newer,
    int limit = 50,
  }) => _read((db) async {
    if (older != null && newer != null) refuse();
    final count = limit.clamp(1, MailLimits.page);
    final now = lane == null ? null : await _laneNow(db, lane);
    if (lane != null && now == null) {
      return (mails: const <FiledMail>[], hasOlder: false, hasNewer: false);
    }
    final from = older ?? newer;
    final isBack = newer == null;
    final rows = await db.rawQuery(
      'SELECT mail_id, conversation_id, lane_id, received_at FROM filed '
      // The plus keeps SQLite from choosing the longer index.
      'WHERE ${lane == null ? '' : 'lane_id = ? AND +'}conversation_id = ? '
      'AND state = ${FiledState.shown} '
      '${from == null ? '' : 'AND (received_at, mail_id) ${isBack ? '<' : '>'} (?, ?) '}'
      'ORDER BY received_at ${isBack ? 'DESC' : 'ASC'}, '
      'mail_id ${isBack ? 'DESC' : 'ASC'} LIMIT ?',
      [
        ?now,
        conversationId,
        if (from != null) ...[from.time, from.id],
        count + 1,
      ],
    );
    final hasMore = rows.length > count;
    final some = rows.take(count);
    return (
      mails: await _filed(db, isBack ? some : some.toList().reversed),
      hasOlder: isBack ? hasMore : true,
      hasNewer: isBack ? older != null : hasMore,
    );
  });

  /// Where a mail stands, for a hit of the search or a notice. Of an own mail
  /// that is only a copy it is the one that is shown for it. Null if it is gone
  /// or in no conversation.
  Future<FiledMail?> mail(int mailId) => _read(
    (db) async => (await _filed(db, await _shownFor(db, mailId))).firstOrNull,
  );

  static Future<List<Row>> _shownFor(Database db, int mailId) async {
    final rows = await db.query(
      'filed',
      where: 'mail_id = ?',
      whereArgs: [mailId],
    );
    if (rows.isEmpty || rows.single['state'] == FiledState.hidden) {
      return const [];
    }
    if (rows.single['state'] == FiledState.shown) return rows;
    return db.rawQuery(
      'SELECT f.* FROM mails m JOIN filed own ON own.mail_id = m.id '
      'JOIN knots k ON k.ref = m.message_id AND k.kind = ${KnotKind.ownId} '
      'AND k.conversation_id = own.conversation_id '
      'JOIN filed f ON f.mail_id = k.mail_id AND f.state = ${FiledState.shown} '
      'JOIN mails s ON s.id = f.mail_id AND s.subject = m.subject '
      'AND s.from_address = m.from_address AND s.written_at IS m.written_at '
      'WHERE m.id = ?',
      [mailId],
    );
  }

  Future<List<FiledMail>> _filed(Database db, Iterable<Row> rows) async {
    if (rows.isEmpty) return const [];
    final ids = [for (final row in rows) row['mail_id']! as int];
    final list = idList(ids);
    final mails = await _mails(db, ids);
    final flags = <int, MailFlags>{};
    for (final row in await db.rawQuery(
      'SELECT p.mail_id, p.shown_flags FROM places p '
      'JOIN folders f ON f.id = p.folder_id '
      'WHERE p.mail_id $_in AND f.hides = 0',
      [list],
    )) {
      final id = row['mail_id']! as int;
      final one = MailFlags.fromBits(row['shown_flags']! as int);
      flags[id] = switch (flags[id]) {
        null => one,
        final other => bothFlags(other, one),
      };
    }
    final copies = <int, List<int>>{};
    for (final row in await db.rawQuery(
      'SELECT m.id, k.mail_id FROM mails m '
      'JOIN filed f ON f.mail_id = m.id AND f.is_own = 1 '
      'JOIN knots k ON k.ref = m.message_id AND k.kind = ${KnotKind.ownId} '
      'AND k.conversation_id = f.conversation_id AND k.mail_id <> m.id '
      'JOIN filed c ON c.mail_id = k.mail_id AND c.state = ${FiledState.copy} '
      'JOIN mails s ON s.id = k.mail_id AND s.subject = m.subject '
      'AND s.from_address = m.from_address AND s.written_at IS m.written_at '
      'WHERE m.id $_in',
      [list],
    )) {
      (copies[row['id']! as int] ??= []).add(row['mail_id']! as int);
    }
    final own = _own();
    final identities = Identities();
    return [
      for (final row in rows)
        if (mails[row['mail_id']] case final mail?)
          FiledMail(
            mail: mail,
            flags: flags[mail.id] ?? MailFlags.none,
            conversationId: row['conversation_id']! as int,
            laneId: row['lane_id']! as int,
            isOwn: _isOwn(mail, own, identities),
            copies: [...?copies[mail.id]]..sort(),
          ),
    ];
  }

  static bool _isOwn(StoredMail mail, Set<String> own, Identities identities) =>
      mail.verdict?.result != VerdictResult.failed &&
      switch (_authorOf(mail, identities)) {
        null => false,
        final author => own.contains(author),
      };

  static String? _authorOf(StoredMail mail, Identities identities) =>
      switch (mail.from) {
        null => null,
        final from => identities.of(from.address),
      };

  /// Everything that hangs together with a mail by Message-IDs, through all
  /// conversations: who wrote to several people is answered by each of them in
  /// another one.
  ///
  /// Anybody can name a Message-ID. So the thread goes on only through people
  /// who belong to it: those of [mailId], the user, and whomever one of them has
  /// written to. What others hang onto it is marked, and leads no further.
  Future<MailThread> thread(int mailId) => _read((db) async {
    final start = (await _filed(db, await _shownFor(db, mailId))).firstOrNull;
    if (start == null) refuse(RefusalReason.notFound);
    final identities = Identities();
    final own = _own();
    final people = {...own};

    /// Whether [mail] is from one of [people].
    bool isKnown(StoredMail mail) => switch (_authorOf(mail, identities)) {
      null => false,
      final author => people.contains(author),
    };
    void addPeople(StoredMail mail) {
      for (final person in [...mail.to, ...mail.cc]) {
        if (identities.of(person.address) case final one?) people.add(one);
      }
    }

    final found = <int, StoredMail>{};
    final refs = <String>{};
    var fresh = <String>{};
    Future<void> take(Iterable<StoredMail> mails) async {
      final list = [...mails];
      for (final mail in list) {
        found[mail.id] = mail;
        // An address that nobody has confirmed brings nobody in.
        if (mail.id == mailId ||
            mail.id == start.mail.id ||
            mail.verdict == null ||
            mail.verdict!.result == VerdictResult.verified) {
          addPeople(mail);
        }
      }
      for (final row in await db.rawQuery(
        'SELECT m.message_id, l.refs FROM mails m '
        'JOIN links l ON l.mail_id = m.id WHERE m.id $_in',
        [idList(list.map((mail) => mail.id))],
      )) {
        fresh.addAll([?row['message_id'] as String?, ...textsIn(row['refs'])]);
      }
      fresh.removeAll(refs);
    }

    if (_authorOf(start.mail, identities) case final author?) {
      people.add(author);
    }
    await take([start.mail]);
    var isCut = false;
    // All that name the IDs, but those that cannot be from [people] only where
    // it is certain: the author of a mail of a list stands in the mail alone.
    Future<List<StoredMail>> naming(
      Set<String> ids, {
      required int most,
    }) async {
      final rows = await db.rawQuery(
        'SELECT DISTINCT k.mail_id FROM json_each(?) j '
        'JOIN knots k ON k.ref = j.value '
        'JOIN conversations c ON c.id = k.conversation_id '
        'JOIN filed f ON f.mail_id = k.mail_id '
        'WHERE f.state = ${FiledState.shown} '
        "AND (c.kind = 'list' OR f.is_own <> 0 OR c.kind = 'person' "
        'AND c.key $_in) LIMIT ?',
        [
          jsonEncode([...ids]),
          jsonEncode([...people]),
          most,
        ],
      );
      final fresh = [
        for (final row in rows)
          if (row['mail_id'] case final int id when !found.containsKey(id)) id,
      ];
      return [...(await _mails(db, fresh)).values];
    }

    const enough = 5 * MailLimits.thread;
    while (true) {
      final before = people.length;
      final asked = fresh;
      refs.addAll(asked);
      fresh = {};
      final next = [
        for (final mail in await naming(asked, most: enough))
          if (isKnown(mail)) mail,
      ];
      final room = MailLimits.thread - found.length;
      if (next.length > room) isCut = true;
      await take(next.take(room));
      if (isCut) break;
      // Somebody new can have written long ago.
      if (people.length > before) fresh.addAll(refs);
      if (fresh.isEmpty) break;
    }
    final strangers = await db.rawQuery(
      'SELECT DISTINCT k.mail_id FROM json_each(?) j '
      'JOIN knots k ON k.ref = j.value JOIN filed f ON f.mail_id = k.mail_id '
      'WHERE f.state = ${FiledState.shown} AND NOT k.mail_id $_in '
      'ORDER BY k.mail_id DESC LIMIT ${MailLimits.strangers + 1}',
      [
        jsonEncode([...refs, ...fresh]),
        idList(found.keys),
      ],
    );
    if (strangers.length > MailLimits.strangers) isCut = true;
    final all = [
      ...found.keys,
      for (final row in strangers.take(MailLimits.strangers))
        row['mail_id']! as int,
    ];
    final rows = await db.rawQuery(
      'SELECT * FROM filed WHERE mail_id $_in ORDER BY received_at, mail_id',
      [idList(all)],
    );
    return MailThread([
      for (final filed in await _filed(db, rows))
        (filed: filed, isStranger: !found.containsKey(filed.mail.id)),
    ], isCut: isCut);
  });

  static final Set<String> _personal = personalDomainLines
      .trim()
      .split('\n')
      .toSet();

  /// Whether addresses there belong to people who have nothing to do with each
  /// other. Only a list, so it can miss one.
  @visibleForTesting
  static bool isPersonal(String domain) => _personal.contains(domain);

  /// What the user may want to see as one: several addresses at the domain of
  /// one owner. Never people of a provider of personal mail, nor those at the own
  /// domain, who are colleagues.
  Future<List<JoinSuggestion>> suggestions({int limit = 20}) => _read((
    db,
  ) async {
    final count = limit.clamp(1, MailLimits.page);
    final own = {for (final address in _own()) ?ownerOf(address)};
    List<int> numbers(Object? json) => [
      for (final id in jsonDecode(json! as String) as List<Object?>) id! as int,
    ]..sort();
    final domains = await db.rawQuery(
      'SELECT domain, count(*) AS n, max(id) AS last FROM conversations '
      'WHERE domain IS NOT NULL AND $_shows GROUP BY domain HAVING n > 1 '
      'ORDER BY last DESC',
    );
    final chosen = [
      for (final row in domains)
        if (row['domain'] case final String domain
            when !isPersonal(domain) && !own.contains(domain))
          domain,
    ].take(count);
    final result = <JoinSuggestion>[];
    for (final domain in chosen) {
      final rows = await db.rawQuery(
        // The latest ones, if a sender has made up a lot of them.
        'SELECT json_group_array(id) AS ids FROM (SELECT id '
        'FROM conversations WHERE domain = ? AND $_shows '
        'ORDER BY id DESC LIMIT ${MailLimits.page})',
        [domain],
      );
      result.add(JoinSuggestion(domain, numbers(rows.single['ids'])));
    }
    return result;
  });

  /// Gives a conversation a name, or takes it away again with null.
  Future<void> nameConversation(int id, String? name) =>
      _write((t, changes) async {
        final count = await t.update(
          'conversations',
          {'name': _nameOf(name)},
          where: 'id = ?',
          whereArgs: [id],
        );
        if (count == 0) refuse(RefusalReason.notFound);
        changes.conversations.add(id);
        if (name != null) return;
        // Only the name had kept it.
        await t.rawDelete(
          'DELETE FROM conversations WHERE id = ? AND NOT EXISTS '
          '(SELECT 1 FROM filed WHERE conversation_id = conversations.id)',
          [id],
        );
      });

  /// Gives a lane a name, or takes it away again with null.
  Future<void> nameLane(int id, String? name) => _write((t, changes) async {
    final lane = await _requireLane(t, id);
    // A number that is only lent would take the name away with it.
    final [own] = await t.rawQuery(
      'SELECT t.id FROM filed f CROSS JOIN topics t ON t.mail_id = f.mail_id '
      'AND t.conversation_id = f.conversation_id WHERE f.lane_id = ? '
      'ORDER BY t.id IN (SELECT topic_id FROM loans), t.id LIMIT 1',
      [lane.id],
    );
    await t.rawUpdate(
      // Also the names of lanes that have joined it, or they would show again.
      'UPDATE topics SET name = CASE id WHEN ?1 THEN ?2 END WHERE mail_id IN '
      '(SELECT mail_id FROM filed WHERE lane_id = ?3) AND conversation_id = ?4',
      [own['id'], _nameOf(name), lane.id, lane.conversationId],
    );
    changes.conversations.add(lane.conversationId);
  });

  static String? _nameOf(String? name) {
    if (name == null) return null;
    final clean = cleanName(name, longest: MailLimits.name);
    return clean.isEmpty ? refuse() : clean;
  }

  static Future<({int id, int conversationId, int mailId})> _requireLane(
    Transaction t,
    int id,
  ) async {
    final now = await _laneNow(t, id);
    if (now == null) refuse(RefusalReason.notFound);
    final [row] = await t.rawQuery(
      'SELECT f.conversation_id, t.mail_id FROM topics t '
      'JOIN filed f ON f.mail_id = t.mail_id WHERE t.id = ?',
      [now],
    );
    return (
      id: now,
      conversationId: row['conversation_id']! as int,
      mailId: row['mail_id']! as int,
    );
  }

  /// Joins two lanes of one conversation. They stay joined whatever comes later,
  /// until [separateLanes].
  Future<void> joinLanes(int id, int otherId) => _write((t, changes) async {
    final one = await _requireLane(t, id);
    final other = await _requireLane(t, otherId);
    if (one.conversationId != other.conversationId || one.id == other.id) {
      refuse();
    }
    await t.insert('joined', {'topic_id': one.id, 'other_id': other.id});
    await Filing(t, changes, _own()).joinLanes(one.id, other.id);
    changes.conversations.add(one.conversationId);
  });

  /// Takes back everything that the user has joined within a lane. What hangs
  /// together by Message-IDs stays together.
  Future<void> separateLanes(int id) => _write((t, changes) async {
    final lane = await _requireLane(t, id);
    await t.rawDelete(
      'DELETE FROM joined WHERE topic_id IN (SELECT t.id FROM topics t '
      'JOIN filed f ON f.mail_id = t.mail_id WHERE f.lane_id = ?1) '
      'AND other_id IN (SELECT t.id FROM topics t '
      'JOIN filed f ON f.mail_id = t.mail_id WHERE f.lane_id = ?1)',
      [lane.id],
    );
    await Filing(t, changes, _own()).divide(lane.id);
    changes.conversations.add(lane.conversationId);
  });

  /// Works all conversations and lanes out again from the stored mails. They
  /// keep their numbers. For the case that a rule has changed or something is
  /// wrong; nothing else happens meanwhile, half a minute with 100,000 mails.
  @internal
  Future<void> rebuildConversations() => _write((t, changes) async {
    await Filing(t, changes, _own()).rebuild();
  });
}
