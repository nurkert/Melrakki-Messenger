// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the user takes back is back where it was, also if a connection broke on
// the way. Without a server; `undo_server_test.dart` has one.
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late MailBox box;
  late int inbox, trash, work;
  var now = DateTime.utc(2026, 12, 2);

  setUp(() async {
    now = DateTime.utc(2026, 12, 2);
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    final account = (await store.addAccount(inventedAccount('anna'))).id;
    await store.close();
    await storage.closeAll();
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
      now: () => now,
    );
    addTearDown(() => desk.close());
    box = desk.boxOf(account);
    inbox = await box.folder('INBOX', role: FolderRole.inbox);
    trash = await box.folder('Trash', role: FolderRole.trash);
    work = await box.folder('Work');
  });

  Future<List<MoveWork>> waiting() async => [
    for (final entry in await box.entries())
      if (entry.work case final MoveWork work) work,
  ];

  test('undo of a move of which nobody knows whether it was done', () async {
    await box.arrive(inbox, {1: const Letter().toMail(1)});
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    final step = await talk.putAway(MailShelf.trash);
    now = now.add(const Duration(seconds: 7));
    final [entry] = await box.entries();
    await box.begin([entry.id]);
    // The line broke after MOVE was sent.
    await box.settle(entry.id, const EntryUnknown(EntryProblem.noConnection));
    await step.takeBack();
    final left = await box.entries();
    // Either it is still to be resolved, or the way back waits behind it.
    expect(left, isNotEmpty, reason: 'nobody brings it back from the trash');
    expect((await waiting()).last.to, inbox);
  });

  test('undo brings a mail back into both of its folders', () async {
    final mail = const Letter(id: 'a@x').toMail(1);
    await box.arrive(inbox, {1: mail});
    await box.arrive(work, {1: mail});
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    final id = (await box.allMails()).single.id;
    final step = await talk.putAway(MailShelf.trash);
    now = now.add(const Duration(seconds: 7));
    // The server does both moves, and says where the copies are.
    await box.openFolder(trash, 1);
    var uid = 0;
    for (final entry in await box.entries()) {
      final [begun] = await box.begin([entry.id]);
      final from = (begun.work as MoveWork).from!;
      await box.settle(
        entry.id,
        EntryDone(
          news: [
            FolderNews(folderId: from, uidValidity: 1, gone: const [(1, 1)]),
            FolderNews(
              folderId: trash,
              uidValidity: 1,
              uidNext: 3,
              arrived: [ArrivedCopy(++uid, MailFlags.none, id)],
            ),
          ],
        ),
      );
    }
    await step.takeBack();
    // As QueueRunner._move does it: so many places in the folder it comes from.
    final back = await box.entries();
    expect(back, hasLength(2));
    final goes = <int, int>{};
    final gone = <int>{};
    for (final entry in back) {
      final MoveWork(:from, :to, :most) = entry.work as MoveWork;
      var left = most ?? 99;
      for (final place in await box.placesOf(id)) {
        if (place.folderId == from && left > 0 && gone.add(place.uid)) {
          left--;
          goes[to!] = (goes[to] ?? 0) + 1;
        }
      }
    }
    expect(goes, {inbox: 1, work: 1});
  });

  test('other servers: what the old one said of its UIDs is void', () async {
    await box.arrive(inbox, {1: const Letter().toMail(1)});
    await desk.readNow();
    final held = desk.held.single;
    await held.save(
      (one) => one.movedTo(
        incoming: MailServer(
          host: 'imap.example.com',
          port: 993,
          security: TransportSecurity.tls,
        ),
        outgoing: one.outgoing,
        userName: one.userName,
        outgoingUserName: null,
        sentCopy: one.sentCopy,
        keepsTrust: false,
      ),
    );
    final folder = (await box.folders()).firstWhere((f) => f.id == inbox);
    expect(folder.uidValidity, isNull);
    expect(await box.knownUids(inbox), isEmpty);
  });

  test('a waiting mail goes to whom and from where it was written', () async {
    final account = desk.accounts.single.id;
    await desk.write(
      accountId: account,
      to: ['Bob@Example.net'],
      subject: 'Hut',
      text: 'Friday',
    );
    await desk.rename(account, 'Somebody else');
    await desk.sign(account, 'Another');
    await desk.close();
    await storage.closeAll();
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
      now: () => now,
    );
    await desk
        .boxOf(account)
        .saveIdentity(
          MailIdentity(
            id: '',
            address: 'work@example.com',
            name: 'Work',
            signature: '',
            isDefault: true,
          ),
        );
    final entry = (await desk.boxOf(account).entries()).single;
    final work = entry.work as SendWork;
    expect(work.sender, startsWith('anna@'));
    expect(work.recipients, hasLength(1));
    expect(work.recipients.single.toLowerCase(), 'bob@example.net');
    final raw = (await desk.boxOf(account).raw(entry.mailId))!;
    final text = String.fromCharCodes(await raw.read(0, raw.length));
    expect(text, contains('From: '));
    expect(text, contains('<anna@'));
    expect(text, isNot(contains('Somebody')));
  });

  /// Another host, as after a move to another provider.
  MailAccount elsewhere(MailAccount one, {String host = 'mail.example.com'}) =>
      one.movedTo(
        incoming: MailServer(
          host: host,
          port: 993,
          security: TransportSecurity.tls,
        ),
        outgoing: one.outgoing,
        userName: one.userName,
        outgoingUserName: null,
        sentCopy: one.sentCopy,
        keepsTrust: false,
      );

  test(
    'at another mailbox the mails stay, and what waits has no number',
    () async {
      await box.arrive(inbox, {
        1: const Letter(subject: 'One', id: '1@x').toMail(1),
      });
      await box.arrive(inbox, {
        2: const Letter(subject: 'Two', id: '2@x').toMail(2),
      });
      await box.arrive(trash, {
        1: const Letter(subject: 'Old', id: '3@x').toMail(3),
      });
      await desk.readNow();
      final talk = await desk.openTalk(desk.talks.single.id);
      addTearDown(talk.close);
      expect(talk.mails, hasLength(2));
      await talk.putAway(MailShelf.trash, mailId: talk.mails.last.id);
      now = now.add(const Duration(seconds: 7));
      final [entry] = await box.entries();
      await box.begin([entry.id]);
      await box.settle(entry.id, const EntryUnknown(EntryProblem.noConnection));
      final held = desk.held.single;
      await held.save(elsewhere);
      await desk.readNow();
      final [waits] = await box.entries();
      expect(
        (waits.state, waits.isByContent, waits.places.length),
        (EntryState.waiting, true, 0),
      );
      // What was seen is seen, and nothing else comes out of the trash.
      expect(desk.talks.single.count, 1);
      await box.forgetLost(now.add(const Duration(days: 99)));
      await box.hideLost(await box.lost());
      await desk.readNow();
      expect(desk.talks.single.newest.subject, isNotEmpty);
      // The same mail at the new mailbox is the one that is here.
      final id = int.parse(desk.talks.single.newest.id);
      await box.openFolder(inbox, 1);
      final subject = desk.talks.single.newest.subject;
      await box.applyNews(
        FolderNews(
          folderId: inbox,
          uidValidity: 1,
          arrived: [
            ArrivedMail(
              7,
              MailFlags.none,
              (subject == 'One'
                      ? const Letter(subject: 'One', id: '1@x')
                      : const Letter(subject: 'Two', id: '2@x'))
                  .toMail(subject == 'One' ? 1 : 2),
            ),
          ],
        ),
      );
      expect((await box.placesOf(id)).single.uid, 7);
    },
  );

  test('the change is finished if the app ends in between', () async {
    await box.arrive(inbox, {1: const Letter().toMail(1)});
    final account = desk.accounts.single.id;
    await desk.close();
    // Only the first of the two files has it.
    final store = await storage.openStore();
    await store.saveAccount(elsewhere((await store.accounts()).single));
    await store.close();
    await storage.closeAll();
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
      now: () => now,
    );
    expect(await desk.boxOf(account).knownUids(inbox), isEmpty);
    expect(desk.talks.single.count, 1);
  });

  test('another port or the same name is the same mailbox', () async {
    await box.arrive(inbox, {1: const Letter().toMail(1)});
    final held = desk.held.single;
    final host = held.account.incoming.host;
    await held.save((one) => elsewhere(one, host: host.toUpperCase()));
    expect(await box.knownUids(inbox), hasLength(1));
  });

  test('a move that was not done is undone by staying', () async {
    await box.folder('Junk', role: FolderRole.junk);
    await box.arrive(inbox, {1: const Letter().toMail(1)});
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    final step = await talk.putAway(MailShelf.spam);
    now = now.add(const Duration(seconds: 7));
    final [entry] = await box.entries();
    await box.begin([entry.id]);
    await box.settle(entry.id, const EntryUnknown(EntryProblem.noConnection));
    await step.takeBack();
    expect(await box.entries(), hasLength(2));
    // The server says that it is still there.
    await box.settle(entry.id, EntryPostponed(now, EntryProblem.noConnection));
    final left = await box.entries();
    // Only the mark that may have changed is put right.
    expect([for (final one in left) one.work], [isA<FlagWork>()]);
    expect((await box.placesOf(entry.mailId)).single.isLeaving, isFalse);
  });
}
