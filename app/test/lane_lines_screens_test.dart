// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The lanes beside a long talk with every kind of message, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'dart:typed_data';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';
import 'support/media_chat.dart';
import 'support/sample_links.dart';
import 'support/sample_pictures.dart';
import 'support/sample_polls.dart';
import 'support/sample_stickers.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in [
    ...looks,
    // The largest text that a system commonly offers.
    (
      name: 'phone-huge',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.light,
    ),
  ]) {
    _screens(look);
  }
}

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
);

typedef _Say = String Function(String en, String de);

/// Two threads that go on, one that has rested, and one answer that is alone,
/// with every kind of message in one of them. The newest first.
List<MediaMessage> _talk(_Say t, Uint8List fox, Sample lake, Sample snow) {
  final now = DateTime.now();
  final all = <MediaMessage>[];
  Message say(
    int minutesAgo,
    String who, {
    String text = '',
    MediaMessage? as,
    MessageContent? content,
    Message? thread,
    List<Reaction> reactions = const [],
  }) {
    final said = message(
      text,
      sender: who,
      time: now.subtract(Duration(minutes: minutesAgo)),
      content: content ?? as?.message.content,
      threadId: thread?.id,
      reactions: reactions,
    );
    all.add((
      message: said,
      files: as?.files ?? const {},
      states: as?.states ?? const {},
    ));
    return said;
  }

  const day = 24 * 60;
  final wood = say(
    5 * day,
    mira,
    text: t('Is there wood for the stove?', 'Gibt es Holz für den Ofen?'),
  );
  say(
    5 * day - 3,
    ben,
    text: t('A whole shed', 'Einen Schuppen voll'),
    thread: wood,
  );
  say(
    5 * day - 9,
    ben,
    text: t('We take the sledges', 'Wir nehmen Schlitten mit'),
  );
  say(
    5 * day - 12,
    anna,
    text: t('Then we need no paper', 'Dann brauchen wir kein Papier'),
    thread: wood,
  );
  say(5 * day - 20, mira, text: t('And hot chocolate', 'Und heiße Schokolade'));

  final train = say(
    600,
    ben,
    text: t('Who takes the train on Friday?', 'Wer nimmt am Freitag den Zug?'),
    reactions: [
      Reaction('👍', [person(mira), person(anna)], isMine: true),
    ],
  );
  say(598, ben, text: t('It leaves at seven', 'Er fährt um sieben'));
  say(596, mira, text: t('I do', 'Ich'), thread: train);
  final deposit = say(
    590,
    mira,
    text: t('Deposit for the hut', 'Kaution für die Hütte'),
  );
  say(
    588,
    anna,
    text: t(
      'Me too, with two bags and the raclette',
      'Ich auch, mit zwei Taschen und dem Raclette',
    ),
    thread: train,
  );
  say(
    585,
    ben,
    text: t('Eighty for each of us', 'Achtzig für jeden'),
    thread: deposit,
  );
  say(
    584,
    ben,
    text: t('By Monday, please', 'Bitte bis Montag'),
    thread: deposit,
  );
  say(580, mira, as: pictured(lake, time: now));
  say(
    570,
    mira,
    as: stickered(fox, time: now),
    thread: train,
  );
  say(
    565,
    ben,
    as: spoken(const Duration(seconds: 23), time: now),
    thread: deposit,
  );
  say(
    560,
    anna,
    content: const PlaceContent(
      point: GeoPoint(51.7991, 10.6157),
      description: 'Hut',
    ),
    thread: train,
  );
  say(
    150,
    mira,
    content:
        samplePoll(t('When do we leave?', 'Wann fahren wir los?'), [
          t('Friday at three', 'Freitag um drei'),
          t('Early on Saturday', 'Samstag früh'),
        ]).counted([
          ...someVotes([3, 2]),
          sampleVote(anna, 'a'),
        ]),
    thread: deposit,
  );
  final link = linked(
    t('The way up: ', 'Der Weg hinauf: '),
    'https://example.org/hut',
    title: t('Through the snow to the hut', 'Durch den Schnee zur Hütte'),
    description: t('Four kilometres.', 'Vier Kilometer.'),
    time: now,
  );
  say(140, ben, content: link.content, thread: train);
  final keys = say(
    130,
    mira,
    text: t('The keys are at the farm', 'Die Schlüssel liegen beim Hof'),
  );
  say(128, anna, text: t('Until when?', 'Bis wann?'), thread: keys);
  say(
    120,
    anna,
    text: t('I have paid', 'Ich habe überwiesen'),
    thread: deposit,
  );
  say(
    118,
    anna,
    as: pictured(snow, time: now),
    thread: deposit,
  );
  say(100, ben, content: const RedactedContent(), thread: train);
  say(95, ben, text: t('See you all there', 'Bis dann alle zusammen'));
  return all.reversed.toList();
}

void _screens(Look look) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;

  testWidgets(
    'lane lines ${look.name}',
    variant: TargetPlatformVariant.only(
      isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    ),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.sound = FakeSound(tester);
      final talk = (await tester.runAsync(() async {
        return MediaChat.of(
          _talk(
            t,
            await paintedSticker(Figure.fox),
            await sample(Scene.lake, 1200, 800),
            await sample(Scene.snow, 800, 1000),
          ),
        );
      }))!;
      talk.timeline.rights = _rights;
      // Previews of links are shown by themselves only without encryption.
      talk.account.chats = [
        chat(
          'g',
          name: 'Harz in January',
          people: ['Ben', 'Mira'],
          isDirect: false,
          isEncrypted: false,
          last: talk.timeline.state.messages.first,
        ),
      ];
      app.account = talk.account;
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      await app.tap(find.text('Harz in January'));
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await app.settle();
      }

      Future<void> picture(String what) async {
        await settle();
        expect(tester.takeException(), isNull, reason: what);
        // A bubble at the edge can be cut.
        await app.picture('lines-$what-${look.name}', isCut: true);
      }

      await picture('00-end');
      final lists = find.byType(AppTimelineView);
      Future<void> up([double share = 0.6]) async {
        await tester.drag(lists, Offset(0, look.size.height * share));
        await app.settle();
      }

      for (var i = 1; i <= (isDesktop ? 5 : 8); i++) {
        await up();
        await picture('0$i-up');
      }
      final container = (app.phase as Unlocked).content;
      final drafts = container.read(draftsProvider);
      final chatId = talk.account.chats.single.id;
      drafts.setThread(
        chatId,
        talk.timeline.state.messages
            .firstWhere((m) => m.content is PlaceContent)
            .threadId,
      );
      await tester.drag(lists, Offset(0, -look.size.height * 20));
      await picture('10-chosen');
      final last = talk.timeline.state.messages[3];
      drafts.reply(chatId, last.id, threadId: last.threadId);
      await picture('11-bar');
      await app.showMirrored(
        UncontrolledProviderScope(
          container: container,
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: ConversationView(chatId: chatId),
          ),
        ),
      );
      await picture('12-mirrored');
      await up();
      await picture('13-mirrored-up');
    },
  );
}
