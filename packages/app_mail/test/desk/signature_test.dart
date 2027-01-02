// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What stands below the mails of an account. Without a server: the mail waits.
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;

  Future<void> open() async => desk = await VaultMailDesk.open(
    databases: storage,
    profile: const PersonalProfile(),
  );

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    await store.addAccount(inventedAccount());
    await store.close();
    await storage.closeAll();
    await open();
    addTearDown(() => desk.close());
  });

  test(
    'is in a new mail and in an answer, and not in what comes back',
    () async {
      final account = desk.accounts.single.id;
      expect(desk.accounts.single.signature, isEmpty);
      await desk.sign(account, ' Anna\r\nHarz Huts\n');
      await desk.close();
      await storage.closeAll();
      await open();
      expect(desk.accounts.single.signature, 'Anna\nHarz Huts');

      final id = await desk.write(
        accountId: account,
        to: ['ben@example.net'],
        subject: 'Plans',
        text: 'Hello',
      );
      final talk = await desk.openTalk(id);
      final first = talk.mails.single;
      expect(first.preview, 'Hello');
      String words(List<int> raw) => utf8.decode(raw).split('\r\n\r\n').last;
      Future<String> sent(String mail) async => words(await talk.source(mail));
      // The blank at the end of a line is written out.
      expect(await sent(first.id), contains('--=20\r\nAnna\r\nHarz Huts'));

      await talk.answer(first.id, 'One more', to: first.answersTo!.address);
      final answer = talk.mails.firstWhere((mail) => mail.id != first.id);
      final text = utf8.decode(await talk.source(answer.id));
      expect(text.indexOf('Harz Huts'), lessThan(text.indexOf('> Hello')));
      expect((await desk.takeBackMail(account, answer.id)).text, 'One more');
      expect((await desk.takeBackMail(account, first.id)).text, 'Hello');

      await desk.sign(account, '');
      expect(desk.accounts.single.signature, isEmpty);
      await expectLater(
        desk.sign(account, 'a' * 10001),
        throwsA(
          isA<MailException>().having(
            (e) => e.failure,
            'why',
            MailFailure.tooLarge,
          ),
        ),
      );
    },
  );
}
