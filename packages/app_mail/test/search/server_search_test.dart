// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/search/found_at_servers.dart';
import 'package:app_mail/src/sync/account_line.dart' show SyncTimes;
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

void main() {
  test('the words go to the server as they were typed', () {
    for (final (text, words) in [
      ('ladder', ['ladder']),
      ('  Müller  "two words" ', ['Müller', 'two', 'words']),
      (r'a"b\c', ['a', r'b\c']),
      ('a\r\nA1 LOGOUT', ['a', 'A1', 'LOGOUT']),
      ('- ! ladder', ['ladder']),
      ('„Rechnung“ 2026', ['Rechnung', '2026']),
    ]) {
      expect(FoundAtServers.wordsFor(SearchQuery(text)), words, reason: text);
    }
  });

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
    // Only the newest 200 of each folder are read.
    desk = await openDesk(
      storage,
      times: const SyncTimes(first: Duration.zero),
    );
    addTearDown(() => desk.close());
    user = someone('bert');
  });

  Future<String> add() async {
    final account = await desk.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user),
      name: 'Bert Tal',
    );
    await comes('it is online', () {
      final now = desk.accounts.singleWhere((one) => one.id == account.id);
      return now.state == MailAccountState.online && !now.isFirstSync;
    });
    return account.id;
  }

  Future<MailsAtServer> ask(String text, Iterable<String> accounts) async {
    final found = desk.search.findAtServers(SearchQuery(text), accounts);
    addTearDown(found.close);
    await comes('the server has answered', () => !found.isReading);
    expect(found.failures, isEmpty);
    return found;
  }

  List<String> subjects(OpenMails of) => [
    for (final mail in of.mails) mail.subject,
  ];

  test(
    'finds what is older than the mails here, and keeps nothing of it',
    () async {
      await deliver(user, [
        for (var i = 0; i < 230; i++)
          inventedMail(
            to: user,
            subject: 'Number $i',
            body: switch (i) {
              3 => 'The Bärlauch grows by the ladder\r\n',
              7 => 'a ladder alone\r\n',
              // It is here, and the device finds it itself.
              222 => 'the newest ladder\r\n',
              _ => 'x\r\n',
            },
          ),
      ]);
      final id = await add();
      expect(await desk.search.accountsWithOlder(), [id]);
      final box = desk.boxOf(id);
      await comes(
        'the device finds the new one',
        () async =>
            (await desk.search.find(SearchQuery('ladder'))).hits.length == 1,
      );
      final before = (await box.allMails()).length;

      final both = await ask('ladder', [id]);
      expect(subjects(both), ['Number 7', 'Number 3']);
      expect(both.hasOlder, isFalse);
      expect(both.accountOf(both.mails.first.id), id);
      // All words, in the letters that people write, and a part of one.
      for (final text in ['Bärlauch', 'bärl ladder', 'LADDER "grows by"']) {
        expect(subjects(await ask(text, [id])), ['Number 3'], reason: text);
      }
      expect(subjects(await ask('nowhere', [id])), isEmpty);

      final raw = utf8.decode(await both.source(both.mails.last.id));
      expect(raw, contains('Bärlauch grows'));
      expect(
        (await box.allMails()).length,
        before,
        reason: 'nothing is stored',
      );
      expect(await desk.search.accountsWithOlder(), [id]);
      expect(
        (await desk.search.find(SearchQuery('Bärlauch'))).hits,
        isEmpty,
        reason: 'nor can it be found here',
      );
      // The folder goes on from where it was, without a gap.
      final open = await desk.openTalk(desk.talks.single.id);
      addTearDown(open.close);
      while (open.hasOlder) {
        await open.loadOlder();
      }
      expect(open.mails, hasLength(230));
      await comes(
        'the device finds all',
        () async =>
            (await desk.search.find(SearchQuery('ladder'))).hits.length == 3,
      );
      expect(subjects(await ask('ladder', [id])), isEmpty);
    },
  );

  test('after other servers nothing of the former mailbox is there', () async {
    final old = server('OLD_IMAPS'), next = server('IMAPS');
    for (final (at, name, word) in [
      (old, 'old', 'ladder'),
      (next, 'dovecot', 'plum'),
    ]) {
      await deliver(user, [
        for (var i = 0; i < 210; i++)
          inventedMail(to: user, subject: '$word $i', body: '$word\r\n'),
      ], at: at);
      // The same numbers name other mails.
      await control('uidvalidity', {
        'user': user, 'folder': 'INBOX', 'value': 7, 'server': name, //
      });
    }
    final account = await desk.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user, incoming: old),
    );
    Future<void> isOnline() => comes('it is online', () {
      final now = desk.accounts.single;
      return now.state == MailAccountState.online && !now.isFirstSync;
    });
    await isOnline();
    final former = await ask('ladder', [account.id]);
    expect(former.mails, hasLength(10));
    final id = former.mails.first.id;
    await desk.changeServers(
      account.id,
      // Another name of the user is another mailbox, and another port is none.
      MailSettings(
        userName: user.toUpperCase(),
        incoming: next,
        outgoing: server('SMTPS'),
      ),
      confirmed: typedHere,
    );
    await comes('it has let go of them', () => former.mails.isEmpty);
    expect(former.hasOlder, isFalse);
    await isOnline();
    await expectLater(
      former.source(id),
      throwsA(
        isA<MailException>().having(
          (one) => one.failure,
          'failure',
          MailFailure.gone,
        ),
      ),
    );
    await comes(
      'the new mailbox is read',
      () async =>
          (await desk.search.find(SearchQuery('plum'))).hits.isNotEmpty &&
          subjects(await ask('plum', [account.id])).length == 10,
    );
    expect(subjects(await ask('ladder', [account.id])), isEmpty);
  });

  test('comes in pages, and is over when it is closed', () async {
    await deliver(user, [
      for (var i = 0; i < 270; i++)
        inventedMail(to: user, subject: 'Number $i', body: 'plum\r\n'),
    ]);
    final id = await add();
    final found = await ask('plum', [id]);
    expect(found.mails, hasLength(30));
    expect(found.hasOlder, isTrue);
    while (found.hasOlder) {
      await found.loadOlder();
    }
    expect(subjects(found), [for (var i = 69; i >= 0; i--) 'Number $i']);
    await found.close();
    await expectLater(
      found.source(found.mails.first.id),
      throwsA(
        isA<MailException>().having(
          (one) => one.failure,
          'failure',
          MailFailure.closed,
        ),
      ),
    );
    final late_ = desk.search.findAtServers(SearchQuery('plum'), [id]);
    await desk.close();
    await comes('it ends with the vault', () => !late_.isReading);
    expect(late_.failures.values.toSet(), {MailFailure.closed});
  });
}
