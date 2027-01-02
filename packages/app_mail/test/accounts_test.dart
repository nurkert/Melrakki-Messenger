// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Two accounts in one vault. Looks in every table and in the bytes of every
// file for what belongs to the other one, and for what is left of one that was
// removed. The databases are opened without encryption for that, so that every
// page and journal can be read as somebody with the key could.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/mail_storage.dart';
import 'support/mail_tables.dart';
import 'support/two_accounts.dart';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MarkedAccount anna;
  late MarkedAccount ben;

  Future<void> begin({bool isPlain = true}) async {
    storage = await MailStorage.temporary(isPlain: isPlain);
    addTearDown(storage.dispose);
    store = await storage.openStore();
    addTearDown(() => store.close());
    anna = MarkedAccount('zqvanna');
    ben = MarkedAccount('xkmbenno');
    for (final one in [anna, ben]) {
      await one.add(store);
      await one.fill();
      storage.writeSecret(one.id, one.text('secret'));
    }
  }

  /// The files of the first account and those of the second.
  Directory filesOf(String prefix) {
    final folder = Directory.systemTemp.createTempSync('mail-of-');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final name in storage.fileNames) {
      if (name.startsWith(prefix)) {
        File('${storage.directory.path}/$name')
            .copySync('${folder.path}/$name');
      }
    }
    return folder;
  }

  test('every table and column is listed, and nothing else', () async {
    await begin();
    expect(storage.opened.keys, {
      'mail',
      'mail_1',
      'mail_1_raw',
      'mail_2',
      'mail_2_raw',
    });
    for (final MapEntry(key: name, value: db) in storage.opened.entries) {
      final tables = {
        for (final row in await db.query(
          'sqlite_master',
          where: "type IN ('table', 'view') AND name <> 'sqlite_sequence'",
        ))
          '${row['name']}': {
            for (final column in await db.rawQuery(
              'PRAGMA table_info(${row['name']})',
            ))
              '${column['name']}',
          },
      };
      final listed = mailTables[name.replaceFirst(RegExp(r'\d+'), 'N')]!;
      expect(tables, {
        for (final MapEntry(:key, :value) in listed.entries)
          key: value.columns.keys.toSet(),
      }, reason: howToListMails);
      for (final table in listed.values) {
        for (final text in [table.why, table.goes, table.goesAtWork]) {
          expect(text, isNotEmpty);
        }
      }
    }
  });

  test('no table has a word of the other account', () async {
    await begin();
    // Each row and each blob of it as text.
    Future<Haystack> read(String database, String table) async => Haystack([
      for (final row in await storage.opened[database]!.query(table))
        for (final value in row.values)
          if (value is Uint8List) ...value else ...utf8.encode('$value '),
    ]);
    for (final MapEntry(key: kind, value: tables) in mailTables.entries) {
      for (final table in tables.keys) {
        for (final (number, own, other) in [(1, anna, ben), (2, ben, anna)]) {
          final hay = await read(kind.replaceFirst('N', '$number'), table);
          final ownMarks = [
            for (final MapEntry(:key, :value) in own.marks.entries)
              if (key.startsWith('$table.')) value,
          ];
          expect(
            [
              for (final mark in ownMarks)
                if (!hay.has(mark)) mark.name,
            ],
            isEmpty,
            reason: 'the search has to find what is there: $table',
          );
          if (kind != 'mail') {
            expect(
              [
                for (final mark in other.marks.values)
                  if (hay.has(mark)) mark.name,
              ],
              isEmpty,
              reason: '$kind.$table',
            );
          }
          // Only while something is going on.
          if (const {'unfinished', 'unsettled', 'sides'}.contains(table)) {
            continue;
          }
          expect(
            await storage.opened[kind.replaceFirst('N', '$number')]!.query(
              table,
            ),
            isNotEmpty,
            reason: '$table was not filled',
          );
        }
      }
    }
    // Every column that can hold a text of others has its word.
    final texts = {
      for (final tables in mailTables.values)
        for (final MapEntry(key: table, value: listed) in tables.entries)
          for (final column in listed.columns.keys) '$table.$column',
    };
    expect(texts, containsAll(anna.marks.keys));
  });

  test('each file has words of one account only', () async {
    await begin();
    for (final (number, own, other) in [(1, anna, ben), (2, ben, anna)]) {
      final folder = filesOf('mail_$number');
      expect(findOnDisk(folder, other.marks.values), isEmpty);
      expect(
        missedOnDisk(folder, [
          for (final MapEntry(:key, :value) in own.marks.entries)
            if (!key.startsWith('accounts.')) value,
        ]),
        isEmpty,
      );
    }
  });

  test('nothing that is done in one account changes the other', () async {
    await begin();
    Future<Object> bens() async => [
      for (final name in ['mail_2', 'mail_2_raw'])
        await dumpOf(storage.opened[name]!),
    ];
    final before = await bens();
    final changes = <MailChange>[];
    store.changes.listen(changes.add);
    await anna.useAll();
    expect(await bens(), before);
    await pumpEventQueue();
    expect(changes, isNotEmpty);
    expect({for (final change in changes) change.accountId}, {anna.id});
    await store.removeAccount(anna.id);
    expect(await bens(), before);
    expect((await store.accounts()).single.id, ben.id);
    expect(await ben.box.folders(), hasLength(2));
  });

  test('of a removed account no word is left in any file', () async {
    await begin();
    final folder = storage.directory;
    final marks = [
      ...anna.marks.values,
      Mark('the secret', anna.text('secret')),
    ];
    expect(missedOnDisk(folder, marks), isEmpty);
    await anna.useAll();
    // Its settings were changed before, which leaves copies in the pages.
    for (var i = 0; i < 20; i++) {
      final [account, _] = await store.accounts();
      await store.saveAccount(account);
    }
    await store.removeAccount(anna.id);
    // What a kill at this moment would leave is what is there now.
    expect(findOnDisk(folder, marks), isEmpty);
    expect(storage.fileNames.where((f) => f.startsWith('mail_1')), isEmpty);
    expect(missedOnDisk(folder, ben.marks.values), isEmpty);
    expect(storage.hasSecret(ben.id), isTrue);
    // The next account there is easy.
    expect(
      (await store.servers.of('example.org'))!.incoming.host,
      'imap.example.org',
    );
    await store.close();
    await storage.closeAll();
    expect(findOnDisk(folder, marks), isEmpty);
  });

  test('a workplace device has no word of a mail that is too old', () async {
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    const profile = WorkplaceProfile(KeptDays.seven);
    final now = DateTime.utc(2026, 12, 20);
    Future<void> open(DateTime oldest) async {
      store = await storage.openStore(
        profile: profile,
        oldest: oldest,
        now: () => now,
      );
    }

    await open(DateTime.utc(2026, 12, 2));
    addTearDown(() => store.close());
    anna = MarkedAccount('zqvanna');
    await anna.add(store);
    await anna.fill();
    for (final entry in await anna.box.entries()) {
      await anna.box.cancel([entry.id]);
    }
    final marks = [
      for (final MapEntry(:key, :value) in anna.marks.entries)
        if (const {
          'mails',
          'heads',
          'parts',
          'pieces',
          'entries',
          'links',
          'conversations',
          'topics',
          'knots',
          'unsubscribed',
          'logos',
          'logo_talks',
          'order_facts',
          'order_rules',
          'order_hands',
          'order_declined',
          'words',
        }.contains(key.split('.').first))
          value,
    ];
    expect(
      missedOnDisk(storage.directory, marks),
      isEmpty,
      reason: 'the search has to find them first',
    );
    await store.close();
    await storage.closeAll();
    // All were received before, except for the draft times of the queue.
    await open(DateTime.utc(2027, 3));
    expect(findOnDisk(storage.directory, marks), isEmpty);
    final box = await store.box(anna.id);
    expect(await box.allMails(), isEmpty);
    // Not even that there was somebody, and what the user called them.
    for (final MapEntry(:key, :value) in (await dumpOf(
      storage.opened['mail_1']!,
    )).entries) {
      if (const {
            'owner', 'identities', 'folders', 'search_index', //
            // Numbers of mails that the index still has to let go of.
            'search_due',
          }.contains(key) ||
          key.startsWith('sqlite_')) {
        continue;
      }
      expect(value, isEmpty, reason: key);
    }
    expect(await box.identities(), hasLength(1));
  });

  test('the encrypted files say nothing at all', () async {
    await begin(isPlain: false);
    Iterable<Mark> marks() => [...anna.marks.values, ...ben.marks.values];
    for (final id in [anna.id, ben.id]) {
      await storage.forget(id);
    }
    expect(findOnDisk(storage.directory, marks()), isEmpty);
    await store.close();
    await storage.closeAll();
    expect(findOnDisk(storage.directory, marks()), isEmpty);
    for (final name in storage.fileNames) {
      final bytes = File('${storage.directory.path}/$name').readAsBytesSync();
      expect(latin1.decode(bytes), isNot(contains('SQLite format 3')));
    }
  });
}
