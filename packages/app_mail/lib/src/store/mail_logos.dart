// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart' show Looks;
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../content/mail_head.dart' show MailDomain;
import '../talks/filing_rules.dart';
import '../talks/logo_rules.dart';
import 'mail_checks.dart';
import 'mail_limits.dart';
import 'mail_rows.dart';
import 'mail_values.dart';

/// The logos of one account, and for which conversations they are. Nothing here
/// asks anybody for one.
final class MailLogos {
  /// Only for `MailBox`.
  @internal
  MailLogos(this._read, this._own, this._checks);

  final Future<T> Function<T>(Future<T> Function(Database db) work) _read;
  final Set<String> Function() _own;
  final MailChecks _checks;

  /// So many of the newest mails are looked at.
  static const _witnesses = 20;

  /// What [MailChecks.oddNames] said, as long as the user knows the same people.
  final _isOdd = <MailAddress, bool>{};
  Object? _knownAt;

  /// Whose logo may stand for a conversation, and when the one that is here was
  /// loaded. Null if none may.
  Future<({String domain, DateTime? loaded})?> of(
    int conversationId,
    ConversationKind kind,
  ) async {
    if (kind != ConversationKind.person && kind != ConversationKind.list) {
      return null;
    }
    final newest = await _read(
      (db) async => [
        for (final row in await db.rawQuery(
          'SELECT m.from_address, m.from_name, m.verdict, m.check_due '
          // Of all addresses that are one in the list.
          'FROM (SELECT mail_id, received_at FROM filed '
          'WHERE state = ${FiledState.shown} AND is_own = 0 '
          'AND conversation_id IN (SELECT id FROM conversations '
          'WHERE talk_id = ?) ORDER BY received_at DESC LIMIT $_witnesses) f '
          'JOIN mails m ON m.id = f.mail_id ORDER BY f.received_at DESC',
          [conversationId],
        ))
          (
            from: switch (row['from_address']) {
              final String address => MailAddress.of(
                address,
                row['from_name'] as String? ?? '',
              ),
              _ => null,
            },
            verdict: switch (row['verdict']) {
              final String name => VerdictResult.values.byName(name),
              _ => null,
            },
            isToBeChecked: row['check_due'] != null,
          ),
      ],
    );
    final owner = logoOwner(kind, newest);
    if (owner == null || await _isOddAt(owner.from, owner.domain)) return null;
    final loaded = await _read(
      (db) async => (await db.query(
        'logos',
        columns: ['loaded_at'],
        where: 'domain = ? AND picture IS NOT NULL',
        whereArgs: [owner.domain],
      )).firstOrNull,
    );
    return (
      domain: owner.domain,
      loaded: loaded == null ? null : timeOf(loaded['loaded_at']! as int),
    );
  }

  /// Whether the domain looks like another one or the name like somebody else. A
  /// logo would make the disguise perfect. Nor has the domain of the user one:
  /// those who write from there are people.
  Future<bool> _isOddAt(MailAddress from, String domain) async {
    final own = _own();
    final newest = await _read(
      (db) => db.rawQuery('SELECT max(mail_id) AS id FROM written_to'),
    );
    final now = (own, newest.single['id']);
    if (_knownAt != now) _isOdd.clear();
    _knownAt = now;
    if (_isOdd[from] case final known?) return known;
    final isOdd =
        own.any((address) => ownerOf(address) == domain) ||
        Looks.of(MailDomain.of(domain).unicode ?? domain).isDisguised ||
        (await _checks.oddNames(from)).isNotEmpty;
    return _isOdd[from] = isOdd;
  }

  Future<Uint8List?> picture(String domain) => _read(
    (db) async =>
        (await db.query(
              'logos',
              columns: ['picture'],
              where: 'domain = ?',
              whereArgs: [domain],
            )).firstOrNull?['picture']
            as Uint8List?,
  );

  /// What is known of [domain], if it need not be asked for again at [now].
  Future<KeptLogo?> fresh(String domain, DateTime now) => _read((db) async {
    final row = (await db.query(
      'logos',
      // A clock that was wrong must not keep it for years.
      where: 'domain = ? AND due_at > ?2 AND asked_at <= ?2',
      whereArgs: [domain, millisOf(now)],
    )).firstOrNull;
    return row == null
        ? null
        : (
            picture: row['picture'] as Uint8List?,
            loaded: switch (row['loaded_at']) {
              final int at => timeOf(at),
              _ => null,
            },
            asked: timeOf(row['asked_at']! as int),
            due: timeOf(row['due_at']! as int),
          );
  });

  /// Keeps what was found for [domain], for [conversations]. Without a new
  /// picture the one from before stays. Nothing is kept for a conversation that
  /// is gone.
  Future<void> keep(
    String domain,
    Iterable<int> conversations,
    KeptLogo logo,
  ) => _read(
    (db) => db.transaction((t) async {
      await _link(t, domain, conversations);
      await t.rawInsert(
        'INSERT INTO logos (domain, picture, loaded_at, asked_at, due_at) '
        'SELECT ?1, ?2, ?3, ?4, ?5 '
        'WHERE EXISTS (SELECT 1 FROM logo_talks WHERE domain = ?1) '
        'ON CONFLICT (domain) DO UPDATE SET '
        'picture = coalesce(excluded.picture, picture), '
        'loaded_at = coalesce(excluded.loaded_at, loaded_at), '
        'asked_at = excluded.asked_at, due_at = excluded.due_at',
        [
          domain,
          logo.picture,
          if (logo.loaded case final at?) millisOf(at) else null,
          millisOf(logo.asked),
          millisOf(logo.due),
        ],
      );
    }),
  );

  /// Another conversation that shows the same logo.
  Future<void> link(String domain, int conversation) =>
      _read((db) => db.transaction((t) => _link(t, domain, [conversation])));

  static Future<void> _link(
    Transaction t,
    String domain,
    Iterable<int> conversations,
  ) async {
    // With each address that is one of them, or the logo would go with the first.
    final members = await t.rawQuery(
      'SELECT id FROM conversations WHERE talk_id IN (SELECT talk_id '
      'FROM conversations WHERE id IN (SELECT value FROM json_each(?)))',
      [idList(conversations)],
    );
    for (final row in members) {
      final id = row['id']! as int;
      await t.delete(
        'logo_talks',
        where: 'conversation_id = ? AND domain <> ?',
        whereArgs: [id, domain],
      );
      await t.rawInsert(
        'INSERT OR IGNORE INTO logo_talks (conversation_id, domain) '
        'VALUES (?, ?)',
        [id, domain],
      );
    }
  }
}

/// A logo, or that there was none.
typedef KeptLogo = ({
  Uint8List? picture,
  DateTime? loaded,
  DateTime asked,
  DateTime due,
});
