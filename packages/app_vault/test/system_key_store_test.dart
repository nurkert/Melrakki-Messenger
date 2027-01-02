// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';

import 'file_key_store.dart';
import 'vault_child.dart' show remains;

/// Says that it stored an entry and did not.
class ForgetfulKeyStore extends FileKeyStore {
  ForgetfulKeyStore(super.directory);

  @override
  Future<void> write(String name, String value) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('system-'));
  tearDown(() => directory.deleteSync(recursive: true));

  group('the passphrase slot in the system store', () {
    final first = Uint8List.fromList([1, 2, 3]);
    final second = Uint8List.fromList([4, 5, 6]);

    test('is written under a new name, and the old entry goes last', () async {
      final store = FileKeyStore(directory);
      final slots = SystemSlotStore(store);
      expect(await slots.read(Slot.passphrase), isNull);
      await slots.write(Slot.passphrase, first);
      expect(await store.names(), {'passphrase.1'});
      await slots.write(Slot.passphrase, second);
      expect(await store.names(), {'passphrase.2'});
      expect(await slots.read(Slot.passphrase), second);
      await slots.delete(Slot.passphrase);
      expect(await store.names(), isEmpty);
    });

    test('ignores the rest of an interrupted replacement', () async {
      final store = FileKeyStore(directory);
      final slots = SystemSlotStore(store);
      await slots.write(Slot.passphrase, first);
      await store.write('passphrase.2', 'BwcH');
      await store.write('passphrase.10', 'BwcH');
      expect(await slots.read(Slot.passphrase), first);
      await slots.write(Slot.passphrase, second);
      expect(await store.names(), {'passphrase.2'});
      expect(await slots.read(Slot.passphrase), second);
    });

    test('keeps the old entry if the new one was not stored', () async {
      await SystemSlotStore(FileKeyStore(directory))
          .write(Slot.passphrase, first);
      final slots = SystemSlotStore(ForgetfulKeyStore(directory));
      await expectLater(slots.write(Slot.passphrase, second), throwsStateError);
      expect(await slots.read(Slot.passphrase), first);
    });
  });

  group('the plugin is asked for the strictest access', () {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    const system = PluginKeyStore(
      BiometricPromptText(title: 'T', subtitle: 'S', cancel: 'C'),
    );
    late List<MethodCall> calls;
    late Object? Function(MethodCall call) answer;

    setUp(() {
      calls = [];
      answer = (_) => null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return answer(call);
          });
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    Map<Object?, Object?> options() =>
        (calls.last.arguments as Map<Object?, Object?>)['options']!
            as Map<Object?, Object?>;

    Future<void> each(Future<void> Function() check) async {
      for (final action in <Future<void> Function()>[
        () => system.writeGuarded('device.a', 'v'),
        () => system.readGuarded('device.a'),
      ]) {
        await action();
        await check();
      }
    }

    Future<void> eachPlain(Future<void> Function() check) async {
      for (final action in <Future<void> Function()>[
        () => system.write('passphrase.1', 'v'),
        () => system.read('passphrase.1'),
        () => system.delete('passphrase.1'),
      ]) {
        await action();
        await check();
      }
    }

    // Two channels of the app stand beside each other on one device. Nothing
    // but this name keeps their entries apart where the system does not.
    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.android,
    ]) {
      test('${platform.name}: every entry has the permanent ID', () async {
        debugDefaultTargetPlatformOverride = platform;
        answer = (call) => switch (call.method) {
          'readAll' => <String, String>{},
          'containsKey' => false,
          _ => null,
        };
        final name = platform == TargetPlatform.android
            ? 'storageNamespace'
            : 'accountName';
        Future<void> check() async {
          for (final call in calls) {
            final options =
                (call.arguments as Map<Object?, Object?>)['options']!
                    as Map<Object?, Object?>;
            expect(
              '${options[name]}.',
              startsWith('${PermanentIds.keychainGroup}.'),
              reason: call.method,
            );
          }
          expect(calls, isNotEmpty);
          calls.clear();
        }

        await each(check);
        await eachPlain(check);
        await system.names();
        await check();
        await system.deleteGuarded('device.a');
        await check();
        await system.deleteAll();
        await check();
      });
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      test('${platform.name}: current biometrics, this device', () async {
        debugDefaultTargetPlatformOverride = platform;
        await each(() async {
          expect(options(), containsPair('accessibility', 'passcode'));
          expect(
            options(),
            containsPair('accessControlFlags', '[biometryCurrentSet]'),
          );
          expect(options(), containsPair('synchronizable', 'false'));
        });
        final guarded = options()['accountName'];
        await eachPlain(() async {
          expect(
            options(),
            containsPair('accessibility', 'unlocked_this_device'),
          );
          expect(options(), containsPair('synchronizable', 'false'));
          expect(options()['accountName'], isNot(guarded));
        });
        if (platform == TargetPlatform.macOS) {
          expect(options(), containsPair('usesDataProtectionKeychain', 'true'));
        }
      });
    }

    test('android: strong biometrics on every use, never a reset', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      // Seen on Android 17: the plugin refuses the first use of a namespace.
      answer = (call) => call.method == 'containsKey'
          ? throw PlatformException(code: 'Exception encountered')
          : null;
      const never = {
        'resetOnError': 'false',
        'migrateOnAlgorithmChange': 'false',
      };
      await each(() async {
        for (final MapEntry(:key, :value) in {
          ...never,
          'enforceBiometrics': 'true',
          'requireBiometricsPerOperation': 'true',
          'biometricType': 'strongBiometricOnly',
          'keyCipherAlgorithm': 'AES_GCM_NoPadding',
          'biometricPromptTitle': 'T',
          'biometricPromptSubtitle': 'S',
          'biometricPromptNegativeButton': 'C',
        }.entries) {
          expect(options(), containsPair(key, value));
        }
      });
      expect(calls.map((c) => c.method), ['containsKey', 'write', 'read']);
      final guarded = options()['storageNamespace']! as String;
      // A namespace of its own, because Android ties the key to it.
      expect(guarded, endsWith('device.a'));
      await eachPlain(() async {
        for (final MapEntry(:key, :value) in never.entries) {
          expect(options(), containsPair(key, value));
        }
        expect(options()['storageNamespace'], isNot(guarded));
      });
      await system.deleteGuarded('device.a');
      expect(calls.last.method, 'delete');
      expect(options(), containsPair('storageNamespace', guarded));
      expect(options(), containsPair('resetOnError', 'true'));
    });

    test('the key of an open vault needs no question, only here', () async {
      final sodium = await SodiumSumoInit.init();
      final keys = SystemOpenKeys(sodium, system);
      final key = sodium.secureRandom(32);
      for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
        debugDefaultTargetPlatformOverride = platform;
        await keys.store('a', key);
        expect(calls.last.method, 'write');
        expect((calls.last.arguments as Map)['key'], 'open.a');
        expect(
          options(),
          containsPair('accessibility', 'unlocked_this_device'),
        );
        expect(options(), containsPair('synchronizable', 'false'));
        expect(options(), isNot(contains('accessControlFlags')));
      }
      // Locked, or without an answer.
      answer = (_) => throw PlatformException(code: 'invented');
      expect(await keys.release('a'), isNull);
      answer = (_) => 'not base64!';
      expect(await keys.release('a'), isNull);
    });

    test('android: a change counts once the file has it', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final store = PluginKeyStore(
        const BiometricPromptText(title: 'T', subtitle: 'S', cancel: 'C'),
        androidEntries: directory,
      );
      const prefix = 'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg';
      String entry(String name) => '<string name="${prefix}_$name">v</string>';
      answer = (_) => {'open.a': 'v'};
      await store.names();
      final name = options()['storageNamespace']! as String;
      final file = File('${directory.path}/$name.xml');
      final old = File('${file.path}.bak');
      Future<void> wait() =>
          Future<void>.delayed(const Duration(milliseconds: 250));

      Future<void> expectWaiting(List<void Function()> states) async {
        var isSettled = false;
        final settled = store.settle().then((_) => isSettled = true);
        for (final state in states) {
          state();
          await wait();
          expect(isSettled, isFalse);
        }
        file.writeAsStringSync('<map>${entry('open.a')}</map>\n');
        if (old.existsSync()) old.deleteSync();
        await settled;
      }

      await expectWaiting([
        () => file.writeAsStringSync('<map>${entry('open.other')}</map>'),
        // The first writing keeps no old file: it is only cut off.
        () => file.writeAsStringSync('<map>${entry('open.a')}'),
        // While the old file is still there, Android would take that one.
        () {
          old.createSync();
          file.writeAsStringSync('<map>${entry('open.a')}</map>');
        },
        // A deletion is not written yet.
        () {
          file.writeAsStringSync(
            '<map>${entry('open.a')}${entry('open.old')}</map>',
          );
          // Last: without it, what the file had before would already count, and
          // the store looks from another thread.
          old.deleteSync();
        },
      ]);
      answer = (_) => <String, String>{};
      file.writeAsStringSync('<map />\n');
      await store.settle();
    });

    test('names come from the entries without biometrics', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      answer = (_) => {'device.a': '', 'passphrase.1': 'x'};
      expect(await system.names(), {'device.a', 'passphrase.1'});
      expect(options(), isNot(contains('accessControlFlags')));
    });

    test('android: a lost key is replaced only to delete all', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await system.deleteAll();
      expect(calls.map((c) => c.method), ['deleteAll']);
      expect(options(), containsPair('resetOnError', 'false'));
      final strict = options();
      calls.clear();
      // The plugin keeps the options of the first call per namespace and
      // prefix. The loose ones must not become those of our entries.
      var lost = true;
      answer = (_) {
        if (options()['resetOnError'] == 'true') {
          lost = false;
        } else if (lost) {
          throw PlatformException(code: 'invented');
        }
        return null;
      };
      await system.deleteAll();
      expect(calls, hasLength(3));
      final loose = (calls[1].arguments as Map)['options'] as Map;
      expect(loose['storageNamespace'], strict['storageNamespace']);
      expect(
        loose['preferencesKeyPrefix'],
        isNot(strict['preferencesKeyPrefix']),
      );
      expect(options(), strict);
    });

    test('apple: a refused deletion fails', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      answer = (_) => throw PlatformException(code: 'invented');
      await expectLater(system.deleteAll(), throwsA(isA<PlatformException>()));
      expect(calls, hasLength(1));
    });

    test('a refused prompt gives no key, a refused write fails', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      answer = (_) => throw PlatformException(code: 'invented');
      final sodium = await SodiumSumoInit.init();
      final keys = SystemDeviceKeys(sodium, system);
      expect(await keys.release('a'), isNull);
      await expectLater(
        keys.store('a', sodium.secureRandom(32)),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        system.writeGuarded('device.a', 'v'),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  test('a Mac build without the entitlement does not use the Keychain', () {
    // Programs of the system carry entitlements, the test runner does not.
    expect(mayUseKeychain(), isFalse);
  });

  // `null` asks the system. No system that runs this test has a key store:
  // the test runner on the Mac lacks the entitlement for the Keychain.
  test('only a system with a key store gets a device slot', () async {
    for (final hasKeyStore in [true, false, null]) {
      final vault = await platformVault(
        Directory('${directory.path}/vault'),
        const BiometricPromptText(title: 'T', subtitle: 'S', cancel: 'C'),
        known: (_) => null,
        copied: Vault.onlyBehind,
        marks: const {},
        hasKeyStore: hasKeyStore,
      );
      expect(vault.deviceKeys, hasKeyStore ?? false ? isNotNull : isNull);
      expect(await vault.isCreated(), isFalse);
      expect(remains(directory), isEmpty);
      if (Platform.isMacOS) {
        // Without the entitlement there is no Keychain, and that is said.
        expect(
          await vault.newKeyPlace(),
          hasKeyStore ?? false ? KeyPlace.system : KeyPlace.file,
        );
      }
    }
  });

  test('the iPhone app says in each language why it uses Face ID', () {
    // Without this text iOS refuses Face ID, and no device slot is created.
    const key = 'NSFaceIDUsageDescription';
    const runner = '../../app/ios/Runner';
    expect(File('$runner/Info.plist').readAsStringSync(), contains(key));
    for (final language in ['en', 'de']) {
      final text = File('$runner/$language.lproj/InfoPlist.strings');
      expect(text.readAsStringSync(), matches('"$key" = ".+";'));
    }
  });
}
