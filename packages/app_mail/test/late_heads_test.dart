// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Headers that could not be read in time, such as in a moment in which the
// device went to sleep: the mail is stored without them and read again later,
// but not for ever.
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';
import 'support/talks.dart';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox;
  final head = Uint8List.fromList(
    latin1.encode(
      'From: Lena <lena@example.net>\r\nTo: anna@example.org\r\n'
      'Subject: Hut\r\nMessage-ID: <1@x>\r\n\r\n',
    ),
  );

  setUp(() async {
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    store = await storage.openStore();
    addTearDown(() => store.close());
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX', role: FolderRole.inbox);
  });

  Future<void> arrive(HeadInTime read) => box.arrive(inbox, {
    1: read.toNewMail(head: head, size: 300, received: start),
  });

  Future<List<HeadInTime>> late(List<Uint8List> raw) async => [
    for (final _ in raw) (head: null, isLate: true),
  ];

  test('are read again, and the mail goes to whom it is from', () async {
    await arrive((head: null, isLate: true));
    final before = (await box.allMails()).single;
    expect((before.from, before.subject), (null, ''));
    expect((await conversationsOf(box)).single.kind, ConversationKind.unclear);
    await box.saveVerdict(
      before.id,
      SenderVerdict(VerdictResult.unverified, checked: start),
    );
    expect(await box.checks.due(start), isEmpty);
    // Also after the next start, and the first try can fail too.
    await box.readLate(read: late);
    await store.close();
    await storage.closeAll();
    store = await storage.openStore();
    box = await store.box((await store.accounts()).single.id);
    await box.regrouped;
    await box.readLate();
    final after = (await box.allMails()).single;
    expect(after.from!.address, 'lena@example.net');
    expect(
      (after.id, after.subject, after.messageId),
      (before.id, 'Hut', '1@x'),
    );
    expect((after.received, after.size), (before.received, 300));
    final talk = (await conversationsOf(box)).single;
    expect(
      (talk.kind, talk.key, talk.unread),
      (ConversationKind.person, 'lena@example.net', 1),
    );
    // What was said of nobody says nothing of her.
    expect(after.verdict, isNull);
    expect(await box.checks.due(start), [after.id]);
  });

  test('are given up after two more tries', () async {
    await arrive((head: null, isLate: true));
    var tries = 0;
    for (var i = 0; i < 5; i++) {
      await box.readLate(
        read: (raw) {
          tries += raw.length;
          return late(raw);
        },
      );
    }
    expect(tries, 2);
    expect((await box.allMails()).single.from, isNull);
  });

  test('that cannot be read at all are not tried again', () async {
    await arrive((head: null, isLate: false));
    await box.readLate(read: (_) => fail('there is nothing to read'));
  });
}
