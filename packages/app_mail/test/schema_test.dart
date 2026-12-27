// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The databases themselves: their steps, their settings, the names in them, and
// that a list reads only the rows it shows.
library;

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/store/mail_rows.dart';
import 'package:app_mail/src/store/mail_steps.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:test/test.dart';

import '../../app_matrix/test/support/stepped_database.dart';
import 'support/invented.dart';
import 'support/mail_storage.dart';

/// Notes what is asked.
final class _Heard extends SteppedDatabase {
  _Heard(Database to) : super(to, () async {});

  final asked = <(String, List<Object?>?)>[];

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) {
    asked.add((sql, arguments));
    return super.rawQuery(sql, arguments);
  }
}

final class _HeardStorage extends MailStorage {
  _HeardStorage(super.directory, super.key);

  @override
  Future<Database> open(String name) async =>
      opened[name] = _Heard(await openFile('${directory.path}/$name.db'));
}

void main() {
  late MailStorage storage;
  setUp(() async => storage = await MailStorage.temporary());
  tearDown(() => storage.dispose());

  /// The settings of the files as the store leaves them.
  Future<Map<String, Object?>> settingsOf(MailStorage storage) async {
    final store = await storage.openStore();
    addTearDown(store.close);
    await store.box((await store.addAccount(inventedAccount())).id);
    return {
      for (final MapEntry(key: name, value: db) in storage.opened.entries)
        for (final setting in const [
          'journal_mode', 'secure_delete', 'temp_store', 'auto_vacuum', //
          'synchronous', 'page_size', 'encoding', 'foreign_keys', 'fullfsync',
        ])
          // SQLCipher says some numbers as text.
          '$name $setting':
              '${(await db.rawQuery('PRAGMA $setting')).single.values.single}',
    };
  }

  test('the settings keep what is confirmed and overwrite the rest', () async {
    final settings = await settingsOf(storage);
    for (final name in ['mail', 'mail_1', 'mail_1_raw']) {
      expect(settings['$name journal_mode'], 'wal');
      expect(settings['$name secure_delete'], '1');
      expect(settings['$name temp_store'], '2');
      // Each transaction is on the disk before it counts as done.
      expect(settings['$name synchronous'], '2');
    }
    expect(settings['mail_1 foreign_keys'], '1');
    expect(settings['mail_1 fullfsync'], '1');
    expect(settings['mail_1_raw auto_vacuum'], '2');
    // The files without encryption of the other tests are the same else.
    final plain = await MailStorage.temporary(isPlain: true);
    addTearDown(plain.dispose);
    expect(await settingsOf(plain), settings);
  });

  test('a file of a newer version is refused and left as it is', () async {
    var store = await storage.openStore();
    final id = (await store.addAccount(inventedAccount())).id;
    await store.box(id);
    await store.close();
    await storage.closeAll();
    for (final (name, steps) in [
      ('mail_1_raw', MailSteps.raw),
      ('mail_1', MailSteps.box),
      ('mail', MailSteps.accounts),
    ]) {
      await storage.inspect(
        name,
        (db) => db.execute('PRAGMA user_version = ${steps.length + 1}'),
      );
      Future<void> use() async {
        store = await storage.openStore();
        await store.box(id);
      }

      await expectLater(use(), failsWith(AccountFailure.startFailed));
      await storage.closeAll();
      await storage.inspect(name, (db) async {
        final [row] = await db.rawQuery('PRAGMA user_version');
        expect(row.values.single, steps.length + 1);
        await db.execute('PRAGMA user_version = ${steps.length}');
      });
    }
    await storage.openStore();
  });

  test('names and numbers in the database never change', () {
    List<String> names(List<Enum> values) => [for (final v in values) v.name];
    expect(EntryKind.all, {'flags', 'move', 'send', 'upload'});
    expect(names(EntryState.values), [
      'waiting', 'onItsWay', 'unknown', 'failed', //
    ]);
    expect(names(EntryProblem.values), [
      'noConnection', 'signIn', 'refused', 'recipientRefused', 'tooLarge', //
      'folderGone', 'interrupted',
    ]);
    expect(names(FolderRole.values), [
      'inbox', 'drafts', 'sent', 'archive', 'junk', 'trash', 'all', //
      'flagged',
    ]);
    expect(names(VerdictResult.values), ['verified', 'unverified', 'failed']);
    expect(names(VerdictBasis.values), ['providerHeader', 'ownCheck']);
    expect(names(TransportSecurity.values), ['tls', 'startTls']);
    expect(names(SignInKind.values), ['password', 'oauth']);
    expect(names(SentCopy.values), ['server', 'app']);
    expect(
      {for (final flag in MailFlag.values) flag.name: flag.bit},
      {
        'seen': 1, 'answered': 2, 'flagged': 4, 'draft': 8, //
        'deleted': 16, 'forwarded': 32, 'junk': 64, 'notJunk': 128,
      },
    );
  });

  test('conversations can come later without building anything anew', () async {
    final store = await storage.openStore();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final inbox = await box.folder('INBOX');
    await box.arrive(inbox, {
      for (var i = 1; i < 30; i++)
        i: inventedMail(i, sender: 'user${i % 3}@example.net'),
    });
    final before = await box.subjects(inbox);
    await store.close();
    await storage.closeAll();
    await storage.inspect('mail_1', (db) async {
      await takeSteps(db, [
        ...MailSteps.box,
        (t) async {
          await t.execute(
            'CREATE TABLE conversations (id INTEGER PRIMARY KEY, '
            'address TEXT NOT NULL UNIQUE)',
          );
          await t.execute(
            'ALTER TABLE mails ADD COLUMN conversation_id INTEGER '
            'REFERENCES conversations (id)',
          );
          await t.execute(
            'INSERT INTO conversations (address) '
            'SELECT DISTINCT from_address FROM mails',
          );
          await t.execute(
            'UPDATE mails SET conversation_id = (SELECT id '
            'FROM conversations WHERE address = from_address)',
          );
          await t.execute(
            'CREATE INDEX mails_of_conversation '
            'ON mails (conversation_id, received_at, id)',
          );
        },
      ]);
      expect(await db.query('conversations'), hasLength(3));
      expect(await db.query('heads'), hasLength(29));
      await db.execute('PRAGMA user_version = ${MailSteps.box.length}');
    });
    final again = await storage.openStore();
    addTearDown(again.close);
    final [account] = await again.accounts();
    expect(await (await again.box(account.id)).subjects(inbox), before);
  });

  test('a page and the numbers read an index, not every mail', () async {
    final heard = _HeardStorage(storage.directory, storage.key);
    final store = await heard.openStore();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final inbox = await box.folder('INBOX');
    await box.arrive(inbox, {for (var i = 1; i < 30; i++) i: inventedMail(i)});
    final db = heard.opened['mail_1']! as _Heard;
    db.asked.clear();
    final first = await box.page(inbox, limit: 5);
    await box.page(inbox, after: first.next, limit: 5);
    await box.folders();
    await box.readyEntries();
    final asked = [...db.asked];
    expect(asked, hasLength(8));
    for (final (sql, arguments) in asked) {
      final plan = [
        for (final row in await db.rawQuery(
          'EXPLAIN QUERY PLAN $sql',
          arguments,
        ))
          '${row['detail']}',
      ];
      expect(
        plan,
        everyElement(
          isNot(matches(r'^SCAN (mails|places|heads)\b|TEMP B-TREE')),
        ),
        reason: '$sql\n$plan',
      );
    }
    await store.close();
    await heard.closeAll();
  });
}
