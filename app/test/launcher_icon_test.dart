// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/l10n/generated/app_localizations_de.dart';
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/home/launcher_icon_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/launcher_icon.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';

/// Stands for the runner of the system.
class _System {
  _System(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('app/icon'),
      (call) async {
        if (call.method == 'chosen') return shown;
        calls.add((call.arguments as Map).cast());
        await waiting?.future;
        if (breaks) throw PlatformException(code: 'no');
        if (!refuses) shown = calls.last['name']! as String;
        return !refuses;
      },
    );
  }

  String shown = 'main';
  bool refuses = false;
  bool breaks = false;
  Completer<void>? waiting;
  final calls = <Map<String, Object?>>[];
}

const _phones = [TargetPlatform.iOS, TargetPlatform.android];
const _computers = [TargetPlatform.macOS, TargetPlatform.windows];

void main() {
  Future<AppTester> open(
    WidgetTester tester, {
    Size size = desktop,
    double textScale = 1,
    void Function(AppTester app)? before,
  }) async {
    final app = await AppTester.create(tester);
    before?.call(app);
    await app.createVault();
    await app.start(size: size, textScale: textScale);
    await app.unlock();
    return app;
  }

  Future<void> openChoice(AppTester app) async {
    await app.run(AppAction.openAccount);
    await app.tap(
      find.descendant(
        of: find.byType(AccountDialog),
        matching: find.text('App icon'),
      ),
    );
  }

  Finder choice(String name) => find.descendant(
    of: find.byType(LauncherIconDialog),
    matching: find.text(name),
  );
  String chosen(AppTester app) =>
      app.container!.read(launcherIconProvider).value;
  File file(AppTester app) => File('${app.root.path}/icon');

  test('every icon has a name and a picture', () {
    for (final name in LauncherIcon.names) {
      expect(AppLocalizationsEn().appIconName(name), isNotEmpty);
      expect(AppLocalizationsDe().appIconName(name), isNotEmpty);
      expect(File(LauncherIcon.pictureOf(name)).existsSync(), isTrue);
    }
  });

  for (final platform in _phones) {
    testApp('the phone keeps the choice itself, ${platform.name}', (
      tester,
    ) async {
      final system = _System(tester);
      final app = await open(tester);
      await openChoice(app);
      await app.tap(choice('Awake'));
      expect(system.calls, [
        {'name': 'awake'},
      ]);
      expect(chosen(app), 'awake');
      expect(file(app).existsSync(), isFalse);
      // The one that is chosen asks for nothing.
      await app.tap(choice('Awake'));
      expect(system.calls, hasLength(1));
    }, platform: platform);

    testApp('after a restart it says which one, ${platform.name}', (
      tester,
    ) async {
      final system = _System(tester)..shown = 'awake';
      final app = await open(tester);
      expect(chosen(app), 'awake');
      expect(system.calls, isEmpty, reason: 'the system shows it already');
    }, platform: platform);
  }

  for (final platform in _computers) {
    testApp('a computer gets a picture in its own shape, ${platform.name}', (
      tester,
    ) async {
      final system = _System(tester);
      final app = await open(tester);
      await openChoice(app);
      await app.tap(choice('Awake'));
      await app.until(() => chosen(app) == 'awake');
      expect(file(app).readAsStringSync(), 'awake');
      final (side, opaque) = platform == TargetPlatform.macOS
          ? (512, 60)
          : (256, 20);
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(
          system.calls.single['picture']! as Uint8List,
        );
        final image = (await codec.getNextFrame()).image;
        expect((image.width, image.height), (side, side));
        final pixels = (await image.toByteData())!;
        int alpha(int x, int y) => pixels.getUint8(4 * (y * side + x) + 3);
        expect(alpha(0, 0), 0);
        expect(alpha(side ~/ 2, 2), 0, reason: 'a margin');
        expect(alpha(side ~/ 2, opaque), 255);
      });

      // The first one is in the program itself.
      await app.tap(choice('Asleep'));
      await app.until(() => chosen(app) == 'main');
      expect(system.calls.last, {'name': 'main'});
      expect(file(app).existsSync(), isFalse);
    }, platform: platform);

    testApp('and is told again after a restart, ${platform.name}', (
      tester,
    ) async {
      final system = _System(tester);
      final app = await open(
        tester,
        before: (app) => file(app).writeAsStringSync('awake\n'),
      );
      await app.until(() => chosen(app) == 'awake');
      expect(system.shown, 'awake');
      expect(system.calls.single['picture'], isA<Uint8List>());
    }, platform: platform);
  }

  testApp('a word that is no icon changes nothing', (tester) async {
    final system = _System(tester);
    final app = await open(
      tester,
      before: (app) => file(app).writeAsStringSync('../else'),
    );
    expect(chosen(app), 'main');
    expect(system.calls, isEmpty);
  }, platform: TargetPlatform.macOS);

  for (final breaks in [false, true]) {
    testApp('a system that refuses keeps the one before'
        '${breaks ? ', also with an error' : ''}', (tester) async {
      final system = _System(tester)
        ..refuses = true
        ..breaks = breaks;
      final app = await open(tester);
      await openChoice(app);
      await app.tap(choice('Awake'));
      const said =
          'The system did not take the new icon. The one before stays.';
      expect(find.text(said), findsOneWidget);
      expect(chosen(app), 'main');
      system
        ..refuses = false
        ..breaks = false;
      await app.tap(choice('Awake'));
      expect(find.text(said), findsNothing);
      expect(chosen(app), 'awake');
    }, platform: TargetPlatform.iOS);
  }

  testApp('while the system asks, a second press does nothing', (tester) async {
    final system = _System(tester)..waiting = Completer();
    final app = await open(tester);
    await openChoice(app);
    await app.tap(choice('Awake'));
    await app.tap(choice('Awake'));
    expect(chosen(app), 'main', reason: 'not before the system has done it');
    system.waiting!.complete();
    await app.until(() => chosen(app) == 'awake');
    expect(system.calls, hasLength(1));
  }, platform: TargetPlatform.iOS);

  testApp('erasing everything brings back the first one', (tester) async {
    final system = _System(tester)..shown = 'awake';
    final app = await AppTester.create(tester);
    await app.createVault();
    await app.start();
    await app.until(() => chosen(app) == 'awake');
    unawaited(app.controller!.erase());
    await app.until(() => app.phase is FirstStart && chosen(app) == 'main');
    expect(system.shown, 'main');
  }, platform: TargetPlatform.iOS);

  testApp('an icon that this version no longer has can be left', (
    tester,
  ) async {
    final system = _System(tester)..shown = 'former';
    final app = await open(tester);
    expect(chosen(app), 'main');
    expect(system.calls, isEmpty, reason: 'nobody has asked for a change');
    await openChoice(app);
    await app.tap(choice('Asleep'));
    expect(system.shown, 'main');
    await app.tap(choice('Asleep'));
    expect(system.calls, hasLength(1));
  }, platform: TargetPlatform.iOS);

  testApp('erasing takes the file along, also if the system had refused', (
    tester,
  ) async {
    final system = _System(tester)..refuses = true;
    final app = await AppTester.create(tester);
    file(app).writeAsStringSync('awake');
    await app.createVault();
    await app.start();
    await app.until(() => system.calls.isNotEmpty);
    expect(chosen(app), 'main');
    unawaited(app.controller!.erase());
    await app.until(() => app.phase is FirstStart && !file(app).existsSync());
  }, platform: TargetPlatform.macOS);

  testApp('erasing holds against a start that is still showing the icon', (
    tester,
  ) async {
    final system = _System(tester)..waiting = Completer();
    final app = await AppTester.create(tester);
    file(app).writeAsStringSync('awake');
    await app.createVault();
    await app.start();
    await app.until(() => system.calls.isNotEmpty);
    unawaited(app.controller!.erase());
    await app.until(() => app.phase is FirstStart);
    system.waiting!.complete();
    await app.until(() => !file(app).existsSync());
    expect(system.shown, 'main');
    expect(chosen(app), 'main');
  }, platform: TargetPlatform.macOS);

  testApp('it is not offered where it cannot work', (tester) async {
    final system = _System(tester);
    final app = await open(tester);
    await app.run(AppAction.openAccount);
    expect(find.byType(LauncherIconRow), findsOneWidget);
    expect(find.text('App icon'), findsNothing);
    expect(system.calls, isEmpty);
  }, platform: TargetPlatform.linux);

  testApp('it fits on a small phone with large text', (tester) async {
    _System(tester);
    final app = await open(tester, size: const Size(360, 780), textScale: 2);
    await openChoice(app);
    await app.tap(choice('Awake'));
    expect(chosen(app), 'awake');
    expect(tester.takeException(), isNull);
  }, platform: TargetPlatform.android);
}
