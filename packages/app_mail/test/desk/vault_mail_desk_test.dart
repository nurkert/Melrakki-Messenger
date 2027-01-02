// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/sync/account_line.dart' show SyncTimes;
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/signed.dart';
import '../support/waiting.dart';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  late MailStorage storage;
  late VaultMailDesk desk;
  late String user;

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    desk = await openDesk(storage);
    addTearDown(() => desk.close());
    user = someone('bert');
  });

  Future<OwnMailAccount> add({MailServer? incoming, MailServer? outgoing}) =>
      desk.addAccount(
        confirmed: typedHere,
        address: user,
        password: password,
        settings: settingsOf(user, incoming: incoming, outgoing: outgoing),
        name: 'Bert Tal',
      );

  test(
    'a service is one line, called by its name, until it is separated',
    () async {
      const relay = '24abcdefgh1998_1dc45c31@icloud.com';
      final long = 'no-reply-${'x' * 20}_at_mail_example_edu_$relay';
      await deliver(user, [
        for (final (from, subject) in [
          ('Example <noreply@example.com>', 'News'),
          ('Example <login_at_account_example_com_$relay>', 'Code'),
          ('<info@example.net>', 'No name'),
          ('<isabella_at_example_net_$relay>', 'Relay'),
          ('Example: Alerts <$long>', 'Long'),
          ('Lea Lindner <lea@example.net>', 'Lea'),
        ])
          inventedMail(from: from, to: user, subject: subject),
      ]);
      await add();
      MailTalk of(String subject) =>
          desk.talks.firstWhere((talk) => talk.newest.subject == subject);
      await comes(
        'all of them',
        () => desk.talks.fold(0, (all, talk) => all + talk.count) == 6,
      );
      expect(desk.talks.map((talk) => (talk.name, talk.count)).toSet(), {
        ('Example', 2),
        ('example.net', 1),
        // The address says it, and the app reads that behind the relay.
        (null, 1),
        ('Example: Alerts', 1),
        ('Lea Lindner', 1),
      });
      expect(of('Long').kind, ConversationKind.person);
      expect(of('Long').address, long);
      final service = desk.talks.firstWhere((talk) => talk.count == 2);
      expect(service.addresses, hasLength(2));

      final (:likely, :others) = await desk.candidatesFor(service.id);
      expect([...likely, ...others], hasLength(4));
      final found = await desk.candidatesFor(service.id, query: 'lea');
      expect(found.others.single.name, 'Lea Lindner');

      final open = await desk.openTalk(of('Long').id);
      final unjoin = await desk.joinTalks([of('Long').id, service.id]);
      expect(desk.talks, hasLength(4));
      await comes('all in the open one', () => open.mails.length == 3);
      await unjoin();
      expect(desk.talks, hasLength(5));
      final rejoin = await desk.separateTalk(service.id);
      expect(desk.talks, hasLength(6));
      await rejoin();
      expect(desk.talks, hasLength(5));
      // An answer goes to the address of the mail that is answered.
      final talk = await desk.openTalk(service.id);
      for (final mail in talk.mails) {
        expect(mail.answersTo!.address, mail.from!.address);
      }
      // One address is read, and the other one stays as it is.
      expect(talk.talk!.unread, 2);
      final read = senderLane(talk.mails.last.from!.address);
      await talk.markRead(whose: (from) => senderLane(from!.address) == read);
      await comes('one is unread', () => talk.talk!.unread == 1);
      expect(
        senderLane(talk.mails.singleWhere((m) => m.isUnread).from!.address),
        isNot(read),
      );
      await expectLater(
        desk.joinTalks([service.id, service.id]),
        throwsA(isA<MailException>()),
      );
    },
  );

  for (final old in [false, true]) {
    final at = old ? 'OLD_IMAPS' : 'IMAPS';
    final name = old ? 'old' : 'dovecot';
    group('with the server $name', () {
      test('a whole conversation is read, and one mail unread again, on the '
          'server too', () async {
        final here = server(at);
        await deliver(user, [
          for (var i = 0; i < 22; i++)
            inventedMail(to: user, subject: 'Number $i', body: 'Text $i\r\n'),
        ], at: here);
        await add(incoming: here);
        await comes('all of them', () => desk.talks.singleOrNull?.unread == 22);
        // As the list does it, without showing them.
        final talk = await desk.openTalk(desk.talks.single.id);
        await talk.markRead();
        Future<int> seen() async => [
          for (final mail in await stateOf(user, 'INBOX', server: name))
            if ('$mail'.contains('Seen')) mail,
        ].length;
        await comes('each of them', () async => await seen() == 22);
        expect(desk.talks.single.unread, 0);

        await talk.markUnread(mailId: talk.mails[3].id);
        await comes('all but one', () async => await seen() == 21);
        await comes('unread here', () => desk.talks.single.unread == 1);
        await talk.markUnread();
        await comes('the newest too', () async => await seen() == 20);
        await talk.close();
      });

      test('a mail that comes right after another one has its words, and '
          'the server hears that it was read', () async {
        final here = server(at);
        await desk.close();
        // As in the app: for minutes nothing but the inbox is looked at, so the
        // server has to be asked what is new in a folder that is open.
        desk = await openDesk(
          storage,
          times: const SyncTimes(inbox: Duration(seconds: 1)),
        );
        await deliver(user, [inventedMail(to: user)], at: here);
        await add(incoming: here);
        await comes(
          'the first with its words',
          () => desk.talks.singleOrNull?.newest.preview != null,
        );
        for (var i = 1; i <= 3; i++) {
          await deliver(user, [
            inventedMail(to: user, subject: 'Next $i', body: 'Words $i\r\n'),
          ], at: here);
          await comes(
            'the words of the next one',
            () => desk.talks.single.newest.preview == 'Words $i',
          );
          final talk = await desk.openTalk(desk.talks.single.id);
          await talk.markRead();
          await talk.close();
          await comes(
            'read on the server',
            () async => (await stateOf(
              user,
              'INBOX',
              server: name,
            )).every((mail) => '$mail'.contains('Seen')),
          );
        }
      });

      test('what another program puts away goes here at once, with its '
          'number', () async {
        final here = server(at);
        await desk.close();
        desk = await openDesk(
          storage,
          times: const SyncTimes(inbox: Duration(seconds: 1)),
        );
        await makeFolders(user, ['Archive', 'Trash'], at: here);
        // What lies there already is no part of any conversation.
        await deliver(
          user,
          [inventedMail(to: user, subject: 'Old')],
          folder: 'Trash',
          at: here,
        );
        await deliver(user, [
          for (final subject in ['One', 'Two', 'Three'])
            inventedMail(to: user, subject: subject),
        ], at: here);
        await add(incoming: here);
        await comes('all', () => desk.talks.singleOrNull?.unread == 3);
        final box = desk.held.single.box;
        await comes(
          'the trash is known from here on',
          () async => (await box.folders()).any(
            (one) => one.role == FolderRole.trash && one.uidNext != null,
          ),
        );
        final other = await imap(user, at: here);
        addTearDown(other.close);
        Future<void> putAway(int uid, String folder) async {
          await other.select('INBOX');
          if (other.canMove) {
            await other.move(uid, folder);
            return;
          }
          await other.copy(uid, folder);
          await other.mark([uid], add: MailFlags(const [MailFlag.deleted]));
        }

        await putAway(1, 'Trash');
        await comes('two', () => desk.talks.single.unread == 2);
        expect(desk.talks.single.count, 2);
        // What is archived stays a part of the conversation.
        await putAway(2, 'Archive');
        await comes('it is in the archive', () async {
          final archive = (await box.folders()).singleWhere(
            (one) => one.role == FolderRole.archive,
          );
          return (await box.knownUids(archive.id)).isNotEmpty;
        });
        expect(desk.talks.single.count, 2);
        await putAway(3, 'Trash');
        await comes('only that one', () => desk.talks.single.unread == 1);
        expect(desk.talks.single.count, 1);
      });

      test('mails come, are answered, read and put away', () async {
        final here = server(at);
        await makeFolders(user, ['Sent', 'Trash', 'Archive'], at: here);
        await deliver(user, [inventedMail(to: user)], at: here);
        final account = await add(incoming: here);
        await comes('the first mail', () => desk.talks.length == 1);
        expect(desk.talks.single.address, 'anna@example.net');
        expect(desk.talks.single.unread, 1);
        await comes('its text', () => desk.talks.single.newest.preview != null);
        expect(desk.talks.single.newest.preview, startsWith('Hello'));
        await comes(
          'it is online',
          () =>
              desk.accounts.single.state == MailAccountState.online &&
              !desk.accounts.single.isFirstSync,
        );

        await deliver(user, [
          inventedMail(to: user, subject: 'More', body: 'Second\r\n'),
        ], at: here);
        await comes('the second', () => desk.talks.single.count == 2);

        final talk = await desk.openTalk(desk.talks.single.id);
        expect(talk.mails, hasLength(2));
        await talk.markRead();
        await comes(
          'read on the server',
          () async => (await stateOf(
            user,
            'INBOX',
            server: name,
          )).every((mail) => '$mail'.contains('Seen')),
        );
        await comes('read here', () => desk.talks.single.unread == 0);

        final first = talk.mails.last;
        await talk.answer(
          first.id,
          'Thank you, Ännchen',
          to: first.answersTo!.address,
        );
        expect(talk.mails.first.isOwn, isTrue);
        expect(talk.mails.first.subject, 'Re: Plans');
        expect(talk.mails.first.laneId, first.laneId);
        await comes(
          'sent',
          () => talk.mails.first.sending == MailSendState.sent,
        );
        await comes(
          'one copy on the server',
          () async => (await stateOf(user, 'Sent', server: name)).length == 1,
        );
        // Anna is at example.net, which the server takes too.
        final anna = await imap('anna@example.net');
        addTearDown(anna.close);

        final step = await talk.putAway(MailShelf.trash);
        expect(step.count, 3);
        await comes(
          'the trash',
          () async => (await stateOf(user, 'Trash', server: name)).length == 3,
        );
        await comes('no conversation', () => desk.talks.isEmpty);
        await step.takeBack();
        await comes(
          'back again',
          () async =>
              (await stateOf(user, 'INBOX', server: name)).length == 2 ||
              old && (await stateOf(user, 'INBOX', server: name)).length >= 2,
        );
        await comes('the conversation', () => desk.talks.length == 1);
        expect(account.address, user);
      });
    });
  }

  test('a mail that begins a conversation arrives, with its words', () async {
    final other = someone('clara');
    final account = await add();
    final id = await desk.write(
      accountId: account.id,
      to: [other],
      subject: 'Grüße aus dem Garten',
      text: 'Hallo Clara,\n.\nFrom here: ${'lang ' * 300}\n= ü',
    );
    expect(MailTalk.isIdOf(id), isTrue);
    final talk = await desk.openTalk(id);
    await comes('sent', () => talk.mails.single.sending == MailSendState.sent);
    // Sent means that the server has taken it. It brings it there afterwards.
    await comes(
      'the mail in the other inbox',
      () async => (await stateOf(other, 'INBOX')).isNotEmpty,
    );
    final inbox = await imap(other);
    addTearDown(inbox.close);
    // The server for sending takes a mail before it is in the inbox.
    await comes(
      'the mail there',
      () async => (await stateOf(other, 'INBOX')).isNotEmpty,
    );
    final opened = await inbox.select('INBOX');
    expect(opened.count, 1);
    final raw = await inbox.bytes(1);
    final read = await readMail(raw!) as MailContent;
    expect(read.head.subject, 'Grüße aus dem Garten');
    expect(read.head.sender!.name, 'Bert Tal');
    expect(
      read.plain!.trimRight(),
      'Hallo Clara,\n.\nFrom here: ${'lang ' * 300}\n= ü',
    );
    expect(ascii.decode(raw), isNot(contains('Bcc')));
    await comes(
      'one copy',
      () async => (await stateOf(user, 'Sent')).length == 1,
    );
  });

  test('files go out, and the other side can open them', () async {
    final other = someone('clara');
    final account = await add();
    final picture = Uint8List.fromList([
      for (var i = 0; i < 700000; i++) i * 31 % 251,
    ]);
    final id = await desk.write(
      accountId: account.id,
      to: [other],
      subject: 'Pictures',
      text: 'Look',
      files: [
        MailFileToSend(name: 'Öl.png', type: 'image/png', bytes: picture),
      ],
    );
    final talk = await desk.openTalk(id);
    expect(talk.mails.single.fileCount, 1);
    expect(talk.mails.single.preview, 'Look');
    await comes('sent', () => talk.mails.single.sending == MailSendState.sent);

    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final theirs = await openDesk(storage);
    addTearDown(theirs.close);
    await theirs.addAccount(
      confirmed: typedHere,
      address: other,
      password: password,
      settings: settingsOf(other),
    );
    await comes('the mail', () => theirs.talks.isNotEmpty);
    final got = await theirs.openTalk(theirs.talks.single.id);
    final raw = await got.source(got.mails.single.id);
    final mail = await readMail(raw) as MailContent;
    expect(mail.files.single.name, 'Öl.png');
    expect(await readFile(raw, mail.files.single), picture);

    await expectLater(
      desk.write(
        accountId: account.id,
        to: [other],
        subject: 'x',
        text: 'x',
        files: [
          MailFileToSend(name: 'x', bytes: Uint8List(MailFileToSend.most + 1)),
        ],
      ),
      throwsA(
        isA<MailException>().having(
          (e) => e.failure,
          'why',
          MailFailure.tooLarge, //
        ),
      ),
    );
  });

  for (final old in [false, true]) {
    test('tells what is new in the inbox${old ? ', without IDLE' : ''}', () async {
      final here = server(old ? 'OLD_IMAPS' : 'IMAPS');
      final proxy = await Fault.open({'to': old ? 'oldImaps' : 'imaps'});
      addTearDown(proxy.shut);
      await makeFolders(user, ['Sent', 'Trash', 'Archive'], at: here);
      await deliver(user, [inventedMail(to: user, subject: 'Old')], at: here);
      final told = <MailNews>[];
      final listening = desk.news.listen(told.add);
      addTearDown(listening.cancel);
      List<String> unread() => [
        for (final talk in told.lastOrNull?.talks ?? const <MailTalkNews>[])
          for (final mail in talk.unread) mail.subject,
      ];
      List<(Arrival, int)> arrivals() => [
        for (final MailNews(:arrival, :talks) in told)
          for (final talk in talks)
            if (talk.arrived.isNotEmpty) (arrival, talk.arrived.length),
      ];
      await add(incoming: serverAt(proxy.port));
      await comes(
        'the first round',
        () =>
            desk.talks.length == 1 &&
            desk.accounts.single.state == MailAccountState.online &&
            !desk.accounts.single.isFirstSync,
      );
      expect(told, isEmpty);

      await deliver(user, [
        inventedMail(to: user, subject: 'New'),
        inventedMail(to: user, from: user, subject: 'Own'),
      ], at: here);
      await deliver(
        user,
        [inventedMail(to: user, subject: 'Filed')],
        folder: 'Archive',
        at: here,
      );
      await comes('the new one', () => unread().contains('New'));
      expect(told.first.arrival, Arrival.live);
      // The own mail has a conversation too, and can be there before or after.
      expect(
        told.last.talks.single.talkId,
        desk.talks.singleWhere((one) => one.kind == ConversationKind.person).id,
      );
      await comes('all of them', () async {
        final talk = await desk.openTalk(told.last.talks.single.talkId);
        addTearDown(talk.close);
        return talk.mails.length == 3;
      });
      expect(unread(), ['New']);

      // What is put away is no news, and none when it is back.
      final talk = await desk.openTalk(told.last.talks.single.talkId);
      final mail = talk.mails.firstWhere((one) => one.subject == 'New');
      final step = await talk.putAway(MailShelf.trash, mailId: mail.id);
      await comes('it is gone', () => unread().isEmpty);
      final before = arrivals().length;
      await comes(
        'the trash',
        () async =>
            (await stateOf(
              user,
              'Trash',
              server: old ? 'old' : 'dovecot',
            )).length ==
            1,
      );
      await step.takeBack();
      await comes(
        'it is back',
        () => talk.mails.any((one) => one.subject == 'New'),
      );

      // While the connection is lost.
      await proxy.change({
        'to': old ? 'oldImaps' : 'imaps',
        'cutDown': 1,
        'how': 'reset', //
      });
      await proxy.cut();
      await deliver(user, [inventedMail(to: user, subject: 'Late')], at: here);
      await proxy.change({'to': old ? 'oldImaps' : 'imaps'});
      await desk.refresh();
      await comes('the late one', () => unread().contains('Late'));
      expect(unread(), ['Late']);
      expect(arrivals().skip(before), [(Arrival.late, 1)]);

      // Another program reads it.
      final other = await imap(user, at: here);
      addTearDown(other.close);
      final opened = await other.select('INBOX');
      final all = await other.mailsAt(1, opened.count);
      await other.mark([
        for (final one in all) one.uid!,
      ], add: MailFlags(const [MailFlag.seen]));
      await comes('read elsewhere', () => unread().isEmpty);
      final count = told.length;

      await desk.close();
      desk = await openDesk(storage);
      final again = <MailNews>[];
      final listeningAgain = desk.news.listen(again.add);
      addTearDown(listeningAgain.cancel);
      await comes(
        'online again',
        () => desk.accounts.single.state == MailAccountState.online,
        state: () {
          final OwnMailAccount(:state, :problem) = desk.accounts.single;
          return '${state.name}, problem ${problem?.name}, waits for '
              // None is held if its files could not be opened.
              '${desk.held.firstOrNull?.line.inboxWaitsFor ?? 'its files'}';
        },
      );
      await staysSo(() => again.length, 0, time: const Duration(seconds: 1));
      expect(told, hasLength(count));
    });
  }

  test('whoever signs has a logo once the list has shown it', () async {
    await desk.close();
    final source = _Source();
    desk = await openDesk(
      storage,
      keys: KeyRecords(
        ask: (name, {required limit}) => (
          answer: Future.value(honestServer(name)),
          done: Future<void>.value(),
        ),
      ),
      logos: source,
    );
    await deliver(user, [
      latin1.encode(signedMails['good']!),
      inventedMail(to: user),
    ]);
    // The signed mail is from the domain of the test server, which must not be
    // that of the user.
    await desk.addAccount(
      confirmed: typedHere,
      address: 'bert@example.com',
      password: password,
      settings: settingsOf(user),
    );
    MailTalk? from(String address) =>
        desk.talks.where((talk) => talk.address == address).firstOrNull;
    // Before its text is here the mail rests, which allows a logo as well, and
    // takes it away again for the moment in which the sender is looked at.
    await comes(
      'confirmed',
      () => switch (from('anna@example.org')) {
        final talk? when talk.logo != null =>
          talk.newest.mark == SenderMark.none,
        _ => false,
      },
    );
    await comes(
      'looked at',
      () =>
          from('anna@example.net')?.newest.mark == SenderMark.notConfirmed &&
          desk.accounts.single.state == MailAccountState.online,
    );
    expect(from('anna@example.net')!.logo, isNull, reason: 'nobody signed it');
    expect(source.asked, isEmpty, reason: 'the list has not shown it');
    desk
      ..wantLogo(from('anna@example.net')!)
      ..wantLogo(from('anna@example.org')!);
    await comes(
      'the logo',
      () => from('anna@example.org')!.logo!.loaded != null,
    );
    expect(source.asked, ['example.org']);
    expect(await desk.logo(from('anna@example.org')!), [7]);
    await desk.close();
    expect(source.isClosed, isTrue);
  });
}

final class _Source implements LogoSource {
  final asked = <String>[];
  var isClosed = false;

  @override
  Future<Uint8List?> find(String domain) async {
    asked.add(domain);
    return Uint8List.fromList([7]);
  }

  @override
  void close() => isClosed = true;
}
