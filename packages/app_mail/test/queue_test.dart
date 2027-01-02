// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What waits to be told to a server, and that nothing is sent twice.
library;

import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';

const _seen = FlagWork(add: MailFlags.seen);

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox;
  late int archive;
  var now = start;

  Future<void> reopen() async {
    await store.close();
    await storage.closeAll();
    store = await storage.openStore(now: () => now);
    box = await store.box((await store.accounts()).single.id);
  }

  setUp(() async {
    now = start.add(const Duration(days: 20));
    storage = await MailStorage.temporary();
    store = await storage.openStore(now: () => now);
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX');
    archive = await box.folder('Archive');
    await box.arrive(inbox, {
      for (var i = 1; i < 4; i++) i: inventedMail(i, subject: '$i'),
    });
  });
  tearDown(() async {
    await store.close();
    await storage.dispose();
  });

  Future<EntryState?> stateOf(int id) async =>
      (await box.entries()).where((entry) => entry.id == id).firstOrNull?.state;

  Future<List<int>> unread(int folder) async => [
    for (final one in (await box.page(folder)).mails)
      if (!one.flags.has(MailFlag.seen)) one.mail.id,
  ];

  final outgoing = inventedMail(50, sender: 'anna@example.org');
  Stream<List<int>> bytesOf(NewMail mail) =>
      Stream.fromIterable([mail.head, List.filled(100, 65)]);
  final toBob = SendWork(
    sender: 'anna@example.org',
    recipients: ['bob@example.net', 'hidden@example.net'],
  );
  Future<({int mailId, int entryId})> send({DateTime? due}) =>
      box.send(outgoing, bytesOf(outgoing), toBob, due: due);

  test('a change shows at once and is only the wish of the user', () async {
    final [flag, move] = await box.enqueue([
      (1, _seen),
      (2, MoveWork(from: inbox, to: archive)),
    ]);
    expect(await box.subjects(inbox), ['3', '1']);
    expect(await unread(inbox), [3]);
    final folder = (await box.folders()).firstWhere((f) => f.id == inbox);
    expect((folder.count, folder.unread), (2, 1));
    expect(await box.knownUids(inbox), {
      1: MailFlags.none,
      2: MailFlags.none,
      3: MailFlags.none,
    });
    // What the server says meanwhile does not undo it.
    await box.applyNews(
      FolderNews(
        folderId: inbox,
        uidValidity: 1,
        flags: {
          1: MailFlags([MailFlag.flagged]),
        },
      ),
    );
    final [place] = await box.placesOf(1);
    expect(place.flags, MailFlags([MailFlag.flagged]));
    expect(place.shownFlags, MailFlags([MailFlag.flagged, MailFlag.seen]));

    // Taken back before it began: as if it had never been.
    await box.cancel([flag, move]);
    expect(await box.entries(), isEmpty);
    expect(await box.subjects(inbox), ['3', '2', '1']);
    expect(await unread(inbox), hasLength(3));
  });

  test('a change that is done leaves what the server said', () async {
    final [id] = await box.enqueue([(1, MoveWork(from: inbox, to: archive))]);
    final [begun] = await box.begin([id]);
    expect(begun.state, EntryState.onItsWay);
    expect(begun.tries, 1);
    expect([for (final p in begun.places) (p.uidValidity, p.uid)], [(1, 1)]);
    await box.settle(
      id,
      EntryDone(
        news: [
          FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 1)]),
          FolderNews(
            folderId: archive,
            uidValidity: 1,
            arrived: [ArrivedCopy(8, MailFlags.none, 1)],
          ),
        ],
      ),
    );
    expect(await box.entries(), isEmpty);
    expect(await box.subjects(inbox), ['3', '2']);
    expect(await box.subjects(archive), ['1']);
  });

  test('a refused change shows the truth again', () async {
    final [id] = await box.enqueue([(1, _seen)]);
    await box.begin([id]);
    await box.settle(id, const EntryFailed(EntryProblem.refused));
    expect(await unread(inbox), contains(1));
    final [entry] = await box.entries();
    expect(entry.state, EntryState.failed);
    expect(entry.problem, EntryProblem.refused);
    // Nothing tries it again by itself.
    expect(await box.readyEntries(), isEmpty);
    await box.retry(id);
    expect(await unread(inbox), isNot(contains(1)));
    expect((await box.readyEntries()).single.id, id);
  });

  test('nothing overtakes what is open about the same mail', () async {
    final [first, other, second] = await box.enqueue([
      (1, _seen),
      (2, _seen),
      (1, const FlagWork(remove: MailFlags.seen)),
    ]);
    Future<List<int>> ready() async => [
      for (final entry in await box.readyEntries()) entry.id,
    ];
    expect(await ready(), [first, other]);
    await expectLater(
      box.begin([second]),
      failsWith(AccountFailure.wrongState),
    );
    await box.begin([first, other]);
    expect(await ready(), isEmpty);
    await box.settle(first, const EntryUnknown(EntryProblem.noConnection));
    expect(await ready(), isEmpty);
    // The later wish is what shows.
    expect(await unread(inbox), containsAll([1]));
    await box.settle(first, const EntryFailed(EntryProblem.refused));
    expect(await ready(), [second]);
  });

  test('all begin or none', () async {
    final [a, b] = await box.enqueue([(1, _seen), (2, _seen)]);
    await box.begin([b]);
    await expectLater(box.begin([a, b]), failsWith(AccountFailure.wrongState));
    expect(await stateOf(a), EntryState.waiting);
    await expectLater(box.cancel([a, b]), failsWith(AccountFailure.wrongState));
    expect(await box.entries(), hasLength(2));
    for (final work in [
      () => box.begin([99]),
      () => box.cancel([99]),
      () => box.retry(99),
      () => box.settle(99, const EntryDone()),
    ]) {
      await expectLater(work(), refuses(RefusalReason.notFound));
    }
  });

  group('a mail', () {
    test('waits until its time, and can be taken back until then', () async {
      final sent = await send(due: now.add(const Duration(seconds: 10)));
      expect(await box.readyEntries(), isEmpty);
      await expectLater(
        box.begin([sent.entryId]),
        failsWith(AccountFailure.wrongState),
      );
      now = now.add(const Duration(seconds: 10));
      final [entry] = await box.readyEntries();
      final work = entry.work as SendWork;
      expect(work.sender, 'anna@example.org');
      expect(work.recipients, ['bob@example.net', 'hidden@example.net']);
      final raw = (await box.raw(sent.mailId))!;
      expect(await raw.read(0, 1 << 20), [
        ...outgoing.head,
        ...List.filled(100, 65),
      ]);
      await box.cancel([sent.entryId]);
      await box.forgetLost(now);
      expect(await box.mail(sent.mailId), isNull);
      expect(await box.raw(sent.mailId), isNull);
    });

    test('begins once, however many ask', () async {
      final sent = await send();
      final results = await Future.wait([
        for (var i = 0; i < 5; i++)
          box
              .begin([sent.entryId])
              .then((_) => true)
              .onError<AccountException>((_, _) => false),
      ]);
      expect(results.where((begun) => begun), hasLength(1));
    });

    test('that was on its way when the app ended never goes again', () async {
      final sent = await send();
      await box.begin([sent.entryId]);
      await reopen();
      final [entry] = await box.entries();
      expect(entry.state, EntryState.unknown);
      expect(entry.problem, EntryProblem.interrupted);
      now = now.add(const Duration(days: 400));
      expect(await box.readyEntries(), isEmpty);
      await expectLater(
        box.begin([sent.entryId]),
        failsWith(AccountFailure.wrongState),
      );
      // Not by a mistake of the code that sends either.
      await expectLater(
        box.settle(
          sent.entryId,
          EntryPostponed(now, EntryProblem.noConnection),
        ),
        failsWith(AccountFailure.wrongState),
      );
      await expectLater(
        box.retry(sent.entryId),
        failsWith(AccountFailure.wrongState),
      );
      await box.forgetLost(now);
      expect(await box.raw(sent.mailId), isNotNull);
      // Only the user, who was told.
      await box.retry(sent.entryId, mayRepeat: true);
      expect((await box.readyEntries()).single.id, sent.entryId);
    });

    test('that certainly did not leave goes again by itself', () async {
      final sent = await send();
      await box.begin([sent.entryId]);
      final later = now.add(const Duration(minutes: 5));
      await box.settle(
        sent.entryId,
        EntryPostponed(later, EntryProblem.noConnection),
      );
      expect(await box.readyEntries(), isEmpty);
      now = later;
      expect((await box.begin([sent.entryId])).single.tries, 2);
    });

    test('is found again in the folder for sent ones', () async {
      final sentFolder = await box.folder('Sent', role: FolderRole.sent);
      final sent = await send();
      await box.begin([sent.entryId]);
      await box.settle(
        sent.entryId,
        EntryDone(next: [UploadWork(to: sentFolder)]),
      );
      final [upload] = await box.readyEntries();
      expect((upload.work as UploadWork).to, sentFolder);
      expect((upload.work as UploadWork).flags, MailFlags.seen);
      await box.begin([upload.id]);
      // The server has it but the answer was lost, and the sync brings it.
      await box.settle(
        upload.id,
        const EntryUnknown(EntryProblem.noConnection),
      );
      await box.arrive(sentFolder, {1: outgoing});
      expect((await box.placesOf(sent.mailId)).single.folderId, sentFolder);
      await box.settle(upload.id, const EntryDone());
      expect(await box.entries(), isEmpty);
      expect(await box.allMails(), hasLength(4));
    });

    test('stays for a while after it was sent', () async {
      now = now.add(const Duration(days: 1));
      final sent = await send();
      now = now.add(const Duration(days: 1));
      await box.begin([sent.entryId]);
      await box.settle(sent.entryId, const EntryDone());
      await box.forgetLost(now.subtract(const Duration(minutes: 1)));
      expect(await box.mail(sent.mailId), isNotNull);
      await box.forgetLost(now);
      expect(await box.mail(sent.mailId), isNull);
    });

    test('of which not all is here is never sent', () async {
      for (final bytes in <Stream<List<int>>>[
        Stream.fromIterable([outgoing.head]),
        Stream.fromIterable([List.filled(outgoing.size, 65)]),
        Stream.fromIterable([outgoing.head.sublist(0, 9)]),
        () async* {
          yield outgoing.head;
          throw const AccountException(AccountFailure.unreachable);
        }(),
      ]) {
        await expectLater(
          box.send(outgoing, bytes, toBob),
          throwsA(isA<AccountException>()),
        );
      }
      expect(await box.entries(), isEmpty);
      expect(await box.allMails(), hasLength(3));
      expect(await box.rawStore.mailIds(), isEmpty);
    });

    test('is safe from tidying while it is put together', () async {
      final more = StreamController<List<int>>();
      final sending = box.send(outgoing, more.stream, toBob);
      more.add(outgoing.head);
      while ((await box.allMails()).length < 4) {
        await Future<void>.delayed(Duration.zero);
      }
      await box.forgetLost(now.add(const Duration(days: 1)));
      more.add(List.filled(100, 65));
      await more.close();
      expect(await box.raw((await sending).mailId), isNotNull);
    });

    test('is sent by no other way than with its bytes', () async {
      for (final work in [toBob, UploadWork(to: archive)]) {
        await expectLater(box.enqueue([(1, work)]), refuses());
      }
      final sent = await send();
      await box.begin([sent.entryId]);
      await expectLater(
        box.settle(sent.entryId, EntryDone(next: [toBob])),
        refuses(),
      );
      expect(await stateOf(sent.entryId), EntryState.onItsWay);
    });
  });

  test('changes that mean nothing are refused, all of a call', () async {
    for (final (mail, work) in [
      (1, const FlagWork()),
      (1, MoveWork(from: inbox, to: inbox)),
      (1, MoveWork(from: inbox, to: null)),
      (1, MoveWork(from: inbox, to: 99)),
      (99, _seen),
    ]) {
      await expectLater(
        box.enqueue([(2, _seen), (mail, work)]),
        failsWith(
          AccountFailure.refused,
          mail == 99 || (work is MoveWork && work.to == 99)
              ? RefusalReason.notFound
              : RefusalReason.invalidInput,
        ),
      );
    }
    expect(await box.entries(), isEmpty);
    expect(await unread(inbox), hasLength(3));
  });

  test('a wish outlasts a new UIDVALIDITY', () async {
    final [id] = await box.enqueue([(1, _seen)]);
    await box.openFolder(inbox, 2);
    final [begun] = await box.begin([id]);
    // The mail is not there, so there is nothing to tell the server.
    expect(begun.places, isEmpty);
    await box.settle(id, EntryPostponed(now, EntryProblem.noConnection));
    // It has the UID of another one before.
    await box.arrive(inbox, {3: inventedMail(1, subject: '1')}, uidValidity: 2);
    expect(await unread(inbox), isEmpty);
    expect((await box.begin([id])).single.places.single.uid, 3);
  });

  test('a folder that is gone fails what was to go there', () async {
    final [move, sending, flag] = await box.enqueue([
      (1, MoveWork(from: inbox, to: archive)),
      (2, MoveWork(from: inbox, to: archive)),
      (3, _seen),
    ]);
    await box.begin([sending]);
    await box.setFolders([ListedFolder(path: 'INBOX')]);
    final entries = {for (final e in await box.entries()) e.id: e};
    expect(entries[move]!.state, EntryState.failed);
    expect(entries[move]!.problem, EntryProblem.folderGone);
    expect((entries[move]!.work as MoveWork).to, isNull);
    // Perhaps it has worked before.
    expect(entries[sending]!.state, EntryState.onItsWay);
    expect(entries[flag]!.state, EntryState.waiting);
    expect(await box.subjects(inbox), ['3', '1']);
    await expectLater(box.retry(move), failsWith(AccountFailure.wrongState));
    await box.cancel([move]);
  });

  test('a recipient that could be read as more is refused', () {
    for (final address in [
      '',
      'a@example.org\r\nRCPT TO:<b@example.org>',
      '${'a' * 400}@example.org',
    ]) {
      expect(
        () => SendWork(sender: 'anna@example.org', recipients: [address]),
        throwsA(isA<AccountException>()),
      );
    }
    expect(
      () => SendWork(sender: 'anna@example.org', recipients: []),
      refuses(),
    );
    expect(utf8.encode(toBob.recipients.last), isNotEmpty);
  });

  group('only the place that was decided about:', () {
    Future<(MailBox, int, int)> open() async {
      final storage = await MailStorage.temporary();
      addTearDown(storage.dispose);
      final store = await storage.openStore(now: () => start);
      addTearDown(store.close);
      final box = await store.box(
        (await store.addAccount(inventedAccount())).id,
      );
      final inbox = await box.folder('INBOX', role: FolderRole.inbox);
      final archive = await box.folder('Archive', role: FolderRole.archive);
      await box.arrive(inbox, {1: inventedMail(1)});
      return (box, inbox, archive);
    }

    FolderNews copy(int folder, int uid) => FolderNews(
      folderId: folder,
      uidValidity: 1,
      arrived: [ArrivedCopy(uid, MailFlags.none, 1)],
    );

    test('another copy that comes meanwhile is not moved', () async {
      final (box, inbox, archive) = await open();
      for (final (work, places) in <(EntryWork, int)>[
        (MoveWork(from: inbox, to: archive), 0),
        // The same mail is read, wherever it lies.
        (const FlagWork(add: MailFlags.seen), 1),
      ]) {
        final [id] = await box.enqueue([(1, work)]);
        final uid = (await box.placesOf(1)).single.uid;
        // Another device has taken it away, and the same mail comes once more.
        await box.applyNews(
          FolderNews(folderId: inbox, uidValidity: 1, gone: [(uid, uid)]),
        );
        await box.applyNews(copy(inbox, uid + 1));
        expect((await box.begin([id])).single.places, hasLength(places));
        await box.settle(id, const EntryDone());
      }
    });

    test('a mark goes along with a move of our own', () async {
      final (box, inbox, archive) = await open();
      final [move, mark] = await box.enqueue([
        (1, MoveWork(from: inbox, to: archive)),
        (1, const FlagWork(add: MailFlags.seen)),
      ]);
      await box.begin([move]);
      await box.openFolder(archive, 1);
      await box.settle(
        move,
        EntryDone(
          news: [
            FolderNews(folderId: inbox, uidValidity: 1, gone: const [(1, 1)]),
            copy(archive, 7),
          ],
        ),
      );
      final [begun] = await box.begin([mark]);
      expect(
        [for (final p in begun.places) (p.folderId, p.uid)],
        [(archive, 7)],
      );
    });
  });
}
