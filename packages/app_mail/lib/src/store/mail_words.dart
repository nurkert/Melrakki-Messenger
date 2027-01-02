// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/stored.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../talks/filing_rules.dart';
import 'mail_limits.dart';
import 'mail_rows.dart';
import 'mail_values.dart';
import 'raw_store.dart';

/// What can be found of a mail.
typedef SaidMail = ({
  StoredMail mail,
  List<String> files,

  /// Null if its text was read before these were kept, or not at all.
  String? words,

  /// Its text was read.
  bool isRead,

  /// The one it was filed in, 0 if in none.
  int conversationId,
});

/// The own words of the mails of an account, and the notes about what the index
/// of the search has not seen yet. The index lies in a file of its own; here is
/// the truth, and whoever finds something there reads it here again.
///
/// The triggers of the database write the notes in the same step as the change,
/// so none is missing, whoever is stopped.
final class MailWords {
  /// Only for `MailBox`.
  @internal
  const MailWords(this._read, this._raw);

  final Future<T> Function<T>(Future<T> Function(Database db) work) _read;
  final RawStore _raw;

  static const _in = 'IN (SELECT value FROM json_each(?))';

  /// The place of a mail in the index.
  static String placeOf(int conversationId) => '$conversationId';

  /// Writes the words of mails that are there.
  static Future<void> keep(Transaction t, Map<int, String> words) async {
    final rows = t.batch();
    for (final MapEntry(key: id, value: text) in words.entries) {
      rows.rawInsert(
        'INSERT OR REPLACE INTO words (mail_id, text) '
        'SELECT id, ? FROM mails WHERE id = ?',
        [text, id],
      );
    }
    await rows.commit(noResult: true);
  }

  /// The same for mails from before there was this table. Nothing else changes
  /// by it, so nobody has to hear of it.
  Future<void> keepOlder(Map<int, String> words) =>
      _read((db) => db.transaction((t) => keep(t, words)));

  /// For which index the notes are. Null if for none.
  Future<String?> indexId() => _read(
    (db) async =>
        (await db.query('search_index')).firstOrNull?['id'] as String?,
  );

  /// The index [id] is empty, so all mails are due.
  Future<void> startOver(String id) => _read(
    (db) => db.transaction((t) async {
      await t.delete('search_due');
      // The newest come last, and have their turn first.
      await t.execute(
        'INSERT INTO search_due (mail_id) '
        'SELECT id FROM mails ORDER BY received_at, id',
      );
      final isKnown = await t.update('search_index', {'id': id}) > 0;
      if (!isKnown) await t.insert('search_index', {'id': id});
    }),
  );

  Future<int> countDue() => _read(
    (db) async =>
        (await db.rawQuery('SELECT count(*) AS n FROM search_due')).single['n']!
            as int,
  );

  /// What the index has to look at, what changed last first: the number of each
  /// note and the mail.
  Future<Map<int, int>> due(int limit) => _read(
    (db) async => {
      for (final row in await db.query(
        'search_due',
        orderBy: 'number DESC',
        limit: limit,
      ))
        row['number']! as int: row['mail_id']! as int,
    },
  );

  /// Mails that were deleted, and that the index may still know.
  Future<Map<int, int>> gone() => _read(
    (db) async => {
      for (final row in await db.rawQuery(
        'SELECT number, mail_id FROM search_due d '
        'WHERE NOT EXISTS (SELECT 1 FROM mails WHERE id = d.mail_id)',
      ))
        row['number']! as int: row['mail_id']! as int,
    },
  );

  /// Which of [mails] the index may have wrong.
  Future<Set<int>> dueAmong(Iterable<int> mails) => _read(
    (db) async => {
      for (final row in await db.rawQuery(
        'SELECT mail_id FROM search_due WHERE mail_id $_in',
        [idList(mails)],
      ))
        row['mail_id']! as int,
    },
  );

  /// The index has seen what the notes [numbers] were about.
  Future<void> finish(Iterable<int> numbers) => _read(
    (db) => db.rawDelete('DELETE FROM search_due WHERE number $_in', [
      idList(numbers),
    ]),
  );

  /// Mails were deleted. What the files have said of them leaves the journal at
  /// once, where it would stay for a while, and the files with [rewrite].
  Future<void> noteGone(DateTime now) => _read((db) async {
    await db.rawUpdate(
      'UPDATE search_index SET untidy_since = coalesce(untidy_since, ?)',
      [millisOf(now)],
    );
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  });

  /// Since when copies of deleted mails can be in the files, when these were
  /// written anew for the last time, and how large this one is.
  Future<({DateTime? since, DateTime? last, int size})> untidy() =>
      _read((db) async {
        final row = (await db.query('search_index')).firstOrNull;
        final [size] = await db.rawQuery(
          'SELECT page_count * page_size AS n '
          'FROM pragma_page_count(), pragma_page_size()',
        );
        DateTime? at(String name) => switch (row?[name]) {
          final int millis => timeOf(millis),
          _ => null,
        };
        return (
          since: at('untidy_since'),
          last: at('rewritten_at'),
          size: size['n']! as int,
        );
      });

  /// Writes this file anew. Whoever is stopped before the note is taken back
  /// does it once more.
  Future<void> rewrite(DateTime now) => _read((db) async {
    await deleteForGood(db, () async {}, isSmall: true);
    await db.update('search_index', {
      'untidy_since': null,
      'rewritten_at': millisOf(now),
    });
  });

  /// Those of [mails] that are here.
  Future<Map<int, SaidMail>> said(Iterable<int> mails) => _read((db) async {
    final ids = idList(mails);
    final files = <int, List<String>>{};
    for (final row in await db.rawQuery(
      "SELECT mail_id, name FROM parts WHERE is_inline = 0 AND name <> '' "
      'AND mail_id $_in ORDER BY mail_id, position',
      [ids],
    )) {
      (files[row['mail_id']! as int] ??= []).add(row['name']! as String);
    }
    return {
      for (final row in await db.rawQuery(
        'SELECT m.*, w.text AS words, f.conversation_id FROM mails m '
        'LEFT JOIN words w ON w.mail_id = m.id '
        'LEFT JOIN filed f ON f.mail_id = m.id WHERE m.id $_in',
        [ids],
      ))
        row['id']! as int: (
          mail: mailIn(row),
          files: files[row['id']] ?? const [],
          words: row['words'] as String?,
          isRead: row['attachments'] != null,
          conversationId: row['conversation_id'] as int? ?? 0,
        ),
    };
  });

  /// The bytes of a mail if they are here and not more than [most]. Other than
  /// with `MailBox.raw` they count as unused as before.
  Future<Uint8List?> bytes(int mailId, {required int most}) => _read((_) async {
    final file = await _raw.find(mailId, RawStore.wholeMail);
    if (file == null || file.size > most) return null;
    return _raw.read(file, 0, file.size);
  });

  /// Those of [mails] that stand in a conversation, and are not false: nobody
  /// is led to these from outside.
  Future<Set<int>> shownIn(Iterable<int> mails) => _read(
    (db) async => {
      for (final row in await db.rawQuery(
        'SELECT f.mail_id FROM filed f JOIN mails m ON m.id = f.mail_id '
        'WHERE f.state = ${FiledState.shown} AND (m.was_sent = 1 '
        "OR m.verdict IS NOT '${VerdictResult.failed.name}') "
        'AND f.mail_id $_in',
        [idList(mails)],
      ))
        row['mail_id']! as int,
    },
  );

  /// Which of these are here, by their Message-ID and their size.
  Future<Set<(String, int)>> known(Iterable<(String, int)> names) =>
      _read((db) async {
        final found = <(String, int)>{};
        for (final (id, size) in names) {
          final rows = await db.rawQuery(
            'SELECT 1 FROM mails WHERE size = ? AND message_id = ? LIMIT 1',
            [size, id],
          );
          if (rows.isNotEmpty) found.add((id, size));
        }
        return found;
      });

  /// The conversations of which [talkId] is made.
  Future<List<int>> placesOf(int talkId) => _read(
    (db) async => [
      for (final row in await db.query(
        'conversations',
        columns: ['id'],
        where: 'talk_id = ?',
        whereArgs: [talkId],
      ))
        row['id']! as int,
    ],
  );

  /// Those of [mails] that show in the conversation [talkId], with their times.
  Future<Map<int, DateTime>> shownInTalk(int talkId, Iterable<int> mails) =>
      _read(
        (db) async => {
          for (final row in await db.rawQuery(
            'SELECT f.mail_id, f.received_at FROM filed f '
            'JOIN conversations c ON c.id = f.conversation_id '
            'WHERE c.talk_id = ? AND f.state = ${FiledState.shown} '
            'AND f.mail_id $_in',
            [talkId, idList(mails)],
          ))
            row['mail_id']! as int: timeOf(row['received_at']! as int),
        },
      );

  /// Those of [mails] that lie in the folder [folderId], with their marks.
  Future<Map<int, MailFlags>> inFolder(int folderId, Iterable<int> mails) =>
      _read((db) async {
        final result = <int, MailFlags>{};
        for (final row in await db.rawQuery(
          'SELECT mail_id, shown_flags FROM places '
          'WHERE folder_id = ? AND is_leaving = 0 AND mail_id $_in',
          [folderId, idList(mails)],
        )) {
          final flags = MailFlags.fromBits(row['shown_flags']! as int);
          result.update(
            row['mail_id']! as int,
            (other) => bothFlags(other, flags),
            ifAbsent: () => flags,
          );
        }
        return result;
      });
}
