// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Somebody who is reached in several ways looks like one chat: the lines of the
// services come only when asked for, a light says through what a message came,
// and switches say what is shown.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/lanes/lane_graph.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/calm_ways.dart';
import 'support/fake_account.dart';
import 'support/person_mail.dart';

AppTimelineView _list(WidgetTester tester) =>
    tester.widget(find.byType(AppTimelineView));
Finder get _button => find.byType(AppWayFoldButton);

/// Without the marks that keep names apart in both directions of writing.
String _plain(String? said) =>
    (said ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '');
Finder _saying(String words) => find.byWidgetPredicate(
  (w) =>
      w is Text && _plain(w.data ?? w.textSpan?.toPlainText()).contains(words),
);
Finder _switch(String name) => find.descendant(
  of: find.byType(AppWayFold),
  matching: find.byWidgetPredicate(
    (w) => w is AppPressable && _plain(w.label).startsWith(name),
  ),
);
String _said(WidgetTester tester, String name) =>
    _plain(tester.widget<AppPressable>(_switch(name)).label);

/// The field as a screen reader hears it.
String _field(WidgetTester tester) =>
    _plain(tester.widget<AppComposer>(find.byType(AppComposer)).label);

/// Where somebody types.
Finder get _words => find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);

/// What is written in the conversation, and not in the list beside it.
Finder _here(String words) => find.descendant(
  of: find.byType(AppTimelineView),
  matching: find.text(words, findRichText: true),
);

Map<String, double> _tops(WidgetTester tester) => {
  for (final view in find.byType(MessageView).evaluate())
    (view.widget as MessageView).row.message.key: AppBubble.placeBelow(view)!
        .top,
};

AppBubble _bubble(WidgetTester tester, String words) => tester.widget(
  find
      .ancestor(
        of: find.text(words, findRichText: true),
        matching: find.byType(AppBubble),
      )
      .first,
);

void main() {
  testWidgets('without lines at first, and as chosen in all of them', (
    tester,
  ) async {
    final app = await openCalm(tester);
    expect(_list(tester).lanes!.room, 0);
    expect(find.byType(AppLaneTabs), findsNothing);
    await app.run(AppAction.toggleGraph);
    expect(_list(tester).lanes!.room, greaterThan(40));
    // It is kept on this device.
    expect(app.content.read(localStoreProvider)['lane_graph'], 'on');
    app.content.invalidate(laneGraphProvider);
    await app.settle();
    expect(_list(tester).lanes!.room, greaterThan(40));
    await app.openChat('whatsapp');
    expect(_list(tester).lanes!.room, greaterThan(40));
    await app.run(AppAction.toggleGraph);
    expect(app.content.read(localStoreProvider)['lane_graph'], isNull);
    expect(_list(tester).lanes!.room, 0);
  });

  testWidgets('a chat with one way has no button and no light', (tester) async {
    final app = await openPerson(tester, hasTabs: false, hasGraph: false);
    await app.openChat('ben');
    expect(_button, findsNothing);
    expect(find.byType(AppWaySign), findsNothing);
    expect(_bubble(tester, 'hello').way, isNull);
    await app.openChat('signal');
    expect(_button, findsOneWidget);
  });

  for (final isStill in [false, true]) {
    testWidgets('what is read stays where it is${isStill ? ', still' : ''}', (
      tester,
    ) async {
      final app = await openCalm(tester, size: phone, more: 40);
      if (isStill) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await app.settle();
      }
      final elements = {
        for (final view in find.byType(MessageView).evaluate()) view,
      };
      // At the end it stays at the end.
      await app.run(AppAction.toggleGraph);
      expect(find.textContaining('See you at the platform'), findsOneWidget);
      expect(
        elements.where((element) => element.mounted).length,
        greaterThan(elements.length ~/ 2),
        reason: 'the rows are the same, not new ones',
      );
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 900));
      await app.settle();
      final before = _tops(tester);
      // The one in the middle of what is free: the last that begins above it.
      final view = _list(tester);
      final half =
          (view.topPadding +
              tester.getSize(find.byType(AppTimelineView)).height -
              view.bottomPadding) /
          2;
      final middle = before.entries
          .where((one) => one.value <= half)
          .reduce((a, b) => a.value > b.value ? a : b);
      for (var i = 0; i < 2; i++) {
        await app.run(AppAction.toggleGraph);
        expect(
          _tops(tester)[middle.key],
          closeTo(middle.value, 1),
          reason: 'the message in the middle',
        );
      }
    });
  }

  testWidgets('no press reaches the lines while they are away', (tester) async {
    final app = await openCalm(tester);
    final list = tester.getTopLeft(find.byType(AppTimelineView));
    await tester.tapAt(list + const Offset(40, 500));
    await app.settle();
    expect(app.content.read(openChatProvider), 'signal');
    expect(app.content.read(hiddenWaysProvider), isEmpty);
    app.content.read(laneGraphProvider.notifier).set(isOn: true);
    await app.settle();
    await tester.tapAt(list + const Offset(12, 500));
    await app.settle();
    expect(app.content.read(openChatProvider), 'whatsapp');
    // Nor on their way out.
    await tester.tapAt(list + const Offset(60, 500));
    await app.settle();
    expect(app.content.read(openChatProvider), 'signal');
    app.content.read(laneGraphProvider.notifier).set(isOn: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tapAt(list + const Offset(4, 500));
    await app.settle();
    expect(app.content.read(openChatProvider), 'signal');
  });

  testWidgets('a light says the service, and only while no line does', (
    tester,
  ) async {
    final app = await openCalm(tester);
    final colors = AppTheme.of(tester.element(find.byType(AppTimelineView)))
        .colors;
    MailItemView mail() => tester.widget(find.byType(MailItemView).first);
    expect(_bubble(tester, 'I bring the soup').way, colors.whatsapp);
    expect(_bubble(tester, 'Yes, gladly').way, colors.whatsapp);
    expect(_bubble(tester, 'Do not tell Ben').way, colors.signal);
    expect(mail().wayColor, colors.mail);
    // And a screen reader begins with it.
    expect(
      _plain(_bubble(tester, 'I bring the soup').semanticLabel),
      startsWith('WhatsApp'),
    );
    await app.run(AppAction.toggleGraph);
    expect(_bubble(tester, 'I bring the soup').way, isNull);
    expect(mail().wayColor, isNull);
    await app.run(AppAction.toggleGraph);
    // Of one alone the button says it, with its sign.
    await app.run(AppAction.highlightLane);
    expect(tester.widget<AppWayFoldButton>(_button).only?.color, colors.signal);
    expect(_bubble(tester, 'Do not tell Ben').way, isNull);
  });

  testWidgets('the menu and the details of a message name the service', (
    tester,
  ) async {
    final app = await openCalm(tester);
    await app.menuOf(_here('Do not tell Ben'));
    expect(_saying('PM · Signal'), findsOneWidget);
    await app.tap(find.text('Details'));
    expect(_saying('· Signal'), findsWidgets);
  });

  testWidgets('the sign in the field chooses where the text goes', (
    tester,
  ) async {
    final app = await openCalm(tester);
    expect(_field(tester), 'Message on Signal');
    await app.tap(find.byType(AppWaySign));
    final menu = find.byType(AppMenuEntries);
    expect(menu, findsOneWidget);
    await app.tap(find.descendant(of: menu, matching: _saying('WhatsApp')));
    expect(_field(tester), 'Message on WhatsApp');
    // Nothing that is shown changes by it.
    expect(app.content.read(hiddenWaysProvider), isEmpty);
    await tester.enterText(_words, 'On my way');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    bool has(String id) => app.account.timelines[id]!.state.messages.any(
      (m) =>
          m.content is TextContent &&
          (m.content as TextContent).text == 'On my way',
    );
    expect(has('whatsapp'), isTrue);
    expect(has('signal'), isFalse);
    // To the mails and back, by the same sign.
    await app.tap(find.byType(AppWaySign));
    await app.tap(find.descendant(of: menu, matching: _saying('Mail')));
    expect(find.byType(AppMailBar), findsOneWidget);
    await app.tap(find.byType(AppWaySign));
    await app.tap(find.descendant(of: menu, matching: _saying('Signal')));
    expect(find.byType(AppMailBar), findsNothing);
    expect(_field(tester), 'Message on Signal');
  });

  testWidgets('the one that is chosen already changes nothing', (tester) async {
    final app = await openCalm(tester);
    await app.tap(find.byType(AppWaySign));
    await app.tap(
      find.descendant(
        of: find.byType(AppMenuEntries),
        matching: _saying('Signal'),
      ),
    );
    expect(app.content.read(hiddenWaysProvider), isEmpty);
    expect(_field(tester), 'Message on Signal');
  });

  testWidgets('switches put together what is shown', (tester) async {
    final app = await openCalm(tester);
    await app.tap(_button);
    expect(_said(tester, 'WhatsApp'), 'WhatsApp, shown');
    await app.tap(_switch('WhatsApp'));
    // They stay open: one puts several together.
    expect(app.content.read(openSwitchesProvider), isTrue);
    expect(_said(tester, 'WhatsApp'), 'WhatsApp, hidden');
    expect(_here('I bring the soup'), findsNothing);
    expect(find.byType(MailItemView), findsNWidgets(2));
    // Nothing stands on the messages for it: the button says it.
    await app.tap(_button);
    expect(find.byType(AppLaneBar), findsNothing);
    final closed = tester.widget<AppWayFoldButton>(_button);
    expect(_plain(closed.hint), 'Not shown: WhatsApp');
    expect(_plain(closed.label), contains('Not shown: WhatsApp'));
    expect((closed.only, closed.isPartial), (null, true));
    await app.tap(_button);
    await app.tap(_switch('Mail'));
    expect(app.content.read(hiddenWaysProvider), {'whatsapp', lenaTalk});
    expect(find.byType(MailItemView), findsNothing);
    // The last one stays.
    await app.tap(_switch('Signal'));
    expect(find.text('The last one that is shown stays.'), findsOneWidget);
    expect(app.content.read(hiddenWaysProvider), {'whatsapp', lenaTalk});
    // Whoever asks for it, it stays.
    expect(
      app.content.read(hiddenWaysProvider.notifier).hide('signal'),
      isFalse,
    );
    await app.tap(_switch('WhatsApp'));
    expect(app.content.read(hiddenWaysProvider), {lenaTalk});
    // One press shows all again, and is not offered then.
    await app.tap(_switch('Show all'));
    expect(app.content.read(hiddenWaysProvider), isEmpty);
    expect(_switch('Show all'), findsNothing);
    expect(tester.widget<AppWayFoldButton>(_button).isPartial, isFalse);
  });

  testWidgets('the field goes on with what is shown, unless something stands '
      'in it', (tester) async {
    final app = await openCalm(tester);
    await tester.enterText(_words, 'Half a');
    await app.tap(_button);
    await app.tap(_switch('Signal'));
    expect(app.content.read(hiddenWaysProvider), isEmpty);
    expect(_saying('something in the field for Signal'), findsOneWidget);
    await tester.enterText(_words, '');
    await app.settle();
    await app.tap(_switch('Signal'));
    expect(app.content.read(hiddenWaysProvider), {'signal'});
    expect(app.content.read(openSwitchesProvider), isTrue);
    expect(_field(tester), 'Message on WhatsApp');
    await app.tap(_switch('WhatsApp'));
    // Only the mails are left, so the field writes one.
    expect(app.content.read(hiddenWaysProvider), {'signal', 'whatsapp'});
    expect(find.byType(AppMailBar), findsOneWidget);
    expect(find.byType(MessageView), findsNothing);
    // Whatever the field goes to is shown.
    app.content.read(mailWayProvider.notifier).choose(null);
    await app.settle();
    expect(app.content.read(hiddenWaysProvider), {'signal'});
  });

  testWidgets('held, only this one, and once more all', (tester) async {
    final app = await openCalm(tester);
    await app.tap(_button);
    await tester.tap(_switch('WhatsApp'), buttons: kSecondaryButton);
    await app.settle();
    expect(app.content.read(hiddenWaysProvider), {'signal', lenaTalk});
    expect(_field(tester), 'Message on WhatsApp');
    await tester.longPress(_switch('WhatsApp'));
    await app.settle();
    expect(app.content.read(hiddenWaysProvider), isEmpty);
  });

  testWidgets('a hidden way reads nothing and counts at its switch', (
    tester,
  ) async {
    final app = await openCalm(tester);
    await app.tap(_button);
    await app.tap(_switch('WhatsApp'));
    final came = message(
      'Where are you?',
      sender: calmContact('whatsapp'),
      name: 'Lena',
      time: at(64),
    );
    app.account.timelines['whatsapp']!.receive(came);
    app.account.chats = [
      for (final one in app.account.chats)
        one.id == 'whatsapp'
            ? chat(
                one.id,
                name: one.name ?? '',
                people: ['Lena'],
                contactId: one.contactId,
                bridge: one.bridge,
                unread: 1,
                last: came,
              )
            : one,
    ];
    await app.settle();
    expect(_here('Where are you?'), findsNothing);
    expect(_said(tester, 'WhatsApp'), 'WhatsApp, hidden, 1 unread message');
    expect(app.content.read(waysBesideProvider)?.ids, {lenaTalk});
    final button = tester.widget<AppWayFoldButton>(_button);
    expect(button.count, 1);
    expect(_plain(button.label), contains('Not shown: WhatsApp, 1 unread'));
  });

  testWidgets(
    'the button held shows the lines, Esc folds the switches',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final app = await openCalm(tester);
      await tester.longPress(_button);
      await app.settle();
      expect(app.content.read(laneGraphProvider), isTrue);
      expect(app.content.read(openSwitchesProvider), isFalse);
      await app.run(AppAction.openSwitches);
      expect(_said(tester, 'Lines'), 'Lines, shown');
      // The keyboard is in them.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await app.settle();
      expect(app.content.read(hiddenWaysProvider), {'whatsapp'});
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await app.settle();
      expect(app.content.read(hiddenWaysProvider), {'signal', lenaTalk});
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(app.content.read(openSwitchesProvider), isFalse);
      expect(app.content.read(hiddenWaysProvider), isNotEmpty);
      // The next one shows everything again.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(app.content.read(hiddenWaysProvider), isEmpty);
    },
  );

  testWidgets('a press beside them folds them, another chat too', (
    tester,
  ) async {
    final app = await openCalm(tester);
    await app.tap(_button);
    await tester.tapAt(
      tester.getCenter(find.byType(AppTimelineView)) - const Offset(200, 0),
    );
    await app.settle();
    expect(app.content.read(openSwitchesProvider), isFalse);
    await app.tap(_button);
    await app.tap(_switch('WhatsApp'));
    await app.backToList();
    expect(app.content.read(openSwitchesProvider), isFalse);
    expect(app.content.read(hiddenWaysProvider), isEmpty);
  });

  testWidgets('where nothing can be written the sign still leads elsewhere', (
    tester,
  ) async {
    final app = await openCalm(tester);
    app.account.timelines['signal']!.rights = const ChatRights();
    await app.settle();
    expect(find.byType(AppComposer), findsNothing);
    await app.tap(find.byType(AppWaySign));
    await app.tap(
      find.descendant(
        of: find.byType(AppMenuEntries),
        matching: _saying('WhatsApp'),
      ),
    );
    expect(_field(tester), 'Message on WhatsApp');
  });

  testWidgets('a pointer that rests on the sign looks at its service', (
    tester,
  ) async {
    await openCalm(tester);
    double left(String words) => tester
        .widget<AnimatedOpacity>(
          find
              .descendant(
                of: find.ancestor(
                  of: _here(words),
                  matching: find.byType(AppLaneFade),
                ),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        )
        .opacity;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(AppWaySign)));
    await tester.pump();
    await tester.pump(AppDurations.look * 1.2);
    expect(left('I bring the soup'), AppLaneLook.faded);
    expect(left('Do not tell Ben'), 1);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(left('I bring the soup'), 1);
  });

  testWidgets('after a press on a line no name of a service is left lying on '
      'the messages', (tester) async {
    final app = await openCalm(tester);
    await app.run(AppAction.toggleGraph);
    final lines = _list(tester).lanes!;
    final list = tester.getTopLeft(find.byType(AppTimelineView));
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(list + Offset(lines.start, 500));
      await app.settle();
    }
    expect(app.content.read(hiddenWaysProvider), {'signal', lenaTalk});
    await tester.pump(AppDurations.moment);
    for (final text in _saying('WhatsApp').evaluate()) {
      expect(
        find
            .ancestor(
              of: find.byElementPredicate((e) => e == text),
              matching: find.byWidgetPredicate(
                (w) => w is AppComposer || w is AppTitlePill,
              ),
            )
            .evaluate(),
        isNotEmpty,
        reason: 'only the field and the title name it',
      );
    }
    expect(find.byType(AppLaneBar), findsNothing);
    expect(
      tester.widget<AppWayFoldButton>(_button).only?.icon,
      AppIcons.whatsapp,
    );
  });

  testWidgets('what somebody is writing has the light of its service too', (
    tester,
  ) async {
    final app = await openCalm(tester);
    final colors = AppTheme.of(tester.element(find.byType(AppTimelineView)))
        .colors;
    AppWriting? writing() => tester
        .widgetList<AppWritingBubble>(find.byType(AppWritingBubble))
        .firstOrNull
        ?.writing;
    double orb() => tester
        .getTopLeft(
          find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is AppWritingOrb,
          ),
        )
        .dx;
    void write(String way, {bool isOn = true}) =>
        app.account.timelines[way]!.typing = [
          if (isOn) Person(calmContact(way), 'Lena'),
        ];
    write('whatsapp');
    await app.settle();
    expect(writing()?.way, colors.whatsapp);
    final atEdge = orb();
    write('signal');
    await app.settle();
    // Two at once are said by their names alone.
    expect(writing()?.way, isNull);
    expect(_plain(writing()?.words), 'WhatsApp · Signal');
    write('signal', isOn: false);
    await app.run(AppAction.toggleGraph);
    expect(writing()?.way, isNull);
    // At the edge like the bubbles of others, with the lines and without.
    expect(orb() - atEdge, _list(tester).lanes!.room);
    app.content.read(hiddenWaysProvider.notifier).hide('whatsapp');
    await app.settle();
    expect(writing(), isNull);
  });
}
