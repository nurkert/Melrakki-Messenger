// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The databases themselves: their steps, their settings, the names in them, and
// that a list reads only the rows it shows.
library;

import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/store/mail_passwords.dart';
import 'package:app_mail/src/store/mail_rows.dart';
import 'package:app_mail/src/store/mail_steps.dart';
import 'package:app_mail/src/talks/filing_rules.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:test/test.dart';

import '../../app_matrix/test/support/stepped_database.dart';
import 'support/invented.dart';
import 'support/mail_storage.dart';
import 'support/older_files.dart';
import 'support/talks.dart';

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

  test('the app knows the number of every file before it opens one', () async {
    await settingsOf(storage);
    await MailPasswords.open(storage);
    expect(
      storage.opened.keys,
      unorderedEquals(['mail', 'mail_passwords', 'mail_1', 'mail_1_raw']),
    );
    for (final MapEntry(key: name, value: db) in storage.opened.entries) {
      for (final MapEntry(key: number, value: newest) in mailSchema(
        name,
      )!.entries) {
        expect((await db.rawQuery(number)).single.values.single, newest);
      }
    }
    expect(mailSchema('mail_1_search'), isNull);
    expect(mailSchema('matrix'), isNull);
  });

  test(
    'the mark of a copy stays, and stops whoever does not expect it',
    () async {
      await storage.inspect(mailMarked, (db) async {
        await db.execute('PRAGMA user_version = $markOfCopy');
        await bringMailForward(mailMarked, db);
        final [row] = await db.rawQuery('PRAGMA user_version');
        expect(row.values.single, MailSteps.accounts.length + markOfCopy);
      });
      await expectLater(
        storage.openStore(),
        failsWith(AccountFailure.startFailed),
      );
    },
  );

  test('the steps alone bring every file to this version', () async {
    final schemas = <String, List<Object?>>{};
    Future<Map<String, Object?>> numbers() async => {
      for (final name in ['mail', 'mail_passwords', 'mail_1', 'mail_1_raw'])
        name: await storage.inspect(
          name,
          (db) async =>
              (await db.rawQuery('PRAGMA user_version')).single.values.single,
        ),
    };
    Future<void> see() async {
      for (final name in ['mail', 'mail_passwords', 'mail_1', 'mail_1_raw']) {
        (schemas[name] ??= []).add(
          await storage.inspect(
            name,
            (db) async => [
              for (final row in await db.query(
                'sqlite_master',
                columns: ['name'],
                orderBy: 'name',
              ))
                row['name'],
            ].join(' '),
          ),
        );
      }
    }

    await settingsOf(storage);
    await MailPasswords.open(storage);
    await storage.closeAll();
    final newest = await numbers();
    await see();
    await storage.inspect('mail_1', (db) => asOfVersion(db, 3));
    // These two have only ever had the steps of a new file.
    for (final name in ['mail_passwords', 'mail_1_raw']) {
      await storage.delete(name);
    }
    for (final name in newest.keys) {
      await storage.inspect(name, (db) => bringMailForward(name, db));
    }
    expect(await numbers(), newest);
    await see();
    for (final MapEntry(key: name, value: seen) in schemas.entries) {
      expect(seen.first, seen.last, reason: name);
    }
    expect(
      () => storage.inspect('mail_1_search', (db) async {
        await bringMailForward('mail_1_search', db);
      }),
      throwsArgumentError,
    );
  });

  test('names and numbers in the database never change', () {
    List<String> names(List<Enum> values) => [for (final v in values) v.name];
    expect(EntryKind.all, {'flags', 'move', 'send', 'upload'});
    expect(names(EntryState.values), [
      'waiting', 'onItsWay', 'unknown', 'failed', //
    ]);
    expect(names(EntryProblem.values), [
      'noConnection', 'signIn', 'refused', 'recipientRefused', 'tooLarge', //
      'folderGone', 'interrupted', 'senderRefused',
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
    expect(names(ConversationKind.values), [
      'person', 'list', 'self', 'unclear', //
    ]);
    expect(KnotKind.all, [0, 1, 2, 3]);
    expect([FiledState.shown, FiledState.copy, FiledState.hidden], [0, 1, 2]);
    expect(
      {for (final flag in MailFlag.values) flag.name: flag.bit},
      {
        'seen': 1, 'answered': 2, 'flagged': 4, 'draft': 8, //
        'deleted': 16, 'forwarded': 32, 'junk': 64, 'notJunk': 128,
      },
    );
  });

  test('mails of the first version get their conversations', () async {
    // What is stored now and what an app before would have stored are the same
    // but for these.
    Future<void> fill(MailStorage storage, {required bool asBefore}) async {
      final store = await storage.openStore(now: () => start);
      final account = await store.addAccount(inventedAccount());
      final box = await store.box(account.id);
      final inbox = await box.folder('INBOX');
      final trash = await box.folder('Trash', role: FolderRole.trash);
      await box.arrive(inbox, {
        for (var i = 1; i <= 450; i++)
          i: Letter(
            from: i % 7 == 0 ? 'anna@example.org' : 'user${i % 5}@example.net',
            to: 'user1@example.net',
            id: '$i@x',
            references: ['${i ~/ 9 * 9}@x'],
            list: i % 11 == 0 ? '<talk.example>' : null,
            subject: '$i',
          ).toMail(i),
      });
      // One whose head says nothing.
      await box.arrive(inbox, {
        451: NewMail(head: Uint8List(9), size: 9, received: start),
      });
      await box.arrive(trash, {1: const Letter().toMail(500)});
      await store.close();
      await storage.closeAll();
      if (!asBefore) return;
      await storage.inspect('mail_1', (db) async {
        await asOfVersion(db, 3);
        for (final row in await db.query(
          'sqlite_master',
          where: "type = 'trigger'",
        )) {
          await db.execute('DROP TRIGGER ${row['name']}');
        }
        await db.execute('DROP INDEX mails_to_check');
        for (final table in [
          'written_to',
          'conversation_counts',
          'lane_counts',
          'knots',
          'filed',
          'joined', //
          'loans', 'topics', 'conversations', 'links',
        ]) {
          await db.execute('DROP TABLE $table');
        }
        for (final (table, column) in [
          ('mails', 'is_hidden'),
          ('mails', 'is_unread'),
          ('mails', 'verdict_reasons'),
          ('mails', 'verdict_covered'),
          ('mails', 'check_due'),
          ('mails', 'was_sent'),
          ('folders', 'hides'),
          ('folders', 'is_sent'),
        ]) {
          await db.execute('ALTER TABLE $table DROP COLUMN $column');
        }
        await db.execute('PRAGMA user_version = 1');
      });
      await storage.inspect('mail', (db) async {
        await db.execute('DROP TABLE own_addresses');
        await db.execute('DROP TABLE filed_with');
        await db.execute('DROP TABLE known_servers');
        for (final column in [
          'out_user_name', 'answered_servers', 'has_old_verdicts', //
        ]) {
          await db.execute('ALTER TABLE accounts DROP COLUMN $column');
        }
        await db.execute('PRAGMA user_version = 1');
      });
    }

    final now = await MailStorage.temporary();
    addTearDown(now.dispose);
    await fill(now, asBefore: false);
    await fill(storage, asBefore: true);
    // Stopped anywhere on the way, which has only to be tried at some points:
    // killed_test.dart ends processes.
    var steps = 0;
    for (var allowed = 5; ; allowed += 23) {
      steps = 0;
      final stopped = MailStorage(
        storage.directory,
        storage.key,
        point: () async {
          if (++steps > allowed) throw const FormatException('stopped');
        },
      );
      try {
        final store = await stopped.openStore(now: () => start);
        await store.box((await store.accounts()).single.id);
        await store.close();
        break;
      } on AccountException {
        // As after a kill.
        expect(allowed, lessThan(20000), reason: 'it never gets through');
      } finally {
        await stopped.closeAll();
      }
    }
    expect(steps, greaterThan(40));
    Future<Map<String, List<String>>> talks(MailStorage storage) async {
      final store = await storage.openStore(now: () => start);
      addTearDown(store.close);
      return talksOf(await store.box((await store.accounts()).single.id));
    }

    final wanted = await talks(now);
    expect(wanted.keys, containsAll(['list talk.example', 'unclear']));
    expect(await talks(storage), wanted);
  });

  test(
    'mails without a sender get one by newer rules, without the net',
    () async {
      const long =
          'no-reply-abcdefghijklmnopqrst_at_mail_example_org_24abcdefgh1998'
          '_1dc45c31@icloud.com';
      Letter letter(String from, int i) =>
          Letter(from: from, id: '$i@x', subject: '$i');
      final letters = [
        letter('Example <$long>', 1),
        letter('Hut: News <news@example.net>', 2),
        letter('<bob@example.net>', 3),
        letter('a@example.net, b@example.net', 4),
      ];
      var store = await storage.openStore(now: () => start);
      var box = await store.box((await store.addAccount(inventedAccount())).id);
      final inbox = await box.folder('INBOX');
      await box.arrive(inbox, {
        for (final (i, one) in letters.indexed) i + 1: one.toMail(i + 1),
      });
      final wanted = await talksOf(box);
      expect(wanted, {
        'person $long': ['1'],
        'person news@example.net': ['2'],
        'person bob@example.net': ['3'],
        'unclear': ['4'],
      });
      final [first, ...] = await box.allMails();
      await box.conversations.nameConversation(
        (await box.conversations.mail(first.id))!.conversationId,
        'Mine',
      );
      await store.close();
      await storage.closeAll();
      // As an older app has read them.
      await storage.inspect('mail_1', (db) async {
        await db.execute(
          'UPDATE mails SET from_address = NULL, from_name = NULL, '
          "verdict = 'unverified', verdict_at = 1, check_due = NULL, "
          "verdict_asked_for = 0, verdict_covered = '[]', "
          "verdict_reasons = '[\"noClearSender\"]' WHERE id IN (1, 2, 4)",
        );
        await asOfVersion(db, 3);
      });
      store = await storage.openStore(now: () => start);
      box = await store.box((await store.accounts()).single.id);
      expect(await talksOf(box), wanted);
      final mails = await box.allMails();
      expect(mails.first.from, MailAddress.of(long, 'Example'));
      // Looked at again, but not the one that still has nobody.
      expect(
        [for (final one in mails) one.verdict == null],
        [
          true, true, true, false, //
        ],
      );
      expect(await box.checks.due(start), containsAll([1, 2]));
      await store.close();
    },
  );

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
    final conversations = await box.conversations.page(limit: 5);
    final id = conversations.conversations.first.id;
    await box.conversations.page(after: (time: 1 << 50, id: 1), limit: 5);
    await box.conversations.lanes(id);
    await box.conversations.lanes(id, after: (time: 1 << 50, id: 1));
    final mails = await box.conversations.mails(id, limit: 5);
    await box.conversations.mails(id, older: mails.mails.last.cursor);
    await box.conversations.mails(id, newer: mails.mails.last.cursor);
    await box.conversations.mails(id, lane: mails.mails.last.laneId);
    await box.conversations.withPerson('bob@example.net');
    await box.conversations.mail(1);
    final asked = [...db.asked];
    expect(asked, hasLength(greaterThan(30)));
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
          isNot(
            matches(
              r'^SCAN (mails|places|heads|filed|f|knots|k)\b|TEMP B-TREE',
            ),
          ),
        ),
        reason: '$sql\n$plan',
      );
    }
    await store.close();
    await heard.closeAll();
  });
}
