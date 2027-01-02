// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/desk/talk_items.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

void main() {
  test('each mail can be answered, also in a long conversation', () async {
    final storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    addTearDown(store.close);
    final box = await store.box(
      (await store.addAccount(inventedAccount('anna'))).id,
    );
    final inbox = await box.folder('INBOX', role: FolderRole.inbox);
    // Fewer heads are kept than mails are shown.
    final items = TalkItems('a', box, mostHeads: 4);
    for (var uid = 1; uid <= 12; uid++) {
      await box.arrive(inbox, {
        uid: Letter(id: '$uid@x', subject: 'Number $uid').toMail(uid),
      });
      final talk = (await conversationsOf(box)).single;
      final shown = await items.items(await filedIn(box, talk.id));
      expect(shown, hasLength(uid));
      expect(shown.map((mail) => mail.answersTo?.address).toSet(), {
        'bob@example.net',
      }, reason: 'with $uid mails');
    }
  });
}
