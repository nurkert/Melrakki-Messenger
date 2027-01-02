// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A new version on the vault of a former one, with the real account, the real
// mail and the real steps. Nobody may be asked for anything while there is a
// copy from before: it holds the state of the encryption, and putting it back
// afterwards would use keys a second time.
import 'dart:async';
import 'dart:io';

import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart' show NoRoomForStep;
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/former_vault.dart';

final _steps = const AppEnvironment().bringForward;

void main() {
  Future<FormerVault> create(WidgetTester tester) async {
    final former = await FormerVault.create(await AppTester.create(tester));
    addTearDown(() {
      expect(former.tooEarly, isEmpty);
      return tester.runAsync(former.close);
    });
    return former;
  }

  Future<void> type(AppTester app) async {
    await app.until(() => app.phase is Locked);
    await app.tester.enterText(find.byType(EditableText), testPassphrase);
    await app.tester.testTextInput.receiveAction(TextInputAction.done);
  }

  /// Everybody asks their server, and only afterwards.
  Future<void> expectArrives(FormerVault former) async {
    await former.app.until(() => former.app.phase is Unlocked);
    expect(former.tooEarly, isEmpty);
    expect(former.came, containsAllInOrder(['chats', 'mail']));
    expect(former.hasCopy, isFalse);
  }

  /// Has the steps of [app] wait before the last one is done.
  ({Completer<void> begun, Completer<void> goesOn}) hold(AppTester app) {
    final held = (begun: Completer<void>(), goesOn: Completer<void>());
    app.bringForward = (profile, behind, open) async {
      app.bringForward = null;
      if (behind.length != 2) throw StateError('$behind');
      await _steps(profile, {'matrix'}, open);
      held.begun.complete();
      await held.goesOn.future;
      await _steps(profile, {'mail_1'}, open);
    };
    return held;
  }

  Future<void> expectSilence(FormerVault former) async {
    for (var i = 0; i < 20; i++) {
      await former.app.tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await former.app.tester.pump(const Duration(milliseconds: 500));
    }
    expect(former.came, isEmpty);
    expect(former.app.accountProfiles, isEmpty);
  }

  for (final isOnline in [true, false]) {
    testWidgets('nobody is asked before the copy is gone, '
        '${isOnline ? 'online' : 'offline'}', (tester) async {
      final former = await create(tester);
      former.isOnline = isOnline;
      await former.app.start();
      await type(former.app);
      await expectArrives(former);
      // The next time there is nothing to do.
      await former.app.lock();
      former.app.bringForward = (_, _, _) async => fail('they are done');
      await type(former.app);
      await expectArrives(former);
    });
  }

  testWidgets('not while it takes long, and a notice changes nothing', (
    tester,
  ) async {
    final former = await create(tester);
    final app = former.app;
    final held = hold(app);
    await app.start();
    await type(app);
    await app.until(() => held.begun.isCompleted);
    expect(app.phase, isA<BringingForward>());
    expect(find.text('Getting ready for the new version'), findsOneWidget);
    expect(find.byType(AppButton), findsNothing);
    expect(former.hasCopy, isTrue);
    app.notices.opened.value = 'invented';
    await expectSilence(former);
    held.goesOn.complete();
    await expectArrives(former);
  });

  testWidgets('not if the computer locks in the middle', (tester) async {
    final former = await create(tester);
    final app = former.app;
    await app.start();
    for (var i = 0; i < 3; i++) {
      final held = hold(app);
      await type(app);
      await app.until(() => held.begun.isCompleted);
      app.computerLocks.add(null);
      await app.until(() => app.phase is Locked);
      held.goesOn.complete();
      await expectSilence(former);
      app.bringForward = null;
    }
    await type(app);
    await expectArrives(former);
  });

  testWidgets('not if somebody leaves the app on a phone and comes back', (
    tester,
  ) async {
    final former = await create(tester);
    final app = former.app..suspendsInBackground = true;
    final held = hold(app);
    await app.start(size: phone);
    await type(app);
    await app.until(() => held.begun.isCompleted);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.until(() => app.phase is Covered);
    held.goesOn.complete();
    await expectSilence(former);
    expect(former.hasCopy, isTrue);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await expectArrives(former);
  });

  testWidgets('not after an end in the middle', (tester) async {
    final former = await create(tester);
    var app = former.app;
    final held = hold(app);
    await app.start();
    await type(app);
    await app.until(() => held.begun.isCompleted);
    final ended = Directory.systemTemp.createTempSync('app-ended-');
    await tester.runAsync(
      () => Process.run('cp', ['-R', '${app.root.path}/.', ended.path]),
    );
    held.goesOn.complete();
    await expectArrives(former);
    await app.lock();
    former.came.clear();

    // Another app begins where the first one would have ended.
    final next = await AppTester.create(tester, at: ended);
    former.app = app = next
      ..withFiles = former.app.withFiles
      ..openMail = former.app.openMail;
    expect(former.hasCopy, isTrue);
    final again = hold(app);
    await app.start();
    await type(app);
    await app.until(() => again.begun.isCompleted);
    await expectSilence(former);
    again.goesOn.complete();
    await expectArrives(former);
  });

  for (final isVaultWhole in [true, false]) {
    testWidgets('a copy that cannot be read '
        '${isVaultWhole ? 'is not needed' : 'beside a damaged file says so'}', (
      tester,
    ) async {
      final former = await create(tester);
      // An end in the middle, made by hand.
      await tester.runAsync(() async {
        final ended = Directory('${former.app.root.path}/ended');
        final vault = await former.app.vaultAlone();
        final session = await vault.unlockWithPassphrase(testPassphrase);
        try {
          await session.bringForward((behind, open) async {
            await _steps(const PersonalProfile(), behind, open);
            ended.createSync();
            for (final name in ['vault', 'vault.before']) {
              await Process.run('cp', [
                '-R', '${former.app.root.path}/$name', ended.path, //
              ]);
            }
            throw const FormatException('invented');
          });
        } on VaultNotForward {
          // It is put back here, but not in what was taken away.
        }
        await session.close();
        await vault.release();
        for (final name in ['vault', 'vault.before']) {
          final place = Directory('${former.app.root.path}/$name');
          if (place.existsSync()) place.deleteSync(recursive: true);
          Directory('${ended.path}/$name').renameSync(place.path);
        }
        for (final name in [
          'vault.before/matrix',
          if (!isVaultWhole) 'vault/mail_1',
        ]) {
          final file = File('${former.app.root.path}/$name');
          final bytes = file.readAsBytesSync()..fillRange(100, 400, 7);
          file.writeAsBytesSync(bytes);
        }
      });
      expect(former.hasCopy, isTrue);
      final app = former.app;
      await app.start();
      await type(app);
      if (isVaultWhole) return expectArrives(former);
      await app.until(() => app.phase is CopyLeft);
      expect(find.text('The data on this device is damaged'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      await expectSilence(former);
      expect(former.hasCopy, isTrue);

      await app.tap(find.text('Erase everything'));
      await tester.enterText(find.byType(EditableText), 'ERASE');
      await app.settle();
      await app.tap(find.widgetWithText(AppButton, 'Erase everything').last);
      await app.until(() => app.phase is FirstStart);
      expect(former.hasCopy, isFalse);
    });
  }

  testWidgets('a fault in the mail puts the chats back as well', (
    tester,
  ) async {
    final former = await create(tester);
    final app = former.app;
    app.bringForward = (profile, behind, open) async {
      await _steps(profile, {'matrix'}, open);
      await (await open('mail_1')).execute('DROP TABLE mails');
      throw const FormatException('invented');
    };
    await app.start();
    await type(app);
    await app.until(() => app.phase is NotBroughtForward);
    expect(find.text('The new version could not take over'), findsOneWidget);
    expect(find.text('Go on without a copy'), findsNothing);
    expect(former.hasCopy, isFalse);
    await expectSilence(former);

    await app.tap(find.text('Lock'));
    await app.until(() => app.phase is Locked);
    expect(await former.numbers(), [0, 14]);

    app.bringForward = null;
    await type(app);
    await expectArrives(former);
  });

  testWidgets('a disk that is full in a step lets one go on without a copy', (
    tester,
  ) async {
    final former = await create(tester);
    final app = former.app;
    app.bringForward = (profile, behind, open) async {
      await _steps(profile, {'matrix'}, open);
      throw const NoRoomForStep();
    };
    await app.start();
    // As often as somebody likes: that is no end that nobody can explain.
    for (var i = 0; i < 3; i++) {
      await type(app);
      await app.until(() => app.phase is NotBroughtForward);
      expect(find.text('Not enough room for the new version'), findsOneWidget);
      await app.tap(find.text('Lock'));
    }
    await type(app);
    await app.until(() => app.phase is NotBroughtForward);
    await expectSilence(former);
    await app.tap(find.text('Go on without a copy'));
    await app.press('Go on without it');
    await expectArrives(former);
  });

  testWidgets(
    'what the app remembers about a mail still fits to it after that',
    (tester) async {
      final former = await create(tester);
      final app = former.app;
      Future<Map<String, Object?>> remembered() async =>
          (await tester.runAsync(() async {
            final vault = await app.vaultAlone();
            final session = await vault.unlockWithPassphrase(testPassphrase);
            final db = await session.openDatabase(VaultSession.mainDatabase);
            final store = await LocalStore.open(db);
            store['mail_draft:1:7'] ??= 'begun, to ben@example.net';
            await store.flush();
            final found = {
              for (final row in await db.query('local'))
                row['name']! as String: row['value'],
            };
            await store.close();
            await session.close();
            await vault.release();
            return found;
          }))!;

      final before = await remembered();
      expect(before['mail_draft:1:7'], isNotNull);
      app.bringForward = (profile, behind, open) async {
        // The numbers of the mails would be others now.
        await _steps(profile, behind, open);
        throw const FormatException('invented');
      };
      await app.start();
      await type(app);
      await app.until(() => app.phase is NotBroughtForward);
      // Nothing was opened that could write there.
      expect(app.accountProfiles, isEmpty);
      await app.lock();
      expect(await remembered(), before);
      expect(await former.numbers(), [0, 14]);
      app.bringForward = null;
      await type(app);
      await expectArrives(former);
    },
  );

  testWidgets('if the account does not open afterwards, trying again opens '
      'it', (tester) async {
    final former = await create(tester);
    final app = former.app;
    final real = app.withFiles!;
    app.withFiles = (profile, open) => real(
      profile,
      // The account has others open by then, and closes them.
      (name) => name == 'matrix_files'
          ? throw const FormatException('invented')
          : open(name),
    );
    await app.start();
    await type(app);
    await app.until(() => app.phase is AccountNotOpened);
    expect(former.came, isEmpty);
    app.withFiles = real;
    await app.press('Try again');
    await app.until(
      () => app.phase is Unlocked || app.phase is AccountNotOpened,
    );
    await expectArrives(former);
  });

  testWidgets('without a copy it goes on only after a press that says what it '
      'means', (tester) async {
    final former = await create(tester);
    final app = former.app;
    // A page of the mail is damaged, so it cannot be copied.
    await tester.runAsync(() async {
      final file = File('${app.vaultFolder.path}/mail_1');
      final bytes = file.readAsBytesSync();
      bytes[bytes.length - 2000] ^= 0xff;
      file.writeAsBytesSync(bytes);
    });
    var calls = 0;
    app.bringForward = (_, _, _) async => calls++;
    await app.start();
    await type(app);
    await app.until(() => app.phase is NotBroughtForward);
    expect(find.text('No copy could be made'), findsOneWidget);
    await app.press('Try again');
    await app.until(() => app.phase is NotBroughtForward);
    await expectSilence(former);

    await app.tap(find.text('Go on without a copy'));
    expect(find.textContaining('cannot go back'), findsOneWidget);
    await app.press('Cancel');
    await expectSilence(former);
    expect(app.phase, isA<NotBroughtForward>());

    app
      ..withFiles = null
      ..openMail = null;
    await app.tap(find.text('Go on without a copy'));
    await app.press('Go on without it');
    await app.until(() => app.phase is Unlocked);
    expect(calls, 0);
    expect(former.hasCopy, isFalse);
  });

  testWidgets('a device of somebody else is done after one time', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault(
      fill: (main) =>
          ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven)),
    );
    await tester.runAsync(() async {
      final vault = await app.vaultAlone();
      final session = await vault.unlockWithPassphrase(testPassphrase);
      final db = await session.openDatabase('matrix');
      await db.execute('CREATE TABLE box_client (k TEXT, v TEXT)');
      await session.close();
      await vault.release();
    });
    final asked = <Set<String>>[];
    app.bringForward = (profile, behind, open) async {
      asked.add(behind);
      await _steps(profile, behind, open);
    };
    await app.start();
    for (var i = 0; i < 2; i++) {
      await type(app);
      await app.until(() => app.phase is Unlocked);
      await app.lock();
    }
    expect(asked, [
      {'matrix'},
    ]);
  });

  test('every file of an account belongs to a family, the large ones only if '
      'they are behind', () {
    const all = {
      'app.db', 'matrix', 'matrix_trust', 'matrix_work', 'matrix_files', //
      'matrix_search', 'mail', 'mail_passwords', 'mail_1', 'mail_1_raw',
      'mail_2', 'mail_2_raw', 'mail_2_search',
    };
    final known = {
      for (final name in all)
        if (knownSchema(name) != null) name,
    };
    const chats = {'matrix', 'matrix_trust', 'matrix_work'};
    const mail = {'mail', 'mail_passwords', 'mail_1', 'mail_2'};
    expect(copiedBefore({'matrix_work'}, known), chats);
    expect(copiedBefore({'mail_2'}, known), mail);
    expect(copiedBefore({'matrix', 'mail'}, known), {...chats, ...mail});
    expect(copiedBefore({'matrix_files'}, known), {...chats, 'matrix_files'});
    expect(copiedBefore({'mail_1_raw'}, known), {...mail, 'mail_1_raw'});
  });
}
