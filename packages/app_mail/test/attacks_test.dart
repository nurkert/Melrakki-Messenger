// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Servers that lie, break off or lose their mind, and an app that is stopped at
// a bad moment. Whatever happens, no mail hides another one, none is forgotten
// by mistake, and none goes out twice.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:test/test.dart';

import '../../app_matrix/test/support/stepped_database.dart';
import 'support/invented.dart';
import 'support/mail_storage.dart';

const _seen = FlagWork(add: MailFlags.seen);
const _workplace = WorkplaceProfile(KeptDays.seven);

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox;
  var now = start;

  setUp(() async {
    now = start.add(const Duration(days: 20));
    storage = await MailStorage.temporary();
    store = await storage.openStore(now: () => now);
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX');
  });
  tearDown(() async {
    await store.close();
    await storage.dispose();
  });

  final outgoing = inventedMail(50, sender: 'anna@example.org');
  final toBob = SendWork(
    sender: 'anna@example.org',
    recipients: ['bob@example.net'],
  );
  Future<int> beginSending() async {
    final sent = await box.send(
      outgoing,
      Stream.fromIterable([outgoing.head, Uint8List(100)]),
      toBob,
    );
    await box.begin([sent.entryId]);
    return sent.entryId;
  }

  group('a server', () {
    test('that gives two mails one ID hides neither', () async {
      final other = await box.folder('Other');
      final first = inventedMail(1, subject: 'one', providerId: 'p');
      final second = inventedMail(2, subject: 'two', providerId: 'p');
      final longer = inventedMail(1, size: 999, providerId: 'p');
      // At once, and one after the other.
      await box.arrive(inbox, {1: first, 2: second, 3: longer});
      await box.arrive(other, {1: second, 2: longer, 3: first});
      expect(await box.allMails(), hasLength(3));
      expect(await box.subjects(inbox), hasLength(3));
      expect(await box.subjects(other), hasLength(3));
      // Nor when the mail is not loaded, because its ID seems known.
      expect(await box.mailsOfProvider({'p': 7}), isEmpty);
      expect(await box.mailsOfProvider({'p': first.size}), {'p': 1});
    });

    test('that gives a UID to another mail hides neither', () async {
      await box.arrive(inbox, {1: inventedMail(1, subject: 'old')});
      await box.enqueue([(1, _seen)]);
      await box.arrive(inbox, {1: inventedMail(2, subject: 'new')});
      final [shown] = (await box.page(inbox)).mails;
      expect((shown.mail.subject, shown.flags), ('new', MailFlags.none));
      // The old one is only in no folder, as after a move.
      expect(await box.allMails(), hasLength(2));
      await box.applyNews(
        FolderNews(
          folderId: inbox,
          uidValidity: 1,
          arrived: [ArrivedCopy(1, MailFlags.none, 1)],
        ),
      );
      expect(await box.subjects(inbox), ['old']);
    });

    test('that lists no folders takes none away', () async {
      await box.folder('Archive');
      await box.chooseRole(inbox, FolderRole.inbox);
      final [move] = await () async {
        await box.arrive(inbox, {1: inventedMail(1)});
        return box.enqueue([(1, MoveWork(from: inbox, to: inbox + 1))]);
      }();
      for (final broken in [
        <ListedFolder>[],
        // Every account has an inbox, so this list broke off.
        [ListedFolder(path: 'Archive')],
      ]) {
        await expectLater(box.setFolders(broken), refuses());
      }
      expect(await box.folders(), hasLength(2));
      expect((await box.entries()).single.id, move);
      expect((await box.entries()).single.state, EntryState.waiting);
      // It is written in any way.
      await box.setFolders([ListedFolder(path: 'Inbox')]);
      expect((await box.folders()).single.id, inbox);
      expect(await box.allMails(), hasLength(1));
    });

    test('that breaks off while a folder is read again', () async {
      final mails = {for (var i = 1; i < 5; i++) i: inventedMail(i)};
      await box.arrive(inbox, mails);
      await box.openFolder(inbox, 2);
      // Only a part comes, and the round over the other folders goes on.
      await box.arrive(inbox, {4: mails[4]!}, uidValidity: 2);
      now = now.add(const Duration(days: 1));
      await box.forgetLost(now);
      expect(await box.allMails(), hasLength(4));
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 2, uidNext: 5),
      );
      await box.forgetLost(now);
      expect(await box.allMails(), hasLength(1));
    });
  });

  group('the end of an entry is written down', () {
    test('also if the folder is another one by now', () async {
      final archive = await box.folder('Archive');
      await box.arrive(inbox, {1: inventedMail(1)});
      final [move] = await box.enqueue([
        (1, MoveWork(from: inbox, to: archive)),
      ]);
      await box.begin([move]);
      await box.openFolder(inbox, 2);
      await box.settle(
        move,
        EntryDone(
          news: [
            FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 1)]),
            FolderNews(
              folderId: archive,
              uidValidity: 1,
              arrived: [ArrivedCopy(7, MailFlags.none, 1)],
            ),
            FolderNews(folderId: 99, uidValidity: 1, uidNext: 5),
          ],
        ),
      );
      expect(await box.entries(), isEmpty);
      expect((await box.placesOf(1)).single.folderId, archive);
    });

    test('also if the folder for sent mails is gone', () async {
      final sent = await box.folder('Sent');
      final id = await beginSending();
      await box.setFolders([ListedFolder(path: 'INBOX')]);
      await box.settle(id, EntryDone(next: [UploadWork(to: sent)]));
      // The mail went out and never goes again. Only its copy waits for a word.
      final [entry] = await box.entries();
      expect((entry.work as UploadWork).to, isNull);
      expect(entry.state, EntryState.failed);
      expect(entry.problem, EntryProblem.folderGone);
      expect(await box.raw(entry.mailId), isNotNull);
    });

    test('and what has no folder any more does not wait for ever', () async {
      final archive = await box.folder('Archive');
      await box.arrive(inbox, {1: inventedMail(1)});
      final [move] = await box.enqueue([
        (1, MoveWork(from: inbox, to: archive)),
      ]);
      await box.begin([move]);
      await box.setFolders([ListedFolder(path: 'INBOX')]);
      await box.settle(move, EntryPostponed(now, EntryProblem.noConnection));
      final [entry] = await box.entries();
      expect(entry.state, EntryState.failed);
      expect(entry.problem, EntryProblem.folderGone);
      expect(await box.subjects(inbox), hasLength(1));
    });
  });

  test('a mail that perhaps went is never called unsent', () async {
    final id = await beginSending();
    await box.settle(id, const EntryUnknown(EntryProblem.noConnection));
    // Otherwise a retry would send it without a word about that.
    await expectLater(
      box.settle(id, const EntryFailed(EntryProblem.refused)),
      failsWith(AccountFailure.wrongState),
    );
    expect((await box.entries()).single.state, EntryState.unknown);
    await box.settle(id, const EntryUnknown(EntryProblem.signIn));
    await box.settle(id, const EntryDone());
  });

  test('the bytes to be sent are on the disk before the entry', () async {
    await store.close();
    await storage.closeAll();
    final noted = _Noted(storage.directory, storage.key);
    addTearDown(noted.closeAll);
    store = await noted.openStore(now: () => now);
    box = await store.box((await store.accounts()).single.id);
    noted.log.clear();
    await beginSending();
    await box.rawStore.cleaned;
    final on = noted.log.indexOf('PRAGMA fullfsync = ON');
    final written = noted.log.indexOf('transaction');
    final off = noted.log.indexOf('PRAGMA fullfsync = OFF');
    expect(on, isNonNegative);
    expect(written, greaterThan(on));
    expect(off, greaterThan(written));
    // Others can be loaded again, so they need not wait for the disk.
    await box.arrive(inbox, {1: inventedMail(1)});
    noted.log.clear();
    await box.saveRaw(
      2,
      Stream.fromIterable([inventedHead(1), Uint8List(100)]),
    );
    expect(noted.log, isNot(contains('PRAGMA fullfsync = ON')));
  });

  test('a date that cannot be is none', () async {
    await box.arrive(inbox, {
      for (final (i, written) in [
        DateTime.utc(0),
        DateTime.utc(-5000),
        DateTime.utc(9999, 12, 31),
        DateTime.utc(12000),
      ].indexed)
        i + 1: inventedMail(i + 1, written: written, received: written),
    });
    final mails = await box.allMails();
    expect(
      [for (final mail in mails) mail.written?.toUtc()],
      [null, null, DateTime.utc(9999, 12, 31), null],
    );
    expect(await box.subjects(inbox, limit: 1), hasLength(4));
  });

  group('the store', () {
    test('says a locked vault in its own words', () async {
      storage.failure = null;
      final locked = _Locked(storage.directory, storage.key);
      await expectLater(
        locked.openStore(),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('has an account again that could not be marked', () async {
      final db = storage.opened['mail']!;
      await db.execute(
        'CREATE TRIGGER broken BEFORE UPDATE ON accounts '
        "BEGIN SELECT raise(abort, 'invented'); END",
      );
      await expectLater(
        store.removeAccount(box.accountId),
        failsWith(AccountFailure.unexpected),
      );
      expect(await store.accounts(), hasLength(1));
      expect(await store.box(box.accountId), same(box));
      await db.execute('DROP TRIGGER broken');
      await store.removeAccount(box.accountId);
      expect(await store.accounts(), isEmpty);
    });

    test('removes two accounts at once, each to its end', () async {
      await store.addAccount(inventedAccount('ben'));
      await store.close();
      await storage.closeAll();
      final noted = _Noted(storage.directory, storage.key, of: 'mail');
      addTearDown(noted.closeAll);
      store = await noted.openStore(now: () => now);
      final accounts = await store.accounts();
      noted.log.clear();
      await Future.wait([
        for (final account in accounts) store.removeAccount(account.id),
      ]);
      // The mark of an unfinished one is never taken away by the other.
      const steps = [
        'PRAGMA application_id = 1',
        'VACUUM',
        'PRAGMA application_id = 0',
      ];
      expect(noted.log, [...steps, ...steps]);
    });

    test('opens on a workplace device beside a broken account', () async {
      final other = await store.addAccount(inventedAccount('ben'));
      await store.box(other.id);
      final broken = box.accountId;
      await store.close();
      await storage.closeAll();
      File('${storage.directory.path}/mail_1.db')
          .writeAsBytesSync(Uint8List(8192));
      store = await storage.openStore(
        profile: _workplace,
        oldest: start,
        now: () => now,
      );
      expect(await store.accounts(), hasLength(2));
      await store.box(other.id);
      await expectLater(
        store.box(broken),
        failsWith(AccountFailure.unexpected),
      );
      await store.dropOld(start.add(const Duration(days: 1)));
      await store.removeAccount(broken);
      expect((await store.accounts()).single.id, other.id);
      expect(storage.fileNames.where((f) => f.startsWith('mail_1')), isEmpty);
    });
  });

  test('a refused change keeps no old mail on a workplace device', () async {
    await store.close();
    await storage.closeAll();
    store = await storage.openStore(
      profile: _workplace,
      oldest: start,
      now: () => now,
    );
    box = await store.box((await store.accounts()).single.id);
    await box.arrive(inbox, {
      for (var i = 1; i < 4; i++) i: inventedMail(i, subject: '$i'),
    });
    final [failed, _] = await box.enqueue([(1, _seen), (2, _seen)]);
    await box.begin([failed]);
    await box.settle(failed, const EntryFailed(EntryProblem.refused));
    final changes = <MailChange>[];
    store.changes.listen(changes.add);
    await store.dropOld(start.add(const Duration(days: 1)));
    await pumpEventQueue();
    expect([for (final m in await box.allMails()) m.subject], ['2']);
    expect((await box.entries()).single.mailId, 2);
    expect(changes.single.entries, {failed});
  });
}

/// Notes the settings and the transactions of one file.
final class _Noted extends MailStorage {
  _Noted(super.directory, super.key, {this.of = '_raw'});

  /// How the name of the file ends.
  final String of;
  final log = <String>[];

  @override
  Future<Database> open(String name) async {
    final db = await openFile('${directory.path}/$name.db');
    return opened[name] = name.endsWith(of) ? _NotedDatabase(db, log) : db;
  }
}

final class _NotedDatabase extends SteppedDatabase {
  _NotedDatabase(Database to, this.log) : super(to, () async {});

  final List<String> log;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) {
    log.add(sql);
    return super.execute(sql, arguments);
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    final result = await super.transaction(action, exclusive: exclusive);
    log.add('transaction');
    return result;
  }
}

/// As the vault answers once it is locked.
final class _Locked extends MailStorage {
  _Locked(super.directory, super.key);

  @override
  Future<Database> open(String name) => throw StateError('the vault is locked');
}
