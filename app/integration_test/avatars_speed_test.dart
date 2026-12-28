// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long a frame takes, with drawing, while a list of 500 chats is scrolled:
// without pictures, with one of its own for each chat from the device, and with
// ones that come from a server meanwhile. By hand, alone on the computer, with
// the window in view:
//   cd app && flutter drive --profile -d macos \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/avatars_speed_test.dart
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/file_drops.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/fake_account.dart';
import '../test/support/fake_notices.dart';
import '../test/support/fake_system_files.dart';

const _seconds = int.fromEnvironment('SECONDS', defaultValue: 3);
const _rounds = int.fromEnvironment('ROUNDS', defaultValue: 1);
const _chats = 500;

/// Of [side] pixels, each another one, so that nothing is opened only once.
Future<Uint8List> _face(int i, int side) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (var y = 0; y < 16; y++) {
    for (var x = 0; x < 16; x++) {
      canvas.drawRect(
        Rect.fromLTWH(x * side / 16, y * side / 16, side / 16, side / 16),
        Paint()
          ..color = HSLColor.fromAHSL(
            1,
            (i * 79 + x * 37 + y * 53) % 360,
            0.6,
            0.5,
          ).toColor(),
      );
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

enum _Pictures { none, stored, fromServer }

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final report = binding.reportData = <String, dynamic>{};

  Future<void> show(
    WidgetTester tester,
    _Pictures kind,
    List<Uint8List> faces,
  ) async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final account = FakeAccount(
      chats: [
        for (var i = 0; i < _chats; i++)
          chat(
            'c$i',
            name: 'Chat $i',
            contactId: '@c$i:example.org',
            pictureId: kind == _Pictures.none ? null : 'p$i',
            unread: i % 7 == 0 ? 3 : 0,
            last: message('A few words of message $i'),
          ),
      ],
    );
    final place = kind == _Pictures.stored
        ? account.pictures.here
        : account.pictures.server;
    for (final (i, face) in faces.indexed) {
      place['p$i'] = face;
    }
    final container = ProviderContainer(
      overrides: [
        accountProvider.overrideWithValue(account),
        localStoreProvider.overrideWithValue(await LocalStore.open(database)),
        clockProvider.overrideWithValue(DateTime.now),
        deviceProfileProvider.overrideWithValue(const PersonalProfile()),
        waitingFilesProvider.overrideWithValue(WaitingFiles()),
        playerProvider.overrideWithValue(AppPlayer()),
        systemFilesProvider.overrideWithValue(FakeSystemFiles()),
        fileDropsProvider.overrideWithValue(FileDrops.silent()),
        systemNoticesProvider.overrideWithValue(FakeNotices()),
      ],
    );
    final focus = FocusNode();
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
                color: AppTheme.of(context).colors.pane,
                child: Overlay.wrap(
                  child: ActionScope(
                    registry: ActionRegistry(),
                    keymap: Keymap.defaults,
                    child: ChatList(searchFocus: focus),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  Future<Map<String, Object>> measure(ScrollPosition at, double speed) async {
    final timings = <ui.FrameTiming>[];
    // Frames report in batches, also those before and after.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    Duration? first, last;
    var way = 1.0;
    while (first == null ||
        last! - first! < const Duration(seconds: _seconds)) {
      SchedulerBinding.instance.scheduleFrameCallback((now) {
        first ??= now;
        if (last case final before?) {
          if (at.pixels >= at.maxScrollExtent - 1) way = -1;
          if (at.pixels <= at.minScrollExtent + 1) way = 1;
          at.jumpTo(
            (at.pixels + way * speed * (now - before).inMicroseconds / 1e6)
                .clamp(at.minScrollExtent, at.maxScrollExtent),
          );
        }
        last = now;
      });
      await SchedulerBinding.instance.endOfFrame;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.removeTimingsCallback(timings.addAll);
    double ms(Duration d) => d.inMicroseconds / 1000;
    Map<String, double> parts(Duration Function(ui.FrameTiming t) of) {
      final sorted = [for (final t in timings) ms(of(t))]..sort();
      return {
        for (final (name, share) in [('half', 0.5), ('99%', 0.99), ('most', 1)])
          name: sorted[((sorted.length - 1) * share).round()],
      };
    }

    double within(double budget) =>
        100 *
        timings
            .where(
              (t) =>
                  ms(t.buildDuration) <= budget &&
                  ms(t.rasterDuration) <= budget,
            )
            .length /
        timings.length;
    return {
      'frames': timings.length,
      'within 8.3 ms, %': within(1000 / 120),
      'within 16.7 ms, %': within(1000 / 60),
      'interface': parts((t) => t.buildDuration),
      'raster': parts((t) => t.rasterDuration),
    };
  }

  testWidgets('frames', (tester) async {
    final faces = [for (var i = 0; i < _chats; i++) await _face(i, 320)];
    // More rounds show how much of a difference is chance.
    for (var round = 1; round <= _rounds; round++) {
      for (final kind in _Pictures.values) {
        for (final speed in [2000.0, 8000.0]) {
          await show(tester, kind, faces);
          final at = tester
              .stateList<ScrollableState>(
                find.descendant(
                  of: find.byType(ChatList),
                  matching: find.byType(Scrollable),
                ),
              )
              .map((s) => s.position)
              .reduce((a, b) => a.maxScrollExtent > b.maxScrollExtent ? a : b);
          expect(tester.takeException(), isNull);
          expect(at.maxScrollExtent, greaterThan(10000));
          final result = await measure(at, speed);
          // Those that just came into sight.
          await Future<void>.delayed(const Duration(milliseconds: 500));
          final shown = tester
              .widgetList<AppAvatar>(find.byType(AppAvatar))
              .where((a) => a.picture != null)
              .length;
          expect(shown, kind == _Pictures.none ? 0 : greaterThan(5));
          final name = '${kind.name}, $speed px/s, round $round';
          report[name] = result;
          // For whoever looks at it.
          // ignore: avoid_print
          print('SPEED $name, $shown shown ${jsonEncode(result)}');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
