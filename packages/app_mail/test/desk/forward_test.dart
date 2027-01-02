// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A mail that passes on another one: when that is marked, and when not.
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart' hide inventedMail;
import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';
import '../support/waiting.dart';

void main() {
  late MailStorage storage;
  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
  });

  group('in the vault,', () {
    late VaultMailDesk desk;
    late MailBox box;
    late String account;

    setUp(() async {
      final store = await storage.openStore();
      account = (await store.addAccount(inventedAccount())).id;
      final first = await store.box(account);
      await first.arrive(await first.folder('INBOX', role: FolderRole.inbox), {
        1: const Letter(from: 'lea@example.net', id: '1@x').toMail(1),
      });
      await store.close();
      await storage.closeAll();
      desk = await VaultMailDesk.open(
        databases: storage,
        profile: const PersonalProfile(),
      );
      addTearDown(() => desk.close());
      box = desk.boxOf(account);
    });

    Future<({MailItem original, OpenMailTalk talk, MailEntry entry})>
    forward() async {
      final talk = await desk.openTalk(desk.talks.single.id);
      final original = talk.mails.single;
      await desk.write(
        accountId: account,
        to: ['ben@example.net'],
        subject: 'Fwd: x',
        text: 'Look',
        forwards: original.id,
      );
      return (
        original: original,
        talk: talk,
        entry: (await box.entries()).single,
      );
    }

    Future<void> out(MailEntry entry) async {
      // Its time to be taken back is over.
      await box.sendWithoutWaiting();
      await box.begin([entry.id]);
      await box.settle(entry.id, const EntryDone());
    }

    test('the mark comes once it has gone out, and not before', () async {
      final (:original, :talk, :entry) = await forward();
      expect(original.isForwarded, isFalse);
      expect((entry.work as SendWork).about?.mailId, int.parse(original.id));
      await out(entry);
      final mark = (await box.entries()).single;
      expect(mark.mailId, int.parse(original.id));
      expect(
        (mark.work as FlagWork).add.bits,
        MailFlags(const [MailFlag.forwarded]).bits,
      );
      await comes('shown', () => talk.mails.single.isForwarded);
      // Nobody has read it by that.
      expect(talk.mails.single.isUnread, isTrue);
    });

    test('one that is taken back leaves no mark', () async {
      final (:original, :talk, :entry) = await forward();
      await desk.takeBackMail(account, '${entry.mailId}');
      expect(await box.entries(), isEmpty);
      expect(talk.mails.single.isForwarded, isFalse);
      expect(original.id, talk.mails.single.id);
    });

    test('a second time marks nothing, nor does a mail that is gone', () async {
      final made = await forward();
      await out(made.entry);
      final [mark] = await box.entries();
      await box.begin([mark.id]);
      final inbox = (await box.folders()).single;
      await box.settle(
        mark.id,
        EntryDone(
          news: [
            FolderNews(
              folderId: inbox.id,
              uidValidity: 1,
              flags: {
                1: MailFlags(const [MailFlag.forwarded]),
              },
            ),
          ],
        ),
      );
      await desk.readNow();
      await desk.write(
        accountId: account,
        to: ['cara@example.net'],
        subject: 'Fwd: x',
        text: 'Look',
        forwards: made.original.id,
      );
      await out((await box.entries()).single);
      expect(await box.entries(), isEmpty);

      await desk.write(
        accountId: account,
        to: ['cara@example.net'],
        subject: 'Fwd: x',
        text: 'Look',
        forwards: '9999',
      );
      await out((await box.entries()).single);
      expect(await box.entries(), isEmpty);
    });
  });

  test('the server knows it too', () async {
    final user = someone('from'), to = someone('to');
    await deliver(user, [inventedMail(to: user)]);
    final desk = await openDesk(storage);
    addTearDown(desk.close);
    final account = (await desk.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user),
    )).id;
    await comes('the mail', () => desk.talks.isNotEmpty);
    final talk = await desk.openTalk(desk.talks.single.id);
    await desk.write(
      accountId: account,
      to: [to],
      subject: 'Fwd: Plans',
      text: 'Look',
      forwards: talk.mails.single.id,
    );
    await comes('it', () async => (await stateOf(to, 'INBOX')).length == 1);
    await comes(
      'the mark',
      () async => (await stateOf(user, 'INBOX')).single.contains(r'$Forwarded'),
    );
    await comes('shown', () => talk.mails.single.isForwarded);
  }, skip: noServers);
}
