// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What closing the window does on a real desktop, and the notices that come
// without it, with an invented account. On Linux a real service shows them.
// Run by tool/test_notices.sh.
import 'dart:io';

import 'package:app/src/app.dart';
import 'package:app/src/brand.g.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app/src/window/window_channel.dart';
import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_account.dart';

Future<String> _run(String program, List<String> arguments) async {
  final result = await Process.run(program, arguments);
  return '${result.stdout}'.trim();
}

/// What the service for notices has on the screen.
Future<int> _shown() async =>
    int.parse(await _run('dunstctl', ['count', 'displayed']));

Future<bool> _hasWindow() async =>
    (await _run('wmctrl', ['-l'])).contains(Brand.name);

void main() {
  // Every frame is drawn, as for people who use the app, or nobody would notice
  // a window that comes back empty.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  late Directory root;
  late ProviderContainer container;
  late FakeAccount account;
  setUp(() => root = Directory.systemTemp.createTempSync('notices-'));
  tearDown(() => root.deleteSync(recursive: true));

  AppLifecycleState? life() => WidgetsBinding.instance.lifecycleState;

  /// A closed window draws no frames, so this waits without any.
  Future<void> until(
    WidgetTester tester,
    String what,
    Future<bool> Function() condition,
  ) async {
    // If the app is gone, this was the last it waited for.
    debugPrint('CASE $what');
    final clock = Stopwatch()..start();
    while (!await condition()) {
      if (clock.elapsed.inSeconds > 30) fail('waited too long: $what');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (life() != AppLifecycleState.hidden) await tester.pump();
    }
  }

  /// The window that came back shows the app, not its old picture.
  Future<void> draws(WidgetTester tester) async {
    var isDrawn = false;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => isDrawn = true)
      ..scheduleFrame();
    final clock = Stopwatch()..start();
    while (!isDrawn) {
      if (clock.elapsed.inSeconds > 30) fail('the window draws nothing');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(WidgetTester tester) async {
    final keys = TestDeviceKeys();
    Future<Vault> vault() =>
        testVault(Directory('${root.path}/vault'), openKeys: keys);
    final first = await vault();
    final session = await first.createWithoutProtection(
      shown: KeyPlace.system,
      fill: (main) => ProfileStore.write(main, const PersonalProfile()),
    );
    await session.close();
    await first.release();
    account = FakeAccount(
      chats: [
        chat('a', name: 'Ben', contactId: ben, last: message('Hi')),
        chat('b', name: 'Mira', last: message('Hello')),
      ],
    );
    container = ProviderContainer(
      overrides: [
        environmentProvider.overrideWithValue(
          AppEnvironment(
            loadLibraries: () async {},
            startRecord: () async => StartRecord(root),
            tryPart: (_, _) async {},
            openVault: (_) => vault(),
            openAccount: (_, _, _) async => account,
            brightnessFile: () async => File('${root.path}/brightness'),
            launcherIconFile: () async => File('${root.path}/icon'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const App(locale: Locale('en')),
      ),
    );
    await until(
      tester,
      'the chats',
      () async => container.read(appControllerProvider) is Unlocked,
    );
  }

  String? openChat() => (container.read(appControllerProvider) as Unlocked)
      .content
      .read(openChatProvider);

  testWidgets(
    'on Linux a closed window leaves the notices, which bring it back',
    skip: !Platform.isLinux,
    (tester) async {
      await start(tester);
      await until(tester, 'the window', _hasWindow);
      // Before the service has answered, closing ends the app.
      await until(
        tester,
        'the service',
        () async => (container.read(appControllerProvider) as Unlocked).content
            .read(noticeCenterProvider)!
            .isHeard,
      );

      // The way of the desktop, as with the button or Alt and F4.
      await _run('wmctrl', ['-c', Brand.name]);
      await until(tester, 'closing', () async => !await _hasWindow());
      await until(
        tester,
        'no more frames',
        () async => life() == AppLifecycleState.hidden,
      );
      await until(tester, 'the explanation', () async => await _shown() == 1);
      await _run('dunstctl', ['close-all']);

      account.tell('a', [message('Are you there?')]);
      await until(tester, 'a notice', () async => await _shown() == 1);
      // Read on another device.
      account.tell('a', const []);
      await until(tester, 'its end', () async => await _shown() == 0);

      account.tell('b', [message('Lunch?')]);
      await until(tester, 'the next notice', () async => await _shown() == 1);
      await _run('dunstctl', ['action']);
      await until(tester, 'the window again', _hasWindow);
      await until(tester, 'the chat', () async => openChat() == 'b');
      await until(
        tester,
        'the window in front',
        () async =>
            await _run('xdotool', ['getactivewindow', 'getwindowname']) ==
            Brand.name,
      );
      expect(await _shown(), 0);
      await draws(tester);

      // Starting the app again brings it back too, and there is only one.
      await _run('wmctrl', ['-c', Brand.name]);
      await until(tester, 'closing', () async => !await _hasWindow());
      final second = await Process.run(Platform.resolvedExecutable, const []);
      expect(second.exitCode, 0);
      await until(tester, 'the window of the first', _hasWindow);
      await until(
        tester,
        'its frames',
        () async => life() == AppLifecycleState.resumed,
      );
      await draws(tester);

      // What shows the notices ends, and another one comes.
      await _run('wmctrl', ['-c', Brand.name]);
      await until(tester, 'closing', () async => !await _hasWindow());
      await _run('pkill', ['-x', 'dunst']);
      await until(
        tester,
        'its end',
        () async => (await _run('pgrep', ['-x', 'dunst'])).isEmpty,
      );
      await Process.start('dunst', const [], mode: ProcessStartMode.detached);
      await until(
        tester,
        'the next one',
        () async =>
            (await Process.run('dunstctl', ['count', 'displayed'])).exitCode ==
            0,
      );
      // The app has to hear of it first, so this asks until one comes.
      var count = 0;
      await until(tester, 'a notice of the next one', () async {
        account.tell('a', [message('Number ${count++}')]);
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        return await _shown() == 1;
      });
      await WindowChannel.present();
      await until(tester, 'the window', _hasWindow);
    },
  );

  test('on Linux the X server says how long nobody was there', () async {
    final idle = SystemIdle.ofThisSystem()!;
    addTearDown(idle.close);
    Future<void> reach(bool Function(Duration time) condition) async {
      final clock = Stopwatch()..start();
      while (!condition(idle.read()!)) {
        if (clock.elapsed.inSeconds > 30) fail('waited too long');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    await reach((time) => time > const Duration(seconds: 2));
    await _run('xdotool', ['mousemove_relative', '5', '5']);
    await reach((time) => time < const Duration(seconds: 2));
  }, skip: !Platform.isLinux);

  testWidgets('on a Mac the app goes on in the Dock', skip: !Platform.isMacOS, (
    tester,
  ) async {
    await start(tester);
    const window = MethodChannel('app/window');
    Future<bool> isOpen() async =>
        (await window.invokeMapMethod<String, Object?>('state'))!['open']!
            as bool;
    for (var i = 0; i < 2; i++) {
      expect(await isOpen(), isTrue);
      await window.invokeMethod<void>('close');
      await until(
        tester,
        'closing',
        () async => !await isOpen() && life() == AppLifecycleState.hidden,
      );
      expect(container.read(appControllerProvider), isA<Unlocked>());
      await WindowChannel.present();
      await until(
        tester,
        'the window',
        () async => await isOpen() && life() != AppLifecycleState.hidden,
      );
      await tester.pump();
    }
  });
}
