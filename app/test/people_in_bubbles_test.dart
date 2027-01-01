// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The line with the name of the writer in a group, and the way from it to their
// page.
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/link_dialog.dart';
import 'package:app/src/people/avatar_viewer.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/people/member_pages.dart';
import 'package:app/src/shared/avatars.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';
import 'support/sample_polls.dart';
import 'support/sample_stickers.dart';

final _day = DateTime.now().subtract(const Duration(days: 2));
DateTime _at(int minute) =>
    DateTime(_day.year, _day.month, _day.day, 9).add(Duration(minutes: minute));

const _long = 'Maximilian Alexander Theodor of the Hills behind the Seven Seas';

void main() {
  void testApp(
    String description,
    WidgetTesterCallback body, {
    TargetPlatform platform = TargetPlatform.iOS,
  }) => testWidgets(
    description,
    body,
    variant: TargetPlatformVariant.only(platform),
  );

  /// A group with [talk], the oldest first.
  Future<AppTester> open(
    WidgetTester tester,
    List<Message> talk, {
    Size size = phone,
    double scale = 1,
    ChatBridge? bridge,
    List<MediaMessage> files = const [],
    void Function(FakeAccount account)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final group = chat(
      'g',
      name: 'Harz',
      people: ['Ben', 'Mira'],
      isDirect: false,
      bridge: bridge,
      last: talk.lastOrNull,
    );
    final timeline = FakeTimeline([...talk.reversed])
      ..rights = const ChatRights(canSend: true, canReact: true);
    for (final m in files) {
      for (final MapEntry(:key, :value) in m.files.entries) {
        timeline.attachments.add(m.message, key, value);
      }
    }
    app.account = FakeAccount(chats: [group])..timelines['g'] = timeline;
    app.account.settings['g'] = FakeSettings(app.account, group);
    prepare?.call(app.account);
    await app.start(size: size, textScale: scale);
    await app.unlock();
    await app.tap(find.text('Harz'));
    return app;
  }

  // The conversation has one too.
  late final back = find.descendant(
    of: find.byType(ChatDialog),
    matching: find.bySemanticsLabel('Back'),
  );
  Finder bubble(String text) =>
      find.byWidgetPredicate((w) => w is AppBubble && w.text == text);
  Finder inside(Finder place, Finder what) =>
      find.descendant(of: place, matching: what);
  Finder look(String text) => inside(bubble(text), find.byType(AppBubbleLook));
  Finder face(String text) => inside(look(text), find.byType(AppAvatar));
  Finder writer(String text) => inside(
    look(text),
    find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Name'),
  );

  testApp('stands in the first bubble of a block, and no column beside it', (
    tester,
  ) async {
    await open(tester, [
      message('one', sender: mira, time: _at(0)),
      message('two', sender: mira, time: _at(1)),
      message('three', sender: mira, time: _at(2)),
      message('alone', time: _at(3)),
      message('later', time: _at(30)),
      message('mine', sender: anna, time: _at(31)),
    ]);
    for (final first in ['one', 'alone', 'later']) {
      expect(writer(first), findsOneWidget, reason: first);
      // No picture stands before the name.
      expect(face(first), findsNothing, reason: first);
      final place = tester.getRect(look(first));
      final name = tester.getRect(
        inside(
          look(first),
          find.textContaining(first == 'one' ? 'Mira' : 'Ben'),
        ),
      );
      expect(place.intersect(name), name);
      expect(name.left - place.left, closeTo(13, 0.1));
    }
    for (final other in ['two', 'three', 'mine']) {
      expect(writer(other), findsNothing, reason: other);
    }
    for (final text in ['one', 'two', 'three', 'alone', 'later']) {
      expect(tester.getRect(look(text)).left, 14, reason: text);
    }
  });

  testApp('a reaction within a block leaves the gap as it is', (tester) async {
    final reaction = Reaction('👍', const [
      Person(mira, 'Mira'),
    ], isMine: false);
    await open(tester, [
      message('one', time: _at(0), reactions: [reaction]),
      message('two', time: _at(1)),
      message('three', time: _at(2), reactions: [reaction]),
      message('from Mira', sender: mira, time: _at(3)),
    ]);
    double gap(String above, String below) =>
        tester.getRect(look(below)).top - tester.getRect(look(above)).bottom;
    expect(gap('one', 'two'), closeTo(1, 0.01));
    expect(gap('two', 'three'), closeTo(1, 0.01));
    // Between two people it stays clear of the next bubble.
    expect(gap('three', 'from Mira'), greaterThan(11));
  });

  testApp('others may be wider in a group, own messages not', (tester) async {
    final (theirs, mine) = ('word ' * 40, 'mein ' * 40);
    await open(tester, [
      message(theirs, time: _at(0)),
      message(mine, sender: anna, time: _at(1)),
    ]);
    final room = tester.getSize(find.byType(AppTimelineView)).width - 28;
    expect(tester.getSize(look(mine)).width, closeTo(room * 0.78, 1));
    expect(tester.getSize(look(theirs)).width, closeTo(room * 0.87, 1));
  });

  testApp('a chat with one person has none', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [chat('b', name: 'Ben', contactId: ben)],
      messages: {
        'b': [message('hello')],
      },
    );
    await app.start(size: phone);
    await app.unlock();
    await app.tap(find.text('Ben'));
    expect(writer('hello'), findsNothing);
    await tester.tapAt(tester.getTopLeft(look('hello')) + const Offset(20, 8));
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
  });

  testApp('the name leads to the page, and the way back closes it', (
    tester,
  ) async {
    final app = await open(tester, [message('hello', sender: ben)]);
    final name = tester.getRect(writer('hello'));
    // The edge of the bubble before it counts too.
    for (final target in [name.center, name.centerLeft - const Offset(9, 0)]) {
      await tester.tapAt(target);
      await app.settle();
      expect(find.byType(ChatDialog), findsOneWidget);
      expect(find.byType(MemberView), findsOneWidget);
      await app.tap(back);
      expect(find.byType(ChatDialog), findsNothing);
    }
  });

  testApp('a finger has 44 there, and everything else still works', (
    tester,
  ) async {
    final app = await open(tester, [
      message('before', sender: anna, time: _at(0)),
      message('hello you', sender: ben, time: _at(1)),
    ]);
    final place = tester.getRect(look('hello you'));
    final x = tester.getCenter(writer('hello you')).dx;
    var (highest, lowest) = (double.infinity, 0.0);
    for (var y = place.top - 12; y < place.bottom; y += 1) {
      await tester.tapAt(Offset(x, y));
      await app.settle();
      if (find.byType(ChatDialog).evaluate().isEmpty) continue;
      if (y < highest) highest = y;
      lowest = y;
      await app.tap(back);
    }
    expect(lowest - highest + 1, greaterThanOrEqualTo(43));
    // Beside the name it is the message.
    final name = tester.getRect(
      inside(look('hello you'), find.textContaining('Ben')),
    );
    await tester.tapAt(Offset(name.right + 8, name.center.dy));
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
    // Holding is the menu, pulling is an answer.
    await tester.longPressAt(tester.getCenter(writer('hello you')));
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
    expect(find.text('Copy text'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await app.settle();
    await tester.dragFrom(
      tester.getCenter(writer('hello you')),
      const Offset(140, 0),
    );
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
    expect(find.byType(AppReplyBar), findsOneWidget);
  });

  testApp('a short name is as wide as a finger', (tester) async {
    await open(tester, [
      message('hello you', sender: '@jo:example.org', name: 'Jo'),
    ]);
    final place = tester.getRect(look('hello you'));
    final name = tester.getRect(writer('hello you'));
    expect(name.right - place.left, lessThan(43));
    await tester.tapAt(Offset(place.left + 43, name.center.dy));
    await tester.pumpAndSettle();
    expect(find.byType(ChatDialog), findsOneWidget);
  });

  testApp('a link right below the name comes first', (tester) async {
    final app = await open(tester, [
      message('https://example.org/a', time: _at(1)),
    ]);
    final words = tester.getRect(
      inside(look('https://example.org/a'), find.byType(RichText)).last,
    );
    expect(words, isNot(Rect.zero));
    final line = tester.getRect(writer('https://example.org/a'));
    await tester.tapAt(Offset(line.center.dx, line.bottom + 7));
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
    expect(find.byType(LinkDialog), findsOneWidget);
  });

  testApp('a mouse presses only the line itself', (tester) async {
    final app = await open(tester, [
      message('hello', time: _at(1)),
    ], size: desktop);
    final line = tester.getRect(writer('hello'));
    await tester.tapAt(
      Offset(line.center.dx, line.bottom + 8),
      kind: PointerDeviceKind.mouse,
    );
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
    await tester.tapAt(line.center, kind: PointerDeviceKind.mouse);
    await app.settle();
    expect(find.byType(ChatDialog), findsOneWidget);
  }, platform: TargetPlatform.linux);

  testApp('is named once in a block, for screen reader and keyboard', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final app = await open(tester, [
      message('one', time: _at(0)),
      message('two', time: _at(1)),
    ], size: desktop);
    List<String?> named(String text) => [
      for (final id
          in tester
                  .getSemantics(
                    inside(
                      bubble(text),
                      find.byWidgetPredicate(
                        (w) =>
                            w is Semantics &&
                            (w.properties.label ?? '').contains(text),
                      ),
                    ),
                  )
                  .getSemanticsData()
                  .customSemanticsActionIds ??
              const <int>[])
        CustomSemanticsAction.getAction(id)?.label,
    ];
    expect(named('one'), contains('Open the page of \u2068Ben\u2069'));
    expect(named('two'), isNot(contains('Open the page of \u2068Ben\u2069')));
    await tester.tap(look('two'), buttons: kSecondaryButton);
    await app.settle();
    expect(find.text('Open the page of \u2068Ben\u2069'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await app.settle();
    await tester.tap(look('one'), buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.text('Open the page of \u2068Ben\u2069'));
    expect(find.byType(ChatDialog), findsOneWidget);
    handle.dispose();
  }, platform: TargetPlatform.linux);

  testApp('the picture on the page is there in large', (tester) async {
    final lake = (await tester.runAsync(
      () => paintedPng(Scene.lake, 160, 160),
    ))!;
    final app = await open(
      tester,
      [message('hello', pictureId: 'ben')],
      prepare: (a) {
        a.pictures
          ..here['ben'] = lake
          ..server['ben'] = lake;
        // The page knows them from the message until all members are there.
        final settings = a.settings['g']!;
        settings.state = ChatSettingsState(
          members: [FakeSettings.member(anna, isMe: true)],
        );
      },
    );
    await app.tap(writer('hello'));
    final large = inside(find.byType(ChatDialog), find.byType(AvatarButton));
    expect(tester.getSize(large), const Size.square(120));
    await tester.tap(large);
    await app.pictures();
    expect(find.byType(AvatarViewer), findsOneWidget);
    // The whole one, and not only the small copy.
    expect(app.account.pictures.asked, contains('ben'));
  });

  testApp('somebody without a picture, who has left, has a page too', (
    tester,
  ) async {
    final app = await open(tester, [
      message('bye', sender: mira, name: 'Mira'),
    ]);
    await app.tap(writer('bye'));
    expect(app.account.settings['g']!.calls, contains('loadMembers'));
    final page = find.byType(ChatDialog);
    expect(inside(page, find.text('Mira')), findsWidgets);
    expect(inside(page, find.text('No longer in this chat')), findsOneWidget);
    expect(inside(page, find.byType(AvatarButton)), findsNothing);
    expect(inside(page, find.byType(PersonAvatar)), findsOneWidget);
    expect(find.byType(MemberView), findsNothing);
  });

  testApp('one bridged person has a page, the own one there has none', (
    tester,
  ) async {
    const bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');
    const self = '@whatsapp_9:example.org';
    const mark = PersonMark('1234', service: 'WhatsApp');
    final app = await open(
      tester,
      [
        message(
          'from there',
          sender: '@whatsapp_1:example.org',
          name: 'Lena',
          mark: mark,
          time: _at(0),
        ),
        message('from my phone', sender: self, name: 'Anna B', time: _at(9)),
      ],
      bridge: ChatBridge(
        service: 'whatsapp',
        name: 'WhatsApp',
        bot: bot,
        hidden: const [bot, Person(self, 'Anna B')],
        own: const {self},
      ),
    );
    await tester.tap(writer('from my phone'));
    await app.settle();
    expect(find.byType(ChatDialog), findsNothing);
    await app.tap(writer('from there'));
    expect(
      inside(find.byType(ChatDialog), find.textContaining('WhatsApp')),
      findsWidgets,
    );
  });

  for (final mirrored in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testApp('fits ${mirrored ? 'mirrored' : 'as written'} at $scale, with '
          'namesakes and a long name', (tester) async {
        final app = await open(
          tester,
          [
            message('first', name: _long, time: _at(0)),
            message(
              'second',
              sender: mira,
              name: 'Ben',
              isNameShared: true,
              time: _at(9),
            ),
            message(
              'third',
              sender: '@jo:example.org',
              name: 'Jo',
              time: _at(20),
            ),
          ],
          size: const Size(360, 1400),
          scale: scale,
        );
        if (mirrored) {
          await app.showMirrored(
            UncontrolledProviderScope(
              container: (app.phase as Unlocked).content,
              child: ActionScope(
                registry: ActionRegistry(),
                keymap: Keymap.defaults,
                child: const ConversationView(chatId: 'g'),
              ),
            ),
          );
        }
        expect(tester.takeException(), isNull);
        for (final text in ['first', 'second', 'third']) {
          final place = tester.getRect(look(text));
          final name = tester.getRect(writer(text));
          expect(place.intersect(name), name);
          mirrored
              ? expect(place.right, 360 - 14)
              : expect(place.left, 14, reason: text);
          mirrored
              ? expect(place.right - name.right, closeTo(13, 0.1))
              : expect(name.left - place.left, closeTo(13, 0.1));
        }
        final id = inside(look('second'), find.textContaining(mira));
        expect(id, findsOneWidget);
        expect(
          tester.getRect(look('second')).intersect(tester.getRect(id)),
          tester.getRect(id),
        );
      });
    }
  }

  testApp('stands above everything that somebody can send', (tester) async {
    final samples = (await tester.runAsync(
      () async => (
        await sample(Scene.lake, 1200, 800),
        await paintedSticker(Figure.fox),
      ),
    ))!;
    final (lake, fox) = samples;
    final files = <MediaMessage>[
      pictured(lake, time: _at(0)),
      stickered(fox, time: _at(10)),
      spoken(const Duration(seconds: 9), time: _at(20)),
      filed('map.pdf', time: _at(30)),
      pictured(
        lake,
        time: _at(40),
        content: described(lake, kind: AttachmentKind.video),
      ),
      for (var i = 0; i < 3; i++) pictured(lake, time: _at(50)),
    ];
    final app = await open(
      tester,
      [
        for (final m in files) m.message,
        message(
          '',
          sender: mira,
          time: _at(60),
          content: const RedactedContent(),
        ),
        message(
          '',
          sender: mira,
          time: _at(70),
          content: const PlaceContent(point: GeoPoint(51.9, 10.4)),
        ),
        message(
          '',
          sender: mira,
          time: _at(80),
          content: samplePoll('When?', ['Now', 'Later']),
        ),
        // Stands alone with a reaction, so no line stands for it.
        message(
          '',
          sender: mira,
          time: _at(90),
          content: const UndecryptableContent(),
          reactions: [
            Reaction('👍', [person(ben)], isMine: false),
          ],
        ),
      ],
      files: files,
      size: const Size(390, 5000),
    );
    await app.pictures();
    final all = find.byType(AppBubble);
    expect(all, findsNWidgets(10));
    for (var i = 0; i < 10; i++) {
      final one = inside(all.at(i), find.byType(AppBubbleLook));
      final name = inside(
        one,
        find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Name'),
      );
      expect(name, findsOneWidget, reason: '$i');
      final place = tester.getRect(one);
      expect(place.intersect(tester.getRect(name)), tester.getRect(name));
      // Of a quiet bubble the edge takes one.
      expect(tester.getRect(name).top - place.top, lessThanOrEqualTo(8));
      await tester.tapAt(tester.getCenter(name));
      await app.settle();
      expect(find.byType(ChatDialog), findsOneWidget, reason: '$i');
      await app.tap(back);
    }
    expect(tester.takeException(), isNull);
  });

  testApp('scrolling back and forth asks for no picture of a writer', (
    tester,
  ) async {
    final lake = (await tester.runAsync(
      () => paintedPng(Scene.lake, 160, 160),
    ))!;
    final app = await open(
      tester,
      [
        for (var i = 0; i < 300; i++)
          message(
            'line $i',
            sender: '@p${i ~/ 3 % 5}:example.org',
            name: 'P${i ~/ 3 % 5}',
            pictureId: 'p${i ~/ 3 % 5}',
            time: _at(i),
          ),
      ],
      prepare: (a) =>
          a.pictures.server.addAll({for (var i = 0; i < 5; i++) 'p$i': lake}),
    );
    for (var i = 0; i < 12; i++) {
      await tester.drag(
        find.byType(AppTimelineView),
        Offset(0, i < 6 ? 600 : -600),
      );
      await app.pictures();
      expect(
        inside(find.byType(AppBubble), find.byType(AppAvatar)),
        findsNothing,
      );
    }
    expect(app.account.pictures.asked, isEmpty);
  });
}
