// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long a frame takes from the first start to the chats and back into the
// lock, by day and at night, and that none is drawn while nothing changes. By
// hand, alone on the computer, with the window in view:
//   cd app && flutter drive --profile -d macos \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/first_start_speed_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:app/src/app.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/layers/app_place.dart' show AppPlaceState;
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_account.dart';
import '../test/support/fake_browser.dart';
import '../test/support/fake_notices.dart';
import '../test/support/fake_system_files.dart';

const _passphrase = 'four invented test words';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final report = binding.reportData = <String, dynamic>{};

  Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));

  Future<List<FrameTiming>> during(Future<void> Function() work) async {
    final timings = <FrameTiming>[];
    // Frames report in batches, also those before and after.
    await wait(1200);
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    await work();
    await wait(1200);
    SchedulerBinding.instance.removeTimingsCallback(timings.addAll);
    return timings;
  }

  Map<String, Object> summary(List<FrameTiming> timings) {
    double ms(Duration d) => d.inMicroseconds / 1000;
    const budget = 1000 / 120;
    Map<String, double> parts(double Function(FrameTiming t) value) {
      final sorted = [for (final t in timings) value(t)]..sort();
      return {
        for (final (name, share) in [
          ('half', 0.5),
          ('99%', 0.99),
          ('most', 1.0),
        ])
          name: sorted[((sorted.length - 1) * share).round()],
      };
    }

    final late = [
      for (final (i, t) in timings.indexed)
        if (ms(t.buildDuration) > budget || ms(t.rasterDuration) > budget)
          '$i: ${ms(t.buildDuration)} + ${ms(t.rasterDuration)}',
    ];
    final time =
        timings.last.timestampInMicroseconds(FramePhase.vsyncStart) -
        timings.first.timestampInMicroseconds(FramePhase.vsyncStart);
    return {
      'frames': timings.length,
      'seconds': time / 1e6,
      'within 8.3 ms, %': 100 - 100 * late.length / timings.length,
      'interface': parts((t) => ms(t.buildDuration)),
      'raster': parts((t) => ms(t.rasterDuration)),
      'late': late,
    };
  }

  void write(String name, Object result) {
    report[name] = result;
    // For whoever looks at it.
    // ignore: avoid_print
    print('SPEED $name ${jsonEncode(result)}');
  }

  testWidgets('frames', (tester) async {
    for (final brightness in Brightness.values) {
      final folder = Directory.systemTemp.createTempSync('speed-');
      FakeAccount invented(AccountState state) => FakeAccount(
        state: state,
        chats: [
          for (var i = 0; i < 12; i++)
            chat('$i', name: 'Chat $i', last: message('A last word $i')),
        ],
      );
      final account = invented(AccountState.signedOut);
      var opened = 0;
      account.ownIdentity.status = const IdentityStatus(
        state: IdentityState.missing,
        backup: BackupState.missing,
      );
      File('${folder.path}/brightness').writeAsStringSync(brightness.name);
      final container = ProviderContainer(
        overrides: [
          environmentProvider.overrideWithValue(
            AppEnvironment(
              loadLibraries: () async {},
              openVault: (_) => testVault(Directory('${folder.path}/vault')),
              // A closed account is gone.
              openAccount: (_, _, _) async =>
                  opened++ == 0 ? account : invented(AccountState.online),
              brightnessFile: () async => File('${folder.path}/brightness'),
              browserGate: FakeBrowser(),
              notices: FakeNotices(),
              files: FakeSystemFiles(),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          key: UniqueKey(),
          container: container,
          child: const App(locale: Locale('en')),
        ),
      );
      await wait(2500);

      final still = await during(() => wait(5000));
      write('at rest, ${brightness.name}: frames', still.length);

      Future<void> press(String label) async {
        final button = find.widgetWithText(AppButton, label);
        for (var i = 0; button.evaluate().isEmpty && i < 100; i++) {
          await wait(50);
        }
        tester.widget<AppButton>(button.last).onPressed!();
        await wait(1500);
      }

      Future<void> type(String text) async {
        final field = tester.state<EditableTextState>(
          find.byType(EditableText).last,
        );
        for (var i = 1; i <= text.length; i++) {
          field.updateEditingValue(
            TextEditingValue(
              text: text.substring(0, i),
              selection: TextSelection.collapsed(offset: i),
            ),
          );
          await wait(16);
        }
      }

      final moving = await during(() async {
        await press('Get started');
        await type(_passphrase);
        await press('Continue');
        await type(_passphrase);
        await press('Continue');
        final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
        await press('I have written it down');
        // Hastily back and forth.
        for (var i = 0; i < 6; i++) {
          final back = find.bySemanticsLabel('Back');
          tester
              .widget<AppIconButton>(
                find.ancestor(
                  of: back.first,
                  matching: find.byType(AppIconButton),
                ),
              )
              .onPressed!();
          await wait(120);
          final on = find.widgetWithText(AppButton, 'I have written it down');
          tester.widget<AppButton>(on.last).onPressed!();
          await wait(180);
        }
        await wait(800);
        await type(key);
        await press('Finish');
        await wait(2500);
        await type('example.org');
        await press('Continue');
        await type('invented');
        await press('Sign in');
        account.state = AccountState.online;
        await wait(1500);
        await press('Later');
        await wait(3500);
      });
      write('first start, ${brightness.name}', summary(moving));

      final place = tester.state<AppPlaceState>(find.byType(AppPlace));
      final open = await during(() => wait(4000));
      write(
        'chats at rest, ${brightness.name}: frames, covered: '
        '${place.isCovered}',
        open.length,
      );

      final locking = await during(() async {
        await container.read(appControllerProvider.notifier).lock();
        await wait(2000);
        await type(_passphrase);
        await press('Unlock');
        await wait(3500);
      });
      write('lock and unlock, ${brightness.name}', summary(locking));
      await container.read(appControllerProvider.notifier).lock();
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      folder.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
