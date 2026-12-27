// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Sending a text later: how one gets there, how much it takes, undo, the list
// of what waits and what is said about each state.
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/composer_bars.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/scheduled/schedule_dialog.dart';
import 'package:app/src/scheduled/schedule_texts.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show ProfileStore;
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _computers = const TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.linux,
});

const _shift = LogicalKeyboardKey.shiftLeft;
LogicalKeyboardKey get _primary => isApplePlatform
    ? LogicalKeyboardKey.metaLeft
    : LogicalKeyboardKey.controlLeft;

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
);

void main() {
  final texts = lookupAppLocalizations(const Locale('en'));

  /// A Wednesday.
  late DateTime now;
  late FakeTimeline timeline;
  late FakeAccount account;
  FakeScheduled later() => account.scheduled;

  setUp(() => now = DateTime(2027, 1, 6, 14, 31, 20));

  Future<AppTester> open(
    WidgetTester tester, {
    List<Message>? talk,
    ScheduleLimits? limits = FakeScheduled.usual,
    Size size = desktop,
    String? chatName = 'Ben',
    void Function(AppTester app)? prepare,
    bool isEncrypted = true,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.clock = () => now;
    timeline = FakeTimeline(talk ?? [message('Hi')])..rights = _rights;
    app.newAccount = () {
      final before = timeline;
      timeline = FakeTimeline(before.state.messages)..rights = _rights;
      return account =
          FakeAccount(
              chats: [
                chat('a', name: 'Ben', isEncrypted: isEncrypted),
                chat('z', name: 'Mira'),
              ],
            )
            ..timelines['a'] = timeline
            ..scheduled.now = (() => now)
            ..scheduled.limits = limits;
    };
    prepare?.call(app);
    await app.start(size: size);
    await app.unlock();
    if (chatName != null) await app.tap(find.text(chatName));
    return app;
  }

  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;
  Drafts drafts(AppTester app) => content(app).read(draftsProvider);

  Future<void> press(
    AppTester app,
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> held = const [],
  ]) async {
    for (final each in held) {
      await app.tester.sendKeyDownEvent(each);
    }
    await app.tester.sendKeyEvent(key);
    for (final each in held.reversed) {
      await app.tester.sendKeyUpEvent(each);
    }
    await app.settle();
  }

  Finder field() => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String inField(WidgetTester tester) =>
      tester.widget<EditableText>(field()).controller.text;
  Future<void> type(AppTester app, String text) async {
    await app.tester.enterText(field(), text);
    await app.settle();
  }

  Finder sendButton() => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byWidgetPredicate(
      (w) => w is AppPressable && w.label == texts.send,
    ),
  );
  Finder button(String label) => find.widgetWithText(AppButton, label);
  Finder entry(String label) => find.descendant(
    of: find.byType(AppMenuEntries),
    matching: find.text(label),
  );
  Finder row(String title) => find.widgetWithText(AppRow, title);

  /// Everything that has reached the account.
  List<String> asked() => [
    for (final call in later().calls)
      if (!call.startsWith('refresh') && !call.startsWith('markTold')) call,
  ];
  List<String> sent() => [
    for (final call in timeline.calls)
      if (call.startsWith('send')) call,
  ];

  Future<void> openByKey(AppTester app) =>
      press(app, LogicalKeyboardKey.enter, [_primary, _shift]);
  final confirm = texts.scheduleFor('tomorrow, 9:00\u202fAM');
  Future<void> scheduleTomorrow(AppTester app) async {
    await openByKey(app);
    await app.tap(find.text(texts.scheduleTomorrowMorning));
    await app.tap(button(confirm));
  }

  Future<void> openList(AppTester app) =>
      press(app, LogicalKeyboardKey.keyD, [_primary, _shift]);
  Future<void> openMessage(AppTester app, String text) async {
    if (find.byType(ScheduledDialog).evaluate().isEmpty) await openList(app);
    await app.tap(
      find.descendant(
        of: find.byType(AppPersonRow),
        matching: find.textContaining(text),
      ),
    );
  }

  /// Everything that the menu bar of the Mac says.
  List<String> inMenuBar(WidgetTester tester) {
    List<String> labels(PlatformMenuItem item) => [
      item.label,
      for (final inner in switch (item) {
        PlatformMenu(:final menus) => menus,
        PlatformMenuItemGroup(:final members) => members,
        _ => const <PlatformMenuItem>[],
      })
        ...labels(inner),
    ];
    return [
      for (final bar in tester.widgetList<PlatformMenuBar>(
        find.byType(PlatformMenuBar),
      ))
        for (final menu in bar.menus) ...labels(menu),
    ];
  }

  final tomorrow = DateTime(2027, 1, 7, 9);

  group('two presses schedule, never one:', () {
    testWidgets('choosing does nothing yet, however often', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      expect(find.byType(ScheduleDialog), findsOneWidget);
      // Without a choice there is nothing to confirm.
      await tester.tap(
        button(texts.actionScheduleMessage),
        warnIfMissed: false,
      );
      await app.settle();
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text(texts.scheduleTomorrowMorning));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await app.settle();
      expect(asked(), isEmpty);
      expect(find.byType(ScheduleDialog), findsOneWidget);
      await app.tap(button(confirm));
      expect(asked(), ['add a one']);
      expect(later().all.single.time, tomorrow);
      expect(find.byType(ScheduleDialog), findsNothing);
      expect(inField(tester), isEmpty);
      expect(sent(), isEmpty);
    }, variant: _computers);

    testWidgets('confirming twice schedules once', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      final wait = Completer<void>();
      later().delay = wait.future;
      for (var i = 0; i < 3; i++) {
        await tester.tap(button(confirm));
        await tester.pump(const Duration(milliseconds: 20));
      }
      wait.complete();
      await app.settle();
      expect(asked(), ['add a one']);
      expect(later().all, hasLength(1));
    }, variant: _mac);

    testWidgets('by keys alone, and a held key is one press', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await tester.sendKeyDownEvent(_primary);
      await tester.sendKeyDownEvent(_shift);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(_shift);
      await tester.sendKeyUpEvent(_primary);
      await app.settle();
      expect(sent(), isEmpty);
      AppChoices<DateTime> choices() =>
          tester.widget(find.byType(AppChoices<DateTime>));
      expect(choices().value, isNull);
      // The keyboard is at the first moment. Enter chooses it, and no more.
      for (var i = 0; i < 3; i++) {
        await press(app, LogicalKeyboardKey.enter);
      }
      expect(choices().value, DateTime(2027, 1, 6, 18));
      expect(asked(), isEmpty);
      for (var i = 0; i < 12; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused?.findAncestorWidgetOfExactType<AppButton>() != null) break;
        await press(app, LogicalKeyboardKey.tab);
      }
      await press(app, LogicalKeyboardKey.enter);
      expect(asked(), ['add a one']);
      // And the keyboard is in the field again.
      expect(tester.widget<EditableText>(field()).focusNode.hasFocus, isTrue);
    }, variant: _computers);

    testWidgets('Enter in the field for the time leads on', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      await app.tap(row(texts.scheduleOther));
      await tester.enterText(find.byType(EditableText).last, '4:15 pm');
      for (var i = 0; i < 2; i++) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await app.settle();
      }
      expect(asked(), isEmpty);
      await app.tap(button(texts.scheduleFor('today, 4:15\u202fPM')));
      expect(later().all.single.time, DateTime(2027, 1, 6, 16, 15));
    }, variant: _mac);
  });

  group('the button', () {
    testWidgets('sends with a plain press, and Enter does as before', (
      tester,
    ) async {
      final app = await open(tester);
      await type(app, 'one');
      await app.tap(sendButton());
      await type(app, 'two');
      await press(app, LogicalKeyboardKey.enter);
      expect(sent(), ['send one', 'send two']);
      expect(asked(), isEmpty);
      expect(find.byType(ScheduleDialog), findsNothing);
    }, variant: _computers);

    testWidgets('opens the menu with the other button of the mouse', (
      tester,
    ) async {
      final app = await open(tester);
      await type(app, 'one');
      await tester.tap(sendButton(), buttons: kSecondaryButton);
      await app.settle();
      expect(entry(texts.actionScheduleMessage), findsOneWidget);
      await app.tap(entry(texts.actionScheduleMessage));
      expect(find.byType(ScheduleDialog), findsOneWidget);
      expect(sent(), isEmpty);
      expect(asked(), isEmpty);
    }, variant: _computers);

    testWidgets('opens it with a long press, and then does not send', (
      tester,
    ) async {
      final app = await open(tester, size: phone);
      await type(app, 'one');
      await tester.longPress(sendButton());
      await app.settle();
      expect(entry(texts.actionScheduleMessage), findsOneWidget);
      expect(sent(), isEmpty);
      // Letting go of it all leaves everything as it was.
      await tester.tapAt(const Offset(20, 300));
      await app.settle();
      expect(inField(tester), 'one');
      expect(asked(), isEmpty);
    }, variant: _phone);

    testWidgets('has an action for a screen reader', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      final actions = tester.widget<AppPressable>(sendButton()).spokenActions;
      expect(actions.keys, [texts.actionScheduleMessage]);
      actions.values.single();
      await app.settle();
      expect(find.byType(AppMenuEntries), findsOneWidget);
    }, variant: _mac);

    testWidgets('has none while a message is changed', (tester) async {
      final app = await open(
        tester,
        talk: [
          message('mine', sender: anna),
          message('Hi'),
        ],
      );
      await press(app, LogicalKeyboardKey.arrowUp);
      expect(inField(tester), 'mine');
      await type(app, 'mine now');
      await tester.tap(
        find.bySemanticsLabel(texts.editSave),
        buttons: kSecondaryButton,
      );
      await app.settle();
      expect(find.byType(AppMenuEntries), findsNothing);
      await openByKey(app);
      expect(find.byType(ScheduleDialog), findsNothing);
    }, variant: _mac);
  });

  testWidgets('the clip has it too, and asks for the text first', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.bySemanticsLabel(texts.attachButton));
    await app.tap(entry(texts.actionScheduleMessage));
    expect(find.byType(ScheduleDialog), findsNothing);
    expect(find.text(texts.scheduleNeedsText), findsOneWidget);
    expect(tester.widget<EditableText>(field()).focusNode.hasFocus, isTrue);
    await type(app, 'one');
    await app.tap(find.bySemanticsLabel(texts.attachButton));
    await app.tap(entry(texts.actionScheduleMessage));
    expect(find.byType(ScheduleDialog), findsOneWidget);
  }, variant: _mac);

  group('undo', () {
    testWidgets('brings the text back', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await scheduleTomorrow(app);
      expect(
        find.text(texts.scheduledFor('tomorrow, 9:00\u202fAM')),
        findsWidgets,
      );
      await app.tap(find.text(texts.undo));
      expect(asked().last, startsWith('cancel '));
      expect(later().all, isEmpty);
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('puts it behind what was typed, which does not end the toast', (
      tester,
    ) async {
      final app = await open(tester);
      await type(app, 'one');
      await scheduleTomorrow(app);
      await type(app, 'two');
      expect(find.text(texts.undo), findsOneWidget);
      await press(app, LogicalKeyboardKey.keyZ, [
        _primary,
        LogicalKeyboardKey.altLeft,
      ]);
      expect(inField(tester), 'two\none');
    }, variant: _mac);

    testWidgets('puts it behind a change that was begun', (tester) async {
      final app = await open(
        tester,
        talk: [
          message('mine', sender: anna),
          message('Hi'),
        ],
      );
      await type(app, 'one');
      await scheduleTomorrow(app);
      await press(app, LogicalKeyboardKey.arrowUp);
      expect(inField(tester), 'mine');
      await app.tap(find.text(texts.undo));
      expect(inField(tester), 'mine');
      await press(app, LogicalKeyboardKey.escape);
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('comes back as an answer in its thread', (tester) async {
      final root = message('Who drives?');
      final reply = message('I can', threadId: root.id, sender: mira);
      final app = await open(tester, talk: [reply, root]);
      drafts(app).reply('a', reply.id, threadId: root.id);
      await type(app, 'one');
      await openByKey(app);
      // The dialog says where it goes.
      expect(
        find.descendant(
          of: find.byType(ScheduleDialog),
          matching: find.textContaining('Who drives?'),
        ),
        findsOneWidget,
      );
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await app.tap(button(confirm));
      final target = SendTarget(replyTo: reply.id, threadId: root.id);
      expect(later().all.single.target, target);
      expect(drafts(app).targetOf('a'), isNull);
      content(app).read(lanesProvider('a').notifier).choose(null);
      await app.settle();
      await app.tap(find.text(texts.undo));
      expect(drafts(app).sendTargetOf('a'), target);
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('says that it can still go out if the server is silent', (
      tester,
    ) async {
      final app = await open(tester);
      await type(app, 'one');
      await scheduleTomorrow(app);
      final message = later().all.single;
      later()
        ..failure = AccountFailure.unreachable
        ..onFailure = () => later().all = [
          scheduled(
            'a',
            'one',
            message.time,
            id: message.id,
            state: ScheduleState.cancelling,
          ),
        ];
      await app.tap(find.text(texts.undo));
      // The account returned nothing, and it is not lost.
      expect(inField(tester), 'one');
      expect(find.text(texts.scheduledUnsure), findsOneWidget);
      // It does not count as waiting any more, and the list says what is known.
      expect(find.textContaining('Scheduled for'), findsNothing);
      await openMessage(app, 'one');
      expect(find.text(texts.scheduledStateCancelling), findsOneWidget);
      expect(row(texts.scheduledCancel), findsNothing);
      expect(row(texts.copyText), findsOneWidget);
    }, variant: _mac);

    for (final (failure, said) in [
      (AccountFailure.wrongState, texts.scheduledTooLate),
      (AccountFailure.offline, texts.failureOffline),
      (AccountFailure.unreachable, texts.failureUnreachable),
    ]) {
      testWidgets('leaves everything as it is after ${failure.name}', (
        tester,
      ) async {
        final app = await open(tester);
        await type(app, 'one');
        await scheduleTomorrow(app);
        later().failure = failure;
        await app.tap(find.text(texts.undo));
        // Otherwise it would go out twice.
        expect(inField(tester), isEmpty);
        expect(find.text(said), findsOneWidget);
        expect(later().all, hasLength(1));
      }, variant: _mac);
    }
  });

  group('without a server that can do it', () {
    testWidgets('nothing speaks of it, except "Technical"', (tester) async {
      final app = await open(tester, limits: null);
      final isAboutIt = RegExp('schedul|send later', caseSensitive: false);
      final traces = find.textContaining(isAboutIt, findRichText: true);
      final spoken = find.bySemanticsLabel(isAboutIt);
      void expectNothing(String where) {
        expect(traces, findsNothing, reason: where);
        expect(spoken, findsNothing, reason: where);
        expect(
          inMenuBar(tester).where(isAboutIt.hasMatch),
          isEmpty,
          reason: where,
        );
      }

      expectNothing('the chat');
      await type(app, 'one');
      await tester.tap(sendButton(), buttons: kSecondaryButton);
      await app.settle();
      expect(find.byType(AppMenuEntries), findsNothing);
      expect(tester.widget<AppPressable>(sendButton()).spokenActions, isEmpty);
      await openByKey(app);
      await openList(app);
      expect(find.byType(AppDialog), findsNothing);
      expect(sent(), isEmpty);
      await app.tap(find.bySemanticsLabel(texts.attachButton));
      expectNothing('the clip');
      await press(app, LogicalKeyboardKey.escape);
      final registry = ActionScope.registryOf(
        tester.element(find.byType(AppComposer)),
      );
      expect(registry.canRun(AppAction.scheduleMessage), isFalse);
      expect(registry.canRun(AppAction.openScheduled), isFalse);
      await press(app, LogicalKeyboardKey.keyK, [_primary]);
      await tester.enterText(find.byType(EditableText).last, 'messages');
      await app.settle();
      expectNothing('the palette');
      await press(app, LogicalKeyboardKey.escape);
      await press(app, LogicalKeyboardKey.keyA, [_primary, _shift]);
      expectNothing('the account');
      await press(app, LogicalKeyboardKey.escape);
      await press(app, LogicalKeyboardKey.slash, [_primary]);
      await tester.enterText(find.byType(EditableText).last, 'schedul');
      await app.settle();
      expect(find.byType(AppKeyRecorder), findsNothing);
      await press(app, LogicalKeyboardKey.escape);
      await press(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppDialog), findsNothing);
      await app.tap(find.byType(AppTitlePill));
      expectNothing('the details');
      await app.tap(row(texts.technical));
      expect(find.text(texts.technicalNone), findsOneWidget);
      // It can come at any time.
      later().limits = FakeScheduled.usual;
      await app.settle();
      expect(find.text(texts.technicalScheduled(90, 100)), findsOneWidget);
      // Then it is where the search above looked.
      await press(app, LogicalKeyboardKey.escape);
      await press(app, LogicalKeyboardKey.escape);
      if (isApplePlatform) {
        expect(
          inMenuBar(tester),
          containsAll([texts.actionScheduleMessage, texts.actionOpenScheduled]),
        );
      }
      await app.tap(find.bySemanticsLabel(texts.attachButton));
      expect(traces, findsWidgets);
    }, variant: _computers);

    testWidgets('one that keeps messages for minutes only is none', (
      tester,
    ) async {
      final app = await open(
        tester,
        limits: const ScheduleLimits(
          longest: Duration(minutes: 2),
          most: 10,
          isListed: true,
        ),
      );
      await type(app, 'one');
      await openByKey(app);
      expect(find.byType(ScheduleDialog), findsNothing);
    }, variant: _mac);

    testWidgets('what waits there already stays in sight', (tester) async {
      final app = await open(tester, limits: null);
      later().all = [scheduled('a', 'one', tomorrow)];
      await app.settle();
      await app.tap(find.textContaining('Scheduled for'));
      await openMessage(app, 'one');
      expect(row(texts.scheduledNewTime), findsNothing);
      expect(row(texts.scheduledCancel), findsOneWidget);
    }, variant: _mac);
  });

  group('while the dialog is open', () {
    List<DateTime> offered(WidgetTester tester) => [
      for (final choice
          in tester
              .widget<AppChoices<DateTime>>(find.byType(AppChoices<DateTime>))
              .choices)
        choice.value,
    ];

    testWidgets('a moment that passes goes, and its choice with it', (
      tester,
    ) async {
      now = DateTime(2027, 1, 6, 17, 57, 50);
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      await app.tap(find.text(texts.scheduleEvening));
      final evening = button(texts.scheduleFor('today, 6:00\u202fPM'));
      expect(evening, findsOneWidget);
      now = DateTime(2027, 1, 6, 17, 59, 30);
      // Before the second is over that notices it.
      await tester.tap(evening);
      await tester.pump();
      expect(asked(), isEmpty);
      expect(find.text(texts.refusedTimePassed), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      expect(find.text(texts.scheduleEvening), findsNothing);
      expect(evening, findsNothing);
      expect(offered(tester).every((time) => time.isAfter(now)), isTrue);
    }, variant: _mac);

    testWidgets('midnight changes the words and not the moment', (
      tester,
    ) async {
      now = DateTime(2027, 1, 6, 23, 59, 50);
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      expect(button(confirm), findsOneWidget);
      now = DateTime(2027, 1, 7, 0, 0, 5);
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      expect(find.text(texts.scheduleThisMorning), findsOneWidget);
      await app.tap(button(texts.scheduleFor('today, 9:00\u202fAM')));
      expect(later().all.single.time, tomorrow);
    }, variant: _mac);

    testWidgets('a full minute is named with the next free one', (
      tester,
    ) async {
      final app = await open(tester);
      final free = DateTime(2027, 1, 6, 18, 2);
      later().freeFrom = free;
      await type(app, 'one');
      await openByKey(app);
      expect(offered(tester).first, free);
      await app.tap(row(texts.scheduleOther));
      await tester.enterText(find.byType(EditableText).last, '6:00 pm');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      expect(
        find.text(texts.scheduleBusy('today, 6:02\u202fPM')),
        findsOneWidget,
      );
      expect(button(texts.scheduleFor('today, 6:00\u202fPM')), findsNothing);
      await app.tap(button(texts.scheduleTake));
      await app.tap(button(texts.scheduleFor('today, 6:02\u202fPM')));
      expect(later().all.single.time, free);
    }, variant: _mac);

    testWidgets('a wrong clock is named, and that of the server counts', (
      tester,
    ) async {
      final app = await open(tester);
      // This device is four hours behind: at the server the evening has begun.
      later().clockError = const Duration(hours: 4);
      await type(app, 'one');
      await openByKey(app);
      expect(find.text(texts.scheduleClock(240)), findsOneWidget);
      expect(find.text(texts.scheduleEvening), findsNothing);
    }, variant: _mac);

    testWidgets('a refusal is said, and the text stays', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      later()
        ..failure = AccountFailure.refused
        ..reason = RefusalReason.tooManyWaiting;
      await app.tap(button(confirm));
      expect(find.text(texts.refusedTooManyWaiting), findsOneWidget);
      expect(inField(tester), 'one');
      await app.tap(button(confirm));
      expect(later().all, hasLength(1));
    }, variant: _mac);

    testWidgets('a lock loses nothing and schedules nothing', (tester) async {
      final app = await open(tester);
      await type(app, 'one');
      await openByKey(app);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await app.lock();
      expect(find.byType(ScheduleDialog), findsNothing);
      expect(asked(), isEmpty);
      await app.unlock();
      await app.settle();
      expect(inField(tester), 'one');
      expect(later().all, isEmpty);
    }, variant: _mac);

    testWidgets('a lock while one is taken back does not lose its text', (
      tester,
    ) async {
      final app = await open(tester);
      await type(app, 'one');
      await scheduleTomorrow(app);
      final wait = Completer<void>();
      final before = later()
        ..delay = wait.future
        ..failure = AccountFailure.wrongState;
      before.onFailure = () => before.all = [
        scheduled(
          'a',
          'one',
          tomorrow,
          id: before.all.single.id,
          state: ScheduleState.cancelling,
        ),
      ];
      await app.tap(find.text(texts.undo));
      unawaited(app.controller!.lock());
      wait.complete();
      await app.lock();
      await app.unlock();
      await app.settle();
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('offline it says when it goes, and takes it', (tester) async {
      final app = await open(tester);
      account.state = AccountState.offline;
      await app.settle();
      await type(app, 'one');
      await openByKey(app);
      expect(find.text(texts.scheduleOffline), findsOneWidget);
      expect(find.text(texts.scheduleHow), findsNothing);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await app.tap(button(confirm));
      expect(later().all, hasLength(1));
      later().all = [
        scheduled('a', 'one', tomorrow, state: ScheduleState.waitingForServer),
      ];
      await app.settle();
      expect(
        find.text(texts.scheduledStripWaits('tomorrow, 9:00\u202fAM')),
        findsOneWidget,
      );
    }, variant: _mac);

    testWidgets('a chat without encryption says so at once', (tester) async {
      final app = await open(tester, isEncrypted: false);
      await type(app, 'one');
      await openByKey(app);
      expect(find.text(texts.scheduleAboutPlain), findsOneWidget);
    }, variant: _mac);
  });

  group('every state', () {
    const unreachable = AccountException(AccountFailure.unreachable);
    final all = <String, ScheduledMessage>{
      for (final state in ScheduleState.values)
        if (state != ScheduleState.scheduled)
          state.name: scheduled('a', state.name, tomorrow, state: state),
      for (final (name, problem) in [
        ('unknown', unreachable),
        ('identity', const AccountException(AccountFailure.identityChanged)),
        ('refused', const AccountException(AccountFailure.refused)),
        ('left', const AccountException.refused(RefusalReason.notFound)),
        ('right', const AccountException.refused(RefusalReason.notAllowed)),
      ])
        name: scheduled(
          'a',
          name,
          tomorrow,
          state: ScheduleState.notSent,
          problem: problem,
        ),
      'late': scheduled(
        'a',
        'late',
        tomorrow,
        state: ScheduleState.notSent,
        isChangeLost: true,
      ),
    };

    for (final language in ['en', 'de']) {
      test('has a sentence of its own, $language', () {
        final texts = lookupAppLocalizations(Locale(language));
        final said = {
          for (final MapEntry(:key, :value) in all.entries)
            key: texts.scheduledState(value),
        };
        expect(said.values, everyElement(isNotEmpty));
        expect(said.values.toSet(), hasLength(said.length));
        expect([
          for (final m in all.values) texts.scheduledShort(m),
        ], everyElement(isNotEmpty));
        final waits = scheduled('a', 'x', tomorrow);
        expect(texts.scheduledState(waits), isNull);
        expect(texts.scheduledShort(waits), isNull);
      });
    }

    testWidgets('has a page with something to do, or a reason why not', (
      tester,
    ) async {
      final app = await open(tester);
      for (final MapEntry(key: name, value: message) in all.entries) {
        later().all = [message];
        await app.settle();
        await openMessage(app, name);
        expect(
          find.text(texts.scheduledState(message)!),
          findsOneWidget,
          reason: name,
        );
        expect(
          row(texts.scheduledPutAway),
          message.state.needsUser ? findsOneWidget : findsNothing,
          reason: name,
        );
        expect(tester.takeException(), isNull);
        await press(app, LogicalKeyboardKey.escape);
        await press(app, LogicalKeyboardKey.escape);
      }
    }, variant: _mac);
  });

  group('the list', () {
    testWidgets('begins with what needs somebody, then this chat', (
      tester,
    ) async {
      final app = await open(tester);
      later().all = [
        scheduled('z', 'elsewhere', DateTime(2027, 1, 6, 20)),
        scheduled('a', 'here', tomorrow),
        scheduled(
          'z',
          'failed',
          DateTime(2027, 1, 7, 10),
          state: ScheduleState.notSent,
        ),
      ];
      await app.settle();
      await openList(app);
      expect(later().calls, contains('refresh'));
      final rows = tester.widgetList<AppPersonRow>(find.byType(AppPersonRow));
      expect(
        [for (final row in rows) row.text!.split('\n').last],
        ['failed', 'here', 'elsewhere'],
      );
      for (final label in [
        texts.scheduledUndecided,
        texts.scheduledHere,
        texts.scheduledElsewhere,
      ]) {
        expect(find.text(label), findsOneWidget);
      }
    }, variant: _mac);

    testWidgets('is behind the account as long as something waits', (
      tester,
    ) async {
      final app = await open(tester);
      Future<void> openAccount() =>
          press(app, LogicalKeyboardKey.keyA, [_primary, _shift]);
      await openAccount();
      expect(row(texts.actionOpenScheduled), findsNothing);
      later().all = [
        scheduled('a', 'one', tomorrow),
        scheduled('z', 'two', tomorrow),
      ];
      await app.settle();
      expect(tester.widget<AppRow>(row(texts.actionOpenScheduled)).value, '2');
      await app.tap(row(texts.actionOpenScheduled));
      expect(find.byType(ScheduledDialog), findsOneWidget);
      // From there to the chat, with everything else closed.
      await openMessage(app, 'two');
      await app.tap(row(texts.scheduledOpenChat));
      expect(find.byType(AppDialog), findsNothing);
      expect(content(app).read(openChatProvider), 'z');
    }, variant: _mac);

    testWidgets('says when nothing waits', (tester) async {
      final app = await open(tester);
      await openList(app);
      expect(find.text(texts.scheduledEmpty), findsOneWidget);
    }, variant: _mac);

    testWidgets('changes the text, and keeps what was typed', (tester) async {
      final app = await open(tester);
      later().all = [scheduled('a', 'one', tomorrow, id: '1')];
      await app.settle();
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledNewText));
      final words = find.descendant(
        of: find.byType(ScheduledDialog),
        matching: find.byType(EditableText),
      );
      // Nothing new, nothing to save.
      expect(tester.widget<AppButton>(button(texts.save)).onPressed, isNull);
      await tester.enterText(words, 'one more');
      await app.settle();
      await app.tap(find.bySemanticsLabel(texts.close).last);
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledNewText));
      expect(tester.widget<EditableText>(words).controller.text, 'one more');
      later().failure = AccountFailure.offline;
      await app.press(texts.save);
      expect(find.text(texts.failureOffline), findsOneWidget);
      expect(tester.widget<EditableText>(words).controller.text, 'one more');
      await app.press(texts.save);
      expect(later().calls.last, 'change 1 one more');
      expect(find.text(texts.scheduledChanged), findsOneWidget);
      expect(find.text('one more'), findsOneWidget);
    }, variant: _mac);

    testWidgets('does not throw typed words away with their message', (
      tester,
    ) async {
      final app = await open(tester);
      later().all = [scheduled('a', 'one', tomorrow, id: '1')];
      await app.settle();
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledNewText));
      await tester.enterText(find.byType(EditableText).last, 'other words');
      later().all = const [];
      await app.settle();
      expect(find.text(texts.scheduledOver), findsOneWidget);
      await app.press(texts.scheduledIntoField);
      expect(inField(tester), 'other words');
      await app.press(texts.scheduledOpenChat);
      expect(find.byType(AppDialog), findsNothing);
    }, variant: _mac);

    testWidgets('changes the time with two presses', (tester) async {
      final app = await open(tester);
      later().all = [scheduled('a', 'one', tomorrow, id: '1')];
      await app.settle();
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledNewTime));
      await app.tap(find.text(texts.scheduleMonday));
      expect(asked(), isEmpty);
      await app.tap(button(texts.scheduleFor('Monday, 9:00\u202fAM')));
      expect(later().all.single.time, DateTime(2027, 1, 11, 9));
      expect(find.byType(ScheduleDialog), findsNothing);
      expect(find.text(texts.scheduledChanged), findsOneWidget);
    }, variant: _mac);

    testWidgets('takes one back into the field of its chat', (tester) async {
      final app = await open(tester);
      later().all = [scheduled('z', 'one', tomorrow, id: '1')];
      drafts(app).keep('z', 'begun');
      await app.settle();
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledCancel));
      expect(find.text(texts.scheduledReturned), findsOneWidget);
      expect(drafts(app).of('z'), 'begun\none');
      expect(find.text(texts.scheduledEmpty), findsOneWidget);
      await app.press(texts.scheduledOpenChat);
      expect(inField(tester), 'begun\none');
    }, variant: _mac);

    testWidgets('puts away what failed, and leaves the field alone', (
      tester,
    ) async {
      final app = await open(tester);
      for (final state in [
        ScheduleState.gone,
        ScheduleState.missed,
        ScheduleState.notSent,
      ]) {
        later().all = [scheduled('a', 'one', tomorrow, state: state)];
        await app.settle();
        await openMessage(app, 'one');
        await app.tap(row(texts.scheduledPutAway));
        expect(later().all, isEmpty);
        expect(inField(tester), isEmpty, reason: state.name);
        await app.press(texts.scheduledIntoField);
        expect(inField(tester), 'one');
        await app.tap(find.bySemanticsLabel(texts.close).last);
        await type(app, '');
      }
      // What came too early is in the chat already.
      later().all = [
        scheduled('a', 'one', tomorrow, state: ScheduleState.sentEarly),
      ];
      await app.settle();
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledPutAway));
      expect(button(texts.scheduledIntoField), findsNothing);
    }, variant: _mac);

    testWidgets('asks first where nothing can come back', (tester) async {
      final app = await open(tester);
      later().all = [
        scheduled(
          'a',
          '',
          tomorrow,
          isReadable: false,
          isFromHere: false,
          canChange: false,
        ),
      ];
      await app.settle();
      await openMessage(app, texts.scheduledUnreadable);
      expect(row(texts.scheduledNow), findsNothing);
      await app.tap(row(texts.scheduledCancel));
      expect(asked(), isEmpty);
      expect(find.text(texts.scheduledCancelText), findsOneWidget);
      await app.press(texts.scheduledCancel);
      expect(asked().single, startsWith('cancel '));
      expect(find.text(texts.scheduledCancelled), findsOneWidget);
    }, variant: _mac);

    testWidgets('sends one now', (tester) async {
      final app = await open(tester);
      later().all = [scheduled('a', 'one', tomorrow, id: '1')];
      await app.settle();
      await openMessage(app, 'one');
      later().failure = AccountFailure.tooManyAttempts;
      await app.tap(row(texts.scheduledNow));
      expect(find.text(texts.failureTooMany), findsOneWidget);
      await app.tap(row(texts.scheduledNow));
      expect(asked(), ['sendNow 1', 'sendNow 1']);
      expect(find.text(texts.scheduledSentNow), findsOneWidget);
    }, variant: _mac);

    testWidgets('leaves the page of one that is sent meanwhile', (
      tester,
    ) async {
      final app = await open(tester);
      later().all = [scheduled('a', 'one', tomorrow)];
      await app.settle();
      await openMessage(app, 'one');
      later().all = const [];
      await app.settle();
      expect(find.text(texts.scheduledOver), findsOneWidget);
      expect(row(texts.scheduledNow), findsNothing);
    }, variant: _mac);

    testWidgets('changes nothing in the last two minutes', (tester) async {
      final app = await open(tester);
      later().all = [
        scheduled('a', 'one', now.add(const Duration(seconds: 90))),
      ];
      await app.settle();
      await openMessage(app, 'one');
      expect(row(texts.scheduledNewText), findsNothing);
      expect(row(texts.scheduledNewTime), findsNothing);
      expect(find.text(texts.scheduledTooClose), findsOneWidget);
      expect(row(texts.scheduledNow), findsOneWidget);
      expect(row(texts.scheduledCancel), findsOneWidget);
    }, variant: _mac);

    testWidgets('names whoever may not read it, and updates it', (
      tester,
    ) async {
      final app = await open(tester);
      later().all = [
        scheduled(
          'a',
          'one',
          tomorrow,
          id: '1',
          staleRecipients: [
            for (final reason in StaleReason.values)
              StaleRecipient(
                Person('@${reason.name}:example.org', reason.name),
                reason,
              ),
          ],
        ),
      ];
      await app.settle();
      expect(find.textContaining('has changed since'), findsOne);
      await openMessage(app, 'one');
      final said = tester
          .widgetList<AppNotice>(find.byType(AppNotice))
          .map((notice) => notice.text)
          .join();
      for (final reason in StaleReason.values) {
        expect(said, contains(reason.name));
      }
      await app.press(texts.scheduledRenew);
      expect(asked(), ['change 1 null']);
      expect(find.text(texts.scheduledRenewed), findsOneWidget);
    }, variant: _mac);

    testWidgets('names both times after a journey', (tester) async {
      final app = await open(tester);
      final here = tomorrow.timeZoneOffset;
      later().all = [
        scheduled('a', 'home', tomorrow, chosenOffset: here),
        scheduled(
          'a',
          'away',
          tomorrow.add(const Duration(hours: 1)),
          chosenOffset: here - const Duration(hours: 6),
        ),
      ];
      await app.settle();
      await openMessage(app, 'away');
      expect(
        find.text(texts.scheduledZone('4:00\u202fAM', '10:00\u202fAM')),
        findsOneWidget,
      );
      await press(app, LogicalKeyboardKey.escape);
      if (find.byType(ScheduledDialog).evaluate().isEmpty) await openList(app);
      await openMessage(app, 'home');
      expect(find.textContaining('when you chose it'), findsNothing);
    }, variant: _mac);

    testWidgets('is reached and used by keys alone', (tester) async {
      final app = await open(tester);
      later().all = [scheduled('a', 'one', tomorrow, id: '1')];
      await app.settle();
      await openList(app);
      Future<void> tabTo(bool Function(BuildContext at) isThere) async {
        for (var i = 0; i < 20; i++) {
          final at = FocusManager.instance.primaryFocus?.context;
          if (at != null && isThere(at)) return;
          await press(app, LogicalKeyboardKey.tab);
        }
        fail('not reached');
      }

      await tabTo(
        (at) => at.findAncestorWidgetOfExactType<AppPersonRow>() != null,
      );
      await press(app, LogicalKeyboardKey.enter);
      await tabTo(
        (at) =>
            at.findAncestorWidgetOfExactType<AppRow>()?.title ==
            texts.scheduledCancel,
      );
      await press(app, LogicalKeyboardKey.enter);
      expect(asked(), ['cancel 1']);
      await press(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppDialog), findsNothing);
      expect(inField(tester), 'one');
    }, variant: _computers);
  });

  group('above the field', () {
    testWidgets('one line says when, and changes at midnight', (tester) async {
      now = DateTime(2027, 1, 6, 23, 59, 40);
      final app = await open(tester);
      later().all = [
        scheduled('a', 'one', tomorrow),
        scheduled('a', 'two', DateTime(2027, 1, 9, 9)),
        scheduled('z', 'three', DateTime(2027, 1, 7, 8)),
      ];
      await app.settle();
      expect(
        find.text(texts.scheduledStrip(2, 'tomorrow, 9:00\u202fAM')),
        findsOneWidget,
      );
      now = DateTime(2027, 1, 7, 0, 0, 1);
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      expect(
        find.text(texts.scheduledStrip(2, 'today, 9:00\u202fAM')),
        findsOneWidget,
      );
    }, variant: _mac);

    testWidgets('a warning keeps the answer behind it from Esc', (
      tester,
    ) async {
      final hi = message('Hi');
      final app = await open(tester, talk: [hi]);
      drafts(app).reply('a', hi.id, threadId: null);
      later().all = [
        scheduled('a', 'one', tomorrow, state: ScheduleState.notSent),
      ];
      await app.settle();
      if (content(app).read(openBarsProvider) != null) {
        await press(app, LogicalKeyboardKey.escape);
      }
      await press(app, LogicalKeyboardKey.escape);
      expect(drafts(app).targetOf('a')?.messageId, hi.id);
      await app.tap(
        find.descendant(
          of: find.byType(AppComposerArea),
          matching: find.text(texts.scheduledFailed(1)),
        ),
      );
      expect(find.byType(ScheduledDialog), findsOneWidget);
    }, variant: _mac);
  });

  testWidgets('a workplace device says that it knows its chats only', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault(
      fill: (main) =>
          ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven)),
    );
    app.clock = () => now;
    account = app.account = FakeAccount(chats: [chat('a', name: 'Ben')]);
    account
      ..keptChats = FakeKeptChats(
        account,
        names: [ChatName('a', name: 'Ben')],
        chosen: {'a'},
      )
      ..scheduled.limits = const ScheduleLimits(
        longest: Duration(days: 90),
        most: 100,
        isListed: false,
      )
      ..scheduled.all = [scheduled('a', 'one', tomorrow)];
    await app.start();
    await app.unlock();
    await openList(app);
    expect(find.text(texts.scheduledChosenOnly), findsOneWidget);
    expect(find.text(texts.scheduledUnlisted), findsOneWidget);
  }, variant: _mac);
}
