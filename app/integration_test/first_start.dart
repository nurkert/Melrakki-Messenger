// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The first start on a real system with nothing replaced: the vault, the key
// store and the libraries are those of the app. From the first page through
// passphrase and key to the sign-in. Started a second time, it finds what the
// first one left, opens it in both ways and erases it.
//
// On an iPhone it stands in the place of the real app. So its files and keys
// have names of their own, see StorageNames, it does nothing unless it is told
// which part it is, and a last start takes away all that it has left.
//
// A program of its own, so that it can be a release build like the one that
// people get, where no computer can drive a test from outside. What it says
// lies in a file, see tool/check_device.sh.
import 'dart:ffi';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:app/src/app.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/data_directory.dart';
import 'package:app/src/start/device_check.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
// To ask the system itself, see _told.
// ignore: depend_on_referenced_packages
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, mapEquals;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// Of the vault, to put something under the names of the real app in a simulator.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

const _passphrase = 'invented words for a test';

/// On the first page of the sign-in, which asks no server for anything yet.
const _signIn = 'I have one';
const _endedByItself = 'ended unexpectedly last time';

/// Where the computer can read it. On Android only the external one.
Future<Directory> _folder() async =>
    (Platform.isAndroid ? await getExternalStorageDirectory() : null) ??
    await getApplicationDocumentsDirectory();

/// What the computer has told this start. Dart says on iOS that there is
/// nothing, whatever there is.
String? _told(String name) {
  if (!Platform.isIOS) return Platform.environment[name];
  final ask = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('getenv');
  return using((arena) {
    final answer = ask(name.toNativeUtf8(allocator: arena));
    return answer == nullptr ? null : answer.toDartString();
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  // Declared at once: what waits before it can come too late, and then a
  // program without a test would end well.
  testWidgets('first start', (tester) async {
    if (!StorageNames.areForCheck) {
      fail('built without names of its own, it could touch the real vault');
    }
    final folder = await _folder();
    final said = File('${folder.path}/check.txt');
    final key = File('${folder.path}/check-key');
    void say(String line) =>
        said.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    final part = _told('CHECK_PART');
    if (Platform.isIOS && part == null) {
      // Somebody has opened it by hand.
      await tester.pumpWidget(const _InstallAgain());
      await tester.pump(const Duration(minutes: 5));
      return;
    }
    final other = switch (part) {
      'plant' => () async {
        await _plant();
        say('planted');
      },
      // Says something only if it failed: nothing may be left.
      'clean' => () => _clean(folder),
      'compare' => () async => say(
        await _isPlantUntouched() ? 'untouched' : 'failed: touched',
      ),
      _ => null,
    };
    if (other != null) {
      try {
        return await other();
      } catch (error, stack) {
        say('failed: $error\n$stack');
        rethrow;
      }
    }
    final isFirst = part == null ? !key.existsSync() : part == 'first';
    if (isFirst && said.existsSync()) said.deleteSync();
    say(isFirst ? 'begun' : 'begun again');
    final at = _At(tester, folder, say);
    try {
      // This program erases the vault at the end.
      if (isFirst && (await vaultDirectory()).existsSync()) {
        throw StateError('there is a vault already, and it stays as it is');
      }
      say('tries each part');
      say(await _measure());
      isFirst ? await _first(at, key) : await _second(at, key);
      await at.picture(isFirst ? 'check-1' : 'check-2');
      say(isFirst ? 'first start passed' : 'second start passed');
    } catch (error, stack) {
      say('failed: $error\n$stack');
      await at.picture('check-failed').onError((_, _) {});
      rethrow;
    }
    if (!isFirst) return;
    // Until it is ended from outside, in front of the person.
    await tester.pump(const Duration(minutes: 5));
  }, timeout: const Timeout(Duration(minutes: 8)));
}

class _InstallAgain extends StatelessWidget {
  const _InstallAgain();

  @override
  Widget build(BuildContext context) => const Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Text(
          'This program only checks the device. Install the app again: it '
          'finds everything as it was.',
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
}

const _prompt = BiometricPromptText(title: '', subtitle: '', cancel: '');

/// Takes away what the parts before have left, wherever they were ended.
Future<void> _clean(Directory folder) async {
  final directory = await vaultDirectory();
  final vault = await platformVault(directory, _prompt);
  await vault.isCreated();
  await vault.erase();
  const keys = PluginKeyStore(_prompt);
  await keys.deleteAll();
  expect(await keys.names(), isEmpty);
  // Never that of the app, whatever the build says.
  expect(directory.parent.path, endsWith('.check'));
  if (directory.parent.existsSync()) {
    directory.parent.deleteSync(recursive: true);
  }
  for (final file in folder.listSync().whereType<File>()) {
    if (file.uri.pathSegments.last.startsWith('check')) file.deleteSync();
  }
}

/// A key as the real app would have one. Only in a simulator, which holds
/// nothing of anybody.
const _planted = {'passphrase.1': 'aW52ZW50ZWQ=', 'device.invented': ''};
const _realKeys = IOSOptions(
  accountName: PermanentIds.keychainGroup,
  accessibility: KeychainAccessibility.unlocked_this_device,
);

FlutterSecureStorage _realStore() {
  if (_told('SIMULATOR_UDID') == null) {
    fail('nothing real is touched outside a simulator');
  }
  return const FlutterSecureStorage(iOptions: _realKeys);
}

Future<void> _plant() async {
  for (final MapEntry(:key, :value) in _planted.entries) {
    await _realStore().write(key: key, value: value);
  }
}

Future<bool> _isPlantUntouched() async =>
    mapEquals(await _realStore().readAll(), _planted);

/// How long the test before the first page takes here.
Future<String> _measure() async {
  final folder = Directory('${(await vaultDirectory()).parent.path}/measured');
  final all = Stopwatch()..start();
  final times = <String>[];
  for (final part in DevicePart.values) {
    final one = Stopwatch()..start();
    await tryPart(part, folder);
    times.add('${part.name} ${one.elapsedMilliseconds}');
  }
  return 'self-test: ${all.elapsedMilliseconds} ms (${times.join(', ')}), '
      '${kReleaseMode ? 'release' : 'debug'} build';
}

/// From the passphrase to the page that asks whether the key was kept.
Future<String> _choose(_At at) async {
  for (final page in ['Choose a passphrase', 'Once more, to be safe']) {
    await at.waitFor(find.text(page));
    await at.type(_passphrase);
    // Whoever checks a device should not have to hold it.
    final device = find.byType(AppSwitchRow);
    if (device.evaluate().isNotEmpty &&
        at.tester.widget<AppSwitchRow>(device).value) {
      await at.tap(device);
    }
    await at.press('Continue');
  }
  await at.waitFor(find.byType(AppKeySheet));
  final text = at.tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
  final copy = find.widgetWithText(AppButton, 'Copy for a password manager');
  if (copy.evaluate().isNotEmpty) {
    // The clipboard of the system itself.
    await at.tap(copy);
    await at.waitFor(find.text('Copied'));
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, text);
  }
  await at.press('I have kept it');
  if (Platform.isIOS || Platform.isMacOS || Platform.isAndroid) {
    final left = await Clipboard.getData(Clipboard.kTextPlain);
    expect(left?.text ?? '', isNot(contains(text)));
  }
  await at.waitFor(find.byType(EditableText));
  await at.type(text);
  return text;
}

Future<void> _first(_At at, File key) async {
  await at.start();
  expect(at.phase, isA<FirstStart>());
  expect(find.textContaining(_endedByItself), findsNothing);
  await at.press('Get started');
  await at.press('Protect now');
  final text = await _choose(at);
  await at.press('Finish');
  await at.waitFor(find.text(_signIn));
  // Of an invented vault that is erased again.
  key.writeAsStringSync(text, flush: true);
}

Future<void> _second(_At at, File key) async {
  final text = key.readAsStringSync();
  // At once, so that a third start is a first one.
  key.deleteSync();
  await at.start();
  expect(at.phase, isA<Locked>());
  // The first one was ended from outside while it was in front.
  await at.waitFor(find.textContaining(_endedByItself));
  await at.type(_passphrase);
  await at.press('Unlock');
  await at.waitFor(find.text(_signIn));

  await at.lock();
  await at.press('Passphrase forgotten');
  await at.waitFor(find.text('Erase everything'));
  await at.type(text);
  await at.press('Unlock');
  await at.waitFor(find.text(_signIn));

  await at.lock();
  await at.controller.erase();
  await at.waitFor(find.text('Get started'));
  expect((await vaultDirectory()).existsSync(), isFalse);

  await _later(at);
  expect((await vaultDirectory()).existsSync(), isFalse);
}

/// Without protection, then with it, and without it again: every key goes
/// through the key store of this device.
Future<void> _later(_At at) async {
  await at.press('Get started');
  await at.press('Later');
  await at.waitFor(find.text('Go on without a passphrase?'));
  await at.press('Go on without');
  await at.waitFor(find.text(_signIn));
  expect((at.phase as Unlocked).isProtected, isFalse);

  at.controller.beginProtection();
  await at.waitFor(find.text('Protect this device'));
  await at.press('Protect now');
  await _choose(at);
  await at.press('Protect');
  await at.waitFor(find.text('This device is protected'));
  expect(find.textContaining('still there'), findsNothing);
  await at.press('Continue');
  await at.waitFor(find.text(_signIn));
  await at.lock();
  await at.type(_passphrase);
  await at.press('Unlock');
  await at.waitFor(find.text(_signIn));

  await at.controller.removeProtection(
    shown: await at.controller.newKeyPlace(),
    passphrase: _passphrase,
  );
  await at.waitFor(find.text('The protection is gone'));
  await at.press('Continue');
  await at.waitFor(find.text(_signIn));
  await at.controller.eraseUnprotected();
  await at.waitFor(find.text('Get started'));
}

final class _At {
  _At(this.tester, this.folder, this.say);

  final WidgetTester tester;
  final Directory folder;

  /// Where it stands, for a start that never ends.
  final void Function(String line) say;
  final _screen = GlobalKey();
  final _container = ProviderContainer();

  AppPhase get phase => _container.read(appControllerProvider);
  AppController get controller =>
      _container.read(appControllerProvider.notifier);

  Future<void> start() async {
    // Otherwise the keyboard of the system answers as well.
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _screen,
        child: UncontrolledProviderScope(
          container: _container,
          child: const App(locale: Locale('en')),
        ),
      ),
    );
    await _until(() => phase is! Starting);
  }

  Future<void> lock() async {
    await controller.lock();
    await _until(() => phase is Locked);
    await waitFor(find.text('Passphrase forgotten'));
  }

  Future<void> _until(bool Function() isDone) async {
    // An emulator without a graphics card is slow.
    final end = DateTime.now().add(const Duration(seconds: 90));
    while (!isDone()) {
      if (DateTime.now().isAfter(end)) {
        fail(
          'waited too long, on the screen: ${[for (final text in tester.widgetList<Text>(find.byType(Text))) text.data]}',
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> waitFor(Finder finder) =>
      _until(() => finder.evaluate().isNotEmpty);

  Future<void> type(String text) async {
    await waitFor(find.byType(EditableText));
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> press(String label) =>
      tap(find.widgetWithText(AppButton, label));

  Future<void> tap(Finder finder) async {
    say('presses ${finder.describeMatch(Plurality.one)}');
    await waitFor(finder);
    // Until moving things have come to rest.
    await tester.pump(const Duration(milliseconds: 800));
    await _toTheEnd(finder.first);
    await tester.ensureVisible(finder.first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(finder.first);
    await tester.pump(const Duration(milliseconds: 800));
  }

  /// Where a page has to be read first, its button is at the end of the text.
  Future<void> _toTheEnd(Finder finder) async {
    final target = finder.evaluate().single;
    final sheet = target.findAncestorWidgetOfExactType<AppSheet>();
    if (sheet == null || !sheet.pages.last.isReadFirst) return;
    for (final part in tester.stateList<ScrollableState>(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(Scrollable),
      ),
    )) {
      if (part.widget.axis == Axis.vertical &&
          part.context.findAncestorWidgetOfExactType<EditableText>() == null) {
        part.position.jumpTo(part.position.maxScrollExtent);
      }
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Drawn by the app itself: Android gives nobody else a picture of it.
  Future<void> picture(String name) async {
    await tester.pump(const Duration(seconds: 2));
    final screen =
        _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await screen.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    File('${folder.path}/$name.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List(), flush: true);
  }
}
