// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A vault without protection: how somebody gets one, that nothing speaks of a
// lock there, and how the protection comes and goes later.
import 'dart:async';
import 'dart:io';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/protection/protection.dart';
import 'package:app/src/protection/protection_texts.dart';
import 'package:app/src/setup/setup_controller.dart';
import 'package:app/src/setup/setup_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _note = 'This device is not protected yet';

void main() {
  final onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

  Future<AppTester> open(WidgetTester tester, {Size size = desktop}) async {
    final app = await AppTester.create(tester);
    app.newAccount = FakeAccount.new;
    await app.createOpenVault();
    await app.start(size: size);
    await app.until(() => app.phase is Unlocked);
    return app;
  }

  /// The program ends and starts again.
  Future<void> again(AppTester app, {Size size = desktop}) async {
    await app.lock();
    await app.tester.pumpWidget(const SizedBox());
    app.container!.dispose();
    await app.start(size: size);
  }

  bool can(WidgetTester tester, AppAction action) =>
      ActionScope.registryOf(tester.element(find.byType(AppPlace)))
          .canRun(action);

  /// From the first page to the last button.
  Future<String> fillIn(AppTester app) async {
    await app.press('Protect now');
    await app.choosePassphrase();
    final key = app.tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have kept it');
    await app.typeGroups(key);
    return key;
  }

  Future<String> protect(AppTester app) async {
    final key = await fillIn(app);
    await app.press('Protect');
    await app.until(() => app.phase is ProtectionSaid || app.phase is Locked);
    return key;
  }

  Future<void> openRemoval(AppTester app) async {
    ActionScope.registryOf(app.tester.element(find.byType(AppSplit)))
        .run(AppAction.openAccount);
    await app.settle();
    await app.tap(find.text('Take the protection away'));
    await app.until(() => find.byType(EditableText).evaluate().length > 1);
  }

  Finder inDialog() => find.descendant(
    of: find.byType(AppDialog).last,
    matching: find.byType(EditableText),
  );

  group('the first start', () {
    testWidgets('later: one page says what it means, and the chats are there', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.newAccount = FakeAccount.new;
      await app.start();
      await app.press('Get started');
      expect(find.text('Protect this device now?'), findsOneWidget);
      await app.press('Later');
      expect(
        find.textContaining('can read everything here, and if its key store'),
        findsOneWidget,
      );
      expect(app.vaultFolder.existsSync(), isFalse);
      await app.press('Go on without');
      await app.until(() => app.phase is Unlocked);
      expect((app.phase as Unlocked).isProtected, isFalse);
      await again(app);
      await app.until(() => app.phase is Unlocked);
      expect(find.byType(AppSplit), findsOneWidget);
    });

    testWidgets('whoever thinks again gets to the passphrase', (tester) async {
      final app = await AppTester.create(tester);
      await app.start();
      await app.press('Get started');
      await app.press('Later');
      await app.press('Protect now');
      expect(find.text('Choose a passphrase'), findsOneWidget);
      await app.tap(find.bySemanticsLabel('Back'));
      expect(find.text('Protect this device now?'), findsOneWidget);
    });

    testWidgets('a device of somebody else is never asked', (tester) async {
      final app = await AppTester.create(tester);
      await app.start();
      await app.press('Somebody else manages this device');
      await app.press('Continue');
      expect(find.text('Choose a passphrase'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
    });

    testWidgets('a key store that refuses leaves nothing behind', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.openKeys.refuses = true;
      await app.start();
      await app.press('Get started');
      await app.press('Later');
      await app.press('Go on without');
      await app.until(
        () => find.textContaining('could not be created').evaluate().isNotEmpty,
      );
      expect(app.phase, isA<FirstStart>());
      app.openKeys.refuses = false;
      app.newAccount = FakeAccount.new;
      await app.press('Go on without');
      await app.until(() => app.phase is Unlocked);
    });
  });

  group('without protection', () {
    testWidgets('nothing locks and nothing speaks of a lock', (tester) async {
      final app = await open(tester);
      expect(find.bySemanticsLabel(RegExp('^Lock')), findsNothing);
      expect(can(tester, AppAction.lock), isFalse);
      expect(can(tester, AppAction.protect), isTrue);
      await app.controller!.lock();
      app.computerLocks.add(null);
      await app.settle();
      expect(app.phase, isA<Unlocked>());
      expect(find.byType(AppSplit), findsOneWidget);
      // The place of the lock.
      await app.tap(
        find.bySemanticsLabel(RegExp('^Protect this device')).first,
      );
      expect(find.byType(SetupScreen), findsOneWidget);
      expect(can(tester, AppAction.protect), isFalse);
      await app.press('Later');
      expect(find.byType(AppSplit), findsOneWidget);
    });

    testWidgets('a signal while it opens leaves no closed app behind', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.newAccount = FakeAccount.new;
      await app.createOpenVault();
      await app.start(waits: false);
      for (var i = 0; app.phase is! Unlocked; i++) {
        if (i > 500) fail('waited too long');
        app.computerLocks.add(null);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect((app.phase as Unlocked).isProtected, isFalse);
    });

    testWidgets('the end of the program closes every file', (tester) async {
      final app = await open(tester);
      final account = app.account;
      var isOver = false;
      unawaited(app.controller!.end().then((_) => isOver = true));
      await app.until(() => isOver);
      expect(app.phase, isA<Covered>());
      expect(account.isClosed, isTrue);
      expect(find.byType(AppSplit), findsNothing);
    });

    testWidgets('an end while it opens closes it again', (tester) async {
      final app = await AppTester.create(tester);
      await app.createOpenVault();
      var isEnding = false;
      // Asked for the first time when the vault begins to open.
      app.uptime = () {
        if (!isEnding) {
          isEnding = true;
          unawaited(app.controller!.end());
        }
        return timeSinceBoot();
      };
      await app.start(waits: false);
      for (var i = 0; i < 300 && app.phase is! Unlocked; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(isEnding, isTrue);
      expect(app.phase, isNot(isA<Unlocked>()));
      expect(app.accountProfiles, isEmpty);
    });

    testWidgets('a key that does not come out is said, and nothing is erased', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.newAccount = FakeAccount.new;
      await app.createOpenVault();
      app.openKeys.refuses = true;
      await app.start();
      expect(app.phase, isA<KeyNotReleased>());
      expect(find.text('The key does not come out'), findsOneWidget);
      expect(File('${app.vaultFolder.path}/app.db').existsSync(), isTrue);
      await app.press('Try again');
      await app.until(() => app.phase is KeyNotReleased);
      app.openKeys.refuses = false;
      await app.press('Try again');
      await app.until(() => app.phase is Unlocked);
    });

    testWidgets('an end that nobody chose is said above the chats', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.newAccount = FakeAccount.new;
      await app.createOpenVault();
      StartRecord(app.root, process: '1').opened(null);
      await app.start();
      await app.until(() => app.phase is Unlocked);
      // One thing after the other.
      expect(find.text(_note), findsNothing);
      await app.tap(find.textContaining('ended unexpectedly last time'));
      await app.press('Delete');
      expect(find.textContaining('ended unexpectedly'), findsNothing);
      expect(app.container!.read(lastEndProvider), isNull);
      expect(find.text(_note), findsOneWidget);
    });

    testWidgets('the reminder goes for good, and the account keeps the way', (
      tester,
    ) async {
      final app = await open(tester);
      expect(find.text(_note), findsOneWidget);
      await app.tap(find.bySemanticsLabel('Do not remind me again'));
      expect(find.text(_note), findsNothing);
      await again(app);
      await app.until(() => app.phase is Unlocked);
      expect(find.text(_note), findsNothing);
      // Another account changes nothing about the device.
      app.account.state = AccountState.signedOut;
      await app.settle();
      app.account.state = AccountState.online;
      await app.settle();
      await again(app);
      await app.until(() => app.phase is Unlocked);
      expect(find.text(_note), findsNothing);
      ActionScope.registryOf(tester.element(find.byType(AppSplit)))
          .run(AppAction.openAccount);
      await app.settle();
      await app.tap(find.text('Protect this device'));
      expect(find.byType(AccountDialog), findsNothing);
      expect(find.byType(SetupScreen), findsOneWidget);
    });

    testWidgets('everything can be erased from the account', (tester) async {
      final app = await open(tester);
      ActionScope.registryOf(tester.element(find.byType(AppSplit)))
          .run(AppAction.eraseDevice);
      await app.settle();
      await tester.enterText(inDialog(), 'erase');
      await app.settle();
      await app.press('Sign out and erase');
      await app.until(() => app.phase is FirstStart);
      expect(app.vaultFolder.existsSync(), isFalse);
      expect(find.text('Get started'), findsOneWidget);
    });
  });

  group('protecting later', () {
    testWidgets('the chats go, everything gets a new key, and it locks', (
      tester,
    ) async {
      final app = await open(tester);
      final before = app.account;
      await app.tap(find.text(_note));
      expect(before.isClosed, isFalse, reason: 'the chats go on behind it');
      final key = await fillIn(app);
      await tester.tap(find.widgetWithText(AppButton, 'Protect'));
      await app.until(() => app.phase is ProtectionSaid);
      expect(before.isClosed, isTrue);
      expect(find.text('This device is protected'), findsOneWidget);
      expect(
        tester.widget<AppSheet>(find.byType(AppSheet)).pages.last.scene.lanes,
        [true, true, false, false],
      );
      await app.press('Continue');
      await app.until(() => app.phase is Unlocked);
      expect((app.phase as Unlocked).isProtected, isTrue);
      expect(find.text(_note), findsNothing);
      expect(can(tester, AppAction.lock), isTrue);
      await app.lock();
      expect(app.phase, isA<Locked>());
      await app.unlock();
      expect(app.phase, isA<Unlocked>(), reason: 'nothing is said twice');
      await app.lock();
      await app.press('Passphrase forgotten');
      await tester.enterText(find.byType(EditableText), key);
      await app.press('Unlock');
      await app.until(() => app.phase is Unlocked);
    });

    testWidgets('while it runs there is movement and no number', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      await app.start();
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      app.controller!.state = const ChangingProtection(isAdding: true);
      await app.settle();
      expect(
        tester.widget<AppProgressLine>(find.byType(AppProgressLine)).isRunning,
        isTrue,
      );
      expect(find.textContaining('open until this is done'), findsOneWidget);
      expect(find.textContaining(RegExp('[0-9]')), findsNothing);
      expect(find.byType(AppButton), findsNothing);
    });

    testWidgets('it covers the screen when the computer locks, and is locked '
        'at the end', (tester) async {
      final app = await open(tester);
      await app.tap(find.text(_note));
      await fillIn(app);
      final phases = <AppPhase>[];
      app.container!.listen(appControllerProvider, (_, next) {
        phases.add(next);
        if (next case ChangingProtection(isCovered: false)) {
          app.computerLocks.add(null);
        }
      });
      await tester.tap(find.widgetWithText(AppButton, 'Protect'));
      await app.until(() => app.phase is Locked);
      expect(phases.map((phase) => phase.runtimeType).toList(), [
        ChangingProtection,
        ChangingProtection,
        Locked,
      ]);
      expect((phases[1] as ChangingProtection).isCovered, isTrue);
      // What came of it is said to whoever opens it.
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await app.press('Unlock');
      await app.until(() => app.phase is ProtectionSaid);
      expect(find.text('This device is protected'), findsOneWidget);
    });

    testWidgets('what stops it is said, and the next try asks for nothing', (
      tester,
    ) async {
      final app = await open(tester);
      final unknown = File('${app.vaultFolder.path}/unknown')
        ..writeAsStringSync('no database');
      await app.tap(find.text(_note));
      await protect(app);
      expect(find.text('Not protected yet'), findsOneWidget);
      expect(find.textContaining('damaged'), findsOneWidget);
      expect(find.textContaining('does not count'), findsOneWidget);
      unknown.deleteSync();
      await app.press('Try again');
      await app.until(
        () => find.text('This device is protected').evaluate().isNotEmpty,
      );
    });

    testWidgets('and whoever stops there has what was there before', (
      tester,
    ) async {
      final app = await open(tester);
      File('${app.vaultFolder.path}/unknown').writeAsStringSync('no database');
      await app.tap(find.text(_note));
      await protect(app);
      await app.press('Later');
      await app.until(() => app.phase is Unlocked);
      expect((app.phase as Unlocked).isProtected, isFalse);
      expect(find.text(_note), findsOneWidget);
    });

    testWidgets('a device that refuses its key is left out the next time', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app
        ..newAccount = FakeAccount.new
        ..deviceKeys = TestDeviceKeys();
      await app.createOpenVault();
      await app.start();
      await app.until(() => app.phase is Unlocked);
      app.deviceKeys!.refuses = true;
      await app.tap(find.text(_note));
      await protect(app);
      expect(find.text('Not protected yet'), findsOneWidget);
      await app.press('Try again');
      await app.until(
        () => find.text('This device is protected').evaluate().isNotEmpty,
      );
    });

    testWidgets(
      'a phone comes back to the same page, and after a long time to '
      'the chats',
      variant: onPhone,
      (tester) async {
        var away = Duration.zero;
        final app = await AppTester.create(tester);
        app
          ..newAccount = FakeAccount.new
          ..suspendsInBackground = true
          ..uptime = (() => timeSinceBoot() + away);
        await app.createOpenVault();
        await app.start(size: phone);
        await app.until(() => app.phase is Unlocked);
        Future<void> leave(Duration time) async {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
          await tester.pump();
          expect(find.byType(AppKeySheet), findsNothing);
          away += time;
          for (final state in [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
          await app.until(() => app.phase is Unlocked);
        }

        await app.tap(find.text(_note));
        await app.press('Protect now');
        await app.choosePassphrase();
        String key() =>
            tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
        final shown = key();
        await leave(const Duration(minutes: 2));
        expect(key(), shown);
        await app.press('I have kept it');
        final asked = app.container!.read(setupProvider).check!.numbers;
        await leave(const Duration(minutes: 2));
        expect(app.container!.read(setupProvider).check!.numbers, asked);
        await leave(const Duration(minutes: 11));
        expect(find.byType(SetupScreen), findsNothing);
        await app.tap(find.text(_note));
        expect(app.container!.read(setupProvider).recoveryKey, isNull);
      },
    );
  });

  group('taking it away', () {
    Future<AppTester> protected(WidgetTester tester) async {
      final app = await AppTester.create(tester);
      app.newAccount = FakeAccount.new;
      await app.createVault();
      await app.start();
      await app.unlock();
      return app;
    }

    testWidgets('takes the passphrase, and the app opens by itself', (
      tester,
    ) async {
      final app = await protected(tester);
      final before = app.account;
      await openRemoval(app);
      await tester.enterText(inDialog(), 'something else entirely');
      await app.press('Take it away');
      await app.until(
        () => find.text('That passphrase is not right.').evaluate().isNotEmpty,
      );
      expect(before.isClosed, isFalse);
      expect(app.phase, isA<Unlocked>());
      await tester.enterText(inDialog(), testPassphrase);
      await app.press('Take it away');
      await app.until(() => app.phase is ProtectionSaid);
      expect(find.text('The protection is gone'), findsOneWidget);
      await app.press('Continue');
      await app.until(() => app.phase is Unlocked);
      expect((app.phase as Unlocked).isProtected, isFalse);
      expect(find.text(_note), findsNothing, reason: 'it was just decided');
      await again(app);
      await app.until(() => app.phase is Unlocked);
      expect(find.text(_note), findsNothing);
    });

    testWidgets('or the recovery key', (tester) async {
      final app = await AppTester.create(tester);
      app.newAccount = FakeAccount.new;
      final key = await app.createVault();
      await app.start();
      await app.unlock();
      await openRemoval(app);
      await app.tap(find.text('Use the recovery key'));
      await tester.enterText(inDialog(), key.toLowerCase());
      await app.press('Take it away');
      await app.until(() => app.phase is ProtectionSaid);
    });

    testWidgets('a lock of the computer stops it, and it stays protected', (
      tester,
    ) async {
      final app = await protected(tester);
      await openRemoval(app);
      app.container!.listen(appControllerProvider, (_, next) {
        if (next case ChangingProtection(isCovered: false)) {
          app.computerLocks.add(null);
        }
      });
      await tester.enterText(inDialog(), testPassphrase);
      await tester.tap(find.widgetWithText(AppButton, 'Take it away'));
      await app.until(() => app.phase is Locked);
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await app.press('Unlock');
      await app.until(() => app.phase is ProtectionSaid);
      expect(find.text('Still protected'), findsOneWidget);
      expect(find.textContaining('locked in the middle'), findsOneWidget);
      await app.press('Continue');
      await app.until(() => app.phase is Unlocked);
      expect((app.phase as Unlocked).isProtected, isTrue);
    });

    testWidgets('is not offered where somebody else manages the device', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      await app.createVault(
        fill: (main) =>
            ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven)),
      );
      await app.start();
      await app.unlock();
      ActionScope.registryOf(tester.element(find.byType(AppSplit)))
          .run(AppAction.openAccount);
      await app.settle();
      expect(find.text('Take the protection away'), findsNothing);
    });
  });

  group('keeping the key', () {
    testWidgets(
      'a copy goes from the clipboard before it is asked for, and a '
      'look back brings other groups',
      variant: onPhone,
      (tester) async {
        final calls = <MethodCall>[];
        const channel = MethodChannel('app/device_help');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final app = await AppTester.create(tester);
        await app.start(size: phone);
        await app.press('Get started');
        await app.press('Protect now');
        await app.choosePassphrase();
        final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
        await app.press('Copy for a password manager');
        expect(calls.single.method, 'copySecret');
        expect((calls.single.arguments as Map)['text'], key);
        expect(find.textContaining('within two minutes'), findsOneWidget);
        await app.press('I have kept it');
        expect(calls.last.method, 'forgetSecret');
        List<int> asked() => app.container!.read(setupProvider).check!.numbers;
        final first = asked();
        expect(
          find.textContaining('${first[0]}, ${first[1]} and ${first[2]}'),
          findsOneWidget,
        );
        await app.typeGroups(key);
        await app.tap(find.bySemanticsLabel('Back'));
        await app.press('I have kept it');
        expect(asked().toSet().intersection(first.toSet()), isEmpty);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
        await app.press('Finish');
        expect(app.phase, isA<FirstStart>());
        expect(
          find.text('Group ${asked().first} is still missing.'),
          findsOneWidget,
        );
        await tester.enterText(find.byType(EditableText), 'ZZZZ-ZZZZ-ZZZZ');
        await app.press('Finish');
        expect(find.textContaining('is not the one that was'), findsOneWidget);
        await app.typeGroups(key);
        await app.press('Finish');
        await app.until(() => app.phase is Unlocked);
      },
    );
  });

  test('every way in which a change can end is said in both languages', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final texts = lookupAppLocalizations(locale);
      for (final wasAdding in [true, false]) {
        final all = {
          for (final outcome in ProtectionOutcome.values)
            saidOf(
              texts,
              ProtectionNews(outcome, wasAdding: wasAdding, room: 5000000),
              'App',
            ),
        };
        expect(all, hasLength(ProtectionOutcome.values.length));
      }
    }
    for (final failure in ProtectionFailure.values) {
      expect(ProtectionNews.outcomeOf(failure), isNotNull);
    }
  });

  testWidgets('a key that is still there is never called all done', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.start();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.controller!.state = const ProtectionSaid(
      ProtectionNews(
        ProtectionOutcome.added,
        wasAdding: true,
        hasRemains: true,
      ),
    );
    await app.settle();
    expect(find.textContaining('The old key is still there'), findsOneWidget);
  });
}
