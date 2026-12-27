// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A thread on its own: whole, wherever it is, and the list of all of them.
import 'dart:async';

import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/home/threads_dialog.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/media/attachment_picture.dart';
import 'package:app/src/media/picture_viewer.dart';
import 'package:app/src/notices/notice_center.dart';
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
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';
import 'support/sample_polls.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _both = const TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.iOS,
});

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canVote: true,
  canDeleteOwn: true,
  canStartThread: true,
  sendsThreads: true,
);

void main() {
  late FakeTimeline timeline;
  late FakeAccount account;
  late AppTester app;
  late Message root;
  late List<Message> answers;
  var minute = 0;
  final start = DateTime.now().subtract(const Duration(days: 30));

  Message say(
    String text, {
    String? thread,
    String who = ben,
    Duration later = Duration.zero,
  }) => message(
    text,
    sender: who,
    threadId: thread,
    time: start.add(later + Duration(minutes: 2 * minute++)),
  );

  setUp(() => minute = 0);

  /// A chat of which only the end is loaded, and a thread far above that.
  Future<void> open(
    WidgetTester tester, {
    int count = 30,
    int loaded = 40,
    ChatRights rights = _rights,
    Map<String?, int> unread = const {},
    Size? size,
    double textScale = 1,
    Locale? locale,
    void Function()? before,
  }) async {
    root = say('Which hut?');
    answers = [
      for (var i = 0; i < count; i++)
        say('Answer $i', thread: root.id, who: i.isEven ? mira : ben),
    ];
    timeline =
        FakeTimeline(
            [
              for (var i = loaded; i > 0; i--)
                say('Main ${loaded - i}', later: const Duration(days: 20)),
            ].reversed.toList(),
          )
          ..rights = rights
          ..older = [say('Before')]
          ..whole[root.id] = [...answers.reversed, root]
          ..threadPages[null] = ThreadPage([
            ThreadSummary(
              rootId: root.id,
              root: root,
              last: answers.lastOrNull,
              answers: count,
              people: [person(ben), person(mira)],
              hasMorePeople: true,
            ),
          ]);
    if (unread.isNotEmpty) {
      timeline.unreadOf = {
        for (final MapEntry(:key, :value) in unread.entries)
          key == null ? null : root.id: value,
      };
    }
    before?.call();
    app = await AppTester.create(tester);
    await app.createVault();
    app.sound = FakeSound(tester);
    app.account = account = FakeAccount(
      chats: [
        chat(
          'a',
          name: 'Hut',
          isDirect: false,
          unread: unread.values.fold(0, (a, b) => a + b),
        ),
        chat('z', name: 'Somewhere else', isDirect: false),
      ],
    )..timelines['a'] = timeline;
    await app.start(
      size: size ?? (isTouchPlatform ? phone : desktop),
      textScale: textScale,
      locale: locale ?? const Locale('en'),
    );
    await app.unlock();
    await app.tap(find.text('Hut').first);
  }

  ProviderContainer content() => (app.phase as Unlocked).content;
  LanesView view() => content().read(lanesProvider('a'));
  LanesController lanes() => content().read(lanesProvider('a').notifier);
  Drafts drafts() => content().read(draftsProvider);
  Finder bubble(String text) => find.byWidgetPredicate(
    (w) => w is AppBubble && w.text.startsWith(text),
    description: 'bubble "$text"',
  );
  // Without the marks around names.
  String plain(String? text) =>
      (text ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '');
  Finder says(String text) => find.byWidgetPredicate(
    (w) => w is Text && plain(w.data ?? w.textSpan?.toPlainText()) == text,
    description: '"$text"',
  );
  Finder row(String title) =>
      find.descendant(of: find.byType(ThreadsDialog), matching: says(title));
  final showAll = find.descendant(
    of: find.byType(AppLaneBar),
    matching: find.byType(AppPressable),
  );

  Future<void> openList(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await app.settle();
  }

  testWidgets('from the list it opens whole, and back leads to the chat', (
    tester,
  ) async {
    await open(tester);
    final before = timeline.state.messages;
    await openList(tester);
    expect(row('Which hut?'), findsOneWidget);
    expect(
      row('30 replies · ended · Ben, Mira and perhaps others'),
      findsOneWidget,
    );
    await app.tap(row('Which hut?'));
    expect(find.byType(ThreadsDialog), findsNothing);
    expect(timeline.calls, contains('loadThread ${root.id}'));
    expect(view().rows!.messages, hasLength(31));
    expect(bubble('Answer 29'), findsOneWidget);
    expect(bubble('Main'), findsNothing);
    expect(says('Only the thread: Which hut?'), findsWidgets);
    // Nobody asked for the chat between it and now.
    expect(timeline.calls, isNot(contains('loadOlder')));
    expect(timeline.state.messages, same(before));
    // The field writes there.
    expect(drafts().threadOf('a'), root.id);

    await tester.fling(
      find.byType(AppTimelineView),
      const Offset(0, 4000),
      8000,
    );
    await app.settle();
    expect(bubble('Which hut?'), findsOneWidget);
    expect(timeline.calls, isNot(contains('loadOlder')));

    await app.tap(showAll);
    expect(view().filter.isAll, isTrue);
    expect(bubble('Main 39'), findsOneWidget);
    expect(bubble('Answer'), findsNothing);
    expect(timeline.calls.last, 'closeThread ${root.id}');
    // Its tab stays as long as the field writes to it, and opens it again.
    await app.tap(
      find.byWidgetPredicate(
        (w) =>
            w is AppPressable &&
            w.role != null &&
            plain(w.label).startsWith('Thread: Which hut?'),
      ),
    );
    expect(bubble('Answer 29'), findsOneWidget);
  }, variant: _mac);

  testWidgets('what is done there goes to its messages', (tester) async {
    await open(tester);
    lanes().openThread(root.id);
    await app.settle();
    final controller = content().read(timelineProvider('a').notifier);
    await controller.react(answers[28].id, '👍');
    await app.settle();
    expect(find.text('👍'), findsWidgets);
    drafts().reply('a', answers[28].id, threadId: root.id);
    await app.settle();
    // Also once everything is shown again, the answer has its message.
    await app.tap(showAll);
    expect(timeline.calls, isNot(contains('closeThread ${root.id}')));
    await tester.enterText(find.byType(EditableText).last, 'Agreed');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(
      timeline.calls,
      contains('send Agreed > ${answers[28].id} in ${root.id}'),
    );
    await app.settle();
    expect(timeline.calls, contains('closeThread ${root.id}'));
  }, variant: _mac);

  testWidgets('new messages are read at its end, and nothing else is', (
    tester,
  ) async {
    await open(tester);
    timeline.unreadOf = {root.id: 3, null: 2};
    account.calls.clear();
    final gate = Completer<void>();
    timeline.threadGate = gate.future;
    lanes().openThread(root.id);
    await app.settle();
    // Nobody has seen anything of it yet.
    expect(account.calls.where((c) => c.startsWith('markRead')), isEmpty);
    gate.complete();
    await app.settle();
    await app.settle();
    // All three fit on the screen.
    expect(bubble('Answer 27'), findsOneWidget);
    expect(account.calls.where((c) => c.startsWith('markRead')).toSet(), {
      'markRead a {${root.id}: ${answers.last.id}} false',
    });
  }, variant: _mac);

  testWidgets('its end alone, while the rest is on its way, reads nothing', (
    tester,
  ) async {
    await open(tester);
    timeline.receive(message('Late', sender: ben, threadId: root.id));
    await app.settle();
    timeline.unreadOf = {root.id: 25};
    account.calls.clear();
    final gate = Completer<void>();
    timeline.threadGate = gate.future;
    lanes().openThread(root.id);
    await app.settle();
    expect(bubble('Late'), findsOneWidget);
    expect(account.calls.where((c) => c.startsWith('markRead')), isEmpty);
    gate.complete();
    await app.settle();
    expect(account.calls.where((c) => c.startsWith('markRead')), isEmpty);
  }, variant: _mac);

  testWidgets('more new messages than fit wait for the first one', (
    tester,
  ) async {
    await open(tester);
    timeline.unreadOf = {root.id: 28};
    account.calls.clear();
    lanes().openThread(root.id);
    await app.settle();
    await app.settle();
    expect(says('Answer 2'), findsNothing);
    expect(account.calls.where((c) => c.startsWith('markRead')), isEmpty);
    expect(find.text('28 new messages further up'), findsOneWidget);
  }, variant: _mac);

  testWidgets('says plainly how much of it is here', (tester) async {
    await open(tester, count: 3);
    final gate = Completer<void>();
    timeline
      ..threadGate = gate.future
      ..threadFailure = AccountFailure.unreachable
      ..reaches[root.id] = ThreadReach.stored;
    lanes().openThread(root.id);
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel('Loading the thread'), findsOneWidget);
    gate.complete();
    await app.settle();
    expect(
      find.text('Messages of this thread may be missing.'),
      findsOneWidget,
    );
    timeline.reaches[root.id] = ThreadReach.more;
    await app.tap(says('Try again'));
    expect(timeline.calls.last, 'loadThread ${root.id} further');
    expect(find.text('Messages of this thread may be missing.'), findsNothing);
    timeline.reaches[root.id] = ThreadReach.whole;
    await app.tap(says('Load older messages'));
    expect(find.text('Load older messages'), findsNothing);
    for (final (reach, text) in [
      (ThreadReach.tooLong, 'This thread is too long to be shown whole.'),
      (ThreadReach.kept, 'Older messages are on your other devices.'),
    ]) {
      timeline.reachThread(root.id, reach);
      await app.settle();
      expect(find.text(text), findsOneWidget);
    }
    timeline
      ..hasAllChanges = false
      ..whole[root.id] = [...answers.reversed]
      ..reachThread(root.id, ThreadReach.whole);
    await app.settle();
    expect(
      find.text('The first message of this thread is not here.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'The server does not name all reactions and earlier versions here.',
      ),
      findsOneWidget,
    );
    timeline
      ..whole[root.id] = []
      ..reachThread(root.id, ThreadReach.whole);
    await app.settle();
    expect(find.text('Nothing of this thread is here.'), findsOneWidget);
  }, variant: _both);

  testWidgets('a jump into it goes there, unless the field holds something', (
    tester,
  ) async {
    await open(tester);
    content().read(jumpProvider.notifier).open('a', messageId: answers[4].id);
    await app.settle();
    await app.settle();
    expect(view().wholeId, root.id);
    expect(bubble('Answer 4'), findsOneWidget);
    expect(timeline.calls, isNot(contains('loadOlder')));
    await app.tap(showAll);
    lanes().choose(null);
    await app.settle();

    await tester.enterText(find.byType(EditableText).last, 'For the main lane');
    content().read(jumpProvider.notifier).open('a', messageId: answers[4].id);
    await app.settle();
    expect(view().wholeId, isNull);
    expect(drafts().threadOf('a'), isNull);
    expect(
      find.text('This message is further up in a thread.'),
      findsOneWidget,
    );
    await app.tap(says('Open the thread'));
    await app.settle();
    expect(view().wholeId, root.id);
    expect(bubble('Answer 4'), findsOneWidget);
    expect(drafts().of('a'), 'For the main lane');
  }, variant: _mac);

  testWidgets('pictures, polls and voices of it work as in the chat', (
    tester,
  ) async {
    final pictures = (await tester.runAsync(
      () async => [
        for (var i = 0; i < 2; i++) (await sample(Scene.lake, 40, 30), i),
      ],
    ))!;
    late Message poll;
    late List<Message> shown, voices;
    await open(
      tester,
      count: 2,
      before: () {
        MediaMessage put(MediaMessage media) {
          final MediaMessage(:message, :files) = media;
          final placed = Message(
            id: message.id,
            senderId: message.senderId,
            senderName: message.senderName,
            time: start.add(Duration(minutes: 2 * minute++)),
            content: message.content,
            protection: message.protection,
            threadId: root.id,
          );
          for (final MapEntry(:key, :value) in files.entries) {
            timeline.attachments.add(placed, key, value);
          }
          return (message: placed, files: files, states: media.states);
        }

        shown = [
          for (final (picture, _) in pictures)
            put(pictured(picture, time: start)).message,
        ];
        poll = Message(
          id: 'poll',
          senderId: ben,
          senderName: 'Ben',
          time: start.add(Duration(minutes: 2 * minute++)),
          content: samplePoll('Lunch?', [
            'Soup',
            'Bread',
          ]).counted(const [], state: PollVotesState.waiting),
          protection: Protection.confirmed,
          threadId: root.id,
        );
        voices = [
          for (var i = 0; i < 2; i++)
            put(spoken(const Duration(seconds: 5), time: start)).message,
        ];
        timeline.whole[root.id] = [
          ...voices.reversed,
          poll,
          ...shown.reversed,
          ...answers.reversed,
          root,
        ];
      },
    );
    lanes().openThread(root.id);
    await app.settle();

    final options = find.descendant(
      of: find.byType(AppPoll),
      matching: find.textContaining('Soup'),
    );
    expect(timeline.calls, contains('votes poll'));
    await app.tap(options.first);
    expect(
      timeline.calls.where((c) => c.startsWith('vote ')).single,
      contains('poll'),
    );

    // Nobody stops a voice by leaving, but the next one is not seen any more.
    await tester.fling(
      find.byType(AppTimelineView),
      const Offset(0, -4000),
      8000,
    );
    await app.settle();
    await app.tap(find.bySemanticsLabel('Play').first);
    expect(app.sound!.calls.where((c) => c == 'open'), hasLength(1));
    await app.tap(showAll);
    lanes().choose(null);
    await app.settle();
    expect(timeline.calls, isNot(contains('closeThread ${root.id}')));
    expect(app.sound!.calls, isNot(contains('stop')));
    await app.sound!.end();
    await app.settle();
    expect(app.sound!.calls.where((c) => c == 'open'), hasLength(1));
    expect(timeline.calls, contains('closeThread ${root.id}'));

    lanes().openThread(root.id);
    await app.settle();
    await tester.ensureVisible(find.byType(AttachmentPicture).first);
    await app.settle();
    await app.tap(find.byType(AttachmentPicture).first);
    PictureViewer viewer() => tester.widget(find.byType(PictureViewer));
    expect(viewer().messageKey, isIn([for (final m in shown) m.key]));
    // It stays, and leads to the others of the thread.
    await app.settle();
    expect(find.byType(PictureViewer), findsOneWidget);
    final AppViewer(:current, :older, :newer) = tester.widget(
      find.byType(AppViewer),
    );
    expect(
      {current.id, ?older?.id, ?newer?.id},
      {for (final m in shown) m.key},
    );
    expect(timeline.calls, isNot(contains('loadOlder')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.byType(PictureViewer), findsNothing);
  }, variant: _mac);

  testWidgets('what is deleted there goes although the thread is left', (
    tester,
  ) async {
    await open(tester);
    lanes().openThread(root.id);
    await app.settle();
    final own = message('Mine', sender: anna, threadId: root.id);
    timeline
      ..whole[root.id] = [own, ...timeline.whole[root.id]!]
      ..reachThread(root.id, ThreadReach.whole);
    await app.settle();
    unawaited(content().read(timelineProvider('a').notifier).delete(own));
    await app.settle();
    expect(bubble('Mine'), findsNothing);
    await app.tap(showAll);
    lanes().choose(null);
    await app.settle();
    expect(timeline.calls, isNot(contains('closeThread ${root.id}')));
    await tester.pump(AppDurations.undo);
    await app.settle();
    expect(timeline.calls, contains('delete ${own.id} null'));
    await app.settle();
    expect(timeline.calls, contains('closeThread ${root.id}'));
  }, variant: _mac);

  testWidgets('its messages have neighbours of their own', (tester) async {
    await open(tester);
    TimelineView timelineView() => content().read(timelineProvider('a'));
    expect(timelineView().around(answers[4].key), timelineView().messages);
    lanes().openThread(root.id);
    await app.settle();
    expect(timelineView().around(answers[4].key), hasLength(31));
    expect(
      timelineView().around(timelineView().messages.first.key),
      timelineView().messages,
    );
  }, variant: _mac);

  testWidgets('a message elsewhere brings the chat back', (tester) async {
    await open(tester);
    lanes().openThread(root.id);
    await app.settle();
    final goal = timeline.state.messages[3];
    content().read(jumpProvider.notifier).open('a', messageId: goal.id);
    await app.settle();
    expect(view().filter.isAll, isTrue);
    expect(bubble('Main 36'), findsOneWidget);
  }, variant: _mac);

  testWidgets('a changed text can be brought back after the way there', (
    tester,
  ) async {
    await open(
      tester,
      before: () => timeline.receive(message('Mine', sender: anna)),
    );
    final own = timeline.state.messages.first;
    drafts().edit('a', own.id, 'Mine');
    drafts().keep('a', 'Mine, but better');
    await app.settle();
    content().read(jumpProvider.notifier).open('a', messageId: answers[4].id);
    await app.settle();
    expect(view().wholeId, isNull);
    await app.tap(says('Open the thread'));
    await app.settle();
    await app.settle();
    expect(bubble('Answer 4'), findsOneWidget);
    expect(drafts().of('a'), isEmpty);
    expect(find.text('Your change was discarded.'), findsOneWidget);
    await app.tap(says('Undo'));
    await app.settle();
    expect(drafts().of('a'), 'Mine, but better');
  }, variant: _mac);

  testWidgets('and with it all other threads', (tester) async {
    late Message other;
    await open(
      tester,
      before: () {
        other = message('Who drives?', sender: mira);
        timeline
          ..receive(other)
          ..receive(message('Not me', threadId: other.id))
          ..receive(message('I do', threadId: other.id));
      },
    );
    lanes().openThread(root.id);
    await app.settle();
    expect(bubble('I do'), findsNothing);
    final goal = timeline.state.messages[3];
    content().read(jumpProvider.notifier).open('a', messageId: goal.id);
    await app.settle();
    expect(view().filter.isAll, isTrue);
    expect(
      view().tabs.where((tab) => tab.threadId == other.id).single.isShown,
      isTrue,
    );
    expect(says('Who drives?'), findsWidgets);
  }, variant: _mac);

  testWidgets('the answered message is found again after leaving', (
    tester,
  ) async {
    await open(tester);
    lanes().openThread(root.id);
    await app.settle();
    drafts().reply('a', answers[4].id, threadId: root.id);
    await app.settle();
    for (final leave in [
      () => app.tap(showAll),
      // Something is hidden, but no tab knows the message.
      () async {
        await app.tap(showAll);
        final other = message('Who drives?', sender: mira);
        timeline
          ..receive(other)
          ..receive(message('Not me', threadId: other.id))
          ..receive(message('I do', threadId: other.id));
        await app.settle();
        lanes().toggle(
          view().tabs.firstWhere((tab) => tab.threadId == other.id),
        );
        await app.settle();
        expect(view().filter.isAll, isFalse);
      },
    ]) {
      await leave();
      expect(view().wholeId, isNull);
      expect(bubble('Answer 4'), findsNothing);
      content().read(jumpProvider.notifier).open('a', messageId: answers[4].id);
      await app.settle();
      await app.settle();
      expect(tester.takeException(), isNull);
      expect(view().wholeId, root.id);
      expect(bubble('Answer 4'), findsOneWidget);
    }
  }, variant: _mac);

  testWidgets('what may be missing is not read by its end', (tester) async {
    await open(tester, count: 3);
    timeline
      ..unreadOf = {root.id: 1}
      ..threadFailure = AccountFailure.unreachable
      ..reaches[root.id] = ThreadReach.stored;
    account.calls.clear();
    lanes().openThread(root.id);
    await app.settle();
    await app.settle();
    expect(bubble('Answer 2'), findsOneWidget);
    expect(account.calls.where((c) => c.startsWith('markRead')), isEmpty);
    timeline.reachThread(root.id, ThreadReach.whole);
    await app.settle();
    await app.settle();
    expect(account.calls.where((c) => c.startsWith('markRead')), hasLength(1));
  }, variant: _mac);

  testWidgets('where nobody can write into threads it can be read', (
    tester,
  ) async {
    await open(
      tester,
      rights: const ChatRights(canSend: true),
      unread: {'thread': 1},
    );
    lanes().openThread(root.id);
    await app.settle();
    expect(bubble('Answer 29'), findsOneWidget);
    expect(drafts().threadOf('a'), isNull);
    await app.tap(showAll);
    expect(bubble('Main 39'), findsOneWidget);
  }, variant: _mac);

  testWidgets('a lock in the middle leaves nothing behind', (tester) async {
    await open(tester);
    final gate = Completer<void>();
    timeline.threadGate = gate.future;
    await openList(tester);
    timeline.delay = gate.future;
    await app.tap(row('Which hut?'));
    content().read(jumpProvider.notifier).open('a', messageId: answers[4].id);
    await tester.pump();
    await app.lock();
    gate.complete();
    await app.settle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Answer'), findsNothing);
  }, variant: _both);

  group('the list', () {
    testWidgets('goes on, and shows no number that nobody gave', (
      tester,
    ) async {
      final others = <Message>[];
      await open(
        tester,
        before: () {
          for (final text in ['Second', 'Third']) {
            others.add(say(text, who: mira));
          }
          final first = timeline.threadPages[null]!.threads.single;
          timeline.threadPages[null] = ThreadPage([
            ThreadSummary(
              rootId: first.rootId,
              root: first.root,
              last: first.last,
              people: first.people,
              hasMorePeople: true,
            ),
          ], next: 'more');
          timeline.threadPages['more'] = ThreadPage([
            first,
            for (final root in others)
              ThreadSummary(rootId: root.id, root: root, last: root),
            ThreadSummary(rootId: 'gone'),
          ]);
        },
      );
      timeline.unreadOf = {root.id: 2};
      await openList(tester);
      // With something unread it never ends.
      expect(row('2 unread · Ben, Mira and perhaps others'), findsOneWidget);
      expect(find.textContaining('repl'), findsNothing);
      timeline.failure = AccountFailure.unreachable;
      await app.tap(says('Show more threads'));
      expect(row('Which hut?'), findsOneWidget);
      await app.tap(says('Try again'));
      expect(row('Which hut?'), findsOneWidget);
      expect(row('Third'), findsOneWidget);
      expect(row('Thread'), findsOneWidget);
      expect(find.text('Show more threads'), findsNothing);
    }, variant: _mac);

    testWidgets('keeps the keyboard where it is while it goes on', (
      tester,
    ) async {
      ThreadPage page(int from, String? next) => ThreadPage([
        for (var i = from; i < from + 20; i++)
          ThreadSummary(
            rootId: 'root$i',
            root: message('Thread $i', sender: i.isEven ? mira : ben),
            last: message('Last of $i'),
            answers: 999999,
          ),
      ], next: next);
      await open(
        tester,
        before: () {
          for (var i = 0; i < 25; i++) {
            timeline.threadPages[i == 0 ? null : 'p$i'] = page(
              i * 20,
              i == 24 ? null : 'p${i + 1}',
            );
          }
        },
      );
      await openList(tester);
      String? focused() => FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<AppPersonRow>()
          ?.title;
      for (var i = 0; i < 40 && focused() != 'Thread 19'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(), 'Thread 19');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(row('Thread 39'), findsOneWidget);
      expect(focused(), 'Thread 20');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focused(), 'Thread 21');
      while (says('Show more threads').evaluate().isNotEmpty) {
        await app.tap(says('Show more threads'));
      }
      expect(row('Thread 499'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(find.byType(ThreadsDialog), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>(),
        isNotNull,
      );
    }, variant: _mac);

    testWidgets('says that it is only what this device knows', (tester) async {
      await open(
        tester,
        before: () => timeline.threadPages[null] = ThreadPage(
          timeline.threadPages[null]!.threads,
          isStored: true,
          failure: AccountFailure.unreachable,
        ),
      );
      await openList(tester);
      expect(
        find.textContaining('These are the ones this device knows.'),
        findsOneWidget,
      );
      expect(row('Which hut?'), findsOneWidget);
      timeline.threadPages[null] = ThreadPage(const []);
      await app.tap(says('Try again'));
      expect(find.text('There are no threads here yet.'), findsOneWidget);
    }, variant: _mac);

    testWidgets('is reached by touch, from the details of the chat', (
      tester,
    ) async {
      await open(tester, size: phone);
      await app.tap(find.byType(AppTitlePill));
      final entry = find.text('Threads in this conversation');
      await tester.ensureVisible(entry);
      await app.tap(entry);
      await app.tap(row('Which hut?'));
      expect(bubble('Answer 29'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('by keys alone, and by a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      await openList(tester);
      expect(
        find.bySemanticsLabel(RegExp(r'Which hut\?[\s\S]*30 replies')),
        findsWidgets,
      );
      for (
        var i = 0;
        i < 6 && find.byType(ThreadsDialog).evaluate().isNotEmpty;
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused?.findAncestorWidgetOfExactType<AppPersonRow>() != null) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await app.settle();
        }
      }
      expect(view().wholeId, root.id);
      semantics.dispose();
    }, variant: _mac);

    for (final language in ['en', 'de']) {
      testWidgets('fits at 200 % on a small phone, $language', (tester) async {
        await open(
          tester,
          size: const Size(360, 640),
          textScale: 2,
          locale: Locale(language),
          unread: {'thread': 2},
          before: () => timeline.threadPages[null] = ThreadPage([
            ...timeline.threadPages[null]!.threads,
            for (final name in ['\u202eנועה' * 30, 'W' * 300, ' \u200b'])
              ThreadSummary(
                rootId: name,
                root: message(name, name: 'נועה' * 30, sender: mira),
                last: message(name),
                answers: 999999,
                people: [
                  for (var i = 0; i < 20; i++) Person('@p$i:example.org', name),
                ],
                hasMorePeople: true,
              ),
          ]),
        );
        content().read(threadsAskedProvider.notifier).ask('a');
        await app.settle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('\u202e'), findsNothing);
        expect(row('Which hut?'), findsOneWidget);
        await app.tap(row('Which hut?'));
        expect(tester.takeException(), isNull);
        timeline
          ..threadFailure = AccountFailure.unreachable
          ..reachThread(root.id, ThreadReach.stored);
        await app.settle();
        expect(tester.takeException(), isNull);
        expect(bubble('Answer'), findsWidgets);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }
  });

  group('says "in a thread"', () {
    testWidgets('at a hit of the search', (tester) async {
      await open(tester);
      account.search.hits = [
        SearchHit(
          chatId: 'a',
          messageId: answers[4].id,
          senderId: mira,
          senderName: 'Mira',
          time: answers[4].time,
          text: 'Answer 4',
          threadId: root.id,
        ),
      ];
      await tester.enterText(
        find.descendant(
          of: find.byType(AppSearchField),
          matching: find.byType(EditableText),
        ),
        'Answer',
      );
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      expect(find.byType(AppSearchHit), findsOneWidget);
      expect(
        plain(tester.widget<AppSearchHit>(find.byType(AppSearchHit)).sender)
            .trim(),
        'Mira, in a thread:',
      );
      await app.tap(find.byType(AppSearchHit));
      await app.settle();
      expect(view().wholeId, root.id);
      expect(bubble('Answer 4'), findsOneWidget);
    }, variant: _mac);

    testWidgets('in a notice only where its words are allowed', (tester) async {
      await open(tester);
      for (final (level, holds) in [
        (NoticeLevel.neutral, false),
        (NoticeLevel.full, true),
      ]) {
        content().read(noticeLevelProvider.notifier).set(level);
        account.tell('z', [message('Yes', threadId: root.id, sender: mira)]);
        await tester.pump(NoticeKeeper.pause);
        await app.settle();
        final words = [
          for (final w in app.notices.shown.values) '${w.title} ${w.text}',
        ];
        expect(words, hasLength(1));
        expect(
          words.single.contains('In a thread: \u2068Mira\u2069: Yes'),
          holds,
        );
        expect(words.single.contains('hread'), holds);
      }
    }, variant: _mac);
  });
}
