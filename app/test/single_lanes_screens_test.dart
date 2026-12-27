// SPDX-License-Identifier: AGPL-3.0-or-later
//
// One lane alone, hidden ones and the look at one, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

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
    for (final isStill in [false, if (look.name == 'phone-light') true]) {
      _screens(look, isStill: isStill);
    }
  }
}

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
);

/// With [isStill] motion is reduced.
void _screens(Look look, {required bool isStill}) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;
  final name = '${look.name}${isStill ? '-still' : ''}';

  testWidgets(
    'single lanes $name',
    variant: TargetPlatformVariant.only(
      isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    ),
    (tester) async {
      if (isStill) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      var minutes = 60 * 5;
      Message say(
        String en,
        String de,
        String who, {
        Message? thread,
        bool mentionsMe = false,
      }) => message(
        t(en, de),
        sender: who,
        threadId: thread?.id,
        mentionsMe: mentionsMe,
        time: DateTime.now().subtract(Duration(minutes: minutes -= 6)),
      );
      final train = say(
        'Who takes the train on Friday?',
        'Wer nimmt am Freitag den Zug?',
        ben,
      );
      final deposit = say('Deposit for the hut', 'Kaution für die Hütte', mira);
      final all = [
        train,
        say('It leaves at seven', 'Er fährt um sieben', ben),
        say('I do', 'Ich', mira, thread: train),
        deposit,
        say('Eighty for each of us', 'Achtzig für jeden', ben, thread: deposit),
        say(
          'Me too, with two bags and the raclette',
          'Ich auch, mit zwei Taschen und dem Raclette',
          anna,
          thread: train,
        ),
        say('We need sledges', 'Wir brauchen Schlitten', ben),
        say('By Monday, please', 'Bitte bis Montag', ben, thread: deposit),
        say('There are two in the cellar', 'Zwei sind im Keller', mira),
        say(
          'Then I keep a seat for you',
          'Dann halte ich dir einen Platz frei',
          mira,
          thread: train,
        ),
        say('I have paid', 'Ich habe überwiesen', anna, thread: deposit),
        say('And hot chocolate', 'Und heiße Schokolade', ben),
        say('See you all there', 'Bis dann alle zusammen', mira),
      ];
      final timeline = FakeTimeline(all.reversed.toList())..rights = _rights;
      final direct = FakeTimeline(all.reversed.toList())
        ..rights = _rights
        ..seenUpToOf = {train.id: all[5].id};
      final app = await AppTester.create(tester);
      await app.createVault();
      final account = app.account = FakeAccount(
        chats: [
          chat(
            'a',
            name: t('Hut in January', 'Hütte im Januar'),
            isDirect: false,
            people: ['Ben', 'Mira'],
            last: all.last,
          ),
          chat('b', name: 'Mira', people: ['Mira'], last: all.last),
        ],
      )..timelines.addAll({'a': timeline, 'b': direct});
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      final content = (app.phase as Unlocked).content;
      Future<void> picture(String what) async {
        await app.settle();
        expect(tester.takeException(), isNull, reason: what);
        // A bubble at the edge can be cut.
        await app.picture('single-$what-$name', isCut: true);
      }

      Future<void> open(String id) async {
        content.read(openChatProvider.notifier).open(id);
        await app.settle();
      }

      LanesController lanes(String id) =>
          content.read(lanesProvider(id).notifier);
      LaneTab tab(String id, Message? root) => content
          .read(lanesProvider(id))
          .tabs
          .firstWhere((tab) => tab.threadId == root?.id);

      await open('a');
      await picture('0-all');
      lanes('a').showOnly(tab('a', train));
      await picture('1-thread');
      lanes('a').showOnly(tab('a', null));
      await app.settle();
      timeline
        ..receive(
          say(
            'Anna, did it arrive?',
            'Anna, ist es angekommen?',
            mira,
            thread: deposit,
            mentionsMe: true,
          ),
        )
        ..unreadOf = {deposit.id: 1};
      account.changeChat('a', unread: 1);
      await picture('2-conversation');
      lanes('a')
        ..showAll()
        ..toggle(tab('a', deposit));
      // The words about it have gone.
      await tester.pump(AppDurations.undo);
      await picture('3-hidden');
      final at = tester.getCenter(find.byType(AppLaneTabs));
      final row = tester.getRect(find.byType(AppLaneTabs));
      final symbol = tester
          .state<AppLaneTabsState>(find.byType(AppLaneTabs))
          .placeOf(tab('a', train).key)!
          .center;
      expect(row.contains(at), isTrue);
      final finger = await tester.startGesture(symbol);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      await app.picture('single-4-look-$name', isCut: true);
      await tester.pump(const Duration(milliseconds: 500));
      await finger.up();
      await picture('5-menu');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      // Where nobody can write into threads, the lane of the field can be hidden.
      lanes('a')
        ..showAll()
        ..choose(null);
      timeline.rights = const ChatRights(canSend: true, canReact: true);
      await app.settle();
      lanes('a').toggle(tab('a', null));
      await picture('9-ring');
      timeline.rights = _rights;
      if (!isDesktop) {
        content.read(openChatProvider.notifier).open(null);
        await picture('6-list');
      }
      await open('b');
      lanes('b').showOnly(tab('b', train));
      await picture('7-seen');
      await open('a');
      lanes('a').showOnly(tab('a', deposit));
      await app.showMirrored(
        UncontrolledProviderScope(
          container: content,
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: const ConversationView(chatId: 'a'),
          ),
        ),
      );
      lanes('a').showOnly(tab('a', deposit));
      await picture('8-mirrored');
    },
  );
}
