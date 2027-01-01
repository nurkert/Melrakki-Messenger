// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../talks/filing_rules.dart';
import 'mail_limits.dart';
import 'mail_mirror.dart';
import 'mail_rows.dart' show EntryKind, idList;

/// From whom the user gets no more mail, if the sender keeps to it: a sender
/// together with one of its lists, of which it can have several.
final class Unsubscribed {
  /// Only for `MailBox`.
  @internal
  const Unsubscribed(this._read, this._write, this._now);

  final Future<T> Function<T>(Future<T> Function(Database db) work) _read;
  final Future<T> Function<T>(
    Future<T> Function(Transaction t, Changes changes) work,
  )
  _write;
  final DateTime Function() _now;

  /// [address] and [listId] as they are compared, or null for no address.
  static (String, String)? keyOf(String? address, String? listId) =>
      switch (address == null ? null : Identities().of(address)) {
        null => null,
        final sender => (sender, listId ?? ''),
      };

  /// Since when, by [keyOf]. Without those whose mail did not go out, or of
  /// which nobody knows.
  Future<Map<(String, String), DateTime>> all() => _read(
    (db) async => {
      for (final row in await db.rawQuery(
        'SELECT sender, list, ended_at FROM unsubscribed '
        'WHERE NOT EXISTS (SELECT 1 FROM entries '
        'WHERE entries.mail_id = unsubscribed.mail_id '
        "AND kind = '${EntryKind.send}' AND state IN ('failed', 'unknown'))",
      ))
        (row['sender']! as String, row['list']! as String): timeOf(
          row['ended_at']! as int,
        ),
    },
  );

  /// The user has unsubscribed from what [mailId] belongs to, and if by a mail,
  /// by [sent]. If that is taken back, this goes with it, see [forgetIn].
  Future<void> note(int mailId, (String, String) key, {int? sent}) =>
      _write((t, changes) async {
        await t.insert('unsubscribed', {
          'sender': key.$1,
          'list': key.$2,
          'ended_at': millisOf(_now()),
          'mail_id': sent,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        // Whoever shows it reads it again.
        changes.mails.add(mailId);
      });

  /// The mails [unsent] never go out.
  @internal
  static Future<void> forgetIn(Transaction t, Set<int> unsent) => t.rawDelete(
    'DELETE FROM unsubscribed '
    'WHERE mail_id IN (SELECT value FROM json_each(?))',
    [idList(unsent)],
  );

  /// For a workplace device.
  @internal
  static Future<void> dropOld(Transaction t, int before) =>
      t.delete('unsubscribed', where: 'ended_at < ?', whereArgs: [before]);
}
