// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long a frame takes from the first start to the chats, and in the lock, by
// day and at night, and how many are drawn while nothing changes. By hand, alone
// on the computer, with the window in view:
//   cd app && flutter run --profile -d macos \
//     --target=integration_test/first_start_speed.dart \
//     --dart-define=NIGHT=true --dart-define=PART=start    (or lock)
//
// Not a test for `flutter drive`: the binding of a test on a device asks for a
// frame after every frame, so nothing would ever be still. Each part is short,
// because macOS slows down a window that nobody uses.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/src/app.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/layers/app_place.dart' show AppPlaceState;
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' show find;

import '../test/support/fake_account.dart';
import '../test/support/fake_browser.dart';
import '../test/support/fake_notices.dart';
import '../test/support/fake_system_files.dart';

const _passphrase = 'four invented test words';
const _isNight = bool.fromEnvironment('NIGHT');
const _part = String.fromEnvironment('PART', defaultValue: 'start');

Future<void> _wait(int ms) => Future.delayed(Duration(milliseconds: ms));

FakeAccount _invented(AccountState state) => FakeAccount(
  state: state,
  chats: [
    for (var i = 0; i < 12; i++)
      chat('$i', name: 'Chat $i', last: message('A last word $i')),
  ],
);

final _timings = <FrameTiming>[];

/// Frames report in batches, so what is shown before and after has to be away.
Future<List<FrameTiming>> _during(Future<void> Function() work) async {
  await _wait(1300);
  _timings.clear();
  await work();
  await _wait(1300);
  return [..._timings];
}

void _write(String name, Object result) =>
    debugPrint('SPEED $name, night: $_isNight ${jsonEncode(result)}');

Map<String, Object> _summary(List<FrameTiming> timings) {
  double ms(Duration d) => d.inMicroseconds / 1000;
  const budget = 1000 / 120;
  Map<String, double> parts(double Function(FrameTiming t) value) {
    final sorted = [for (final t in timings) value(t)]..sort();
    return {
      for (final (name, share) in [('half', 0.5), ('99%', 0.99), ('most', 1.0)])
        name: sorted[((sorted.length - 1) * share).round()],
    };
  }

  final late = [
    for (final (i, t) in timings.indexed)
      if (ms(t.buildDuration) > budget || ms(t.rasterDuration) > budget)
        '$i: ${ms(t.buildDuration)} + ${ms(t.rasterDuration)}',
  ];
  return {
    'frames': timings.length,
    'within 8.3 ms, %': 100 - 100 * late.length / timings.length,
    'interface': parts((t) => ms(t.buildDuration)),
    'raster': parts((t) => ms(t.rasterDuration)),
    'late': late,
  };
}

Future<void> _press(String label) async {
  final button = find.widgetWithText(AppButton, label);
  for (var i = 0; button.evaluate().isEmpty && i < 100; i++) {
    await _wait(50);
  }
  (button.evaluate().last.widget as AppButton).onPressed!();
  await _wait(1300);
}

Future<void> _back() async {
  final corner = find.byWidgetPredicate(
    (w) => w is AppIconButton && w.label == 'Back',
  );
  (corner.evaluate().first.widget as AppIconButton).onPressed!();
}

Future<void> _type(String text) async {
  final field =
      (find.byType(EditableText).evaluate().last as StatefulElement).state
          as EditableTextState;
  for (var i = 1; i <= text.length; i++) {
    field.updateEditingValue(
      TextEditingValue(
        text: text.substring(0, i),
        selection: TextSelection.collapsed(offset: i),
      ),
    );
    await _wait(16);
  }
}

AppPlaceState get _place =>
    (find.byType(AppPlace).evaluate().single as StatefulElement).state
        as AppPlaceState;

Future<void> main() async {
  final folder = Directory.systemTemp.createTempSync('speed-');
  try {
    await _run(folder);
  } on Object catch (error, trace) {
    debugPrint('SPEED failed: $error\n$trace');
  }
  folder.deleteSync(recursive: true);
  exit(0);
}

Future<void> _run(Directory folder) async {
  WidgetsFlutterBinding.ensureInitialized();
  SchedulerBinding.instance.addTimingsCallback(_timings.addAll);
  final vaultFolder = Directory('${folder.path}/vault');
  final account = _invented(AccountState.signedOut);
  account.ownIdentity.status = const IdentityStatus(
    state: IdentityState.missing,
    backup: BackupState.missing,
  );
  if (_part == 'lock') {
    final vault = await testVault(vaultFolder);
    final key = vault.newRecoveryKey();
    final session = await vault.create(
      recoveryKey: key.confirm(key.text)!,
      passphrase: _passphrase,
      deviceSlot: false,
      fill: LocalStore.open,
    );
    await session.lock();
    await vault.release();
  }
  File('${folder.path}/brightness')
      .writeAsStringSync(_isNight ? 'dark' : 'light');
  final container = ProviderContainer(
    overrides: [
      environmentProvider.overrideWithValue(
        AppEnvironment(
          loadLibraries: () async {},
          openVault: (_) => testVault(vaultFolder),
          openAccount: (_, _, _) async => _part == 'start'
              ? account
              // A closed account is gone.
              : _invented(AccountState.online),
          brightnessFile: () async => File('${folder.path}/brightness'),
          launcherIconFile: () async => File('${folder.path}/icon'),
          browserGate: FakeBrowser(),
          notices: FakeNotices(),
          files: FakeSystemFiles(),
        ),
      ),
    ],
  );
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const App(locale: Locale('en')),
    ),
  );
  await _wait(3000);
  await (_part == 'lock' ? _lock(container) : _start(account));
}

Future<void> _start(FakeAccount account) async {
  _write(
    'first page at rest, frames',
    (await _during(() => _wait(4000))).length,
  );
  final moving = await _during(() async {
    await _press('Get started');
    await _press('Protect now');
    await _type(_passphrase);
    await _press('Continue');
    await _type(_passphrase);
    await _press('Continue');
    final key =
        (find.byType(AppKeySheet).evaluate().last.widget as AppKeySheet).text;
    // Hastily back and forth.
    for (var i = 0; i < 6; i++) {
      unawaited(_press('I have kept it'));
      await _wait(140);
      await _back();
      await _wait(180);
    }
    await _wait(600);
    await _press('I have kept it');
    await _type(key);
    await _press('Finish');
    await _press('I have one');
    account.state = AccountState.online;
    await _wait(1300);
    await _press('Later');
    await _wait(1500);
  });
  _write('first start', _summary(moving));
  final still = await _during(() => _wait(3000));
  _write('chats at rest, covered: ${_place.isCovered}, frames', still.length);
}

Future<void> _lock(ProviderContainer container) async {
  final moving = await _during(() async {
    for (var i = 0; i < 3; i++) {
      await _type(_passphrase);
      await _press('Unlock');
      await _wait(800);
      await container.read(appControllerProvider.notifier).lock();
      await _wait(1500);
    }
  });
  _write('lock and unlock three times', _summary(moving));
}
