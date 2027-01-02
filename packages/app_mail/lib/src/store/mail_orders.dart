// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../content/head_reader.dart' show personOf;
import '../content/mail_head.dart' show MailDomain;
import '../orders/order_cards.dart';
import '../orders/order_limits.dart';
import '../talks/filing_rules.dart';
import '../talks/mail_conversations.dart' show BoxRead, BoxWrite;
import 'mail_limits.dart' show timeOf;
import 'mail_rows.dart';
import 'mail_values.dart';

/// The same row, or that there was none.
typedef _Before = ({String table, Map<String, Object?> key, Row? row});

/// What the store knows about orders in one account: what its mails say about
/// them, the rules of the user, and what the user has done by hand. Cards are
/// not among it, see `orderCards`.
///
/// All methods throw only [AccountException].
final class MailOrders {
  /// Only for `MailBox`.
  @internal
  const MailOrders(this._accountId, this._read, this._write, this._own);

  final String _accountId;
  final BoxRead _read;
  final BoxWrite _write;
  final Set<String> Function() _own;

  static const _in = 'IN (SELECT value FROM json_each(?))';

  /// The domain of an address as rules compare it.
  static String? domainOf(String? address) => address == null
      ? null
      : personOf('', address).domain.ascii?.toLowerCase();

  /// Whether one owner stands behind all addresses at [domain], and another one
  /// than the user: only then can a rule hold for it.
  bool takesRule(String domain) {
    final owner = ownerOf('x@$domain');
    return owner != null &&
        MailOrders.domainOf('x@$domain') == domain &&
        !isPersonalDomain(owner) &&
        !isPersonalDomain(domain) &&
        !_own().any((address) => ownerOf(address) == owner);
  }

  /// The row that goes with what reading a mail has shown.
  @internal
  static Future<void> note(Transaction t, int mailId, List<OrderFacts> facts) =>
      t.insert('order_facts', {
        'mail_id': mailId,
        'facts': facts.isEmpty ? null : jsonEncode(factsJson(facts)),
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The same for a mail that was read before anybody looked for orders.
  Future<void> noteOlder(int mailId, List<OrderFacts> facts) =>
      _write((t, _) async {
        final rows = await t.query(
          'mails',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [mailId],
        );
        if (rows.isNotEmpty) await note(t, mailId, facts);
      });

  /// Mails of a conversation that were read before that, the newest first.
  Future<List<int>> notLookedAt(int talkId, {int limit = 200}) => _read(
    (db) async => [
      for (final row in await db.rawQuery(
        'SELECT m.id ${_shown('= ?')} '
        "AND m.attachments IS NOT NULL AND m.verdict = 'verified' "
        'AND NOT EXISTS (SELECT 1 FROM order_facts WHERE mail_id = m.id) '
        'ORDER BY m.received_at DESC LIMIT ?',
        [talkId, limit],
      ))
        row['id']! as int,
    ],
  );

  /// What others have written and a conversation with them shows.
  static String _shown(String talk) =>
      'FROM filed f JOIN conversations c ON c.id = f.conversation_id '
      'JOIN mails m ON m.id = f.mail_id '
      "WHERE c.talk_id $talk AND c.kind = '${ConversationKind.person.name}' "
      'AND f.state = ${FiledState.shown} AND f.is_own = 0 AND m.was_sent = 0';

  /// The number that the list shows for the conversation [id]. Null if it is gone
  /// or is not with one sender.
  Future<int?> talkOf(int id) => _read((db) async {
    final rows = await db.query(
      'conversations',
      columns: ['talk_id'],
      where: 'id = ? AND kind = ?',
      whereArgs: [id, ConversationKind.person.name],
    );
    return rows.firstOrNull?['talk_id'] as int?;
  });

  /// The newest mails of the conversation [talkId], which has to be one of
  /// [talkOf].
  Future<Map<int, int>> idsIn(int talkId) => _ids(_shown('= ?'), [talkId]);

  /// The newest mails that were confirmed and may come from [domain], in all
  /// conversations.
  Future<Map<int, int>> idsFrom(String domain) {
    final names = {domain, MailDomain.of(domain).unicode ?? domain};
    return _ids(
      "${_shown('IS NOT NULL')} AND m.verdict = 'verified' AND (${[for (final _ in names) 'substr(lower(m.from_address), ?) = ?'].join(' OR ')})",
      [
        for (final name in names) ...[-name.length - 1, '@$name'],
      ],
    );
  }

  /// Each with its conversation, in one piece: a row for each would take longer to
  /// hand over than to find.
  Future<Map<int, int>> _ids(String from, List<Object?> values) =>
      _read((db) async {
        final [row] = await db.rawQuery(
          'SELECT json_group_object(id, talk_id) AS ids FROM (SELECT m.id, '
          'c.talk_id $from '
          'ORDER BY m.received_at DESC, m.id DESC LIMIT ${OrderLimits.mails})',
          values,
        );
        return {
          for (final MapEntry(:key, :value) in (jsonDecode(
            row['ids']! as String,
          ) as Map<String, Object?>).entries)
            int.parse(key): value! as int,
        };
      });

  /// Those of [ids] that a conversation shows. Only what an order needs of them.
  Future<List<OrderSource>> mails(
    Iterable<int> ids,
    Map<String, String?> domains,
  ) => _read((db) async {
    final list = idList(ids);
    final rows = await db.rawQuery(
      'SELECT m.id, m.received_at, m.message_id, m.from_address, m.subject, '
      'm.verdict, o.facts ${_shown('IS NOT NULL').replaceFirst('WHERE', 'LEFT JOIN order_facts o ON o.mail_id = m.id WHERE')} '
      'AND m.id $_in',
      [list],
    );
    final hands = <int, Map<OrderKey, OrderHand>>{};
    for (final row in await db.rawQuery(
      'SELECT * FROM order_hands WHERE mail_id $_in',
      [list],
    )) {
      final hand = OrderHand.values.asNameMap()[row['hand']];
      if (hand == null) continue;
      (hands[row['mail_id']! as int] ??= {})[(
            domain: row['domain']! as String,
            key: row['number']! as String,
          )] =
          hand;
    }
    return [
      for (final row in rows)
        OrderSource(
          mailId: row['id']! as int,
          domain: switch (row['from_address']) {
            final String address => domains.putIfAbsent(
              address,
              () => domainOf(address),
            ),
            _ => null,
          },
          subject: row['subject']! as String,
          received: timeOf(row['received_at']! as int),
          mark: switch (row['verdict']) {
            null => SenderMark.notChecked,
            'verified' => SenderMark.none,
            'failed' => SenderMark.isFalse,
            _ => SenderMark.notConfirmed,
          },
          isConfirmed: row['verdict'] == VerdictResult.verified.name,
          facts: factsIn(row['facts'] as String?),
          hands: hands[row['id']] ?? const {},
          messageId: row['message_id'] as String?,
        ),
    ];
  });

  // Rules

  Future<List<OrderRule>> rules() => _read(
    (db) async => [
      for (final row in await db.query('order_rules', orderBy: 'domain'))
        OrderRule(
          accountId: _accountId,
          domain: row['domain']! as String,
          readsData: row['reads_data'] == 1,
          words: textsIn(row['words']),
          pattern: row['pattern'] as String?,
          isOn: row['is_on'] == 1,
        ),
    ],
  );

  Future<Set<String>> declined() => _read(
    (db) async => {
      for (final row in await db.query('order_declined'))
        row['domain']! as String,
    },
  );

  /// Each of these returns what gives everything back, see [restore].
  Future<OrdersBefore> saveRule(OrderRule rule) => _change([
    (
      table: 'order_rules',
      key: {'domain': rule.domain},
      row: {
        'domain': rule.domain,
        'reads_data': rule.readsData ? 1 : 0,
        'words': jsonEncode(rule.words),
        'pattern': rule.pattern,
        'is_on': rule.isOn ? 1 : 0,
      },
    ),
  ]);

  Future<OrdersBefore> removeRule(String domain) => _change([
    (table: 'order_rules', key: {'domain': domain}, row: null),
  ]);

  Future<OrdersBefore> decline(String domain) => _change([
    (table: 'order_declined', key: {'domain': domain}, row: {'domain': domain}),
  ]);

  Future<OrdersBefore> allow(String domain) => _change([
    (table: 'order_declined', key: {'domain': domain}, row: null),
  ]);

  /// Forgets that the user has taken [order] apart, and nothing else of what he
  /// has done with these mails.
  Future<OrdersBefore> putTogether(Iterable<int> mails, OrderKey order) async {
    final rows = await _read(
      (db) => db.query(
        'order_hands',
        columns: ['mail_id'],
        where: 'domain = ? AND number = ? AND hand = ? AND mail_id $_in',
        whereArgs: [
          order.domain,
          order.key,
          OrderHand.apart.name,
          idList(mails),
        ],
      ),
    );
    return _change([
      for (final row in rows)
        (
          table: 'order_hands',
          key: {
            'mail_id': row['mail_id'],
            'domain': order.domain,
            'number': order.key,
          },
          row: null,
        ),
    ]);
  }

  Future<OrdersBefore> setHand(
    Iterable<int> mails,
    OrderKey order,
    OrderHand hand,
  ) => _change([
    for (final id in mails)
      (
        table: 'order_hands',
        key: {'mail_id': id, 'domain': order.domain, 'number': order.key},
        row: {
          'mail_id': id,
          'domain': order.domain,
          'number': order.key,
          'hand': hand.name,
        },
      ),
  ]);

  /// Gives back what was there, as far as its mails still are.
  Future<void> restore(OrdersBefore before) => _change(before._rows);

  Future<OrdersBefore> _change(List<_Before> rows) => _write((t, _) async {
    final before = <_Before>[];
    for (final (:table, :key, :row) in rows) {
      final where = [for (final name in key.keys) '$name = ?'].join(' AND ');
      final values = [...key.values];
      final old = await t.query(table, where: where, whereArgs: values);
      before.add((
        table: table,
        key: key,
        row: old.isEmpty ? null : {...old.single},
      ));
      await t.delete(table, where: where, whereArgs: values);
      if (row == null) continue;
      if (row['mail_id'] case final int mail) {
        final here = await t.query(
          'mails',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [mail],
        );
        if (here.isEmpty) continue;
      }
      await t.insert(table, row);
    }
    return OrdersBefore._(before);
  });

  /// For a workplace device: whatever names a domain goes with its last mail.
  @internal
  static Future<void> removeEmptyForGood(Transaction t) async {
    final domains = {
      for (final row in await t.rawQuery(
        'SELECT DISTINCT from_address FROM mails '
        'WHERE from_address IS NOT NULL',
      ))
        ?domainOf(row['from_address']! as String),
    };
    for (final table in ['order_rules', 'order_declined']) {
      await t.rawDelete('DELETE FROM $table WHERE NOT domain $_in', [
        jsonEncode([...domains]),
      ]);
    }
  }
}

/// What was stored before a change, and nothing else of the account.
final class OrdersBefore {
  const OrdersBefore._(this._rows);

  final List<_Before> _rows;

  /// The mails that the change was about.
  Iterable<int> get mails => [
    for (final (table: _, :key, row: _) in _rows) ?key['mail_id'] as int?,
  ];
}
