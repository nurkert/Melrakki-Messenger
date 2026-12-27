// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Sending later where something goes wrong: slips of the finger, a program that
// is ended, a server that is silent or changes its mind, clocks that differ,
// and very many messages.
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/scheduled/schedule_dialog.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);
const _small = Size(360, 640);
const _unreachable = AccountFailure.unreachable;

void main() {
  /// A Wednesday.
  late DateTime now;
  late FakeAccount account;
  FakeScheduled later() => account.scheduled;
  final tomorrow = DateTime(2027, 1, 7, 9);

  setUp(() => now = DateTime(2027, 1, 6, 14, 31, 20));

  Future<AppTester> open(
    WidgetTester tester, {
    List<Message>? talk,
    Size size = desktop,
    double textScale = 1,
    Locale locale = const Locale('en'),
    List<Chat>? chats,
    bool opensChat = true,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.clock = () => now;
    final messages = talk ?? [message('Hi')];
    app.newAccount = () => account =
        FakeAccount(
            chats: chats ?? [chat('a', name: 'Ben'), chat('z', name: 'Mira')],
          )
          ..timelines['a'] = (FakeTimeline(messages)
            ..rights = const ChatRights(
              canSend: true,
              canReact: true,
              canStartThread: true,
              sendsThreads: true,
            ))
          ..scheduled.now = (() => now)
          ..scheduled.limits = FakeScheduled.usual;
    await app.start(size: size, textScale: textScale, locale: locale);
    await app.unlock();
    if (opensChat) await app.tap(find.text('Ben'));
    return app;
  }

  AppLocalizations textsOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(AppComposer)));
  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;
  Drafts drafts(AppTester app) => content(app).read(draftsProvider);
  Finder field() => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String inField(WidgetTester tester) =>
      tester.widget<EditableText>(field()).controller.text;
  Finder button(String label) => find.widgetWithText(AppButton, label);
  Finder row(String title) => find.widgetWithText(AppRow, title);
  List<String> asked() => [
    for (final call in later().calls)
      if (!call.startsWith('refresh') && !call.startsWith('markTold')) call,
  ];

  Future<void> run(AppTester app, AppAction action) async {
    ActionScope.registryOf(app.tester.element(find.byType(AppComposer)))
        .run(action);
    await app.settle();
  }

  Future<void> openDialog(AppTester app, String text) async {
    await app.tester.enterText(field(), text);
    await app.settle();
    await run(app, AppAction.scheduleMessage);
  }

  Future<void> scheduleTomorrow(AppTester app, String text) async {
    await openDialog(app, text);
    final texts = textsOf(app.tester);
    await app.tap(find.text(texts.scheduleTomorrowMorning));
    await app.tap(
      find.descendant(
        of: find.byType(ScheduleDialog),
        matching: find.byType(AppButton),
      ),
    );
  }

  Future<void> openMessage(AppTester app, String text) async {
    if (find.byType(ScheduledDialog).evaluate().isEmpty) {
      await run(app, AppAction.openScheduled);
    }
    await app.tap(
      find.descendant(
        of: find.byType(AppPersonRow),
        matching: find.textContaining(text),
      ),
    );
  }

  /// What a new start of the program would find.
  Draft? stored(AppTester app) =>
      app.storedDrafts.values.map((drafts) => drafts['a']).nonNulls.firstOrNull;

  void cancelling(ScheduledMessage message) => later().all = [
    scheduled(
      message.chatId,
      (message.content! as TextContent).text,
      message.time,
      id: message.id,
      state: ScheduleState.cancelling,
    ),
  ];

  group('taking back', () {
    testWidgets('stores the text before it asks the server', (tester) async {
      final app = await open(tester);
      await scheduleTomorrow(app, 'one');
      await tester.enterText(field(), 'two');
      await app.settle();
      final answer = Completer<void>();
      later().delay = answer.future;
      final urgent = account.urgentDrafts.length;
      await app.tap(find.text(textsOf(tester).undo));
      expect(asked().last, startsWith('cancel '));
      // Whoever ends the program now loses nothing.
      expect(stored(app)?.text, 'two\none');
      expect(account.urgentDrafts, hasLength(greaterThan(urgent)));
      answer.complete();
      await app.settle();
      expect(inField(tester), 'two\none');
    }, variant: _mac);

    testWidgets('asks nothing if the text cannot be stored', (tester) async {
      final app = await open(tester);
      await scheduleTomorrow(app, 'one');
      account.draftFailure = AccountFailure.unexpected;
      await app.tap(find.text(textsOf(tester).undo));
      expect(asked(), ['add a one']);
      expect(later().all, hasLength(1));
      expect(find.text(textsOf(tester).failureUnexpected), findsOneWidget);
    }, variant: _mac);

    testWidgets('that fails leaves the field as it was, with its answer', (
      tester,
    ) async {
      final root = message('Who drives?');
      final reply = message('I can', threadId: root.id, sender: mira);
      final app = await open(tester, talk: [reply, root]);
      await scheduleTomorrow(app, 'one');
      drafts(app).reply('a', reply.id, threadId: root.id);
      await tester.enterText(field(), 'two');
      await app.settle();
      final before = stored(app);
      later().failure = AccountFailure.wrongState;
      await app.tap(find.text(textsOf(tester).undo));
      expect(stored(app), before);
      expect(before?.replyTo, reply.id);
      expect(inField(tester), 'two');
    }, variant: _mac);

    testWidgets('that fails takes nothing from somebody who writes on', (
      tester,
    ) async {
      final app = await open(tester);
      await scheduleTomorrow(app, 'one');
      final answer = Completer<void>();
      later()
        ..delay = answer.future
        ..failure = AccountFailure.wrongState;
      await app.tap(find.text(textsOf(tester).undo));
      await tester.enterText(field(), 'one, and more');
      answer.complete();
      await app.settle();
      expect(inField(tester), 'one, and more');
      expect(find.text(textsOf(tester).scheduledTooLate), findsOneWidget);
    }, variant: _mac);

    testWidgets('leaves the other version of the draft on offer', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      await scheduleTomorrow(app, 'one');
      // Written on another device while the field here held something else.
      account.receiveOther('a', const Draft('there'));
      await app.settle();
      await app.tap(find.text(texts.undo));
      expect(later().all, isEmpty);
      expect(inField(tester), 'one');
      expect(find.text(texts.draftOther), findsOneWidget);
      expect(find.text('there'), findsOneWidget);
      // Both are there, and changing places loses neither.
      await app.press(texts.draftSwap);
      expect(inField(tester), 'there');
      expect(account.otherDraftOf('a')?.text, 'one');
      await app.press(texts.draftSwap);
      expect(inField(tester), 'one');
      expect(account.otherDraftOf('a')?.text, 'there');
    }, variant: _mac);

    testWidgets('what waits stands behind the version that needs a decision', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      await scheduleTomorrow(app, 'one');
      account.receiveOther('a', const Draft('there'));
      await app.settle();
      expect(find.text(texts.draftOther), findsOneWidget);
      await app.tap(find.textContaining('+1'));
      final strip = find.textContaining('Scheduled for');
      expect(strip, findsWidgets);
      // The first stands at the field, the others above it.
      expect(
        tester.getTopLeft(strip.first).dy,
        lessThan(tester.getTopLeft(find.text(texts.draftOther)).dy),
      );
    }, variant: _mac);

    testWidgets('keeps what has just come from another device', (tester) async {
      final app = await open(tester);
      await scheduleTomorrow(app, 'one');
      account.receiveDraft('a', const Draft('there'));
      await app.settle();
      expect(inField(tester), 'there');
      final answer = Completer<void>();
      later()
        ..delay = answer.future
        ..failure = AccountFailure.wrongState;
      await app.tap(find.text(textsOf(tester).undo));
      expect(inField(tester), 'there\none');
      // The other one goes on, and then the server says no.
      account.receiveDraft('a', const Draft('there\none more'));
      answer.complete();
      await app.settle();
      expect(inField(tester), 'there\none more');
    }, variant: _mac);

    testWidgets('twice within one frame is once', (tester) async {
      final app = await open(tester);
      await scheduleTomorrow(app, 'one');
      final undo = tester.widget<AppToast>(find.byType(AppToast)).onAction!;
      undo();
      undo();
      await app.settle();
      expect(asked().where((call) => call.startsWith('cancel')), hasLength(1));
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('one of another device brings the text back also without an '
        'answer, and once', (tester) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      later().all = [
        scheduled('a', 'one', tomorrow, id: '1', isFromHere: false),
      ];
      await app.settle();
      await openMessage(app, 'one');
      later().failure = _unreachable;
      await app.tap(row(texts.scheduledCancel));
      expect(find.text(texts.scheduledUnsure), findsOneWidget);
      expect(inField(tester), 'one');
      await openMessage(app, 'one');
      await app.tap(row(texts.scheduledCancel));
      expect(later().all, isEmpty);
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('does not say that the text is in the field while it waits '
        'behind a change', (tester) async {
      final app = await open(
        tester,
        talk: [
          message('mine', sender: anna),
          message('Hi'),
        ],
      );
      final texts = textsOf(tester);
      await scheduleTomorrow(app, 'one');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await app.settle();
      expect(inField(tester), 'mine');
      await app.tap(find.text(texts.undo));
      expect(find.textContaining(texts.scheduledBehind), findsOneWidget);
      later().all = [scheduled('a', 'two', tomorrow, id: '2')];
      await app.settle();
      await openMessage(app, 'two');
      await app.tap(row(texts.scheduledCancel));
      expect(find.text(texts.scheduledReturned), findsNothing);
      expect(find.textContaining(texts.scheduledBehind), findsWidgets);
    }, variant: _mac);

    testWidgets('stays in sight until the server has confirmed it, also after '
        'a lock', (tester) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      await scheduleTomorrow(app, 'one');
      final waiting = later().all.single;
      later()
        ..failure = _unreachable
        ..onFailure = () => cancelling(waiting);
      await app.tap(find.text(texts.undo));
      final line = find.text(
        texts.scheduledStripCancelling('tomorrow, 9:00\u202fAM'),
      );
      // Most often it takes a moment only, and nobody has to know.
      expect(line, findsNothing);
      await tester.pump(AppDurations.linger);
      await app.settle();
      expect(line, findsOneWidget);
      await app.lock();
      final fresh = app.newAccount!;
      app.newAccount = () {
        final next = fresh();
        cancelling(waiting);
        return next;
      };
      await app.unlock();
      await app.settle();
      expect(inField(tester), 'one');
      expect(line, findsOneWidget);
      later().all = const [];
      await app.settle();
      expect(line, findsNothing);
    }, variant: _mac);

    testWidgets('one of which nobody knows whether it waits says so', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      later().all = [
        scheduled(
          'a',
          'one',
          tomorrow,
          id: '1',
          state: ScheduleState.waitingForServer,
        ),
      ];
      await app.settle();
      await openMessage(app, 'one');
      later().failure = AccountFailure.wrongState;
      await app.tap(row(texts.scheduledCancel));
      // It was neither sent nor changed elsewhere.
      expect(find.text(texts.scheduledTooLate), findsNothing);
      expect(find.text(texts.scheduledStateUnclear), findsOneWidget);
    }, variant: _mac);

    testWidgets('where the chat is gone says what goes with it', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      later().all = [scheduled('gone', 'one', tomorrow, id: '1')];
      await app.settle();
      await openMessage(app, 'one');
      expect(row(texts.copyText), findsOneWidget);
      await app.tap(row(texts.scheduledCancel));
      expect(find.text(texts.scheduledCancelNoChat), findsOneWidget);
      expect(find.text(texts.scheduledCancelText), findsNothing);
      expect(asked(), isEmpty);
    }, variant: _mac);
  });

  group('a double press', () {
    /// Two presses at one place, as fast as people do that by accident.
    Future<void> twice(AppTester app, Offset at) async {
      await app.tester.tapAt(at);
      await app.tester.pump(const Duration(milliseconds: 60));
      await app.tester.pump(const Duration(milliseconds: 60));
      await app.tester.tapAt(at);
      await app.settle();
    }

    for (final (name, size, scale, variant) in [
      ('computer', desktop, 1.0, _mac),
      ('phone', phone, 1.0, _phone),
      ('small phone', _small, 1.3, _phone),
    ]) {
      testWidgets('on a row of the list does nothing to the message, $name', (
        tester,
      ) async {
        final app = await open(tester, size: size, textScale: scale);
        later().all = [
          for (var i = 0; i < 8; i++)
            scheduled(
              'a',
              'number $i',
              tomorrow.add(Duration(hours: i)),
              id: '$i',
            ),
        ];
        await app.settle();
        for (var i = 0; i < 8; i++) {
          await run(app, AppAction.openScheduled);
          final at = find.ancestor(
            of: find.textContaining('number $i'),
            matching: find.byType(AppPersonRow),
          );
          // The rest is below the edge.
          if (at.evaluate().isEmpty) break;
          await tester.ensureVisible(at);
          await app.settle();
          await twice(app, tester.getCenter(at));
          expect(asked(), isEmpty, reason: '$i');
          while (find.byType(AppDialog).evaluate().isNotEmpty) {
            await app.tap(find.bySemanticsLabel(textsOf(tester).close).last);
          }
        }
      }, variant: variant);

      testWidgets('on a moment does not schedule, $name', (tester) async {
        final app = await open(tester, size: size, textScale: scale);
        for (var i = 0; i < 4; i++) {
          await openDialog(app, 'one');
          final rows = find.descendant(
            of: find.byType(ScheduleDialog),
            matching: find.byType(AppPressable),
          );
          // Also at the edges, where the button grows over a row.
          for (final share in [0.2, 0.8]) {
            final texts = textsOf(tester);
            final row = [
              texts.scheduleEvening,
              texts.scheduleTomorrowMorning,
              texts.scheduleMonday,
              texts.scheduleOther,
            ][i];
            final at = find.ancestor(
              of: find.text(row),
              matching: find.byType(AppPressable),
            );
            if (at.evaluate().isEmpty) continue;
            final rect = tester.getRect(at.first);
            await twice(
              app,
              Offset(rect.right - 60, rect.top + rect.height * share),
            );
            expect(asked(), isEmpty, reason: '$row $share');
          }
          expect(rows, findsWidgets);
          while (find.byType(AppDialog).evaluate().isNotEmpty) {
            await app.tap(find.bySemanticsLabel(textsOf(tester).close).last);
          }
        }
      }, variant: variant);
    }

    testWidgets('on "take this time" does not schedule', (tester) async {
      for (final size in [desktop, const Size(1280, 620)]) {
        final app = await open(tester, size: size);
        final texts = textsOf(tester);
        later().freeFrom = DateTime(2027, 1, 6, 18, 2);
        await openDialog(app, 'one');
        await app.tap(row(texts.scheduleOther));
        await tester.enterText(find.byType(EditableText).last, '6:00 pm');
        await app.settle();
        final take = button(texts.scheduleTake);
        final rect = tester.getRect(take);
        for (final at in [
          rect.center,
          rect.bottomCenter - const Offset(0, 2),
        ]) {
          if (take.evaluate().isEmpty) break;
          await twice(app, at);
          expect(asked(), isEmpty);
        }
        await app.lock();
        await tester.pumpWidget(const SizedBox());
      }
    }, variant: _mac);

    testWidgets('does not reach what a new page brings below the finger', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      later().all = [
        scheduled('a', 'one', tomorrow, id: '1'),
        scheduled('gone', 'two', tomorrow, id: '2'),
      ];
      await app.settle();
      await run(app, AppAction.openScheduled);
      // The first press is in the middle of the dialog, and the second one a
      // quarter of a second later at the same distance from its sides.
      final x = tester.getCenter(find.widgetWithText(AppPersonRow, 'one')).dx;
      Future<void> tapSoon(Finder target) async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        await tester.tapAt(Offset(x + 100, tester.getCenter(target).dy));
        await app.settle();
        expect(find.byType(ScheduledDialog), findsOneWidget);
        expect(asked(), isEmpty);
      }

      await tester.tap(find.textContaining('one').last);
      await tapSoon(row(texts.scheduledNow));
      await app.tap(find.bySemanticsLabel(texts.back).last);
      await openMessage(app, 'two');
      await tester.tap(row(texts.scheduledCancel));
      await tapSoon(button(texts.scheduledCancel));
      // A pause later it counts.
      await app.press(texts.scheduledCancel);
      expect(asked(), ['cancel 2']);
    }, variant: _mac);

    testWidgets('is not what somebody does who is fast with the keys', (
      tester,
    ) async {
      final app = await open(tester);
      await openDialog(app, 'one');
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump(const Duration(milliseconds: 10));
      }

      await press(LogicalKeyboardKey.enter);
      for (var i = 0; i < 12; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused?.findAncestorWidgetOfExactType<AppButton>() != null) break;
        await press(LogicalKeyboardKey.tab);
      }
      await press(LogicalKeyboardKey.enter);
      await app.settle();
      expect(asked(), ['add a one']);
    }, variant: _mac);

    testWidgets('on "send now" sends once and says so', (tester) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      later().all = [scheduled('a', 'one', tomorrow, id: '1')];
      await app.settle();
      await openMessage(app, 'one');
      final press = tester.widget<AppRow>(row(texts.scheduledNow)).onPressed!;
      press();
      press();
      await app.settle();
      expect(asked(), ['sendNow 1']);
      expect(find.text(texts.scheduledSentNow), findsOneWidget);
    }, variant: _mac);
  });

  group('the server', () {
    testWidgets('that stops offering it leaves the moments and says no', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      await openDialog(app, 'one');
      await app.tap(find.text(texts.scheduleMonday));
      later().limits = null;
      await app.settle();
      expect(find.text(texts.scheduleMonday), findsOneWidget);
      later()
        ..failure = AccountFailure.refused
        ..reason = RefusalReason.notSupported;
      await app.tap(button(texts.scheduleFor('Monday, 9:00\u202fAM')));
      expect(find.text(texts.refusedNotSupported), findsOneWidget);
      expect(inField(tester), 'one');
    }, variant: _mac);

    testWidgets('that finds a time too far away says how far it goes', (
      tester,
    ) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      await openDialog(app, 'one');
      await app.tap(find.text(texts.scheduleMonday));
      // The account may know more than what was drawn.
      later()
        ..failure = AccountFailure.refused
        ..reason = RefusalReason.invalidInput;
      await app.tap(button(texts.scheduleFor('Monday, 9:00\u202fAM')));
      expect(find.text(texts.refusedInvalid), findsNothing);
      expect(find.text(texts.scheduleLimit(90)), findsOneWidget);
    }, variant: _mac);

    testWidgets('has the clock that counts for every word', (tester) async {
      final app = await open(tester);
      final texts = textsOf(tester);
      // Here it is Wednesday afternoon, and there Thursday morning.
      later().clockError = const Duration(hours: 14);
      await openDialog(app, 'one');
      const when = 'today, 6:00\u202fPM';
      await app.tap(find.text(texts.scheduleEvening));
      await app.tap(button(texts.scheduleFor(when)));
      // The toast and the line above the field.
      expect(find.text(texts.scheduledFor(when)), findsNWidgets(2));
      await openMessage(app, 'one');
      expect(find.text('Today, 6:00\u202fPM'), findsWidgets);
      // One that is over there is over.
      later().all = [
        scheduled(
          'a',
          'two',
          now.add(const Duration(hours: 13)),
          state: ScheduleState.checking,
        ),
      ];
      await app.settle();
      await openMessage(app, 'two');
      expect(find.text(texts.scheduledWasDue), findsOneWidget);
    }, variant: _mac);
  });

  testWidgets('a thread that takes nothing any more stops it', (tester) async {
    final root = message('Who drives?');
    final reply = message('I can', threadId: root.id, sender: mira);
    final app = await open(tester, talk: [reply, root]);
    final texts = textsOf(tester);
    drafts(app).reply('a', reply.id, threadId: root.id);
    await openDialog(app, 'one');
    await app.tap(find.text(texts.scheduleTomorrowMorning));
    account.timelines['a']!.rights = const ChatRights(canSend: true);
    await app.settle();
    expect(content(app).read(lanesProvider('a')).block, isNotNull);
    await app.tap(
      find.descendant(
        of: find.byType(ScheduleDialog),
        matching: find.byType(AppButton),
      ),
    );
    expect(asked(), isEmpty);
    expect(inField(tester), 'one');
  }, variant: _mac);

  testWidgets('one who left is not said to be missing', (tester) async {
    final app = await open(tester);
    final texts = textsOf(tester);
    later().all = [
      scheduled(
        'a',
        'one',
        tomorrow,
        staleRecipients: [StaleRecipient(person(mira), StaleReason.left)],
      ),
    ];
    await app.settle();
    expect(find.textContaining('Not encrypted for everybody'), findsNothing);
    expect(
      find.text(
        texts.scheduledStripOld(
          texts.scheduledStrip(1, 'tomorrow, 9:00\u202fAM'),
        ),
      ),
      findsOneWidget,
    );
  }, variant: _mac);

  testWidgets('on a small phone the reason against a time is seen', (
    tester,
  ) async {
    final app = await open(
      tester,
      size: _small,
      textScale: 2,
      locale: const Locale('de'),
    );
    final texts = textsOf(tester);
    void expectSeen(String after) {
      final reason = find.textContaining('früheste mögliche').last;
      expect(reason, findsOneWidget, reason: after);
      final confirm = find.descendant(
        of: find.byType(ScheduleDialog),
        matching: find.byType(AppButton),
      );
      expect(
        tester.getRect(reason).bottom,
        lessThanOrEqualTo(tester.getRect(confirm).top + 0.5),
        reason: after,
      );
      expect(reason.hitTestable(), findsOneWidget, reason: after);
    }

    await openDialog(app, 'eins');
    await app.tap(row(texts.scheduleOther));
    await tester.enterText(find.byType(EditableText).last, '7:30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.settle();
    expectSeen('Enter');
    // Tomorrow it is fine, and today it is not again.
    await app.tap(find.bySemanticsLabel(RegExp(r', 7\. Januar')));
    expect(find.textContaining('früheste mögliche'), findsNothing);
    await app.tap(find.bySemanticsLabel(RegExp(r', 6\. Januar')));
    expectSeen('a press on the day');
  }, variant: _phone);

  testWidgets('for somebody in Germany the week begins with Monday', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [
      Locale('de', 'DE'),
      Locale('en', 'US'),
    ];
    final app = await open(tester, locale: const Locale('de'));
    await openDialog(app, 'eins');
    await app.tap(row(textsOf(tester).scheduleOther));
    final monday = tester.getCenter(find.text('Mo'));
    for (final other in ['Di', 'Mi', 'Do', 'Fr', 'Sa', 'So']) {
      expect(monday.dx, lessThan(tester.getCenter(find.text(other)).dx));
    }
  }, variant: _mac);

  testWidgets('no title breaks within a word', (tester) async {
    final app = await open(
      tester,
      size: _small,
      textScale: 2,
      locale: const Locale('de'),
    );
    final texts = textsOf(tester);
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
    await app.tap(row(texts.scheduledCancel));
    final titles = tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(LayoutBuilder),
        ),
        matching: find.text(texts.scheduledCancel),
      ),
    );
    expect(titles, isNotEmpty);
    for (final title in titles) {
      expect(
        title.getMinIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(title.size.width),
      );
    }
  }, variant: _phone);

  group('a lock', () {
    for (final (name, go) in <(String, Future<void> Function(AppTester))>[
      (
        'another time',
        (app) async {
          await openDialog(app, 'one');
          await app.tap(row(textsOf(app.tester).scheduleOther));
        },
      ),
      ('the list', (app) => run(app, AppAction.openScheduled)),
      ('a message', (app) => openMessage(app, 'secret')),
      (
        'new words',
        (app) async {
          await openMessage(app, 'secret');
          await app.tap(row(textsOf(app.tester).scheduledNewText));
          await app.tester.enterText(find.byType(EditableText).last, 'changed');
        },
      ),
      (
        'new time',
        (app) async {
          await openMessage(app, 'secret');
          await app.tap(row(textsOf(app.tester).scheduledNewTime));
        },
      ),
    ]) {
      testWidgets('closes $name and does nothing', (tester) async {
        final app = await open(tester);
        later().all = [scheduled('a', 'secret', tomorrow, id: '1')];
        await app.settle();
        await go(app);
        expect(find.byType(AppDialog), findsWidgets);
        final before = later();
        await app.lock();
        expect(find.byType(AppDialog), findsNothing);
        expect(find.textContaining('secret'), findsNothing);
        await tester.pump(const Duration(seconds: 3));
        await app.unlock();
        expect(find.byType(AppDialog), findsNothing);
        for (final each in [before, later()]) {
          expect(each.calls.where((c) => !c.startsWith('refresh')), isEmpty);
        }
      }, variant: _mac);
    }
  });

  testWidgets('of 500 messages only those in sight are built', (tester) async {
    final app = await open(tester);
    later().all = [
      for (var i = 0; i < 500; i++)
        scheduled(
          i.isEven ? 'a' : 'z',
          'number $i',
          tomorrow.add(Duration(minutes: i)),
          id: '$i',
        ),
    ];
    await app.settle();
    await run(app, AppAction.openScheduled);
    expect(
      find.byType(AppPersonRow, skipOffstage: false).evaluate().length,
      lessThan(40),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ScheduledDialog),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    // How long it is shows only at its end.
    while (position.pixels < position.maxScrollExtent) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    await app.settle();
    await openMessage(app, 'number 499');
    expect(row(textsOf(tester).scheduledCancel), findsOneWidget);
  }, variant: _mac);

  testWidgets(
    'what became of one is seen also at the end of the list, and on a '
    'long page',
    (tester) async {
      final app = await open(tester, size: _small, textScale: 1.5);
      final texts = textsOf(tester);
      later().all = [
        for (var i = 0; i < 12; i++)
          scheduled(
            'z',
            'number $i. ${'Many words. ' * 30}',
            tomorrow.add(Duration(hours: i)),
            id: '$i',
            state: ScheduleState.notSent,
          ),
      ];
      await app.settle();
      await run(app, AppAction.openScheduled);
      final list = find.descendant(
        of: find.byType(ScheduledDialog),
        matching: find.byType(ListView),
      );
      await tester.drag(list, const Offset(0, -500));
      await app.settle();
      await tester.tap(find.byType(AppPersonRow).hitTestable().first);
      await app.settle();
      later().failure = AccountFailure.offline;
      await app.tap(row(texts.scheduledPutAway));
      expect(find.text(texts.failureOffline).hitTestable(), findsOneWidget);
      await app.tap(row(texts.scheduledPutAway));
      expect(
        find.text(texts.scheduledPutAwayDone).hitTestable(),
        findsOneWidget,
      );
    },
    variant: _phone,
  );

  testWidgets('the shortcuts forget it once the server cannot do it', (
    tester,
  ) async {
    final app = await open(tester);
    final texts = textsOf(tester);
    await run(app, AppAction.openShortcuts);
    expect(find.text(texts.actionScheduleMessage), findsOneWidget);
    later().limits = null;
    await app.settle();
    expect(find.text(texts.actionScheduleMessage), findsNothing);
  }, variant: _mac);

  testWidgets('a screen reader hears which moment is chosen, and what was '
      'done', (tester) async {
    final app = await open(tester);
    final texts = textsOf(tester);
    await openDialog(app, 'one');
    Tristate chosen() => tester
        .getSemantics(find.text(texts.scheduleTomorrowMorning))
        .flagsCollection
        .isSelected;
    expect(chosen(), Tristate.isFalse);
    await app.tap(find.text(texts.scheduleTomorrowMorning));
    expect(chosen(), Tristate.isTrue);
    await app.tap(button(texts.scheduleFor('tomorrow, 9:00\u202fAM')));
    await openMessage(app, 'one');
    await app.tap(row(texts.scheduledCancel));
    final node = tester.getSemantics(find.text(texts.scheduledReturned));
    expect(node.flagsCollection.isLiveRegion, isTrue);
    expect(node.label, contains(texts.scheduledReturned));
  }, variant: _mac);
}
