// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Where a mail is when the server is told about it: new numbers, other devices,
// and servers that never say where a copy went. Needs
// sh tool/with_mail_server.sh.
@Timeout(Duration(minutes: 3))
library;

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/sync/account_line.dart';
import 'package:app_mail/src/sync/queue_runner.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

/// Nobody reads a folder by himself while a test waits.
const _slow = SyncTimes(
  sent: Duration(hours: 1),
  others: Duration(hours: 1),
  inbox: Duration(hours: 1),
  pauses: [Duration(milliseconds: 200)],
);

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  for (final (name, kind, proxied) in [
    ('dovecot', 'IMAPS', 'imaps'),
    ('old', 'OLD_IMAPS', 'oldImaps'),
  ]) {
    group('$name:', () {
      late String user;
      late VaultMailDesk desk;
      late OwnMailAccount account;
      late MailBox box;

      Future<void> begin({
        Duration undo = Duration.zero,
        SyncTimes times = quickTimes,
        int mails = 1,
        bool isInWork = false,
        MailServer? through,
      }) async {
        user = someone('place');
        final storage = await MailStorage.temporary(isPlain: true);
        addTearDown(storage.dispose);
        desk = await openDesk(storage, undo: undo, times: times);
        addTearDown(() => desk.close());
        final at = server(kind);
        await makeFolders(user, [
          'Sent', 'Trash', 'Junk', 'Archive', 'Work', //
        ], at: at);
        await deliver(user, [
          for (var i = 0; i < mails; i++)
            inventedMail(to: user, subject: 'Plan $i'),
        ], at: at);
        if (isInWork) {
          final other = await imap(user, at: at);
          await other.select('INBOX');
          await other.copy(1, 'Work');
          other.close();
        }
        account = await desk.addAccount(
          address: user,
          password: password,
          settings: settingsOf(user, incoming: through ?? at),
          confirmed: typedHere,
        );
        box = desk.boxOf(account.id);
        await comes('the mails', () => desk.talks.singleOrNull?.count == mails);
        await comes(
          'the trash',
          () async => (await box.folders()).any(
            (one) => one.role == FolderRole.trash && one.uidNext != null,
          ),
        );
      }

      Future<int> live(String folder) async => [
        for (final flags in await stateOf(user, folder, server: name))
          if (!flags.any((flag) => flag.contains('Deleted'))) flags,
      ].length;
      Future<String> all() async => [
        for (final folder in ['INBOX', 'Trash', 'Archive', 'Work'])
          '$folder ${await live(folder)}',
      ].join(', ');
      Future<OpenMailTalk> open() async {
        final talk = await desk.openTalk(desk.talks.single.id);
        addTearDown(talk.close);
        return talk;
      }

      Future<void> renumber(String folder) => control('uidvalidity', {
        'user': user, 'folder': folder, 'value': 77, 'server': name, //
      });
      Future<void> over() async {
        await comes('the queue', () async => (await box.entries()).isEmpty);
        await Future<void>.delayed(const Duration(seconds: 1));
      }

      for (final isRead in [true, false]) {
        test('a new UIDVALIDITY of INBOX, '
            '${isRead ? 'read before' : 'not read yet'}', () async {
          await begin(undo: const Duration(seconds: 6), times: _slow);
          final talk = await open();
          await talk.putAway(MailShelf.trash);
          await renumber('INBOX');
          if (isRead) await desk.refresh();
          await over();
          expect(await all(), 'INBOX 0, Trash 1, Archive 0, Work 0');
        });
      }

      test('a new UIDVALIDITY before a mark, not read yet', () async {
        final proxy = await Fault.open({'to': proxied});
        addTearDown(proxy.shut);
        await begin(times: _slow, through: serverAt(proxy.port));
        // Without a connection.
        await proxy.change({'to': proxied, 'cutDown': 1});
        await proxy.cut();
        final talk = await open();
        await talk.markRead();
        await renumber('INBOX');
        await proxy.change({'to': proxied});
        await over();
        await desk.refresh();
        await over();
        expect(
          '${await stateOf(user, 'INBOX', server: name)}',
          contains('Seen'),
        );
      });

      test('a mark finds a mail that another device has moved', () async {
        final proxy = await Fault.open({'to': proxied});
        addTearDown(proxy.shut);
        await begin(through: serverAt(proxy.port));
        await proxy.change({'to': proxied, 'cutDown': 1});
        await proxy.cut();
        final talk = await open();
        await talk.markRead();
        final other = await imap(user, at: server(kind));
        await other.select('INBOX');
        await other.copy(1, 'Archive');
        await other.mark([1], add: MailFlags(const [MailFlag.deleted]));
        await other.expunge(1);
        other.close();
        await proxy.change({'to': proxied});
        await over();
        expect(await all(), 'INBOX 0, Trash 0, Archive 1, Work 0');
        expect(
          '${await stateOf(user, 'Archive', server: name)}',
          contains('Seen'),
        );
      });

      test('a step that meets nothing waits, but not for ever', () async {
        final proxy = await Fault.open({'to': proxied});
        addTearDown(proxy.shut);
        await begin(through: serverAt(proxy.port));
        await proxy.change({'to': proxied, 'cutDown': 1});
        await proxy.cut();
        // Otherwise the last one could still try, and wait after that.
        await comes(
          'the end of the line',
          () => desk.accounts.single.state != MailAccountState.online,
        );
        final talk = await open();
        await talk.markRead();
        // Nobody has read that it went away.
        final other = await imap(user, at: server(kind));
        await other.select('INBOX');
        await other.mark([1], add: MailFlags(const [MailFlag.deleted]));
        await other.expunge(1);
        // Every pause is over at once.
        final runner = QueueRunner(
          box,
          () async => throw StateError('nothing is sent'),
          now: () => DateTime.utc(2000),
        );
        await runner.doNext(other);
        expect((await box.entries()).single.state, EntryState.waiting);
        final id = (await box.entries()).single.mailId;
        expect(await box.placesOf(id), isEmpty);
        var turns = 1;
        while ((await box.entries()).isNotEmpty) {
          expect(turns++, lessThan(10));
          await runner.doNext(other);
        }
        other.close();
      });

      test(
        'a mail in two folders, one of which another device empties',
        () async {
          await begin(undo: const Duration(seconds: 6), isInWork: true);
          await desk.lookForFolders();
          final work = await desk.openFolder(
            (await desk.folders()).singleWhere((one) => one.name == 'Work').id,
          );
          addTearDown(work.close);
          await comes('it there', () => work.mails.length == 1);
          final talk = await open();
          await talk.putAway(MailShelf.trash);
          final other = await imap(user, at: server(kind));
          await other.select('INBOX');
          await other.copy(1, 'Archive');
          await other.mark([1], add: MailFlags(const [MailFlag.deleted]));
          other.close();
          await over();
          expect(await all(), 'INBOX 0, Trash 1, Archive 1, Work 0');
        },
      );

      for (final hides in [false, true]) {
        test('away, back, away again and back'
            '${hides ? ', and the server never says where' : ''}', () async {
          final proxy = await Fault.open({
            'to': proxied,
            if (hides) 'hides': r'\[(COPYUID|APPENDUID)[^\]]*\] ?',
          });
          addTearDown(proxy.shut);
          await begin(through: serverAt(proxy.port), mails: 2);
          for (var i = 0; i < 2; i++) {
            final talk = await desk.openTalk(desk.talks.single.id);
            final id = talk.mails.first.id;
            final step = await talk.putAway(MailShelf.trash, mailId: id);
            expect(step.count, 1, reason: 'round $i');
            await over();
            expect(
              await all(),
              'INBOX 1, Trash 1, Archive 0, Work 0',
              reason: 'away, round $i',
            );
            await step.takeBack();
            await over();
            expect(
              await all(),
              'INBOX 2, Trash 0, Archive 0, Work 0',
              reason: 'back, round $i',
            );
            await comes('it here', () => desk.talks.singleOrNull?.count == 2);
            await Future<void>.delayed(const Duration(seconds: 3));
            await talk.close();
          }
        });

        test('a mark behind a move of our own'
            '${hides ? ', and the server never says where' : ''}', () async {
          final proxy = await Fault.open({
            'to': proxied,
            if (hides) 'hides': r'\[(COPYUID|APPENDUID)[^\]]*\] ?',
          });
          addTearDown(proxy.shut);
          await begin(
            through: serverAt(proxy.port),
            undo: const Duration(seconds: 4),
          );
          final id = (await box.allMails()).single.id;
          final talk = await open();
          await talk.putAway(MailShelf.archive);
          await box.enqueue([(id, const FlagWork(add: MailFlags.seen))]);
          await over();
          expect(await all(), 'INBOX 0, Trash 0, Archive 1, Work 0');
          expect(
            '${await stateOf(user, 'Archive', server: name)}',
            contains('Seen'),
          );
        });
      }
    });
  }
}
