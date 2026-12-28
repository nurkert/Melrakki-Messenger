// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/app_tester.dart';
import '../test/support/fake_account.dart';

/// What the northern lights below the list cost: how many frames they ask for,
/// and how long one takes until its commands are written, not the drawing
/// itself. Run it alone: flutter test benchmark/lights_test.dart
void main() {
  testWidgets('the lights below a full list', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        for (var i = 0; i < 200; i++)
          chat('c$i', name: 'Chat $i', last: message('A few words $i')),
      ],
    );
    app.power.value = false;
    await app.start(size: const Size(390, 844));
    await app.unlock();

    Future<(int, List<int>)> pass(Duration time) async {
      const step = Duration(microseconds: 16667);
      final times = <int>[];
      final watch = Stopwatch();
      for (var at = Duration.zero; at < time; at += step) {
        // Without a frame the binding only moves the clock.
        await tester.pump(null);
        await tester.binding.delayed(step);
        if (!tester.binding.hasScheduledFrame) continue;
        watch
          ..reset()
          ..start();
        await tester.pump();
        times.add(watch.elapsedMicroseconds);
      }
      times.sort();
      return (times.length, times);
    }

    await tester.tapAt(const Offset(2, 400));
    await pass(const Duration(seconds: 2));
    final (moving, times) = await pass(const Duration(seconds: 20));
    // ignore: avoid_print
    print(
      'moving: ${moving / 20} frames a second, '
      'half of them within ${times[times.length ~/ 2]} us, '
      '95 of 100 within ${times[times.length * 95 ~/ 100]} us',
    );
    await pass(AppDurations.rest);
    final (resting, _) = await pass(const Duration(seconds: 60));
    // ignore: avoid_print
    print('at rest: $resting frames in a minute');
    expect(resting, 0);
    await app.settle();
  });
}
