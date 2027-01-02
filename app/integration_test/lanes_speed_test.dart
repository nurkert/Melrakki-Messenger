// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long a frame takes in a conversation with 10,000 messages, with lanes and
// without, and in one with a person who is reached in several ways. By hand,
// alone on the computer, with the window in view:
//   cd app && flutter drive --profile -d macos \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/lanes_speed_test.dart
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/file_drops.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/fake_account.dart';
import '../test/support/fake_mail.dart';
import '../test/support/fake_system_files.dart';
import '../test/support/person_mail.dart'
    show at, lenaHere, lenaMail, lenaTalk, lenaThere, lenaWrote, throughSignal;

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
);
const _seconds = int.fromEnvironment('SECONDS', defaultValue: 8);

/// So many invented messages, of which most stand in one of [threads] that run
/// at the same time. The newest first.
List<Message> _talk(int count, {required int threads}) {
  final random = math.Random(3);
  // Until now, so that the last threads still go on.
  final start = DateTime.now().subtract(Duration(minutes: 8 * count));
  final roots = <String>[];
  final all = <Message>[];
  for (var i = 0; i < count; i++) {
    final inThread = roots.isNotEmpty && random.nextInt(3) > 0;
    final said = message(
      [
        for (var w = 1 + random.nextInt(30); w > 0; w--)
          'word' * (1 + random.nextInt(2)),
      ].join(' '),
      sender: [anna, ben, mira][random.nextInt(3)],
      time: start.add(Duration(minutes: 8 * i)),
      threadId: inThread ? roots[random.nextInt(roots.length)] : null,
    );
    if (!inThread && threads > 0) {
      roots.add(said.id);
      if (roots.length > threads) roots.removeAt(0);
    }
    all.add(said);
  }
  return all.reversed.toList();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final report = binding.reportData = <String, dynamic>{};

  /// The conversation [id] of [account].
  Future<ProviderContainer> showChat(
    WidgetTester tester,
    FakeAccount account,
    String id, {
    FakeMailDesk? desk,
  }) async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final container = ProviderContainer(
      overrides: [
        accountProvider.overrideWithValue(account),
        mailDeskProvider.overrideWithValue(desk),
        localStoreProvider.overrideWithValue(await LocalStore.open(database)),
        clockProvider.overrideWithValue(DateTime.now),
        deviceProfileProvider.overrideWithValue(const PersonalProfile()),
        waitingFilesProvider.overrideWithValue(WaitingFiles()),
        playerProvider.overrideWithValue(AppPlayer()),
        systemFilesProvider.overrideWithValue(FakeSystemFiles()),
        fileDropsProvider.overrideWithValue(FileDrops.silent()),
      ],
    );
    container.read(openChatProvider.notifier).open(id);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: UniqueKey(),
        container: container,
        child: WidgetsApp(
          color: AppColors.light.accent,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          debugShowCheckedModeBanner: false,
          builder: (_, _) => AppTheme(
            child: Builder(
              builder: (context) => ColoredBox(
                color: AppTheme.of(context).colors.window,
                child: Overlay.wrap(
                  child: ActionScope(
                    registry: ActionRegistry(),
                    keymap: Keymap.defaults,
                    child: ConversationView(chatId: id),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    return container;
  }

  /// With [hides] only the main lane is shown.
  Future<FakeTimeline> show(
    WidgetTester tester,
    List<Message> talk, {
    bool hides = false,
  }) async {
    final timeline = FakeTimeline(talk)..rights = _rights;
    final account = FakeAccount(
      chats: [
        chat('a', name: 'Hut in January', people: ['Ben'], isDirect: false),
      ],
    )..timelines['a'] = timeline;
    final container = await showChat(tester, account, 'a');
    if (hides) {
      final lanes = container.read(lanesProvider('a').notifier);
      lanes.showOnly(container.read(lanesProvider('a')).tabs.first);
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return timeline;
  }

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(AppTimelineView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  /// Calls [step] in every frame with the seconds since the last one.
  Future<Map<String, Object>> measure(
    void Function(double seconds) step,
  ) async {
    final timings = <FrameTiming>[];
    final lanes = <double>[];
    // Frames report in batches, also those before and after.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    final clock = RenderLaneField.clock = Stopwatch();
    Duration? first, last;
    while (first == null ||
        last! - first! < const Duration(seconds: _seconds)) {
      SchedulerBinding.instance.scheduleFrameCallback((now) {
        first ??= now;
        if (last != null) step((now - last!).inMicroseconds / 1e6);
        last = now;
      });
      await SchedulerBinding.instance.endOfFrame;
      lanes.add(clock.elapsedMicroseconds / 1000);
      clock.reset();
    }
    RenderLaneField.clock = null;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.removeTimingsCallback(timings.addAll);
    double ms(Duration d) => d.inMicroseconds / 1000;
    final slow = {
      for (final (i, ms) in lanes.indexed)
        if (ms > 1) '$i': ms,
    };
    List<double> of(double Function(FrameTiming t) value) =>
        [for (final t in timings) value(t)]..sort();
    Map<String, double> parts(List<double> sorted) => {
      // A message in every twelfth frame: half of those take longer than 96 %.
      for (final (name, share) in [
        ('half', 0.5),
        ('96%', 0.96),
        ('99%', 0.99),
        ('most', 1.0),
      ])
        name: sorted[((sorted.length - 1) * share).round()],
    };
    const budget = 1000 / 120;
    final late = timings
        .where(
          (t) => ms(t.buildDuration) > budget || ms(t.rasterDuration) > budget,
        )
        .length;
    final starts = of(
      (t) => t.timestampInMicroseconds(FramePhase.vsyncStart) / 1000,
    );
    return {
      'frames': timings.length,
      'perSecond': timings.length * 1000 / (starts.last - starts.first),
      'within 8.3 ms, %': 100 - 100 * late / timings.length,
      'interface': parts(of((t) => ms(t.buildDuration))),
      'raster': parts(of((t) => ms(t.rasterDuration))),
      'lanes': parts(lanes..sort()),
      'lanes over 1 ms, by frame': slow,
    };
  }

  void write(String name, Map<String, Object> result) {
    report[name] = result;
    // For whoever looks at it.
    // ignore: avoid_print
    print('SPEED $name ${jsonEncode(result)}');
  }

  /// Up and down through all of it.
  void Function(double) scrolling(ScrollPosition at, double speed) {
    var way = 1.0;
    return (seconds) {
      if (at.pixels >= at.maxScrollExtent - 1) way = -1;
      if (at.pixels <= at.minScrollExtent + 1) way = 1;
      at.jumpTo(
        (at.pixels + way * speed * seconds).clamp(
          at.minScrollExtent,
          at.maxScrollExtent,
        ),
      );
    };
  }

  testWidgets('frames', (tester) async {
    for (final (name, threads, hides) in [
      ('no threads', 0, false),
      ('five threads at a time', 5, false),
      ('five threads at a time, all hidden', 5, true),
      ('300 threads at a time', 300, false),
    ]) {
      final timeline = await show(
        tester,
        _talk(10000, threads: threads),
        hides: hides,
      );
      final at = position(tester);
      write('scrolling, $name', await measure(scrolling(at, 3000)));
      if (threads == 300) continue;
      at.jumpTo(at.minScrollExtent + 2000);
      var wait = 0.0;
      final roots = {
        for (final m in timeline.state.messages.take(50)) ?m.threadId,
      }.toList();
      write(
        'ten new messages a second, $name',
        await measure((seconds) {
          if ((wait += seconds) < 0.1) return;
          wait = 0;
          final threadId = roots.isEmpty
              ? null
              : roots[timeline.state.messages.length % roots.length];
          timeline.receive(
            message('new words that arrive', threadId: threadId),
          );
          // Nobody reads what is hidden.
          if (hides && threadId != null) {
            final unread = timeline.state.unreadOf;
            timeline.unreadOf = {
              ...unread,
              threadId: (unread[threadId] ?? 0) + 1,
            };
          }
        }),
      );
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  /// As many messages in one way as in two, and mails as a third one.
  testWidgets('ways to a person', (tester) async {
    for (final (name, ways, mails) in [
      ('one way', 1, 0),
      ('two ways', 2, 0),
      ('two ways and mail', 2, 2000),
    ]) {
      const count = 10000;
      List<Message> said(String who, int way) => [
        for (var i = count - 1; i >= 0; i--)
          if (i % ways == way)
            message(
              'word ' * (1 + i * 7 % 30),
              sender: i % 3 == 0 ? anna : who,
              time: at(i),
            ),
      ];
      final account = FakeAccount(
        chats: [
          chat(
            'signal',
            name: 'Lena',
            people: ['Lena'],
            contactId: lenaThere,
            bridge: throughSignal(),
          ),
          if (ways > 1)
            chat('matrix', name: 'Lena', people: ['Lena'], contactId: lenaHere),
        ],
        messages: {
          'signal': said(lenaThere, 0),
          if (ways > 1) 'matrix': said(lenaHere, 1),
        },
      );
      final talk = FakeMailTalk(
        lenaTalk,
        lenaMail,
        mails: [for (var i = mails; i > 0; i--) lenaWrote(i * 5)],
      );
      final desk = FakeMailDesk(talks: [if (mails > 0) talk]);
      if (ways > 1) {
        await account.joins.join([
          lenaThere,
          lenaHere,
          if (mails > 0) mailContact(lenaMail),
        ]);
      }
      await showChat(tester, account, 'signal', desk: desk);
      write(
        'scrolling, $name',
        await measure(scrolling(position(tester), 3000)),
      );
      position(tester).jumpTo(position(tester).minScrollExtent);
      var wait = 0.0;
      var minute = count;
      Future<Map<String, Object>> coming(void Function() comes) =>
          measure((seconds) {
            if ((wait += seconds) < 0.1) return;
            wait = 0;
            minute++;
            comes();
          });
      write(
        'ten new messages a second, $name',
        await coming(
          () => account.timelines['signal']!.receive(
            message('new words', sender: lenaThere, time: at(minute)),
          ),
        ),
      );
      if (mails == 0) continue;
      write(
        'ten new mails a second, $name',
        await coming(() => desk.arrive(talk, lenaWrote(minute))),
      );
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
