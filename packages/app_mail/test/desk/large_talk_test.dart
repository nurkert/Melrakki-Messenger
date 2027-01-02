// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations with many mails: what the user does with all of them is done
// for all or for none, also if the vault closes in the middle. How long it takes
// is measured by `benchmark/large_talk.dart`.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

void main() {
  const count = 300;
  late MailStorage storage;
  late VaultMailDesk desk;
  late MailBox box;

  Future<void> open() async {
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    box = desk.boxOf(desk.accounts.single.id);
  }

  Future<void> close() async {
    await desk.close();
    await storage.closeAll();
  }

  setUp(() async {
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final inbox = await box.folder('INBOX', role: FolderRole.inbox);
    await box.folder('Trash', role: FolderRole.trash);
    await box.arrive(inbox, {
      for (var i = 1; i <= count; i++)
        i: Letter(
          from: 'Bob <bob@example.com>',
          id: '$i@x',
          subject: 'Number $i',
        ).toMail(i),
    });
    await store.close();
    await storage.closeAll();
    await open();
    addTearDown(() => desk.close());
  });

  test(
    'an undo is done for all mails, however soon the vault closes',
    () async {
      for (final turns in [0, 1, 5, 25, 100]) {
        final talk = await desk.openTalk(desk.talks.single.id);
        final step = await talk.putAway(MailShelf.trash);
        expect(await box.entries(), hasLength(count));
        final back = step.takeBack().then(
          (_) => true,
          onError: (Object _) => false,
        );
        for (var i = 0; i < turns; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        await close();
        final isDone = await back;
        await open();
        expect(
          await box.entries(),
          hasLength(isDone ? 0 : count),
          reason: 'after $turns turns',
        );
        if (isDone) {
          expect(desk.talks.single.count, count);
        } else {
          await box.cancel([for (final one in await box.entries()) one.id]);
          await desk.readNow();
        }
      }
    },
  );
}
