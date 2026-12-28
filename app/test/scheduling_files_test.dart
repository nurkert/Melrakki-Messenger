// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Files and recordings that are sent later, and what becomes of everything that
// waits when the user leaves a chat or signs out.
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/partings.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/recording.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/scheduled/schedule_dialog.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  final texts = lookupAppLocalizations(const Locale('en'));

  /// A Wednesday.
  late DateTime now;
  late FakeAccount account;
  late FakeTimeline timeline;
  late FakeSound sound;
  FakeScheduled later() => account.scheduled;
  final tomorrow = DateTime(2027, 1, 7, 9);

  setUp(() => now = DateTime(2027, 1, 6, 14, 31, 20));

  Future<AppTester> open(
    WidgetTester tester, {
    bool isEncrypted = true,
    bool opens = true,
    void Function(FakeAccount account)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.clock = () => now;
    sound = app.sound = FakeSound(tester);
    app.newAccount = () {
      timeline = FakeTimeline([message('Hi')])
        ..rights = const ChatRights(
          canSend: true,
          canReact: true,
          canStartThread: true,
          sendsThreads: true,
        );
      account =
          FakeAccount(
              chats: [
                chat('a', name: 'Ben', isEncrypted: isEncrypted),
                chat('z', name: 'Mira'),
              ],
            )
            ..timelines['a'] = timeline
            ..scheduled.now = (() => now)
            ..scheduled.limits = FakeScheduled.usual;
      prepare?.call(account);
      return account;
    };
    await app.start();
    await app.unlock();
    if (opens) await app.tap(find.text('Ben'));
    return app;
  }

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
  List<String> sent() => [
    for (final call in timeline.calls)
      if (call.startsWith('send')) call,
  ];
  Iterable<String> of(String start) =>
      account.calls.where((call) => call.startsWith(start));

  ChosenFile file(int i) =>
      ChosenFile.ofBytes('plan $i.pdf', Uint8List.fromList([1, 2, 3, i]));

  Future<void> choose(AppTester app, int count) async {
    final waiting = content(app).read(waitingFilesProvider);
    waiting.put(
      content(app).read(userIdProvider)!,
      'a',
      PickedFiles([for (var i = 0; i < count; i++) file(i)]),
    );
    await app.settle();
  }

  final confirm = texts.scheduleFor('tomorrow, 9:00\u202fAM');
  Future<void> forTomorrow(AppTester app) async {
    await app.tap(find.text(texts.scheduleTomorrowMorning));
    await app.tap(button(confirm));
    await app.pictures();
    await app.settle();
  }

  Future<void> work(AppTester app, bool Function() isDone) => app.until(isDone);

  Future<void> openList(AppTester app) async {
    unawaited(openScheduled(app.tester.element(field().first), chatId: 'a'));
    await app.settle();
  }

  Future<void> openMessage(AppTester app, String text) async {
    if (find.byType(ScheduledDialog).evaluate().isEmpty) await openList(app);
    await app.tap(
      find.descendant(
        of: find.byType(AppPersonRow),
        matching: find.textContaining(text),
      ),
    );
    // The second half of a double press counts for nothing.
    await app.tester.pump(const Duration(seconds: 1));
  }

  ScheduledMessage waiting(
    String text, {
    ScheduleState state = ScheduleState.scheduled,
    MessageContent? content,
    AccountException? problem,
    String chatId = 'a',
    bool isFromHere = true,
  }) => scheduled(
    chatId,
    text,
    tomorrow,
    state: state,
    content: content,
    problem: problem,
    isFromHere: isFromHere,
  );
  final plan = AttachmentContent(
    kind: AttachmentKind.file,
    name: 'plan.pdf',
    caption: 'read this',
    size: 7,
  );

  group('files', () {
    testWidgets('take two presses and are not sent now', (tester) async {
      final app = await open(tester);
      await tester.enterText(field(), 'look');
      await app.settle();
      await choose(app, 2);
      await app.tap(button(texts.scheduleTitle));
      expect(find.byType(ScheduleDialog), findsOneWidget);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      expect(asked(), isEmpty);
      await app.tap(button(confirm));
      await work(app, () => asked().isNotEmpty);
      await app.settle();
      expect(asked(), ['addFiles a plan 0.pdf plan 1.pdf']);
      expect(sent(), isEmpty);
      expect(timeline.attachments.sent, isEmpty);
      expect(find.byType(ScheduleDialog), findsNothing);
      expect(find.byType(SendDialog), findsNothing);
      expect(
        [
          for (final m in later().all)
            (m.content! as AttachmentContent).caption,
        ],
        ['look', ''],
      );
      expect(inField(tester), isEmpty);
      expect(
        find.text(texts.scheduledFor('tomorrow, 9:00\u202fAM')),
        findsOneWidget,
      );
    }, variant: _mac);

    testWidgets('come back as they were chosen with "Undo"', (tester) async {
      final app = await open(tester);
      await tester.enterText(field(), 'look');
      await choose(app, 2);
      await app.tap(button(texts.scheduleTitle));
      await forTomorrow(app);
      await app.tap(find.text(texts.undo));
      expect(asked().skip(1), ['cancel scheduled 0', 'cancel scheduled 1']);
      expect(later().all, isEmpty);
      final dialog = tester.widget<SendDialog>(find.byType(SendDialog));
      expect(dialog.caption, 'look');
      expect(find.textContaining('plan 1.pdf'), findsWidgets);
    }, variant: _mac);

    testWidgets('of which one has just gone out leave that one out', (
      tester,
    ) async {
      final app = await open(tester);
      await choose(app, 2);
      await app.tap(button(texts.scheduleTitle));
      await forTomorrow(app);
      later().failure = AccountFailure.wrongState;
      await app.tap(find.text(texts.undo));
      expect(find.text(texts.scheduledTooLate), findsOneWidget);
      expect(find.byType(SendDialog), findsNothing);
      await app.tap(find.text(texts.scheduledFilesAgain));
      expect(find.byType(SendDialog), findsOneWidget);
      expect(find.textContaining('plan 0.pdf'), findsNothing);
      expect(find.textContaining('plan 1.pdf'), findsWidgets);
    }, variant: _mac);

    testWidgets(
      'that come back leave others alone that were chosen meanwhile',
      (tester) async {
        final app = await open(tester);
        await choose(app, 1);
        await app.tap(button(texts.scheduleTitle));
        await forTomorrow(app);
        final answer = Completer<void>();
        later().delay = answer.future;
        await app.tap(find.text(texts.undo));
        content(app)
            .read(waitingFilesProvider)
            .put(
              content(app).read(userIdProvider)!,
              'a',
              PickedFiles([file(7)]),
            );
        await app.settle();
        answer.complete();
        await app.settle();
        expect(
          content(app)
              .read(waitingFilesProvider)
              .value!
              .files
              .map((f) => f.name),
          ['plan 7.pdf', 'plan 0.pdf'],
        );
      },
      variant: _mac,
    );

    testWidgets('that were cancelled are there again, also if their chat was '
        'closed before the server had answered', (tester) async {
      final app = await open(tester);
      await choose(app, 2);
      await app.tap(button(texts.scheduleTitle));
      await forTomorrow(app);
      final answer = Completer<void>();
      later()
        ..delay = answer.future
        ..failure = AccountFailure.wrongState;
      await app.tap(find.text(texts.undo));
      content(app).read(openChatProvider.notifier).open('z');
      await app.settle();
      answer.complete();
      await app.settle();
      expect(
        content(app).read(waitingFilesProvider).value!.files.map((f) => f.name),
        ['plan 1.pdf'],
      );
    }, variant: _mac);

    testWidgets('that nobody takes stay in the dialog with the reason', (
      tester,
    ) async {
      final app = await open(tester);
      await choose(app, 1);
      await app.tap(button(texts.scheduleTitle));
      later()
        ..failure = AccountFailure.refused
        ..reason = RefusalReason.tooManyWaiting;
      await forTomorrow(app);
      expect(find.text(texts.refusedTooManyWaiting), findsOneWidget);
      expect(find.byType(SendDialog), findsOneWidget);
      expect(later().all, isEmpty);
    }, variant: _mac);

    testWidgets('that do not fit into the minute say the next free time', (
      tester,
    ) async {
      final app = await open(tester);
      await choose(app, 5);
      // There is room for one before, but not for all of them.
      later().fits = (count) => count < 5 ? null : DateTime(2027, 1, 6, 18, 2);
      await app.tap(button(texts.scheduleTitle));
      await app.tap(row(texts.scheduleOther));
      await tester.enterText(find.byType(EditableText).last, '6:00 pm');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      final free = 'today, 6:02\u202fPM';
      expect(find.text(texts.scheduleBusy(free)), findsOneWidget);
      expect(asked(), isEmpty);
      await app.tap(button(texts.scheduleTake));
      await tester.pump(const Duration(seconds: 1));
      await app.tap(button(texts.scheduleFor(free)));
      await app.until(() => asked().isNotEmpty);
      await app.settle();
      expect(later().all.first.time, DateTime(2027, 1, 6, 18, 2));
    }, variant: _mac);

    testWidgets('that go on in the next minute say when the last one goes', (
      tester,
    ) async {
      final app = await open(tester);
      later().apart = const Duration(seconds: 20);
      await choose(app, 7);
      await app.tap(button(texts.scheduleTitle));
      final line = find.text(texts.scheduleMany(7, 'tomorrow, 9:02\u202fAM'));
      expect(line, findsNothing);
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      expect(line, findsOneWidget);
    }, variant: _mac);

    testWidgets('are not offered for later where the server cannot do it', (
      tester,
    ) async {
      final app = await open(tester, prepare: (a) => a.scheduled.limits = null);
      await choose(app, 1);
      expect(find.byType(SendDialog), findsOneWidget);
      expect(button(texts.scheduleTitle), findsNothing);
    }, variant: _mac);

    testWidgets('on their way say so above the field', (tester) async {
      await open(
        tester,
        prepare: (account) => account.scheduled.all = [
          waiting('soon'),
          waiting('', state: ScheduleState.waitingForServer, content: plan),
        ],
      );
      expect(
        find.text(texts.scheduledStripWaits('tomorrow, 9:00\u202fAM')),
        findsOneWidget,
      );
    }, variant: _mac);
  });

  group('in the list', () {
    testWidgets('the words below a file change, also to none', (tester) async {
      final app = await open(
        tester,
        prepare: (a) => a.scheduled.all = [waiting('', content: plan)],
      );
      await openMessage(app, 'plan.pdf');
      await app.tap(row(texts.scheduledNewText));
      final words = find.descendant(
        of: find.byType(ScheduledDialog),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(words).controller.text, 'read this');
      await tester.enterText(words, '');
      await app.settle();
      await app.tap(button(texts.save));
      expect(asked().single, startsWith('change '));
      expect((later().all.single.content! as AttachmentContent).caption, '');
    }, variant: _mac);

    for (final isEncrypted in [true, false]) {
      testWidgets('cancelling a file asks and says what the server keeps, '
          'encrypted: $isEncrypted', (tester) async {
        final app = await open(
          tester,
          isEncrypted: isEncrypted,
          prepare: (a) => a.scheduled.all = [waiting('', content: plan)],
        );
        await openMessage(app, 'plan.pdf');
        await app.tap(row(texts.scheduledCancel));
        expect(asked(), isEmpty);
        expect(
          find.text(
            isEncrypted
                ? texts.scheduledCancelFile
                : texts.scheduledCancelFilePlain,
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 1));
        await app.tap(button(texts.scheduledCancel));
        expect(asked().single, startsWith('cancel '));
        expect(inField(tester), isEmpty);
      }, variant: _mac);
    }

    testWidgets('a file that is too large says so, and is put away only after '
        'a question', (tester) async {
      final app = await open(
        tester,
        prepare: (a) => a.scheduled.all = [
          waiting(
            '',
            content: plan,
            state: ScheduleState.notSent,
            problem: const AccountException.refused(RefusalReason.tooLong),
          ),
        ],
      );
      await openMessage(app, 'plan.pdf');
      expect(find.text(texts.scheduledStateTooLarge), findsOneWidget);
      await app.tap(row(texts.scheduledPutAway));
      expect(asked(), isEmpty);
      await tester.pump(const Duration(seconds: 1));
      await app.tap(button(texts.scheduledPutAway));
      expect(asked().single, startsWith('cancel '));
      expect(find.text(texts.scheduledPutAwayDone), findsOneWidget);
    }, variant: _mac);

    testWidgets('new words that were not saved are there after a lock', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (a) => a.scheduled.all = [
          waiting('mine'),
          // Another device has scheduled it, so it has another ID each time.
          scheduled(
            'a',
            'theirs',
            tomorrow,
            id: 'foreign ${a.hashCode}',
            isFromHere: false,
          ),
        ],
      );
      final words = find.descendant(
        of: find.byType(ScheduledDialog),
        matching: find.byType(EditableText),
      );
      for (final text in ['mine', 'theirs']) {
        await openMessage(app, text);
        await app.tap(row(texts.scheduledNewText));
        await tester.enterText(words, '$text, longer');
        await app.settle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
      await app.lock();
      await app.unlock();
      await app.settle();
      for (final text in ['mine', 'theirs']) {
        await openMessage(app, text);
        await app.tap(row(texts.scheduledNewText));
        expect(
          tester.widget<EditableText>(words).controller.text,
          '$text, longer',
        );
        await app.tap(button(texts.save));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
      expect(
        {for (final m in later().all) (m.content! as TextContent).text},
        {'mine, longer', 'theirs, longer'},
      );
    }, variant: _mac);

    testWidgets('new words for one that has gone since are in the field', (
      tester,
    ) async {
      var isGone = false;
      final app = await open(
        tester,
        prepare: (a) => a.scheduled.all = isGone ? const [] : [waiting('mine')],
      );
      await openMessage(app, 'mine');
      await app.tap(row(texts.scheduledNewText));
      await tester.enterText(
        find.descendant(
          of: find.byType(ScheduledDialog),
          matching: find.byType(EditableText),
        ),
        'other words',
      );
      await app.settle();
      isGone = true;
      await app.lock();
      await app.unlock();
      await app.settle();
      await openList(app);
      expect(find.text(texts.scheduledWordsBack), findsOneWidget);
      expect(drafts(app).of('a'), 'other words');
    }, variant: _mac);
  });

  group('a recording', () {
    Future<void> record(AppTester app) async {
      await app.tap(find.bySemanticsLabel(texts.actionRecordVoiceMessage));
      await work(app, () => sound.microphone.isOn);
      sound.microphone.speak(const Duration(seconds: 3));
      await app.settle();
    }

    Future<void> schedule(AppTester app) async {
      ActionScope.registryOf(app.tester.element(find.byType(AppTimelineView)))
          .run(AppAction.scheduleMessage);
      await app.settle();
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await app.tap(button(confirm));
      await work(app, () => asked().isNotEmpty);
      await app.settle();
    }

    testWidgets('is scheduled from where it runs, and comes back with "Undo"', (
      tester,
    ) async {
      final app = await open(tester);
      await record(app);
      await schedule(app);
      expect(asked().single, startsWith('addFiles a '));
      expect(sound.microphone.isOn, isFalse);
      expect(find.byType(AppVoiceRecorder), findsNothing);
      final voice = later().all.single.content! as AttachmentContent;
      expect(voice.kind, AttachmentKind.voice);
      expect(timeline.attachments.sent, isEmpty);

      final answer = Completer<void>();
      later().delay = answer.future;
      await app.tap(find.text(texts.undo));
      await app.until(() => asked().length == 2);
      // Stored before the server is asked: nobody else has it.
      expect(content(app).read(recordingProvider).kept, contains('a'));
      answer.complete();
      await app.settle();
      expect(later().all, isEmpty);
      expect(find.byType(AppVoiceRecorder), findsOneWidget);
    }, variant: _mac);

    Future<void> pressSend(AppTester app) async {
      app.tester
          .widget<AppVoiceRecorder>(find.byType(AppVoiceRecorder))
          .onSend!();
      await app.settle();
    }

    testWidgets(
      'that comes back is sent only once the other one is cancelled',
      (tester) async {
        final app = await open(tester);
        await record(app);
        await schedule(app);
        final answer = Completer<void>();
        later().delay = answer.future;
        await app.tap(find.text(texts.undo));
        await app.until(() => asked().length == 2);
        await app.settle();
        app.tester
            .widget<AppVoiceRecorder>(find.byType(AppVoiceRecorder))
            .onSend!();
        await tester.pump();
        expect(timeline.attachments.sent, isEmpty);
        answer.complete();
        await app.until(() => timeline.attachments.sent.isNotEmpty);
        expect(timeline.attachments.sent, hasLength(1));
        expect(later().all, isEmpty);
      },
      variant: _mac,
    );

    testWidgets(
      'that nobody has confirmed to be cancelled is sent only after a '
      'warning',
      (tester) async {
        final app = await open(tester);
        await record(app);
        await schedule(app);
        final voice = later().all.single.content;
        later()
          ..failure = AccountFailure.unreachable
          ..onFailure = () => later().all = [
            waiting('', state: ScheduleState.cancelling, content: voice),
          ];
        await app.tap(find.text(texts.undo));
        await app.until(() => asked().length == 2);
        await app.settle();
        await pressSend(app);
        expect(timeline.attachments.sent, isEmpty);
        expect(find.text(texts.scheduledFilesUnsure), findsOneWidget);
        await pressSend(app);
        await app.until(() => timeline.attachments.sent.isNotEmpty);
      },
      variant: _mac,
    );

    testWidgets('that has gone out does not come back as well', (tester) async {
      final app = await open(tester);
      await record(app);
      await schedule(app);
      later().failure = AccountFailure.wrongState;
      await app.tap(find.text(texts.undo));
      await app.until(() => asked().length == 2);
      await app.settle();
      expect(content(app).read(recordingProvider).kept, isEmpty);
      expect(find.text(texts.scheduledTooLate), findsOneWidget);
    }, variant: _mac);
  });

  group('a text that comes back', () {
    Future<AppTester> withOne(WidgetTester tester) async {
      final app = await open(tester);
      await tester.enterText(field(), 'one');
      await app.settle();
      ActionScope.registryOf(tester.element(find.byType(AppTimelineView)))
          .run(AppAction.scheduleMessage);
      await app.settle();
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await app.tap(button(confirm));
      return app;
    }

    Future<void> send(AppTester app) async {
      ActionScope.registryOf(app.tester.element(find.byType(AppTimelineView)))
          .run(AppAction.scheduleMessage);
    }

    Future<void> pressSend(AppTester app) async {
      app.tester.widget<AppComposer>(find.byType(AppComposer)).onSend!();
      await app.tester.pump();
    }

    testWidgets('waits until it is cancelled, and is sent once', (
      tester,
    ) async {
      final app = await withOne(tester);
      final answer = Completer<void>();
      later().delay = answer.future;
      await app.tap(find.text(texts.undo));
      expect(inField(tester), 'one');
      await pressSend(app);
      expect(sent(), isEmpty);
      answer.complete();
      await app.settle();
      expect(sent(), ['send one']);
      expect(later().all, isEmpty);
    }, variant: _mac);

    testWidgets('is not sent if the message was faster', (tester) async {
      final app = await withOne(tester);
      final answer = Completer<void>();
      later()
        ..delay = answer.future
        ..failure = AccountFailure.wrongState;
      await app.tap(find.text(texts.undo));
      await tester.enterText(field(), 'one, and more');
      await pressSend(app);
      answer.complete();
      await app.settle();
      expect(sent(), isEmpty);
      expect(inField(tester), 'one, and more');
      expect(find.text(texts.scheduledTooLate), findsOneWidget);
    }, variant: _mac);

    testWidgets('from a cancelling that nobody has confirmed is sent only '
        'after a warning, also after a lock', (tester) async {
      final app = await withOne(tester);
      final before = later().all.single;
      void stay() =>
          later().all = [waiting('one', state: ScheduleState.cancelling)];
      later()
        ..failure = AccountFailure.unreachable
        ..onFailure = stay;
      expect(before.state, ScheduleState.scheduled);
      await app.tap(find.text(texts.undo));
      await app.lock();
      final fresh = app.newAccount!;
      app.newAccount = () {
        final next = fresh();
        stay();
        return next;
      };
      await app.unlock();
      await app.settle();
      expect(inField(tester), 'one');
      await pressSend(app);
      await app.settle();
      expect(sent(), isEmpty);
      expect(find.text(texts.scheduledUnsure), findsOneWidget);
      // Whoever knows it can still do it.
      await pressSend(app);
      await app.settle();
      expect(sent(), ['send one']);
    }, variant: _mac);

    testWidgets('is not scheduled again meanwhile either', (tester) async {
      final app = await withOne(tester);
      final answer = Completer<void>();
      later()
        ..delay = answer.future
        ..failure = AccountFailure.wrongState;
      await app.tap(find.text(texts.undo));
      await tester.enterText(field(), 'one, and more');
      await send(app);
      await tester.pump();
      expect(find.byType(ScheduleDialog), findsNothing);
      answer.complete();
      await app.settle();
      expect(find.byType(ScheduleDialog), findsNothing);
      expect(find.text(texts.scheduledTooLate), findsOneWidget);
    }, variant: _mac);
  });

  group('leaving a chat', () {
    Future<void> leave(AppTester app) async {
      final chats = content(app).read(chatsProvider);
      unawaited(
        content(app)
            .read(partingsProvider.notifier)
            .leave(chats.firstWhere((c) => c.id == 'a')),
      );
      await app.settle();
    }

    testWidgets('asks once and in full, and keeps everything by itself', (
      tester,
    ) async {
      final app = await open(
        tester,
        opens: false,
        prepare: (a) => a.scheduled.all = [waiting('one'), waiting('two')],
      );
      await leave(app);
      // No time runs, and the chat has not gone.
      expect(find.byType(AppToast), findsNothing);
      expect(find.byType(ChatDialog), findsOneWidget);
      expect(find.text(texts.leaveScheduled(2)), findsOneWidget);
      expect(find.widgetWithText(AppConversationTile, 'Ben'), findsOneWidget);
      // A hurried Enter does nothing.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.byType(ChatDialog), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      await app.settle();
      expect(of('leave'), isEmpty);
      expect(later().all, hasLength(2));

      await leave(app);
      await app.tap(button(texts.leave));
      expect(of('leave'), ['leave a']);
      expect(later().all, isEmpty);
      expect(find.byType(ChatDialog), findsNothing);
      expect(find.byType(AppToast), findsNothing);
    }, variant: _mac);

    testWidgets('also names what was not sent there, in the same question', (
      tester,
    ) async {
      final app = await open(
        tester,
        opens: false,
        prepare: (a) => a.scheduled.all = [waiting('one')],
      );
      await leave(app);
      expect(find.text(texts.leavingUnsent), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      await app.tap(find.text('Ben'));
      await tester.enterText(field(), 'half a thought');
      await app.settle();
      await leave(app);
      expect(find.byType(ChatDialog), findsOneWidget);
      expect(find.text(texts.leavingUnsent), findsOneWidget);
      expect(find.text(texts.leaveScheduled(1)), findsOneWidget);
    }, variant: _mac);

    testWidgets('without anything scheduled is as before', (tester) async {
      final app = await open(
        tester,
        opens: false,
        prepare: (a) => a.scheduled.all = [waiting('one', chatId: 'z')],
      );
      await leave(app);
      expect(find.byType(ChatDialog), findsNothing);
      expect(find.byType(AppToast), findsOneWidget);
    }, variant: _mac);

    testWidgets('asks when another device has scheduled something while the '
        'time to undo ran', (tester) async {
      final app = await open(tester, opens: false);
      await leave(app);
      expect(find.byType(AppToast), findsOneWidget);
      later().all = [waiting('one', isFromHere: false)];
      await tester.pump(AppDurations.undo);
      await app.settle();
      expect(later().all, hasLength(1));
      expect(account.chats.map((c) => c.id), contains('a'));
      expect(find.byType(ChatDialog), findsOneWidget);
      expect(find.text(texts.leaveScheduled(1)), findsOneWidget);
    }, variant: _mac);

    testWidgets('that a bridge has made only hides it, and says that it still '
        'goes out', (tester) async {
      final app = await open(
        tester,
        opens: false,
        prepare: (a) => a
          ..fromBridge.add('a')
          ..scheduled.all = [waiting('one')],
      );
      await leave(app);
      expect(find.byType(ChatDialog), findsNothing);
      expect(find.textContaining(texts.hiddenScheduled), findsOneWidget);
      expect(later().all, hasLength(1));
    }, variant: _mac);
  });

  group('signing out', () {
    Future<AppTester> atQuestion(
      WidgetTester tester,
      List<ScheduledMessage> all, {
      TextDirection direction = TextDirection.ltr,
    }) async {
      final app = await open(tester, prepare: (a) => a.scheduled.all = all);
      unawaited(
        showAppDialog<void>(
          tester.element(field()),
          closeLabel: 'Close',
          builder: (_) => Directionality(
            textDirection: direction,
            child: const AccountDialog(),
          ),
        ),
      );
      await app.settle();
      await app.tap(button(texts.signOut));
      return app;
    }

    testWidgets('lets the server send what it has, unless told otherwise', (
      tester,
    ) async {
      final app = await atQuestion(tester, [
        waiting('one'),
        waiting('two', state: ScheduleState.waitingForServer),
        // The other device can still change that.
        waiting('three', isFromHere: false),
      ]);
      expect(find.text(texts.scheduledWhatNow(1)), findsOneWidget);
      expect(find.text(texts.scheduledStillSendText), findsOneWidget);
      expect(find.text(texts.scheduledNotConfirmed(1)), findsOneWidget);
      await app.tap(button(texts.signOut).last);
      expect(of('signOut'), ['signOut false']);
    }, variant: _mac);

    testWidgets('says what still can go out although it was cancelled or '
        'changed, and calls nothing lost that the server may have', (
      tester,
    ) async {
      final app = await atQuestion(tester, [
        waiting('one', state: ScheduleState.cancelling),
        waiting('two', state: ScheduleState.replacing),
        ScheduledMessage(
          id: 'three',
          chatId: 'a',
          time: tomorrow,
          state: ScheduleState.waitingForServer,
          isFromHere: true,
          mayGoOut: true,
          content: const TextContent('three'),
        ),
      ]);
      expect(find.text(texts.scheduledWhatNow(3)), findsOneWidget);
      expect(find.text(texts.scheduledNotConfirmed(1)), findsNothing);
      final notes = [
        texts.scheduledStillCancelling(1),
        texts.scheduledStillChanging(1),
      ];
      for (final note in notes) {
        expect(find.text(note), findsOneWidget);
      }
      await app.tap(find.text(texts.scheduledNotSend));
      for (final note in notes) {
        expect(find.text(note), findsNothing);
      }
    }, variant: _mac);

    for (final direction in TextDirection.values) {
      testWidgets('is read from the question to its answers to the button, and '
          'goes by keyboard, ${direction.name}', (tester) async {
        final handle = tester.ensureSemantics();
        final app = await atQuestion(tester, [
          waiting('one'),
          waiting('two', state: ScheduleState.waitingForServer),
        ], direction: direction);
        final read = [
          for (final node in tester.semantics.simulatedAccessibilityTraversal())
            node.label,
        ].join('\n');
        final order = [
          texts.scheduledWhatNow(1),
          texts.scheduledStillSend,
          texts.scheduledNotSend,
          texts.scheduledNotConfirmed(1),
        ].map(read.indexOf).toList();
        expect(order, isNot(contains(-1)), reason: read);
        expect(order, [...order]..sort(), reason: read);
        // Tab and the space bar reach the other answer.
        final other = find.ancestor(
          of: find.text(texts.scheduledNotSend),
          matching: find.byType(AppPressable),
        );
        bool isReached() {
          final context = FocusManager.instance.primaryFocus?.context;
          final pressable = context
              ?.findAncestorWidgetOfExactType<AppPressable>();
          return pressable == tester.widget(other.first);
        }

        for (var i = 0; i < 12 && !isReached(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(isReached(), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await app.settle();
        expect(
          tester.widget<AppChoices<bool>>(find.byType(AppChoices<bool>)).value,
          isTrue,
        );
        expect(of('signOut'), isEmpty);
        await app.tap(button(texts.signOut).last);
        expect(of('signOut'), ['signOut false cancels']);
        handle.dispose();
      }, variant: _mac);
    }

    testWidgets('cancels first if one chooses it, and says if that failed', (
      tester,
    ) async {
      final app = await atQuestion(tester, [waiting('one')]);
      await app.tap(find.text(texts.scheduledNotSend));
      account.failure = AccountFailure.unreachable;
      await app.tap(button(texts.signOut).last);
      expect(of('signOut'), ['signOut false cancels']);
      expect(
        find.text(texts.scheduledNotAllCancelled(texts.scheduledStillSend)),
        findsOneWidget,
      );
      expect(find.text(texts.failureUnreachable), findsNothing);
      expect(account.state, AccountState.online);
      await app.tap(find.text(texts.scheduledStillSend));
      await app.tap(button(texts.signOut).last);
      expect(of('signOut').last, 'signOut false');
    }, variant: _mac);

    testWidgets('says nothing of it if nothing is scheduled', (tester) async {
      await atQuestion(tester, const []);
      expect(find.text(texts.scheduledStillSend), findsNothing);
      expect(find.text(texts.signOutText), findsOneWidget);
    }, variant: _mac);
  });
}
