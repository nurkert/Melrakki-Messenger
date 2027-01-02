// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Another mail with the same name is another mail. Needs
// sh tool/with_mail_server.sh.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  test('another copy with the same Message-ID is not put away', () async {
    final user = someone('copies');
    final storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final desk = await openDesk(storage, undo: const Duration(seconds: 8));
    addTearDown(() => desk.close());
    await makeFolders(user, ['Sent', 'Trash', 'Junk', 'Archive']);
    // One came directly and one through a list, as with every answer to all.
    List<int> mail(String more) => [
      ...utf8.encode(more),
      ...inventedMail(to: user, subject: 'Plan', id: 'same@example.net'),
    ];
    await deliver(user, [
      inventedMail(to: user, subject: 'Plan', id: 'same@example.net'),
      utf8.encode(
        utf8.decode(mail('X-Way: through the list, with a footer\r\n')),
      ),
    ]);
    await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user),
      confirmed: typedHere,
    );
    await comes('both', () => desk.talks.singleOrNull?.count == 2);
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    final direct = talk.mails.reduce((a, b) => a.size < b.size ? a : b);
    await talk.putAway(MailShelf.trash, mailId: direct.id);
    // Another device does the same a moment earlier.
    final other = await imap(user);
    await other.select('INBOX');
    await other.move(1, 'Archive');
    other.close();
    await Future<void>.delayed(const Duration(seconds: 14));
    expect(
      (
        (await stateOf(user, 'INBOX')).length,
        (await stateOf(user, 'Trash')).length,
      ),
      (1, 0),
      reason: 'the mail that came through the list stays',
    );
  });

  test('an equal copy that comes meanwhile is not put away', () async {
    final user = someone('equal');
    final storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final desk = await openDesk(storage, undo: const Duration(seconds: 6));
    addTearDown(() => desk.close());
    await makeFolders(user, ['Sent', 'Trash', 'Junk']);
    await deliver(user, [inventedMail(to: user, subject: 'Plan')]);
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user),
      confirmed: typedHere,
    );
    await comes('the mail', () => desk.talks.length == 1);
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    await talk.putAway(MailShelf.trash);
    // Another device brings the same mail anew, and takes this one away.
    final other = await imap(user);
    await other.select('INBOX');
    await other.copy(1, 'INBOX');
    await other.mark([1], add: MailFlags(const [MailFlag.deleted]));
    await other.expunge(1);
    other.close();
    final box = desk.boxOf(account.id);
    await comes('the end', () async => (await box.entries()).isEmpty);
    expect(await stateOf(user, 'INBOX'), hasLength(1));
    expect(await stateOf(user, 'Trash'), isEmpty);
  });

  test('the only copy is not removed because another has its name', () async {
    final user = someone('only');
    final storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final desk = await openDesk(storage);
    addTearDown(() => desk.close());
    // A server that moves in two steps.
    final old = server('OLD_IMAPS');
    await makeFolders(user, ['Sent', 'Trash', 'Junk'], at: old);
    await deliver(
      user,
      [inventedMail(to: user, subject: 'Other', id: 'same@example.net')],
      folder: 'Trash',
      at: old,
    );
    await deliver(user, [
      inventedMail(to: user, subject: 'Plan', id: 'same@example.net'),
    ], at: old);
    final proxy = await Fault.open({'to': 'oldImaps'});
    addTearDown(proxy.shut);
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user, incoming: serverAt(proxy.port)),
      confirmed: typedHere,
    );
    await comes('the mail', () => desk.talks.length == 1);
    final box = desk.boxOf(account.id);
    await comes(
      'the trash',
      () async => (await box.folders()).any(
        (one) => one.role == FolderRole.trash && one.uidNext != null,
      ),
    );
    // The line breaks before the copy is made.
    await proxy.change({'to': 'oldImaps', 'cutOn': 'COPY'});
    await proxy.cut();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    await talk.putAway(MailShelf.trash);
    await comes(
      'the lost copy',
      () async => (await proxy.records()).any(
        (one) => '${one['heard']}'.contains('COPY'),
      ),
    );
    await proxy.change({'to': 'oldImaps'});
    await proxy.cut();
    await comes('the end', () async => (await box.entries()).isEmpty);
    expect(await stateOf(user, 'Trash', server: 'old'), hasLength(2));
  });
}
