// SPDX-License-Identifier: AGPL-3.0-or-later
// Accounts in step with real servers: what changes there, connections that are
// cut, and an app that ends in the middle.
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/store/mail_passwords.dart';
import 'package:app_mail/src/sync/folder_reader.dart';
import 'package:app_mail/src/sync/queue_runner.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

final cuts = int.parse(Platform.environment['CUTS'] ?? '40');

/// The three ways in which a server can say what has changed.
const ways = [
  (
    name: 'QRESYNC',
    server: 'dovecot',
    port: 'IMAPS',
    to: 'imaps',
    resyncs: true,
  ),
  (
    name: 'CONDSTORE',
    server: 'dovecot',
    port: 'IMAPS',
    to: 'imaps',
    resyncs: false,
  ),
  (
    name: 'comparing',
    server: 'old',
    port: 'OLD_IMAPS',
    to: 'oldImaps',
    resyncs: false,
  ),
];

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  late MailStorage storage;

  /// How far the clock of the store has been put forward, so that no test waits
  /// for a pause.
  var ahead = Duration.zero;
  DateTime now() => DateTime.now().add(ahead);
  setUp(() async {
    ahead = Duration.zero;
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
  });

  Future<(MailStore, MailBox)> openBox(String user) async {
    final store = await storage.openStore(now: now);
    addTearDown(store.close);
    final account =
        (await store.accounts()).firstOrNull ??
        await store.addAccount(
          MailAccount(
            address: user,
            userName: user,
            incoming: server('IMAPS'),
            outgoing: server('SMTPS'),
          ),
        );
    return (store, await store.box(account.id));
  }

  Future<int> inboxOf(MailBox box, ImapSession session) async {
    await box.setFolders(await session.folders());
    return (await box.folders())
        .firstWhere((folder) => folder.role == FolderRole.inbox)
        .id;
  }

  Future<MailFolder> inboxIn(MailBox box) async => (await box.folders())
      .firstWhere((folder) => folder.role == FolderRole.inbox);

  /// What the server knows, as the store would have it: the marks by UID.
  Future<Map<int, int>> truth(String user, String server) async {
    final told = await control('state', {
      'user': user,
      'folder': 'INBOX',
      'server': server,
    }) as Map<String, dynamic>;
    return {
      for (final MapEntry(:key, :value) in told.entries)
        if (ImapSession.flagsOf(
              ((value as List<dynamic>).first as List<dynamic>).cast<String>(),
            )
            case final flags when !flags.has(MailFlag.deleted))
          int.parse(key): flags.bits,
    };
  }

  Future<Map<int, int>> mirror(MailBox box, int folder) async => {
    for (final MapEntry(:key, :value) in (await box.knownUids(folder)).entries)
      key: value.bits,
  };

  final long = DateTime(2000);

  for (final way in ways) {
    test(
      '${way.name}: after random changes and cuts the vault has what the server has',
      () async {
        final user = someone('cut');
        await control('fill', {
          'user': user,
          'count': 250,
          'server': way.server,
        });
        final proxy = await Fault.open({'to': way.to});
        addTearDown(proxy.shut);
        final (_, box) = await openBox(user);
        var reader = FolderReader(box);
        const limits = ServerLimits(
          connect: Duration(seconds: 5),
          silence: Duration(seconds: 1),
        );
        Future<void> round({int? port}) async {
          final session = await imap(
            user,
            at: port == null ? server(way.port) : serverAt(port),
            limits: limits,
          );
          try {
            await reader.catchUp(
              session,
              await inboxOf(box, session),
              since: long,
              resyncs: way.resyncs,
            );
          } finally {
            session.close();
          }
        }

        final random = Random(7);
        final ends = <String, int>{};
        for (var i = 0; i < cuts; i++) {
          final isDown = random.nextInt(10) < 8;
          // The first rounds end while the folder is read for the first time.
          final at =
              1 +
              random.nextInt(
                !isDown
                    ? 700
                    : i < 10
                    ? 200000
                    : 6000,
              );
          await proxy.change({
            'to': way.to,
            'cut${isDown ? 'Down' : 'Up'}': at,
            'how': i % 20 == 0
                ? 'stall'
                : ['close', 'reset'][random.nextInt(2)],
            'piece': [7, 100, 65536][random.nextInt(3)],
          });
          if (i % 3 == 0) {
            await control('stir', {
              'user': user,
              'count': 5,
              'seed': 100 + i,
              'server': way.server, //
            });
          }
          // As if the app had started again.
          if (i % 7 == 0) reader = FolderReader(box);
          String end;
          try {
            await round(port: proxy.port);
            end = 'done';
          } on MailFault catch (fault) {
            end = fault.problem.name;
          }
          ends[end] = (ends[end] ?? 0) + 1;
          if (i % 10 == 9) {
            await round();
            final folder = await inboxIn(box);
            expect(await mirror(box, folder.id), await truth(user, way.server));
          }
        }
        expect(ends.keys, isNot(contains('unreadable')));
        expect(ends.keys.toSet().difference({'done'}), isNotEmpty);

        // Every number means another mail now.
        await control('uidvalidity', {
          'user': user, 'folder': 'INBOX', 'value': 4000000000, //
          'server': way.server,
        });
        final before = (await box.allMails(limit: 200)).length;
        await round();
        final folder = await inboxIn(box);
        expect(folder.uidValidity, 4000000000);
        expect(await mirror(box, folder.id), await truth(user, way.server));
        expect((await box.allMails(limit: 200)).length, before);
      },
    );
  }

  test('only the last weeks come first, and older ones in portions', () async {
    final user = someone('old');
    // One every 37 minutes, back from 1 December 2026: 2,000 are 51 days.
    await control('fill', {'user': user, 'count': 2000});
    final (_, box) = await openBox(user);
    final session = await imap(user);
    addTearDown(session.close);
    final inbox = await inboxOf(box, session);
    final reader = FolderReader(box);
    final watch = Stopwatch()..start();
    await reader.catchUp(session, inbox, since: DateTime.utc(2026, 11, 20));
    printOnFailure('first round: ${watch.elapsed}');
    final first = (await box.knownUids(inbox)).length;
    expect(first, inInclusiveRange(400, 800));
    expect(reader.hasOlder(inbox), isTrue);
    var rounds = 0;
    while (await reader.readOlder(session, inbox)) {
      expect((await box.knownUids(inbox)).length, first + 200 * ++rounds);
    }
    expect((await box.knownUids(inbox)).length, 2000);
    expect(reader.hasOlder(inbox), isFalse);
  });

  test('a change of an older mail leaves no gap', () async {
    final user = someone('older');
    await control('fill', {'user': user, 'count': 700});
    final (_, box) = await openBox(user);
    for (final resyncs in [true, false]) {
      final session = await imap(user), other = await imap(user);
      final inbox = await inboxOf(box, session);
      final reader = FolderReader(box);
      Future<List<int>> known() async {
        await reader.catchUp(
          session,
          inbox,
          since: DateTime.utc(2026, 11, 30),
          resyncs: resyncs,
        );
        return [...(await box.knownUids(inbox)).keys];
      }

      final before = await known();
      expect(before, [for (var uid = 301; uid <= 700; uid++) uid]);
      await other.select('INBOX');
      await other.mark([3], add: MailFlags(const [MailFlag.flagged]));
      await other.mark([3], remove: MailFlags(const [MailFlag.flagged]));
      expect(await known(), before);
      session.close();
      other.close();
    }
  });

  test(
    'a first round that was interrupted further down is not undone',
    () async {
      final user = someone('further');
      await control('fill', {'user': user, 'count': 900});
      final (_, box) = await openBox(user);
      final proxy = await Fault.open({'to': 'imaps', 'cutDown': 260000});
      addTearDown(proxy.shut);
      final cut = await imap(user, at: serverAt(proxy.port));
      final inbox = await inboxOf(box, cut);
      await expectLater(
        FolderReader(box).catchUp(cut, inbox, since: long),
        throwsA(isA<MailFault>()),
      );
      cut.close();
      final before = [...(await box.knownUids(inbox)).keys];
      expect(before.length, inInclusiveRange(250, 850));

      final session = await imap(user), other = await imap(user);
      addTearDown(session.close);
      addTearDown(other.close);
      await other.select('INBOX');
      final gone = before.first + 5;
      await other.mark([gone], add: MailFlags(const [MailFlag.deleted]));
      await other.expunge(gone);
      // By now only the newest ones would have to come.
      await FolderReader(box)
          .catchUp(session, inbox, since: DateTime.utc(2026, 12, 2));
      final after = [...(await box.knownUids(inbox)).keys];
      expect(after, containsAll([...before]..remove(gone)));
      expect(after, isNot(contains(gone)));
      final present = await other.uidsBetween(after.first, after.last);
      expect(after, present);
    },
  );

  test('a mail that others mark as deleted goes, and comes back', () async {
    final user = someone('deleted');
    await deliver(user, [for (var i = 0; i < 3; i++) inventedMail(to: user)]);
    final (_, box) = await openBox(user);
    for (final resyncs in [true, false]) {
      final session = await imap(user), other = await imap(user);
      final inbox = await inboxOf(box, session);
      final reader = FolderReader(box);
      await other.select('INBOX');
      Future<Iterable<int>> known() async {
        await reader.catchUp(session, inbox, since: long, resyncs: resyncs);
        return (await box.knownUids(inbox)).keys;
      }

      final deleted = MailFlags(const [MailFlag.deleted]);
      expect(await known(), [1, 2, 3]);
      await other.mark([2], add: deleted);
      expect(await known(), [1, 3]);
      await other.mark([2], remove: deleted);
      expect(await known(), [1, 2, 3]);
      session.close();
      other.close();
    }
  });

  group('a desk', () {
    late String user;
    setUp(() => user = someone('desk'));

    Future<VaultMailDesk> withAccount({
      MailServer? incoming,
      MailServer? outgoing,
      MailStorage? within,
    }) async {
      final desk = await openDesk(within ?? storage);
      addTearDown(desk.close);
      if (desk.accounts.isEmpty) {
        await desk.addAccount(
          confirmed: typedHere,
          address: user,
          password: password,
          settings: settingsOf(user, incoming: incoming, outgoing: outgoing),
        );
      }
      return desk;
    }

    Future<String> failure(Future<Object?> act) async {
      try {
        await act;
        return 'none';
      } on MailException catch (error) {
        return error.failure.name;
      }
    }

    test('says in its own words why an account cannot be added', () async {
      final desk = await openDesk(storage);
      addTearDown(desk.close);
      final wrong = await Fault.open({
        'greeting': '', 'script': <Object>[], 'tls': 'wrongName', //
      });
      addTearDown(wrong.shut);
      Future<String> add({
        String? word,
        MailServer? incoming,
        MailServer? outgoing,
        String? address,
      }) => failure(
        desk.addAccount(
          confirmed: typedHere,
          address: address ?? user,
          password: word ?? password,
          settings: settingsOf(user, incoming: incoming, outgoing: outgoing),
        ),
      );

      expect(await add(word: 'no'), 'wrongPassword');
      expect(await add(word: ''), 'wrongPassword');
      expect(await add(address: 'nobody'), 'invalidAddress');
      expect(await add(incoming: serverAt(wrong.port)), 'badCertificate');
      expect(await add(outgoing: serverAt(wrong.port)), 'badCertificate');
      expect(await add(incoming: serverAt(1)), 'noConnection');
      expect(await add(incoming: server('IMAP')), 'notEncrypted');
      // Nothing of these attempts is left.
      expect(desk.accounts, isEmpty);
      expect(
        (await wrong.records()).map((one) => one['received']),
        everyElement(0),
      );
      expect(await add(), 'none');
      expect(await add(), 'alreadyAdded');
      expect(desk.accounts.single.address, user);
    });

    test(
      'stops at a password that is refused, and goes on with another',
      () async {
        var desk = await withAccount();
        final id = desk.accounts.single.id;
        await desk.close();
        // Somebody has changed it at the provider.
        final passwords = await MailPasswords.open(storage);
        await passwords.keep(id, 'former');
        desk = await openDesk(storage);
        addTearDown(desk.close);
        await comes(
          'it stops',
          () => desk.accounts.single.state == MailAccountState.stopped,
        );
        expect(desk.accounts.single.problem, MailFailure.wrongPassword);
        expect(await failure(desk.renewPassword(id, 'wrong')), 'wrongPassword');
        await desk.renewPassword(id, password);
        await comes(
          'it goes on',
          () => desk.accounts.single.state == MailAccountState.online,
        );
        await deliver(user, [inventedMail(to: user)]);
        await comes('mail', () => desk.talks.isNotEmpty);
      },
    );

    test('finds the server again after the connection was lost', () async {
      final proxy = await Fault.open({'to': 'imaps'});
      addTearDown(proxy.shut);
      final desk = await withAccount(incoming: serverAt(proxy.port));
      await comes(
        'online',
        () => desk.accounts.single.state == MailAccountState.online,
      );
      // Every new connection ends before it has said anything, and the old ones
      // with the change.
      await proxy.change({'to': 'imaps', 'cutDown': 1, 'how': 'reset'});
      await control('stir', {'user': user, 'count': 1, 'seed': 1});
      await deliver(user, [inventedMail(to: user)]);
      await proxy.change({'to': 'imaps'});
      await desk.refresh();
      await comes('the mail', () => desk.talks.isNotEmpty);
    });

    test('closes every connection at once while it waits for mail', () async {
      final proxy = await Fault.open({'to': 'imaps'});
      addTearDown(proxy.shut);
      final desk = await withAccount(incoming: serverAt(proxy.port));
      await comes(
        'IDLE',
        () async => (await proxy.records()).any(
          (one) => !(one['done'] as bool) && '${one['heard']}'.contains('IDLE'),
        ),
      );
      final clock = Stopwatch()..start();
      await desk.close();
      await storage.closeAll();
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      await comes(
        'the end of all of them',
        () async => (await proxy.records()).every((one) => one['done'] as bool),
      );
      final count = (await proxy.records()).length;
      // Nobody begins again.
      await staysSo(
        () => desk.talks.length,
        0,
        time: const Duration(seconds: 1),
      );
      expect((await proxy.records()).length, count);
      expect(await failure(desk.refresh()), 'closed');
    });

    test(
      'a program that ends during the first round goes on with it',
      () async {
        await control('fill', {'user': user, 'count': 600});
        final desk = await withAccount();
        await comes('some mails', () => desk.talks.isNotEmpty);
        // What is on the disk at this moment is what a kill would leave.
        late final MailStorage left;
        await desk.close();
        left = storage.snapshot();
        addTearDown(left.dispose);
        final again = await withAccount(within: left);
        await comes(
          'all of it',
          () =>
              again.accounts.single.state == MailAccountState.online &&
              !again.accounts.single.isFirstSync,
        );
        await again.close();
        await left.closeAll();
        final store = await left.openStore();
        addTearDown(store.close);
        final box = await store.box((await store.accounts()).single.id);
        final inbox = (await box.folders()).firstWhere(
          (folder) => folder.role == FolderRole.inbox,
        );
        expect(await mirror(box, inbox.id), await truth(user, 'dovecot'));
      },
    );
  });

  group('sending', () {
    test('cut after every few bytes: nothing goes out twice, and nothing is called unsent that went out', () async {
      final user = someone('from'), to = someone('to');
      final proxy = await Fault.open({'to': 'smtps'});
      addTearDown(proxy.shut);
      final (_, box) = await openBox(user);
      final account = (await storage.openStore()).accounts();
      final queue = QueueRunner(box, () async => (await account).single);
      const limits = ServerLimits(
        connect: Duration(seconds: 5),
        silence: Duration(seconds: 2),
        taking: Duration(seconds: 2),
      );
      final states = <int, EntryState?>{};
      final subjects = <int, String>{};

      Future<void> attempt(String subject) async {
        final bytes = inventedMail(from: user, to: to, subject: subject);
        final head = bytes.sublist(
          0,
          String.fromCharCodes(bytes).indexOf('\r\n\r\n') + 4,
        );
        final [read] = await readHeads([head]);
        final sent = await box.send(
          read!.toNewMail(
            head: head,
            size: bytes.length,
            received: DateTime.now(),
          ),
          Stream.value(bytes),
          SendWork(sender: user, recipients: [to]),
        );
        subjects[sent.mailId] = subject;
        try {
          final session = await smtp(
            user,
            at: serverAt(proxy.port),
            limits: limits,
          );
          await queue.send(session, sent.entryId);
          session.close();
        } on MailFault {
          // It never began.
        }
        final entry = (await box.entries(mailId: sent.mailId)).firstOrNull;
        states[sent.mailId] = entry?.work is SendWork ? entry!.state : null;
      }

      await attempt('whole');
      final first = (await proxy.records()).single;
      for (final (way, all) in [
        ('Down', first['sent'] as int),
        ('Up', first['received'] as int),
      ]) {
        for (var at = 1; at <= all + 1; at += 3) {
          await proxy.change({
            'to': 'smtps',
            'cut$way': at,
            'how': at.isEven ? 'close' : 'reset', //
          });
          await attempt('$way$at');
        }
      }
      expect(states.values.toSet(), {
        null, EntryState.waiting, EntryState.unknown, //
      });
      // The last one is whole, and nothing overtakes it.
      await proxy.change({'to': 'smtps'});
      await attempt('end');
      final reading = await imap(to);
      addTearDown(reading.close);
      Future<List<String>> arrived() async {
        final opened = await reading.select('INBOX');
        if (opened.count == 0) return const [];
        final heads = await reading.heads([
          for (var uid = 1; uid < opened.uidNext; uid++) uid,
        ], longest: 1000);
        return [
          for (final head in await readHeads([...heads.values])) head!.subject,
        ];
      }

      await comes(
        'the last one',
        () async => (await arrived()).contains('end'),
      );
      final here = await arrived();
      expect(here.toSet(), hasLength(here.length));
      for (final MapEntry(key: mail, value: state) in states.entries) {
        final came = here.contains(subjects[mail]);
        if (state == null) expect(came, isTrue, reason: subjects[mail]);
        if (state == EntryState.waiting) {
          expect(came, isFalse, reason: subjects[mail]);
        }
      }
    });

    test(
      'a mail whose end nobody knows stays unknown until it is found',
      () async {
        final user = someone('from');
        await makeFolders(user, ['Sent']);
        // The server takes the mail and never says so.
        final mute = await Fault.open({
          'greeting': '220 hello\r\n',
          'script': [
            ['^EHLO', '250-example.org\r\n250 AUTH PLAIN\r\n'],
            ['^AUTH', '235 fine\r\n'],
            ['^DATA', '354 go on\r\n'],
            [
              r'^\.$',
              [
                {'reset': true},
              ],
            ],
            ['^(MAIL|RCPT)', '250 fine\r\n'],
          ],
        });
        addTearDown(mute.shut);
        final desk = await openDesk(storage);
        addTearDown(desk.close);
        final account = await desk.addAccount(
          confirmed: typedHere,
          address: user,
          password: password,
          settings: settingsOf(user, outgoing: serverAt(mute.port)),
        );
        final id = await desk.write(
          accountId: account.id,
          to: ['anna@example.net'], //
          subject: 'Once',
          text: 'Only once',
        );
        final talk = await desk.openTalk(id);
        await comes(
          'unknown',
          () => talk.mails.single.sending == MailSendState.unknown,
        );
        Future<int> tries() async => [
          for (final one in await mute.records())
            if ('${one['heard']}'.contains('\r\n.\r\n')) one,
        ].length;
        expect(await tries(), 1);
        await desk.refresh();
        await staysSo(
          () => talk.mails.single.sending,
          MailSendState.unknown,
          time: const Duration(seconds: 3),
        );
        expect(await tries(), 1);
        await expectLater(
          desk.sendAgain(account.id, talk.mails.single.id),
          throwsA(isA<MailException>()),
        );
        // The copy of the server turns up.
        final raw = await talk.source(talk.mails.single.id);
        await deliver(user, [raw], folder: 'Sent');
        await comes(
          'sent',
          () => talk.mails.single.sending == MailSendState.sent,
        );
        expect(talk.mails, hasLength(1));
      },
    );

    test(
      'a mail that waits only to be taken back goes out before a lock',
      () async {
        final user = someone('from'), to = someone('to');
        final desk = await openDesk(storage, undo: const Duration(minutes: 1));
        addTearDown(desk.close);
        final account = await desk.addAccount(
          confirmed: typedHere,
          address: user,
          password: password,
          settings: settingsOf(user), //
        );
        await comes(
          'online',
          () => desk.accounts.single.state == MailAccountState.online,
        );
        await desk.write(
          accountId: account.id,
          to: [to],
          subject: 'Bye',
          text: 'Bye', //
        );
        final clock = Stopwatch()..start();
        await desk.close();
        await storage.closeAll();
        expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
        await comes('it', () async => (await stateOf(to, 'INBOX')).length == 1);
        final again = await openDesk(storage);
        addTearDown(again.close);
        expect(await again.countUnsent(account.id), 0);
        await comes(
          'its copy',
          () async => (await stateOf(user, 'Sent')).length == 1,
        );
        expect(await stateOf(to, 'INBOX'), hasLength(1));
      },
    );

    test('a recipient that is refused is named as the reason', () async {
      final user = someone('from');
      final desk = await openDesk(storage, undo: const Duration(seconds: 1));
      addTearDown(desk.close);
      final account = await desk.addAccount(
        confirmed: typedHere,
        address: user,
        password: password,
        settings: settingsOf(user), //
      );
      final id = await desk.write(
        accountId: account.id,
        to: ['nobody@example.org'], //
        subject: 'x',
        text: 'Words\nof mine',
      );
      final talk = await desk.openTalk(id);
      expect(talk.mails.single.sendsAt, isNotNull);
      await comes(
        'not sent',
        () => talk.mails.single.sending == MailSendState.notSent,
      );
      expect(talk.mails.single.sendingProblem, MailFailure.recipientRefused);
      expect(await desk.countUnsent(account.id), 1);
      final mail = talk.mails.single.id;
      expect(
        (await desk.takeBackMail(account.id, mail)).text,
        'Words\nof mine',
      );
      expect(await desk.countUnsent(account.id), 0);
      await comes('nothing left', () => desk.talks.isEmpty);
    });
  });

  group('the copy of a sent mail', () {
    /// Sends one and returns what is left to do with it.
    Future<int> send(
      MailBox box,
      QueueRunner queue,
      String user,
      String id, {
      DateTime? at,
    }) async {
      final bytes = inventedMail(from: user, to: user, subject: id, id: id);
      final head = bytes.sublist(
        0,
        String.fromCharCodes(bytes).indexOf('\r\n\r\n') + 4,
      );
      final [read] = await readHeads([head]);
      final sent = await box.send(
        read!.toNewMail(
          head: head,
          size: bytes.length,
          received: at ?? DateTime.now(),
        ),
        Stream.value(bytes),
        SendWork(sender: user, recipients: [user]),
      );
      final session = await smtp(user);
      await queue.send(session, sent.entryId);
      session.close();
      final [entry] = await box.entries(mailId: sent.mailId);
      expect(entry.work, isA<UploadWork>());
      return sent.mailId;
    }

    test('is there once, wherever putting it there was cut', () async {
      final user = someone('copy');
      await makeFolders(user, ['Sent']);
      final (store, box) = await openBox(user);
      final account = (await store.accounts()).single;
      final app = MailAccount(
        id: account.id,
        address: user,
        userName: user,
        incoming: account.incoming,
        outgoing: account.outgoing,
        sentCopy: SentCopy.app,
      );
      final queue = QueueRunner(box, () async => app, now: now);
      final proxy = await Fault.open({'to': 'imaps'});
      addTearDown(proxy.shut);
      final random = Random(11);
      final clean = await imap(user);
      addTearDown(clean.close);
      await inboxOf(box, clean);
      final ends = <EntryState?>{};
      for (var i = 0; i < 20; i++) {
        final mail = await send(box, queue, user, 'copy$i@example.org');
        await proxy.change({
          'to': 'imaps',
          if (i.isEven)
            'cutUp': 250 + random.nextInt(900)
          else
            'cutDown': 900 + random.nextInt(900),
          'how': ['close', 'reset'][random.nextInt(2)],
        });
        try {
          final session = await imap(user, at: serverAt(proxy.port));
          addTearDown(session.close);
          await queue.doNext(session);
          session.close();
        } on MailFault {
          // Cut. The next connection finds out how far it came.
        }
        ends.add((await box.entries(mailId: mail)).firstOrNull?.state);
        await queue.resolve(clean);
        ahead += const Duration(hours: 1);
        await queue.doNext(clean);
        expect(await box.entries(mailId: mail), isEmpty);
        expect(await stateOf(user, 'Sent'), hasLength(i + 1));
      }
      expect(ends, containsAll(<EntryState?>[null, EntryState.unknown]));
    });

    test('is left to a server that keeps one, unless it does not', () async {
      final user = someone('kept');
      await makeFolders(user, ['Sent']);
      final (_, box) = await openBox(user);
      final session = await imap(user);
      addTearDown(session.close);
      await inboxOf(box, session);
      final account = MailAccount(
        address: user,
        userName: user,
        incoming: server('IMAPS'),
        outgoing: server('SMTPS'),
      );
      final queue = QueueRunner(box, () async => account, now: now);
      // The server puts it there a moment later, with a line of its own.
      final kept = await send(box, queue, user, 'kept@example.org');
      await queue.doNext(session);
      expect(await box.entries(mailId: kept), hasLength(1));
      expect(await stateOf(user, 'Sent'), isEmpty);
      await deliver(user, [
        inventedMail(subject: 'kept@example.org', id: 'kept@example.org'),
      ], folder: 'Sent');
      ahead += const Duration(seconds: 21);
      await queue.doNext(session);
      expect(await box.entries(mailId: kept), isEmpty);
      expect(await stateOf(user, 'Sent'), hasLength(1));
      // This one it forgets.
      final lost = await send(
        box,
        queue,
        user,
        'lost@example.org',
        at: now().subtract(QueueRunner.copyTime),
      );
      await queue.doNext(session);
      expect(await box.entries(mailId: lost), isEmpty);
      expect(await stateOf(user, 'Sent'), hasLength(2));
    });
  });

  group('what the user changes', () {
    for (final old in [false, true]) {
      test(
        'happens once, wherever it was cut (${old ? 'old' : 'new'} server)',
        () async {
          final name = old ? 'old' : 'dovecot',
              port = old ? 'OLD_IMAPS' : 'IMAPS';
          final user = someone('moves');
          await makeFolders(user, ['Trash'], at: server(port));
          final (_, box) = await openBox(user);
          final queue = QueueRunner(
            box,
            () async => throw StateError('unused'),
          );
          final reader = FolderReader(box);
          final proxy = await Fault.open({'to': old ? 'oldImaps' : 'imaps'});
          addTearDown(proxy.shut);
          final random = Random(3);
          for (var i = 0; i < 12; i++) {
            final subject = 'number$i';
            await deliver(user, [
              inventedMail(to: user, subject: subject),
            ], at: server(port));
            final clean = await imap(user, at: server(port));
            final inbox = await inboxOf(box, clean);
            final trash = (await box.folders())
                .firstWhere((f) => f.path == 'Trash')
                .id;
            await reader.catchUp(clean, inbox, since: long);
            final mail = (await box.page(inbox)).mails.first.mail;
            expect(mail.subject, subject);
            await box.enqueue([
              (mail.id, const FlagWork(add: MailFlags.seen)),
              (mail.id, MoveWork(from: inbox, to: trash)),
            ]);
            await proxy.change({
              'to': old ? 'oldImaps' : 'imaps',
              // Signing in takes about 300 up and 900 down.
              if (random.nextBool())
                'cutUp': 150 + random.nextInt(400)
              else
                'cutDown': 500 + random.nextInt(1500),
              'how': ['close', 'reset'][random.nextInt(2)],
            });
            try {
              final session = await imap(user, at: serverAt(proxy.port));
              addTearDown(session.close);
              while (await queue.doNext(session) != null) {}
              session.close();
            } on MailFault {
              // Cut. The next connection finds out how far it came.
            }
            await queue.resolve(clean);
            await comes('the queue is empty', () async {
              await queue.doNext(clean);
              for (final entry in await box.entries()) {
                // Its pause is not what is tested here.
                if (entry.state == EntryState.waiting) {
                  final ends = await box
                      .begin([entry.id])
                      .onError<AccountException>((_, _) => const []);
                  for (final one in ends) {
                    await box.settle(
                      one.id,
                      EntryPostponed(DateTime.now(), EntryProblem.noConnection),
                    );
                  }
                }
              }
              return (await box.entries()).isEmpty;
            });
            clean.close();
            final there = await stateOf(user, 'Trash', server: name);
            expect(there, hasLength(i + 1), reason: 'after number $i');
            expect(there.every((flags) => flags.contains(r'\Seen')), isTrue);
            final left = await stateOf(user, 'INBOX', server: name);
            expect(
              left.where((flags) => !flags.contains(r'\Deleted')),
              isEmpty,
            );
          }
        },
      );
    }
  });
}
