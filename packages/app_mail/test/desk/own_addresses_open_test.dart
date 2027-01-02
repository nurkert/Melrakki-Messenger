// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What is on the screen knows the addresses of the user as they are now.
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

void main() {
  Future<(VaultMailDesk, MailBox, String, int)> begin() async {
    final storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    final account = (await store.addAccount(inventedAccount('anna'))).id;
    await store.close();
    await storage.closeAll();
    final desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    addTearDown(() => desk.close());
    final box = desk.boxOf(account);
    return (
      desk,
      box,
      account,
      await box.folder('INBOX', role: FolderRole.inbox),
    );
  }

  test('an open conversation knows that an own address is gone', () async {
    final (desk, box, account, inbox) = await begin();
    await desk.saveAlias(
      account,
      const OwnMailAddress(id: '', address: 'shop@example.com'),
    );
    await box.arrive(inbox, {
      1: const Letter(to: 'shop@example.com').toMail(1),
    });
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    expect(talk.mails.single.answersFrom, 'shop@example.com');
    await desk.removeAlias(account, desk.accounts.single.aliases.single.id);
    final own = desk.accounts.single.addresses;
    // The field offers this one, and refuses whatever is none of [own].
    expect(own, contains(talk.mails.single.answersFrom));
  });

  test('an open conversation knows a new own address among all', () async {
    final (desk, box, account, inbox) = await begin();
    await box.arrive(inbox, {
      1: const Letter(cc: 'shop@example.com, c@example.net').toMail(1),
    });
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    expect(talk.mails.single.others, hasLength(2));
    await desk.saveAlias(
      account,
      const OwnMailAddress(id: '', address: 'shop@example.com'),
    );
    final mail = talk.mails.single;
    await talk.answer(
      mail.id,
      'x',
      to: mail.answersTo!.address,
      others: [for (final one in mail.others) one.address],
    );
  });
}
