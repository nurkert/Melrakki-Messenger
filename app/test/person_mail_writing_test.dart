// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A mail never goes out as a message, nor the other way round, without the user
// having seen which one it is.
import 'dart:math';

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/composer_area.dart';
import 'package:app/src/lanes/way_lanes.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/mail/mail_talk_view.dart';
import 'package:app/src/mail/person_mail_field.dart';
import 'package:app/src/media/voice_field.dart';
import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/mail_view.dart' show viewContent;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

void main() {
  // Here and not in an isolate, which could still read when a test ends.
  setUp(
    () => otherMailReader = (raw, known) async => viewContent(raw, [...known]),
  );
  tearDown(() => otherMailReader = null);

  final en = AppLocalizationsEn();
  const address = '\u2068$lenaMail\u2069';
  final mailField = find.byType(PersonMailField);
  final chatField = find.byType(ComposerArea);
  final field = find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  Finder saying(String text) => find.textContaining(text, findRichText: true);

  List<String> messagesIn(AppTester app, String id) => [
    for (final m in app.account.timelines[id]!.state.messages)
      if (m.content case TextContent(:final text) when m.isMine) text,
  ];
  List<String> mailsOut(AppTester app) => [
    for (final talk in app.mail!.stored)
      for (final mail in talk.mails)
        if (mail.isOwn) mail.text,
  ];
  Future<void> press(AppTester app, String wayId) async {
    final lines = app.tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!;
    lines.spoken
        .firstWhere((one) => one.lane == WayLane.idOf(wayId))
        .onPressed();
    await app.settle();
  }

  for (final size in [phone, desktop]) {
    testWidgets('the field says which one is written, and to whom ($size)', (
      tester,
    ) async {
      final app = await openPerson(tester, hasTabs: false, size: size);
      await app.openChat('signal');
      expect(chatField, findsOneWidget);
      expect(mailField, findsNothing);
      // With the wide letters of a test a phone has only room for its name.
      expect(
        tester.widget<AppComposer>(find.byType(AppComposer)).label,
        'Message on \u2068Signal\u2069',
      );
      expect(saying('Signal').hitTestable(), findsWidgets);

      await press(app, lenaTalk);
      expect(chatField, findsNothing);
      expect(mailField, findsOneWidget);
      expect(find.text(en.mailTo(address)), findsOneWidget);
      // What only a message can be is not offered.
      expect(find.byType(VoiceField), findsNothing);
      await tester.enterText(field, 'I take it');
      await app.settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(mailsOut(app), ['I take it']);
      expect(messagesIn(app, 'signal'), isEmpty);
      // It stands among the others, and can be taken back.
      expect(saying('I take it'), findsWidgets);
      await app.tap(find.text(en.mailTakeBack).last);
      expect(mailsOut(app), isEmpty);
      expect(tester.widget<EditableText>(field).controller.text, 'I take it');

      await press(app, 'signal');
      expect(chatField, findsOneWidget);
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
      await tester.enterText(field, 'On Signal');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(messagesIn(app, 'signal'), ['On Signal']);
      expect(mailsOut(app), isEmpty);
    });
  }

  testWidgets('when the kind changes while text stands there, it is said', (
    tester,
  ) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    await press(app, lenaTalk);
    // Nothing was begun, so nothing has to be said.
    expect(saying('waits'), findsNothing);
    await press(app, 'signal');
    await tester.enterText(field, 'half a message');
    await press(app, lenaTalk);
    expect(saying('Your message on \u2068Signal\u2069 waits.'), findsOneWidget);
    expect(saying(en.kindMail(address)), findsOneWidget);
    expect(tester.widget<EditableText>(field).controller.text, isEmpty);
    await tester.enterText(field, 'half a mail');
    await press(app, 'signal');
    expect(saying(en.kindMailWaits(address)), findsOneWidget);
    // Each has its own.
    expect(
      tester.widget<EditableText>(field).controller.text,
      'half a message',
    );
    await press(app, lenaTalk);
    expect(tester.widget<EditableText>(field).controller.text, 'half a mail');
    expect(mailsOut(app), isEmpty);
    expect(messagesIn(app, 'signal'), isEmpty);
  });

  testWidgets('the same when another chat of the person is chosen', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      hasTabs: false,
      onMatrix: const [12, 4],
    );
    await app.openChat('signal');
    await press(app, lenaTalk);
    await tester.enterText(field, 'half a mail');
    await press(app, 'matrix');
    expect(app.content.read(openChatProvider), 'matrix');
    expect(chatField, findsOneWidget);
    expect(saying(en.kindMailWaits(address)), findsOneWidget);
    expect(saying('You are writing a message on Matrix now.'), findsOneWidget);
  });

  testWidgets('answering leads to the field of the same kind', (tester) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    await app.menuOf(saying('By mail 30').last);
    await app.tap(find.text(en.mailAnswerThis));
    expect(mailField, findsOneWidget);
    expect(app.content.read(mailWayProvider), lenaTalk);
    // And a message leads back.
    await app.menuOf(saying('From Signal 20').last);
    await app.tap(find.text(en.actionReply));
    expect(chatField, findsOneWidget);
    expect(app.content.read(mailWayProvider), isNull);
  });

  testWidgets('an unread mail alone does not choose it, a begun one does', (
    tester,
  ) async {
    final app = await openPerson(tester, hasTabs: false);
    final line = find.byType(AppConversationTile).first;
    await app.tap(line);
    expect(chatField, findsOneWidget);
    await press(app, lenaTalk);
    await tester.enterText(field, 'half a mail');
    await app.openChat('ben');
    expect(app.content.read(mailWayProvider), isNull);
    expect(
      tester.widget<AppConversationTile>(line).preview,
      contains('half a mail'),
    );
    await app.tap(line);
    expect(mailField, findsOneWidget);
    expect(tester.widget<EditableText>(field).controller.text, 'half a mail');
  });

  testWidgets('a mail that is opened opens the person, and writes a mail', (
    tester,
  ) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat(lenaTalk);
    expect(find.byType(MailTalkView), findsNothing);
    expect(app.content.read(openChatProvider), 'signal');
    expect(mailField, findsOneWidget);
    // Still so after the app was locked.
    await app.lock();
    await app.unlock();
    await app.settle();
    expect(mailField, findsOneWidget);
  });

  testWidgets(
    'the keyboard of a phone stays when the kind changes',
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    (tester) async {
      final app = await openPerson(tester, size: phone);
      await app.openChat('signal');
      final field = find.descendant(
        of: find.byType(AppComposer),
        matching: find.byType(EditableText),
      );
      await app.tap(field);
      await tester.enterText(field, 'a message');
      await app.settle();
      for (final (name, text) in [('Mail', ''), ('Signal', 'a message')]) {
        tester.testTextInput.log.clear();
        await tester.tap(
          find.descendant(
            of: find.byType(AppLaneTabs),
            matching: find.byWidgetPredicate(
              (w) => w is AppPressable && (w.label ?? '').contains(name),
            ),
          ),
        );
        await app.settle();
        expect(tester.testTextInput.isVisible, isTrue);
        final told = [for (final call in tester.testTextInput.log) call.method];
        expect(told, contains('TextInput.show'));
        expect(told, isNot(contains('TextInput.hide')));
        expect(tester.widget<EditableText>(field).controller.text, text);
      }
    },
  );

  testWidgets('a mail that is gone takes the keyboard along', (tester) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    await press(app, lenaTalk);
    await tester.enterText(field, 'for her eyes by mail');
    await app.mail!.removeAccount('one');
    await app.settle();
    expect(chatField, findsOneWidget);
    expect(saying(en.kindMailGone), findsOneWidget);
    expect(
      app.content.read(localStoreProvider)[mailDraftName(lenaTalk)],
      isNull,
    );
    final now = tester.widget<EditableText>(field);
    expect(now.controller.text, isEmpty);
    expect(now.focusNode.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(messagesIn(app, 'signal'), isEmpty);
  });

  testWidgets('a text of an account that went earlier is not kept', (
    tester,
  ) async {
    final app = await openPerson(tester);
    final store = app.content.read(localStoreProvider);
    store[mailDraftName('mail:gone:7')] = 'from before';
    store[mailDraftName(lenaTalk)] = 'still meant';
    await app.lock();
    await app.unlock();
    await app.settle();
    final now = app.content.read(localStoreProvider);
    expect(now[mailDraftName('mail:gone:7')], isNull);
    expect(now[mailDraftName(lenaTalk)], 'still meant');
  });

  group('two own mail accounts with the same person:', () {
    const work = 'anna@work.example';
    Future<AppTester> two(WidgetTester tester, {Size size = desktop}) =>
        openPerson(
          tester,
          size: size,
          hasTabs: false,
          others: [
            FakeMailTalk(
              'mail:two:1',
              lenaMail,
              name: 'Lena Brandt',
              accountId: 'two',
              mails: [lenaWrote(25, text: 'To your work', subject: 'Work')],
            ),
          ],
          before: (app) => app.mail!.accounts = const [
            OwnMailAccount(
              id: 'one',
              address: ownMail,
              name: 'Anna',
              state: MailAccountState.online,
            ),
            OwnMailAccount(
              id: 'two',
              address: work,
              name: 'Anna',
              state: MailAccountState.online,
            ),
          ],
        );

    testWidgets('each has its lane, its text and its way out', (tester) async {
      final app = await two(tester);
      await app.openChat('signal');
      expect(app.shownIds.where(MailTalk.isIdOf), [
        startsWith(lenaTalk), startsWith('mail:two:1'), startsWith(lenaTalk), //
      ]);
      final lanes = tester
          .widget<AppTimelineView>(find.byType(AppTimelineView))
          .lanes!;
      expect(lanes.columns, [0, 1, 2]);
      expect(lanes.spoken.map((one) => one.label).skip(1), [
        allOf(contains('Mail 1'), contains(ownMail)),
        allOf(contains('Mail 2'), contains(work)),
      ]);
      for (final (talk, own, text) in [
        (lenaTalk, ownMail, 'from home'),
        ('mail:two:1', work, 'from work'),
      ]) {
        await press(app, talk);
        expect(
          find.descendant(
            of: find.byType(AppMailBar),
            matching: saying('from \u2068$own'),
          ),
          findsOneWidget,
        );
        expect(tester.widget<EditableText>(field).controller.text, isEmpty);
        await tester.enterText(field, text);
        await app.settle();
      }
      await press(app, lenaTalk);
      expect(tester.widget<EditableText>(field).controller.text, 'from home');
      await press(app, 'mail:two:1');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      List<String> sent(String account) => [
        for (final talk in app.mail!.stored)
          if (talk.accountId == account)
            for (final mail in talk.mails)
              if (mail.isOwn) mail.text,
      ];
      expect(sent('two'), ['from work']);
      expect(sent('one'), isEmpty);
    });

    testWidgets('one of them goes, and the other stays', (tester) async {
      final app = await two(tester);
      await app.openChat('signal');
      await press(app, 'mail:two:1');
      await tester.enterText(field, 'from work');
      await app.mail!.removeAccount('two');
      await app.settle();
      expect(chatField, findsOneWidget);
      expect(app.shownIds.where(MailTalk.isIdOf), hasLength(2));
      final lanes = tester
          .widget<AppTimelineView>(find.byType(AppTimelineView))
          .lanes!;
      expect(lanes.columns, [0, 1]);
      // Nothing has to be told apart any more.
      expect(lanes.spoken.last.label, isNot(contains(ownMail)));
      await press(app, lenaTalk);
      expect(saying('from \u2068'), findsNothing);
    });
  });

  testWidgets('Enter in the moment of the change sends neither', (
    tester,
  ) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    final choice = app.content.read(mailWayProvider.notifier);
    await tester.enterText(field, 'a message');
    await app.settle();
    // The field for messages is still there, and has the keyboard.
    choice.choose(lenaTalk);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(messagesIn(app, 'signal'), isEmpty);
    expect(mailsOut(app), isEmpty);
    await tester.enterText(field, 'a mail');
    await app.settle();
    choice.choose(null);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(messagesIn(app, 'signal'), isEmpty);
    expect(mailsOut(app), isEmpty);
    expect(tester.widget<EditableText>(field).controller.text, 'a message');
  });

  testWidgets('a mail that is made ready does not go out after the change', (
    tester,
  ) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    await press(app, lenaTalk);
    await tester.enterText(field, 'a mail');
    await app.settle();
    // Both in one frame: the press on "Send" and the one on the other line.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    app.content.read(mailWayProvider.notifier).choose(null);
    await app.settle();
    expect(messagesIn(app, 'signal'), isEmpty);
    // It went out as what it was, or it waits as what it was.
    if (mailsOut(app).isEmpty) {
      await press(app, lenaTalk);
      expect(tester.widget<EditableText>(field).controller.text, 'a mail');
    } else {
      expect(mailsOut(app), ['a mail']);
    }
  });

  testWidgets('a screen reader hears which one is written', (tester) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    tester.takeAnnouncements();
    await press(app, lenaTalk);
    expect(
      tester.takeAnnouncements().map((one) => one.message),
      contains(en.kindMail(address)),
    );
    final lines = tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!;
    expect(
      [for (final one in lines.spoken) (one.label, one.isSelected)],
      [('\u2068Signal\u2069', false), ('Mail, $address', true)],
    );
    await press(app, 'signal');
    expect(
      tester.takeAnnouncements().map((one) => one.message),
      contains(en.kindMessage('\u2068Signal\u2069')),
    );
  });

  testWidgets('the keyboard alone does all of it', (tester) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    await app.run(AppAction.nextLane);
    expect(mailField, findsOneWidget);
    await app.type(field, 'By the keyboard');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(mailsOut(app), ['By the keyboard']);
    // Only the mails, and all again.
    await app.run(AppAction.highlightLane);
    expect(app.content.read(hiddenWaysProvider), {'signal'});
    await app.run(AppAction.showAllLanes);
    // To the newest one, which is the own mail, and its menu with Enter.
    await app.run(AppAction.previousMessage);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(find.text(en.mailOpen), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await app.run(AppAction.previousLane);
    expect(chatField, findsOneWidget);
  });

  testWidgets('commands of messages are off while a mail is written', (
    tester,
  ) async {
    final app = await openPerson(tester, hasTabs: false);
    await app.openChat('signal');
    bool canRun(AppAction action) =>
        ActionScope.registryOf(tester.element(find.byType(AppTimelineView)))
            .canRun(action);
    const some = [
      AppAction.recordVoiceMessage,
      AppAction.shareLocation,
      AppAction.newPoll,
    ];
    expect(some.where(canRun), isNotEmpty);
    await press(app, lenaTalk);
    expect(some.where(canRun), isEmpty);
    expect(canRun(AppAction.attachFiles), isTrue);
  });

  testWidgets(
    'whatever is pressed and typed, each goes the way that was seen',
    (tester) async {
      final random = Random(11);
      final app = await openPerson(
        tester,
        hasTabs: false,
        onMatrix: const [12, 4],
      );
      await app.openChat('signal');
      final sent = {
        'signal': <String>[],
        'matrix': <String>[],
        'mail': <String>[],
      };
      for (var step = 0; step < 120; step++) {
        switch (random.nextInt(4)) {
          case 0:
            // Shown alone, the others have no line.
            if (app.content.read(hiddenWaysProvider).isNotEmpty) {
              await app.run(AppAction.showAllLanes);
            }
            await press(app, ['signal', 'matrix', lenaTalk][random.nextInt(3)]);
          case 1:
            app.mail!.arrive(
              app.mail!.stored.first,
              lenaWrote(100 + step, isUnread: true),
            );
            await tester.pump();
          default:
            // What somebody has before them right now.
            final isMail = find.textContaining('Mail to').evaluate().isNotEmpty;
            final isMatrix = find
                .text('Message on Matrix')
                .evaluate()
                .isNotEmpty;
            final isSignal = find
                .text('Message on \u2068Signal\u2069')
                .evaluate()
                .isNotEmpty;
            expect(
              [isMail, isMatrix, isSignal].where((is_) => is_),
              hasLength(1),
            );
            final text = 'number $step';
            await tester.enterText(field, text);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await app.settle();
            sent[isMail
                    ? 'mail'
                    : isMatrix
                    ? 'matrix'
                    : 'signal']!
                .add(text);
        }
      }
      expect(
        sent.values.map((all) => all.length),
        everyElement(greaterThan(3)),
      );
      expect(mailsOut(app), unorderedEquals(sent['mail']!));
      for (final id in ['signal', 'matrix']) {
        expect(messagesIn(app, id), unorderedEquals(sent[id]!));
      }
      expect(tester.takeException(), isNull);
    },
  );
}
