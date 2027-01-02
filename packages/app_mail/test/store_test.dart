// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Accounts and their settings, what a workplace device keeps, and what the
// store tells about changes and errors.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/store/mail_ports.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';
import 'support/waiting.dart';

const _workplace = WorkplaceProfile(KeptDays.seven);

void main() {
  late MailStorage storage;
  late DateTime now;
  setUp(() async {
    now = start.add(const Duration(days: 20));
    storage = await MailStorage.temporary();
  });
  tearDown(() => storage.dispose());

  Future<MailStore> open({
    DeviceProfile profile = const PersonalProfile(),
    DateTime? oldest,
  }) async {
    final store = await storage.openStore(
      profile: profile,
      oldest: oldest,
      now: () => now,
    );
    addTearDown(store.close);
    return store;
  }

  test('an account comes back as it was', () async {
    final store = await open();
    final added = await store.addAccount(inventedAccount());
    final servers = [
      TrustedServer('mx.example.org'),
      TrustedServer('mx2.example.org', receivedAbove: 2),
    ];
    expect(added.checksSenders, isTrue);
    expect(added.id, matches(RegExp(r'^[0-9a-f]{32}$')));
    await store.saveAccount(
      MailAccount(
        id: added.id,
        address: added.address,
        name: 'Another name',
        userName: 'other',
        incoming: added.incoming,
        outgoing: added.outgoing,
        signIn: SignInKind.oauth,
        sentCopy: SentCopy.app,
        trustedServers: servers,
        checksSenders: false,
      ),
    );
    await store.close();
    await storage.closeAll();
    final [read] = await (await open()).accounts();
    expect(
      (read.id, read.address, read.name, read.userName),
      (added.id, 'anna@example.org', 'Another name', 'other'),
    );
    expect(read.incoming, inventedAccount().incoming);
    expect(read.incoming.hashCode, inventedAccount().incoming.hashCode);
    expect(read.outgoing.security, TransportSecurity.startTls);
    expect((read.signIn, read.sentCopy), (SignInKind.oauth, SentCopy.app));
    expect(read.checksSenders, isFalse);
    expect(read.trustedServers, servers);
  });

  test('settings that cannot be right are refused', () {
    MailServer server(String host, [int port = 993]) =>
        MailServer(host: host, port: port, security: TransportSecurity.tls);
    for (final wrong in [
      () => server(''),
      () => server('a b'),
      () => server('a\r\nb'),
      () => server('a' * 300),
      () => server('example.org', 0),
      () => server('example.org', 65536),
      () => TrustedServer(''),
      () => TrustedServer('a\nb'),
      () => TrustedServer('mx.example.org', receivedAbove: -1),
      () => MailIdentity(address: ''),
      () => MailIdentity(address: 'a@example.org', signature: 'x' * 10001),
      () => MailIdentity(address: 'a@example.org', answersTo: 'a\n@b'),
    ]) {
      expect(wrong, throwsA(isA<AccountException>()));
    }
    final right = inventedAccount();
    MailAccount account({
      String address = 'a@b',
      List<TrustedServer>? trusted,
    }) => MailAccount(
      address: address,
      userName: 'a',
      incoming: right.incoming,
      outgoing: right.outgoing,
      trustedServers: trusted ?? [],
    );
    expect(() => account(address: 'a\u0000@b'), refuses());
    expect(
      () => account(trusted: List.filled(21, TrustedServer('mx.example.org'))),
      refuses(RefusalReason.tooLong),
    );
  });

  test('accounts have an end, and unknown ones are not found', () async {
    final store = await open();
    final [first, ...] = [
      for (var i = 0; i < MailLimits.accounts; i++)
        await store.addAccount(inventedAccount('user$i')),
    ];
    await expectLater(
      store.addAccount(inventedAccount()),
      refuses(RefusalReason.tooLong),
    );
    await expectLater(store.addAccount(first), refuses());
    await expectLater(store.box('none'), refuses(RefusalReason.notFound));
    await expectLater(
      store.removeAccount('none'),
      refuses(RefusalReason.notFound),
    );
    await store.removeAccount(first.id);
    await expectLater(
      store.saveAccount(first),
      refuses(RefusalReason.notFound),
    );
  });

  test('identities: the first is the default until another one is', () async {
    final store = await open();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final a = await box.saveIdentity(MailIdentity(address: 'a@example.org'));
    final b = await box.saveIdentity(
      MailIdentity(
        address: 'b@example.org',
        name: 'B',
        answersTo: 'c@example.org',
        signature: 'Line\nLine',
      ),
    );
    Future<Map<String, bool>> defaults() async => {
      for (final one in await box.identities()) one.id: one.isDefault,
    };
    expect(await defaults(), {a: true, b: false});
    await box.saveIdentity(
      MailIdentity(id: b, address: 'b@example.org', isDefault: true),
    );
    expect(await defaults(), {a: false, b: true});
    await box.saveIdentity(MailIdentity(id: b, address: 'new@example.org'));
    expect((await box.identities()).last.address, 'new@example.org');
    expect(await defaults(), {a: false, b: true});
    await box.removeIdentity(b);
    expect(await defaults(), {a: true});
    await box.removeIdentity(b);
    await expectLater(
      box.saveIdentity(MailIdentity(id: b, address: 'b@example.org')),
      refuses(RefusalReason.notFound),
    );
    for (var i = 1; i < MailLimits.identities; i++) {
      await box.saveIdentity(MailIdentity(address: '$i@example.org'));
    }
    await expectLater(
      box.saveIdentity(MailIdentity(address: 'more@example.org')),
      refuses(RefusalReason.tooLong),
    );
  });

  group('removing an account', () {
    test('waits for nothing and can be tried again', () async {
      final store = await open();
      final account = await store.addAccount(inventedAccount());
      storage.writeSecret(account.id, 'invented');
      final box = await store.box(account.id);
      final inbox = await box.folder('INBOX');
      final mail = inventedMail(1);
      await box.arrive(inbox, {1: mail});
      // One that is still being loaded.
      final loading = StreamController<List<int>>();
      final saving = expectLater(
        box.saveRaw(1, loading.stream),
        throwsA(isA<AccountException>()),
      );
      loading.add(mail.head);
      storage.failure = const FileSystemException('invented', '/a/path');
      await expectLater(
        store.removeAccount(account.id),
        failsWith(AccountFailure.unexpected),
      );
      // It is gone for the user, though its files are not.
      expect(await store.accounts(), isEmpty);
      await expectLater(store.box(account.id), refuses(RefusalReason.notFound));
      await expectLater(box.folders(), failsWith(AccountFailure.wrongState));
      loading.add([1]);
      await loading.close();
      await saving;
      storage.failure = null;
      await Future.wait([
        store.removeAccount(account.id),
        store.removeAccount(account.id),
      ]);
      expect(storage.fileNames.where((f) => !f.startsWith('mail.db')), isEmpty);
      expect(storage.hasSecret(account.id), isFalse);
    });

    test('that failed is finished by the next start', () async {
      var store = await open();
      final account = await store.addAccount(inventedAccount());
      await store.box(account.id);
      storage.failure = const FileSystemException();
      await expectLater(
        store.removeAccount(account.id),
        throwsA(isA<AccountException>()),
      );
      await store.close();
      await storage.closeAll();
      // Also a start during which it fails once more opens the others.
      store = await open();
      expect(await store.accounts(), isEmpty);
      final other = await store.addAccount(inventedAccount('ben'));
      await store.box(other.id);
      await store.close();
      await storage.closeAll();
      storage.failure = null;
      store = await open();
      expect((await store.accounts()).single.id, other.id);
      expect(storage.fileNames.where((f) => f.startsWith('mail_1')), isEmpty);
      expect(
        storage.fileNames.where((f) => f.startsWith('mail_2')),
        isNotEmpty,
      );
    });

    test('never lets the next one have its files', () async {
      final store = await open();
      final first = await store.addAccount(inventedAccount());
      await store.box(first.id);
      await store.removeAccount(first.id);
      final second = await store.addAccount(inventedAccount());
      await store.box(second.id);
      expect(storage.opened.keys, containsAll(['mail_2', 'mail_2_raw']));
    });
  });

  test('the files of another account are not opened', () async {
    var store = await open();
    final a = await store.addAccount(inventedAccount());
    final b = await store.addAccount(inventedAccount('ben'));
    await store.box(a.id);
    await store.box(b.id);
    await store.close();
    await storage.closeAll();
    for (final (one, other) in [
      ('mail_1.db', 'mail_2.db'),
      ('mail_1_raw.db', 'mail_2_raw.db'),
    ]) {
      final saved = File('${storage.directory.path}/$one').readAsBytesSync();
      File('${storage.directory.path}/$other')
          .copySync('${storage.directory.path}/$one');
      store = await open();
      await expectLater(store.box(a.id), failsWith(AccountFailure.startFailed));
      await store.box(b.id);
      await store.close();
      await storage.closeAll();
      File('${storage.directory.path}/$one').writeAsBytesSync(saved);
    }
    // One that failed can be asked for again.
    store = await open();
    expect(await store.box(a.id), same(await store.box(a.id)));
  });

  group('a workplace device', () {
    DateTime day(int day) => start.add(Duration(days: day));

    test('has to say from which day on it keeps mails', () async {
      await expectLater(
        open(profile: _workplace),
        failsWith(AccountFailure.wrongState),
      );
      await expectLater(
        open(oldest: day(1)),
        failsWith(AccountFailure.wrongState),
      );
      final store = await open();
      await expectLater(
        store.dropOld(day(1)),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('keeps the mails of those days and what is not sent', () async {
      var store = await open(profile: _workplace, oldest: day(13));
      final account = await store.addAccount(inventedAccount());
      var box = await store.box(account.id);
      final inbox = await box.folder('INBOX');
      final mails = {
        for (final i in [5, 12, 13, 15, 19])
          i: inventedMail(i, subject: 'day $i', received: day(i)),
      };
      await box.arrive(inbox, mails);
      expect(await box.subjects(inbox), ['day 19', 'day 15', 'day 13']);
      final [oldest, ...] = await box.allMails();
      await box.saveRaw(oldest.id, Stream.value([...mails[13]!.head, 1, 2]));
      final outgoing = inventedMail(70, subject: 'not sent', received: day(13));
      final sent = await box.send(
        outgoing,
        Stream.value(Uint8List(outgoing.size)..setAll(0, outgoing.head)),
        SendWork(sender: 'a@example.org', recipients: ['b@example.net']),
      );
      final changes = <MailChange>[];
      store.changes.listen(changes.add);
      await store.dropOld(day(14));
      await pumpEventQueue();
      expect(changes.single.folders, {inbox});
      expect(changes.single.mails, {oldest.id});
      expect(await box.subjects(inbox), ['day 19', 'day 15']);
      expect(await box.raw(oldest.id), isNull);
      expect(await box.raw(sent.mailId), isNotNull);
      await box.arrive(inbox, {30: mails[13]!});
      expect(await box.subjects(inbox), ['day 19', 'day 15']);
      await store.close();
      await storage.closeAll();

      // The next morning, before anybody asks for the account.
      now = day(22);
      store = await open(profile: _workplace, oldest: day(16));
      await store.close();
      await storage.closeAll();
      final left = await storage.inspect(
        'mail_1',
        (db) => db.query('mails', columns: ['subject'], orderBy: 'id'),
      );
      expect([for (final row in left) row['subject']], ['day 19', 'not sent']);
      store = await open(profile: _workplace, oldest: day(16));
      box = await store.box(account.id);
      expect(await box.entries(), hasLength(1));
    });

    test('lets mails grow old that came while its clock was ahead', () async {
      now = day(4000);
      final store = await open(profile: _workplace, oldest: day(3993));
      final box = await store.box(
        (await store.addAccount(inventedAccount())).id,
      );
      final inbox = await box.folder('INBOX');
      await box.arrive(inbox, {1: inventedMail(1, received: day(4000))});
      now = day(10);
      await store.dropOld(day(3));
      expect((await box.allMails()).single.received.toUtc(), day(10));
      now = day(18);
      await store.dropOld(day(11));
      expect(await box.allMails(), isEmpty);
    });
  });

  test('a closed store answers nothing', () async {
    final store = await open();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    await store.close();
    await store.close();
    await expectLater(store.accounts(), failsWith(AccountFailure.wrongState));
    await expectLater(box.folders(), failsWith(AccountFailure.wrongState));
  });

  test('errors and the driver never tell what is in a mail', () async {
    const marker = 'invented-marker-3K8W';
    final printed = <String>[];
    final errors = <Object>[];
    await runZoned(
      () async {
        final store = await open();
        final box = await store.box(
          (await store.addAccount(inventedAccount())).id,
        );
        final inbox = await box.folder('INBOX');
        await box.arrive(inbox, {1: inventedMail(1, subject: marker)});
        // The database fails in the middle of each kind of work.
        final db = storage.opened['mail_1']!;
        await db.execute(
          'CREATE TRIGGER broken BEFORE INSERT ON heads '
          "BEGIN SELECT raise(abort, 'invented'); END",
        );
        await db.execute(
          'CREATE TRIGGER broken_too BEFORE UPDATE ON mails '
          "BEGIN SELECT raise(abort, 'invented'); END",
        );
        for (final work in [
          () => box.arrive(inbox, {2: inventedMail(2, subject: marker)}),
          () => box.saveContent(1, preview: marker),
          () => box.folder(marker * 200),
        ]) {
          try {
            await work();
          } on Object catch (error) {
            errors.add(error);
          }
        }
        await db.close();
        try {
          await box.saveIdentity(MailIdentity(address: marker));
        } on Object catch (error) {
          errors.add(error);
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(errors, hasLength(4));
    expect(errors, everyElement(isA<AccountException>()));
    expect('$errors', isNot(contains(marker)));
    expect(printed, isEmpty);
  });

  for (final (what, calls, work) in [
    (
      'written',
      6,
      (MailBox box, int inbox) => box.arrive(inbox, {2: inventedMail(2)}),
    ),
    // Several questions at once have the file for themselves as well.
    ('read', 1, (MailBox box, int inbox) => box.conversations.page(limit: 50)),
  ]) {
    test('closing ends after what is being $what, and the next one opens at '
        'once', () async {
      Completer<void>? held;
      final isWriting = Completer<void>();
      var called = 0;
      final slow = MailStorage(
        storage.directory,
        storage.key,
        point: () async {
          final now = held;
          // In the middle of a step, which has the file for itself then.
          if (now == null || ++called < calls) return;
          if (!isWriting.isCompleted) isWriting.complete();
          await now.future;
        },
      );
      final store = await slow.openStore(now: () => now);
      final account = await store.addAccount(inventedAccount());
      final box = await store.box(account.id);
      final inbox = await box.folder('INBOX', role: FolderRole.inbox);
      await box.regrouped;
      await box.arrive(inbox, {1: inventedMail(1)});
      final end = held = Completer();
      var isDone = false;
      final writing = work(box, inbox).then((_) => isDone = true);
      await isWriting.future;
      var isClosed = false;
      final closing = store.close().then((_) => isClosed = true);
      await staysSo(
        () => isClosed,
        isFalse,
        time: const Duration(milliseconds: 100),
      );
      end.complete();
      await closing;
      expect(isDone, isTrue);
      await writing;

      // The former one still has its connection to the file.
      final next = await open();
      final again = await next.box(account.id);
      await again.folder('Archive');
      expect(await again.allMails(), isNotEmpty);
      await slow.closeAll();
    });
  }

  test('what the driver prints of a failure is not heard', () async {
    final printed = <String>[];
    await runZoned(
      () => guarded(() async {
        // As sqflite does with a statement and its values.
        // ignore: avoid_print
        print('invented');
      }),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, isEmpty);
  });
}
