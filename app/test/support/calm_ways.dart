// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/home/own_bubbles.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_tester.dart';
import 'fake_account.dart';
import 'fake_mail.dart';
import 'media_chat.dart';
import 'person_mail.dart';
import 'sample_pictures.dart';
import 'sample_stickers.dart';

String calmContact(String way) => '@${way}_lena:example.test';

ChatBridge _through(String service, String name) => ChatBridge(
  service: service,
  name: name,
  bot: Person('@${service}bot:example.test', 'Bot'),
);

/// Opens Signal of Lena, who also writes on WhatsApp and by mail. With
/// [hasMedia] pictures, stickers and a file came on Telegram.
Future<AppTester> openCalm(
  WidgetTester tester, {
  Size size = desktop,
  double scale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  AppOwnBubbles bubbles = AppOwnBubbles.lights,
  bool hasMedia = false,
  int more = 0,
}) async {
  final app = await AppTester.create(tester);
  await app.createVault();
  Message say(
    String way,
    int minute,
    String text, {
    bool isMine = false,
    bool isRead = false,
  }) => message(
    text,
    sender: isMine ? anna : calmContact(way),
    name: isMine ? 'Anna' : 'Lena',
    time: at(minute),
    readBy: [if (isRead) ReadReceipt(Person(calmContact(way), 'Lena'), at(61))],
  );
  // Long ones break elsewhere when the lines take their room.
  String long(int i) => ', and the snow lies deep on the way up' * (i % 4);
  final whatsapp = [
    for (var i = 0; i < more; i++)
      say('whatsapp', i * 2 - 200, 'Earlier $i${long(i)}'),
    say('whatsapp', 2, 'Are we still going on Friday?'),
    say('whatsapp', 3, 'I could take the early train'),
    say('whatsapp', 5, 'Yes, gladly', isMine: true),
    say(
      'whatsapp',
      6,
      'The one at seven gets us there before the snow. I have looked at the '
          'map again, and the way up is open.',
      isMine: true,
      isRead: true,
    ),
    say('whatsapp', 40, 'I bring the soup'),
  ];
  final signal = [
    for (var i = 0; i < more; i++)
      say('signal', i * 2 - 199, 'Before $i${long(i)}'),
    say('signal', 20, 'The key is under the third stone'),
    say('signal', 21, 'Do not tell Ben'),
    say('signal', 24, 'My lips are sealed', isMine: true, isRead: true),
    say('signal', 44, 'See you at the platform', isMine: true),
  ];
  final media = !hasMedia
      ? const <MediaMessage>[]
      : (await tester.runAsync(() async {
          final view = await sample(StoryScene.hutByDay, 1200, 800);
          final fox = await paintedSticker(Figure.fox);
          final there = calmContact('telegram');
          return [
            pictured(view, sender: there, time: at(50)),
            stickered(fox, sender: there, time: at(53)),
            filed('packing-list.pdf', sender: there, time: at(56)),
            pictured(view, sender: anna, time: at(58)),
            stickered(fox, sender: anna, time: at(60)),
          ];
        }))!;
  app.account = FakeAccount(
    chats: [
      for (final (id, name, last) in [
        ('whatsapp', 'WhatsApp', whatsapp.last),
        ('signal', 'Signal', signal.last),
        if (hasMedia) ('telegram', 'Telegram', media.last.message),
      ])
        chat(
          id,
          name: 'Lena',
          people: ['Lena'],
          contactId: calmContact(id),
          bridge: _through(id, name),
          last: last,
        ),
    ],
    messages: {
      'whatsapp': [...whatsapp.reversed],
      'signal': [...signal.reversed],
      if (hasMedia) 'telegram': [for (final one in media.reversed) one.message],
    },
  );
  for (final one in media) {
    for (final MapEntry(:key, :value) in one.files.entries) {
      app.account.timelines['telegram']!.attachments.add(
        one.message,
        key,
        value,
      );
    }
  }
  app.mail = FakeMailDesk(
    talks: [
      FakeMailTalk(
        lenaTalk,
        lenaMail,
        name: 'Lena Brandt',
        mails: [
          lenaWrote(33, text: 'Thank you, paid just now.', isOwn: true),
          lenaWrote(30, text: 'Here is the bill for the hut.'),
        ],
      ),
    ],
    now: () => at(70),
  );
  await app.account.joins.join([
    calmContact('whatsapp'),
    calmContact('signal'),
    if (hasMedia) calmContact('telegram'),
    mailContact(lenaMail),
  ]);
  await app.start(
    size: size,
    textScale: scale,
    brightness: brightness,
    locale: locale,
  );
  await app.unlock();
  await app.settle();
  app.content.read(ownBubblesProvider.notifier).set(bubbles);
  await app.openChat('signal');
  await app.pictures();
  return app;
}
