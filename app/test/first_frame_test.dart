// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What is on the screen first stays where it is, however late the rest comes:
// names, pictures, signs of who has read, logos. Places are compared after
// every frame, not pixels.
import 'dart:async';

import 'package:app/src/mail/mail_tile.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/media_chat.dart';
import 'support/places.dart';
import 'support/sample_logos.dart';
import 'support/sample_pictures.dart';

void main() {
  setUpAll(loadPictureFont);

  Future<AppTester> open(
    WidgetTester tester, {
    FakeAccount? account,
    FakeMailDesk? mail,
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    if (account != null) app.account = account;
    if (mail != null) app.mail = mail;
    await app.start(size: size);
    await app.unlock();
    await app.settle();
    return app;
  }

  /// Up to the first frame in which the conversation is there. On a phone its page
  /// comes in from the side, and mails are read from the disk before.
  Future<void> arrives(WidgetTester tester, Size size) async {
    for (var i = 0; i < (size == phone ? 40 : 2); i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  final time = DateTime.now().subtract(const Duration(hours: 1));
  const mark = PersonMark('0101', service: 'WhatsApp');

  for (final size in [desktop, phone]) {
    final where = size == phone ? 'phone' : 'computer';

    testApp('names, pictures and receipts come without a move ($where)', (
      tester,
    ) async {
      final samples = (await tester.runAsync(
        () async => [
          await sample(Scene.lake, 1200, 800),
          await sample(Scene.lake, 200, 200),
        ],
      ))!;
      List<Message> talk({required bool isNamed}) => [
        for (final (i, (sender, name, words)) in const [
          (ben, 'Ben', 'The last one'),
          (anna, 'Anna', 'Mine, and long enough for a second line of its own'),
          (anna, 'Anna', 'Mine again'),
          (mira, 'Mira', 'At eight'),
          (ben, 'Ben', 'When?'),
        ].indexed)
          message(
            words,
            sender: sender,
            name: isNamed || sender == anna ? name : '',
            mark: isNamed || sender == anna ? null : mark,
            pictureId: isNamed ? sender : null,
            time: time.subtract(Duration(minutes: i * 7)),
            readBy: [
              if (isNamed && sender == anna)
                ReadReceipt(person(ben), DateTime.now()),
            ],
          ),
      ];
      final picture = pictured(
        samples.first,
        time: time.subtract(const Duration(hours: 1)),
      );
      final early = [...talk(isNamed: false), picture.message];
      final late = [
        for (final (i, named) in talk(isNamed: true).indexed)
          _as(early[i].id, named),
        picture.message,
      ];
      Chat harz(Message last, {required bool isNamed}) => chat(
        'g',
        name: 'Harz',
        people: [if (isNamed) 'Ben', if (isNamed) 'Mira'],
        nameless: [if (!isNamed) mark],
        isDirect: false,
        pictureId: isNamed ? 'harz' : null,
        last: last,
      );
      final holding = Completer<void>();
      final account = FakeAccount(
        chats: [
          harz(early.first, isNamed: false),
          chat('ben', name: 'Ben', contactId: ben, pictureId: 'ben'),
        ],
        messages: {'g': early},
      );
      account.pictures
        ..holding = holding
        ..server['ben'] = samples.last.full
        ..server['harz'] = samples.last.full;
      final app = await open(tester, account: account, size: size);
      await tester.tap(find.widgetWithText(AppConversationTile, 'Harz'));
      await arrives(tester, size);
      final first = placesIn(tester);
      expect(first.keys, containsAll(['bubble 5', 'title 0', 'composer 0']));
      account.timelines['g']!.messages = late;
      account.chats = [
        harz(late.first, isNamed: true),
        ...account.chats.skip(1),
      ];
      holding.complete();
      await expectStill(tester, first);
      await app.pictures();
      await expectStill(tester, first, frames: 4);
      expect(find.textContaining('Mira'), findsWidgets);
    });

    testApp('logos and mails come without a move ($where)', (tester) async {
      final logo = (await tester.runAsync(
        () => sampleIcon(AppColors.light.linkedin),
      ))!;
      final shop = FakeMailTalk(
        'mail:one:1',
        'post@shop.example',
        name: 'Shop',
        kind: ConversationKind.person,
        logoDomain: 'shop.example',
        mails: [
          for (var i = 0; i < 3; i++)
            FakeMailItem(
              'Words of the mail $i',
              time: time.subtract(Duration(days: i)),
            ),
        ],
      );
      final desk = FakeMailDesk(talks: [shop]);
      final app = await open(tester, mail: desk, size: size);
      final list = placesIn(tester);
      shop.logo = logo;
      desk.tell();
      await app.pictures();
      await expectStill(tester, list, frames: 4);
      await tester.tap(find.byType(MailTile));
      await arrives(tester, size);
      final first = placesIn(tester);
      expect(first.keys, contains('mail 2'));
      await app.pictures();
      await expectStill(tester, first, frames: 4);
    });
  }
}

/// [named] in the place of the message [id].
Message _as(String id, Message named) => Message(
  id: id,
  senderId: named.senderId,
  senderName: named.senderName,
  senderMark: named.senderMark,
  senderPictureId: named.senderPictureId,
  time: named.time,
  content: named.content,
  protection: named.protection,
  delivery: named.delivery,
  readBy: named.readBy,
);
