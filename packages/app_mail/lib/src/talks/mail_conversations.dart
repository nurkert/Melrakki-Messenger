// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../store/mail_limits.dart';
import '../store/mail_mirror.dart';
import '../store/mail_rows.dart';
import '../store/mail_values.dart';
import 'company_names.dart';
import 'conversation_values.dart';
import 'filing.dart';
import 'filing_rules.dart';
import 'hidden_senders.dart';
import 'sender_names.dart';
import 'together.dart';

/// A row of a batch.
typedef _Said = Map<Object?, Object?>;

typedef BoxRead = Future<T> Function<T>(Future<T> Function(Database db) work);
typedef BoxWrite = Future<T> Function<T>(
  Future<T> Function(Transaction t, Changes changes) work,
);

/// The mails of one account as conversations with people and lists, each with
/// its threads as lanes. `Filing` keeps them right with every change.
///
/// Several addresses can be one conversation here, see `Together`. It has the
/// number of the oldest of them, and the numbers of the others lead to it.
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

  /// The conversations of the store that are one with the one asked for.
  static const _ofTalk =
      'IN (SELECT id FROM conversations WHERE talk_id = '
      '(SELECT talk_id FROM conversations WHERE id = ?))';

  /// Those that show a mail, the one with the newest first, or those [after] the
  /// last one of the page before.
  Future<ConversationPage> page({ConversationCursor? after, int limit = 50}) =>
      _read((db) async {
        final count = limit.clamp(1, MailLimits.page);
        final rows = await db.rawQuery(
          'SELECT c.*, n.mails, n.unread, n.newest_at, n.newest_id '
          'FROM talk_counts n JOIN conversations c ON c.id = n.talk_id '
          '${after == null ? '' : 'WHERE (n.newest_at, n.talk_id) < (?, ?) '}'
          'ORDER BY n.newest_at DESC, n.talk_id DESC LIMIT ?',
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

  /// The one with this number, or the one that it has become a part of. Null if
  /// it is gone.
  Future<MailConversation?> conversation(int id) => _read(
    (db) => _conversation(
      db,
      'c.id = (SELECT talk_id FROM conversations WHERE id = ?)',
      [id],
    ),
  );

  /// The one with this person, if there is one. For the search and whoever
  /// writes a mail.
  Future<MailConversation?> withPerson(String address) => _read(
    (db) async => switch (Identities().of(address)) {
      null => null,
      final identity => await _conversation(
        db,
        'c.id = (SELECT talk_id FROM conversations WHERE kind = ? AND key = ?)',
        [ConversationKind.person.name, identity],
      ),
    },
  );

  /// The mails that say they come from one of [addresses] and were found to be
  /// false, the newest first, and the conversation of the unclear senders in
  /// which they stand. Null without any. None of them is in the conversation
  /// with that person, so this is the only way from there to them.
  Future<({int conversationId, List<int> mails})?> falseFrom(
    Iterable<String> addresses,
  ) => _read((db) async {
    final identities = Identities();
    final wanted = {for (final address in addresses) ?identities.of(address)};
    final rows = await db.rawQuery(
      'SELECT f.mail_id, f.conversation_id, m.from_address FROM filed f '
      'JOIN conversations c ON c.id = f.conversation_id '
      'JOIN mails m ON m.id = f.mail_id '
      'WHERE c.kind = ? AND f.state = ${FiledState.shown} AND m.verdict = ? '
      'AND m.from_address IS NOT NULL '
      'ORDER BY m.received_at DESC, m.id DESC',
      [ConversationKind.unclear.name, VerdictResult.failed.name],
    );
    final found = [
      for (final row in rows)
        if (identities.of(row['from_address']! as String) case final from?
            when wanted.contains(from))
          row,
    ];
    return found.isEmpty
        ? null
        : (
            conversationId: found.first['conversation_id']! as int,
            mails: [for (final row in found) row['mail_id']! as int],
          );
  });

  static Future<MailConversation?> _conversation(
    Database db,
    String where,
    List<Object?> arguments,
  ) async => (await _conversations(
    db,
    await db.rawQuery(
      'SELECT c.*, n.mails, n.unread, n.newest_at, n.newest_id '
      'FROM conversations c '
      'LEFT JOIN talk_counts n ON n.talk_id = c.id '
      'WHERE $where',
      arguments,
    ),
  )).firstOrNull;

  /// So many of the newest mails are looked at for a name.
  static const _forName = 20;

  /// [rows] are those that stand for their groups.
  static Future<List<MailConversation>> _conversations(
    Database db,
    List<Row> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final newest = await _mails(db, [
      for (final row in rows)
        if (row['newest_id'] case final int id) id,
    ]);
    final members = <int, List<Row>>{};
    for (final row in await db.rawQuery(
      'SELECT id, talk_id, kind, key, name, EXISTS (SELECT 1 '
      'FROM conversation_counts WHERE conversation_id = id) AS shows '
      'FROM conversations WHERE talk_id $_in',
      [idList(rows.map((row) => row['id']! as int))],
    )) {
      (members[row['talk_id']! as int] ??= []).add(row);
    }
    final lookups = db.batch();
    for (final row in rows) {
      lookups.rawQuery(
        // Of each address the newest ones, or the longest would be read whole.
        'SELECT f.is_own, f.received_at, f.mail_id, m.from_name, '
        'm.from_address, m.verdict, l.list_name, m.to_people, m.cc_people '
        'FROM conversations c JOIN filed f ON f.mail_id IN '
        '(SELECT mail_id FROM filed WHERE conversation_id = c.id '
        'AND state = ${FiledState.shown} '
        'ORDER BY received_at DESC, mail_id DESC LIMIT $_forName) '
        'JOIN mails m ON m.id = f.mail_id JOIN links l ON l.mail_id = f.mail_id '
        'WHERE c.talk_id = ?',
        [row['id']],
      );
    }
    final named = await lookups.commit();
    final identities = Identities();
    final people = {
      for (final MapEntry(key: id, value: some) in members.entries)
        id: {
          for (final one in some)
            if (one['kind'] == ConversationKind.person.name)
              one['key']! as String,
        },
    };
    final addresses = await _addressesOf(db, people, identities);
    return [
      for (final (i, row) in rows.indexed)
        // A step between two of these questions can have joined it with others.
        // Whoever listens hears of that and asks again.
        if (members[row['id']] case final some?)
          _conversationOf(
            row,
            // The oldest first, as it stands for all.
            some..sort((a, b) => (a['id']! as int).compareTo(b['id']! as int)),
            [for (final one in named[i]! as List<Object?>) one! as _Said]
              ..sort(_byTime),
            people[row['id']]!,
            addresses[row['id']],
            newest[row['newest_id']],
            identities,
          ),
    ];
  }

  static int _byTime(_Said a, _Said b) {
    final byTime = (b['received_at']! as int).compareTo(
      a['received_at']! as int,
    );
    return byTime != 0
        ? byTime
        : (b['mail_id']! as int).compareTo(a['mail_id']! as int);
  }

  static MailConversation _conversationOf(
    Row row,
    List<Row> members,
    List<_Said> mails,
    Set<String> people,
    String? address,
    StoredMail? newest,
    Identities identities,
  ) {
    // With a person in it, one can write there.
    final kind = people.isNotEmpty
        ? ConversationKind.person
        : ConversationKind.values.byName(row['kind']! as String);
    final first = people.isEmpty
        ? row
        : members.firstWhere(
            (one) => one['kind'] == ConversationKind.person.name,
          );
    return MailConversation(
      id: row['id']! as int,
      kind: kind,
      key: first['key']! as String,
      addresses: [
        for (final one in members)
          if (one['key'] case final String key
              when key.isNotEmpty && one['shows'] == 1)
            key,
      ],
      address: address ?? '',
      name: [for (final one in members) ?one['name'] as String?].firstOrNull,
      claimedNames: _namesIn(kind, people, mails, identities),
      count: row['mails'] as int? ?? 0,
      unread: row['unread'] as int? ?? 0,
      newest: newest,
    );
  }

  /// How to write to each group of [people], by the number of the group, see
  /// [MailConversation.address]. Of mails that came in the same moment none is
  /// the newest, so the letters decide, and the order in which this device has
  /// got them does not matter.
  static Future<Map<int, String>> _addressesOf(
    Database db,
    Map<int, Set<String>> people,
    Identities identities,
  ) async {
    final result = <int, String>{};
    for (final isOwn in [0, 1, 2]) {
      final ids = [
        for (final MapEntry(key: id, value: some) in people.entries)
          if (some.isNotEmpty && !result.containsKey(id)) id,
      ];
      if (ids.isEmpty) break;
      final lookups = db.batch();
      for (final id in ids) {
        lookups.rawQuery(
          // Of each address the time of its newest one.
          'SELECT m.from_address, m.to_people, m.cc_people, f.received_at '
          'FROM conversations c JOIN filed f ON f.conversation_id = c.id '
          'AND f.state = ${FiledState.shown} AND f.is_own = ?2 '
          'AND f.received_at = (SELECT max(received_at) FROM filed '
          'WHERE state = ${FiledState.shown} AND conversation_id = c.id '
          'AND is_own = ?2) JOIN mails m ON m.id = f.mail_id '
          "WHERE c.talk_id = ?1 AND c.kind = 'person'",
          [id, isOwn],
        );
      }
      for (final (i, found) in (await lookups.commit()).indexed) {
        final rows = (found! as List<Object?>).cast<_Said>();
        final latest = rows.fold(
          -1,
          (latest, row) => max(latest, row['received_at']! as int),
        );
        final written = [
          for (final row in rows)
            if (row['received_at'] == latest)
              if (isOwn == 0)
                row['from_address']! as String
              else
                for (final person in peopleIn(
                  row['to_people'],
                ).followedBy(peopleIn(row['cc_people'])))
                  if (people[ids[i]]!.contains(identities.of(person.address)))
                    person.address,
        ]..sort();
        if (written.firstOrNull case final first?) result[ids[i]] = first;
      }
    }
    return {
      for (final MapEntry(key: id, value: some) in people.entries)
        if (some.isNotEmpty) id: result[id] ?? some.first,
    };
  }

  /// The shortest of the names that are used again and again, in a quarter of
  /// [said] at least. Null if there is none: then the newest counts.
  static String? _usualOf(List<String> said) {
    final uses = <String, int>{};
    for (final name in said) {
      uses.update(shortCompanyName(name), (n) => n + 1, ifAbsent: () => 1);
    }
    final usual = [
      for (final MapEntry(key: name, value: count) in uses.entries)
        if (count > 1 && count * 4 >= said.length) name,
    ];
    if (usual.isEmpty) return null;
    return usual.reduce((a, b) {
      if (a.length != b.length) return a.length < b.length ? a : b;
      return a.compareTo(b) <= 0 ? a : b;
    });
  }

  static List<String> _namesIn(
    ConversationKind kind,
    Set<String> people,
    List<_Said> mails,
    Identities identities,
  ) {
    final names = <String>{};
    final ofOthers = [
      for (final mail in mails)
        if (mail['is_own'] == 0) mail,
    ];
    switch (kind) {
      case ConversationKind.list:
        names.addAll([
          for (final mail in mails) ?realListName(mail['list_name']! as String),
        ]);
      case ConversationKind.person:
        // Whoever could be somebody else does not name it, if there is another.
        for (final isDoubted in [false, true]) {
          final said = [
            for (final mail in ofOthers)
              if ((mail['verdict'] == VerdictResult.unverified.name) ==
                  isDoubted)
                ?realName(mail['from_name'] as String? ?? ''),
          ];
          names.addAll([?_usualOf(said), ...said]);
        }
        if (names.isEmpty && mails.isNotEmpty) {
          // What the user has written there last.
          final newest = mails.first;
          for (final column in ['to_people', 'cc_people']) {
            for (final person in peopleIn(newest[column])) {
              if (people.contains(identities.of(person.address))) {
                names.addAll([?realName(person.name)]);
              }
            }
          }
        }
      case ConversationKind.self || ConversationKind.unclear:
        break;
    }
    return List.unmodifiable(names);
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
    final rows = await _ofEach(
      db,
      conversationId,
      (member) => (
        'SELECT * FROM lane_counts WHERE conversation_id = ? '
            '${after == null ? '' : 'AND (newest_at, lane_id) < (?, ?) '}'
            'ORDER BY newest_at DESC, lane_id DESC LIMIT ?',
        [
          member,
          if (after != null) ...[after.time, after.id],
          count + 1,
        ],
      ),
      (row) => (row['newest_at']! as int, row['lane_id']! as int),
      count + 1,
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

  /// The first [most] rows of all conversations that are one with [id], the
  /// newest first or with [isBack] false the oldest. Each of them is asked for so
  /// many, by an index, and not for all that it has.
  static Future<List<Row>> _ofEach(
    Database db,
    int id,
    (String, List<Object?>) Function(int member) ask,
    (int, int) Function(Row row) place,
    int most, {
    bool isBack = true,
  }) async {
    final lookups = db.batch();
    for (final row in await db.rawQuery(
      'SELECT id FROM conversations WHERE id $_ofTalk',
      [id],
    )) {
      final (sql, arguments) = ask(row['id']! as int);
      lookups.rawQuery(sql, arguments);
    }
    final found = [
      for (final rows in await lookups.commit())
        ...(rows! as List<Object?>).cast<Row>(),
    ];
    found.sort((a, b) {
      final ((aTime, aId), (bTime, bId)) = (place(a), place(b));
      final order = aTime != bTime
          ? aTime.compareTo(bTime)
          : aId.compareTo(bId);
      return isBack ? -order : order;
    });
    return found.take(most).toList();
  }

  /// The number that stands for the group of each of [ids].
  static Future<Map<Object?, int>> _talksOf(
    DatabaseExecutor db,
    Iterable<int> ids,
  ) async => {
    for (final row in await db.rawQuery(
      'SELECT id, talk_id FROM conversations WHERE id $_in',
      [idList(ids.toSet())],
    ))
      row['id']: row['talk_id']! as int,
  };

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
    final talks = await _talksOf(
      db,
      rows.map((row) => row['conversation_id']! as int),
    );
    return [
      for (final (i, row) in rows.indexed)
        MailLane(
          id: ids[i],
          conversationId:
              talks[row['conversation_id']] ?? row['conversation_id']! as int,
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
    const columns = 'mail_id, conversation_id, lane_id, received_at';
    final rest =
        'AND state = ${FiledState.shown} '
        '${from == null ? '' : 'AND (received_at, mail_id) ${isBack ? '<' : '>'} (?, ?) '}'
        'ORDER BY received_at ${isBack ? 'DESC' : 'ASC'}, '
        'mail_id ${isBack ? 'DESC' : 'ASC'} LIMIT ?';
    final arguments = [
      if (from != null) ...[from.time, from.id],
      count + 1,
    ];
    final rows = now != null
        // The plus keeps SQLite from choosing the longer index.
        ? await db.rawQuery(
            'SELECT $columns FROM filed '
            'WHERE lane_id = ? AND +conversation_id $_ofTalk $rest',
            [now, conversationId, ...arguments],
          )
        : await _ofEach(
            db,
            conversationId,
            (member) => (
              'SELECT $columns FROM filed WHERE conversation_id = ? $rest',
              [member, ...arguments],
            ),
            (row) => (row['received_at']! as int, row['mail_id']! as int),
            count + 1,
            isBack: isBack,
          );
    final hasMore = rows.length > count;
    final some = rows.take(count);
    return (
      mails: await _filed(db, isBack ? some : some.toList().reversed),
      hasOlder: isBack ? hasMore : true,
      hasNewer: isBack ? older != null : hasMore,
    );
  });

  /// The same for whoever does something with every mail of a conversation: no
  /// more of each than that needs, the newest first, and those that are [older]
  /// than one of them. Less than [limit] are the last ones.
  ///
  /// With [isUnread] only those that the user has not read, also not a moment ago:
  /// a mark that waits counts before it shows.
  Future<List<BriefMail>> brief(
    int conversationId, {
    MailCursor? older,
    bool isUnread = false,
    int limit = 1000,
  }) => _read((db) async {
    final rows = await _ofEach(
      db,
      conversationId,
      (member) => (
        'SELECT f.mail_id, f.received_at, f.is_own, m.from_address, '
            'm.from_name, m.verdict FROM filed f JOIN mails m ON m.id = f.mail_id '
            'WHERE f.conversation_id = ? AND f.state = ${FiledState.shown} '
            '${isUnread ? 'AND f.is_unread = 1 AND coalesce((SELECT e.add_flags & ?2 '
                      "FROM entries e WHERE e.mail_id = f.mail_id AND e.state <> 'failed' "
                      "AND e.kind = '${EntryKind.flags}' "
                      'AND (e.add_flags | e.remove_flags) & ?2 <> 0 '
                      'ORDER BY e.id DESC LIMIT 1), 0) = 0 ' : ''}'
            '${older == null ? '' : 'AND (f.received_at, f.mail_id) < (?, ?) '}'
            'ORDER BY f.received_at DESC, f.mail_id DESC LIMIT ?',
        [
          member,
          if (isUnread) MailFlags.seen.bits,
          if (older != null) ...[older.time, older.id],
          limit,
        ],
      ),
      (row) => (row['received_at']! as int, row['mail_id']! as int),
      limit,
    );
    final copies = await _copiesOf(db, [
      for (final row in rows)
        if (row['is_own'] != 0) row['mail_id']! as int,
    ]);
    final own = _own();
    final identities = Identities();
    return [
      for (final row in rows)
        (
          cursor: (
            time: row['received_at']! as int,
            id: row['mail_id']! as int,
          ),
          from: switch (row['from_address']) {
            final String address => MailAddress.of(
              address,
              row['from_name'] as String? ?? '',
            ),
            _ => null,
          },
          isOwn:
              row['verdict'] != VerdictResult.failed.name &&
              own.contains(identities.of(row['from_address'] as String? ?? '')),
          copies: copies[row['mail_id']] ?? const [],
        ),
    ];
  });

  /// Where a mail stands, for a hit of the search or a notice. Of an own mail
  /// that is only a copy it is the one that is shown for it. Null if it is gone
  /// or in no conversation.
  Future<FiledMail?> mail(int mailId) => _read(
    (db) async => (await _filed(db, await _shownFor(db, mailId))).firstOrNull,
  );

  /// The newest mail of a conversation that is not from the user. Null without
  /// any.
  Future<FiledMail?> received(int conversationId) => _read(
    (db) async => (await _filed(
      db,
      await db.rawQuery(
        'SELECT * FROM filed WHERE conversation_id $_ofTalk '
        'AND state = ${FiledState.shown} AND is_own = 0 '
        'ORDER BY received_at DESC, mail_id DESC LIMIT 1',
        [conversationId],
      ),
    )).firstOrNull,
  );

  /// The newest mail of a conversation that calls itself [messageId]. Null
  /// without any. Anybody can write such a name into a mail.
  Future<FiledMail?> calling(int conversationId, String messageId) => _read(
    (db) async => (await _filed(
      db,
      await db.rawQuery(
        'SELECT f.* FROM knots k JOIN filed f ON f.mail_id = k.mail_id '
        'JOIN mails m ON m.id = f.mail_id AND m.message_id = k.ref '
        'WHERE k.ref = ? AND f.state = ${FiledState.shown} '
        'AND f.conversation_id $_ofTalk ORDER BY f.mail_id DESC LIMIT 1',
        [messageId, conversationId],
      ),
    )).firstOrNull,
  );

  /// How many mails the conversation [id] shows from the newest one to [mailId].
  /// Null if it does not show that one.
  Future<int?> countTo(int id, int mailId) => _read((db) async {
    final [row] = await db.rawQuery(
      'SELECT count(*) AS n, '
      'sum(f.mail_id = m.mail_id AND f.state = ${FiledState.shown}) AS here '
      'FROM filed m JOIN filed f '
      'ON (f.received_at, f.mail_id) >= (m.received_at, m.mail_id) '
      'JOIN conversations c ON c.id = f.conversation_id '
      'WHERE m.mail_id = ? AND f.state = ${FiledState.shown} AND c.talk_id = ?',
      [mailId, id],
    );
    return row['here'] == 1 ? row['n']! as int : null;
  });

  /// When the oldest mail came that the conversation [id] shows.
  Future<DateTime?> oldestIn(int id) => _read((db) async {
    final [row] = await db.rawQuery(
      'SELECT min(f.received_at) AS oldest FROM filed f '
      'JOIN conversations c ON c.id = f.conversation_id '
      'WHERE c.talk_id = ? AND f.state = ${FiledState.shown}',
      [id],
    );
    return switch (row['oldest']) {
      final int millis => timeOf(millis),
      _ => null,
    };
  });

  /// Those of [mailIds] that are shown in a conversation themselves, by their
  /// numbers.
  Future<Map<int, FiledMail>> mailsWith(Iterable<int> mailIds) => _read(
    (db) async => {
      for (final filed in await _filed(
        db,
        await db.rawQuery(
          'SELECT * FROM filed WHERE state = ${FiledState.shown} '
          'AND mail_id $_in',
          [idList(mailIds)],
        ),
      ))
        filed.mail.id: filed,
    },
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
    final copies = await _copiesOf(db, ids);
    final own = _own();
    final identities = Identities();
    final talks = await _talksOf(
      db,
      rows.map((row) => row['conversation_id']! as int),
    );
    return [
      for (final row in rows)
        if (mails[row['mail_id']] case final mail?)
          FiledMail(
            mail: mail,
            flags: flags[mail.id] ?? MailFlags.none,
            conversationId:
                talks[row['conversation_id']] ?? row['conversation_id']! as int,
            laneId: row['lane_id']! as int,
            isOwn: _isOwn(mail, own, identities),
            copies: copies[mail.id] ?? const [],
          ),
    ];
  }

  /// Further copies of those of [ids] that are own mails, see [FiledMail.copies].
  static Future<Map<int, List<int>>> _copiesOf(
    Database db,
    List<int> ids,
  ) async {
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
      [idList(ids)],
    )) {
      (copies[row['id']! as int] ??= []).add(row['mail_id']! as int);
    }
    for (final one in copies.values) {
      one.sort();
    }
    return copies;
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

  /// Whom the user may want to join with [id], in two groups: those that are
  /// probably the same, and all others. In each the newest first. With [query]
  /// only those with it in their name or an address.
  ///
  /// Likely are those with a domain of the same owner, those with the same name,
  /// and houses that are called the same. That only sorts: anybody can take a name, so it has to be the user who
  /// joins them.
  Future<({List<MailConversation> likely, List<MailConversation> others})>
  candidates(int id, {String query = '', int limit = 50}) => _read((db) async {
    final count = limit.clamp(1, MailLimits.page);
    final houses = <String>{}, callers = <String>{}, likeness = <String>{};
    for (final row in await db.rawQuery(
      'SELECT id, kind, key, caller, bond FROM conversations WHERE id $_ofTalk',
      [id],
    )) {
      if (houseOf(row['key']! as String) case final house?) houses.add(house);
      if (row['caller'] case final String caller when caller != houseCaller) {
        callers.add(caller);
      }
      likeness.addAll(Together.likenessesOf([row]).values.firstOrNull ?? {});
    }
    final alike = <int>{
      for (final row in await db.rawQuery(
        'SELECT id, talk_id, kind, key, caller, bond, domain '
        "FROM conversations WHERE kind = 'person'",
      ))
        if (houses.contains(row['domain']) ||
            callers.contains(row['caller']) ||
            Together.likenessesOf([row])[row['id']]!.any(likeness.contains))
          row['talk_id']! as int,
    };
    final words = foldName(query);
    final pattern =
        '%${words.replaceAllMapped(RegExp(r'[\\%_]'), (sign) => '\\${sign[0]}')}%';
    Future<List<MailConversation>> find(
      String where,
      List<Object?> of,
    ) async => _conversations(
      db,
      await db.rawQuery(
        'SELECT c.*, n.mails, n.unread, n.newest_at, n.newest_id '
        'FROM talk_counts n JOIN conversations c ON c.id = n.talk_id '
        "WHERE c.kind IN ('person', 'list') AND n.talk_id NOT IN "
        '(SELECT talk_id FROM conversations WHERE id = ?) '
        '${words.isEmpty ? '' : 'AND EXISTS '
                  '(SELECT 1 FROM conversations o WHERE o.talk_id = n.talk_id '
                  "AND (o.key LIKE ? ESCAPE '\\' OR o.name LIKE ? ESCAPE '\\' "
                  "OR o.caller LIKE ? ESCAPE '\\')) "}'
        'AND n.talk_id $where '
        'ORDER BY n.newest_at DESC, n.talk_id DESC LIMIT $count',
        [
          id,
          if (words.isNotEmpty) ...[pattern, pattern, pattern],
          ...of,
        ],
      ),
    );
    return (
      likely: await find(_in, [idList(alike)]),
      others: await find('NOT $_in', [idList(alike)]),
    );
  });

  /// Makes one of several conversations. It stays so, and whoever is like one of
  /// them comes along, until [separate]. With [name] the user calls it so.
  Future<HandsBefore> join(Iterable<int> ids, {String? name}) => _write(
    (t, changes) => Together(t, changes, _own()).join(ids, name: _nameOf(name)),
  );

  /// The user calls it so, or with null not by a name of his own any more. Can be
  /// undone with [restore].
  Future<HandsBefore> rename(int id, String? name) => _write(
    (t, changes) => Together(t, changes, _own()).rename(id, _nameOf(name)),
  );

  /// Groups that could be one, each with what makes them alike. The largest
  /// first, and in each the one with the newest mail.
  Future<List<({Set<String> likeness, List<MailConversation> talks})>>
  alike() => _read((db) async {
    final found = await Together.alike(db);
    final all = {
      for (final one in await _conversations(
        db,
        await db.rawQuery(
          'SELECT c.*, n.mails, n.unread, n.newest_at, n.newest_id '
          'FROM talk_counts n JOIN conversations c ON c.id = n.talk_id '
          'WHERE n.talk_id $_in',
          [idList(found.expand((group) => group.talks))],
        ),
      ))
        one.id: one,
    };
    return [
      for (final (:likeness, :talks) in found)
        (
          likeness: likeness,
          talks: [for (final id in talks) ?all[id]]
            ..sort((a, b) => b.newest!.received.compareTo(a.newest!.received)),
        ),
    ];
  });

  /// Groups are not proposed by [likeness] again.
  Future<HandsBefore> keepApart(Set<String> likeness) =>
      _write((t, changes) => Together(t, changes, _own()).keepApart(likeness));

  /// Takes back what the user has joined. If nothing was, what the rule has
  /// joined parts, and stays so.
  Future<HandsBefore> separate(int id) =>
      _write((t, changes) => Together(t, changes, _own()).part(id));

  /// Takes the address [key] out of a group. It stands alone then.
  Future<HandsBefore> separateOne(int id, String key) =>
      _write((t, changes) => Together(t, changes, _own()).leave(id, key));

  /// Undoes [join], [separate], [separateOne], [rename] or [keepApart].
  Future<void> restore(HandsBefore before) =>
      _write((t, changes) => Together(t, changes, _own()).restore(before));

  /// Gives a conversation a name, or takes it away again with null.
  Future<void> nameConversation(int id, String? name) =>
      _write((t, changes) async {
        final count = await t.rawUpdate(
          // Also the names of those that have joined it, or they would show.
          'UPDATE conversations SET name = CASE WHEN id = talk_id THEN ? END '
          'WHERE id $_ofTalk',
          [_nameOf(name), id],
        );
        if (count == 0) refuse(RefusalReason.notFound);
        changes.conversations.add(id);
        if (name != null) return;
        // Only the name had kept it.
        await t.rawDelete(
          'DELETE FROM conversations WHERE id = ? AND side IS NULL '
          'AND id NOT IN (SELECT conversation_id FROM kept) AND NOT EXISTS '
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
