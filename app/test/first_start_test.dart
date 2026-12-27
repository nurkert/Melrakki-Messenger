// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the place of the first start shows, and what never stays in it.
import 'package:app/src/setup/setup_controller.dart';
import 'package:app/src/shared/sheet_parts.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/start_parts.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

void main() {
  AppPlaceScene scene(WidgetTester tester) =>
      tester.widgetList<AppSheet>(find.byType(AppSheet)).last.pages.last.scene;

  List<int> lanes(AppPlaceScene scene) => [
    for (final (i, isDone) in scene.lanes.indexed)
      if (isDone) i + 1,
  ];

  test('a lane belongs to its part, not to a count', () {
    expect(lanes(startScene(const {})), isEmpty);
    // Without a passphrase, which will be possible, the first two stay grey.
    expect(lanes(startScene(const {StartPart.account})), [3]);
    expect(
      lanes(startScene(const {StartPart.passphrase, StartPart.identity})),
      [1, 4],
    );
  });

  test('a question that is left out is never done', () {
    const all = SetupStep.values;
    expect(SetupState.doneBefore(all, SetupStep.passphrase), isEmpty);
    expect(SetupState.doneBefore(all, SetupStep.repeat), isEmpty);
    expect(SetupState.doneBefore(all, SetupStep.showKey), {
      StartPart.passphrase,
    });
    final short = [
      for (final step in all)
        if (step.part != StartPart.passphrase) step,
    ];
    expect(SetupState.doneBefore(short, SetupStep.confirmKey), isEmpty);
    expect(const SetupState().plan, isNot(contains(SetupStep.workplace)));
    expect(
      const SetupState(isWorkplace: true, step: SetupStep.passphrase).path,
      [SetupStep.welcome, SetupStep.workplace, SetupStep.passphrase],
    );
  });

  testWidgets('each part that is done colours its lane, and the fox looks away '
      'from a hidden passphrase', (tester) async {
    final app = await AppTester.create(tester);
    app
      ..deviceKeys = TestDeviceKeys()
      ..account = FakeAccount(state: AccountState.signedOut);
    app.account.ownIdentity.status = const IdentityStatus(
      state: IdentityState.missing,
      backup: BackupState.missing,
    );
    await app.start();
    expect(scene(tester).look, AppFoxLook.ahead);
    await app.press('Get started');
    expect(scene(tester).isShy, isFalse);
    await tester.enterText(find.byType(EditableText), 'f');
    await tester.pump();
    expect(scene(tester).isShy, isTrue);
    await app.tap(find.bySemanticsLabel('Show what is typed'));
    expect(scene(tester).isShy, isFalse);
    await app.type(find.byType(EditableText), testPassphrase);
    await app.press('Continue');
    expect(scene(tester).isShy, isFalse, reason: 'nothing is typed here yet');
    expect(lanes(scene(tester)), isEmpty);
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await tester.pump();
    expect(scene(tester).isShy, isTrue);
    await app.press('Continue');
    expect(lanes(scene(tester)), [1]);
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have written it down');
    expect(lanes(scene(tester)), [1]);
    // A group is right here exactly where the vault would take it.
    final typed = tester.widget<WrittenKeyField>(find.byType(WrittenKeyField));
    expect(typed.read('aobl'), 'A0B1');
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Finish');
    await app.until(() => app.phase is Unlocked);
    expect(lanes(scene(tester)), [1, 2]);
    app.account.state = AccountState.online;
    await app.settle();
    expect(lanes(scene(tester)), [1, 2, 3]);

    // Who does it later has three lanes, and one stays grey.
    await app.press('Later');
    await app.arrive();
    AppPlaceScene chats() =>
        tester.widget<AppSheetOpened>(find.byType(AppSheetOpened)).scene;
    expect(lanes(chats()), [1, 2, 3]);
    app.account.ownIdentity.status = allDone;
    await app.settle();
    expect(lanes(chats()), [1, 2, 3, 4]);

    await app.lock();
    await app.settle();
    expect(scene(tester).isAsleep, isTrue);
  });

  testWidgets('no question is answered by a press that was meant for the one '
      'before', (tester) async {
    final app = await AppTester.create(tester);
    await app.start(size: const Size(1280, 1200));
    SetupState now() =>
        ProviderScope.containerOf(tester.element(find.byType(AppSheet)))
            .read(setupProvider);
    // Both arrive before a slow computer draws the next page.
    Future<void> pressTwice(String label) async {
      final button = find.widgetWithText(AppButton, label);
      await tester.tap(button);
      await tester.tap(button);
      await app.settle();
      expect(tester.takeException(), isNull);
    }

    Future<void> enter() =>
        tester.testTextInput.receiveAction(TextInputAction.done);
    await pressTwice('Somebody else manages this device');
    expect(now().step, SetupStep.workplace);
    await pressTwice('Continue');
    expect(now().step, SetupStep.passphrase);
    await app.type(find.byType(EditableText), testPassphrase);
    await enter();
    await enter();
    await tester.pump();
    await tester.pump();
    await enter();
    await app.settle();
    expect(now().step, SetupStep.repeat);
    expect(now().problem, isNull, reason: 'nothing is typed here yet');
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await pressTwice('Continue');
    expect(now().step, SetupStep.showKey);
    await pressTwice('I have written it down');
    expect(now().step, SetupStep.confirmKey);
  });

  testWidgets(
    'a hasty Enter does not go past a repeat that is filled already',
    (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: const Size(1280, 1200));
      await app.press('Get started');
      // In one piece, as from a password manager.
      await tester.enterText(find.byType(EditableText), testPassphrase);
      for (var i = 0; i < 3; i++) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
      }
      await app.settle();
      expect(find.text('Once more, to be safe'), findsOneWidget);
      await app.press('Continue');
      expect(find.byType(AppKeySheet), findsOneWidget);
    },
  );

  testWidgets('only the first arrival has its moment', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(state: AccountState.signedOut);
    await app.start(size: phone);
    await app.unlock();
    app.account.state = AccountState.online;
    await app.settle();
    bool isMoment() =>
        tester.widget<AppSheetOpened>(find.byType(AppSheetOpened)).isMoment;
    expect(isMoment(), isTrue);
    await app.arrive();
    app.newAccount = FakeAccount.new;
    await app.lock();
    await app.unlock();
    expect(isMoment(), isFalse);
  });

  testWidgets('a key on the sheet is gone in the frame in which the app locks, '
      'also while it fades', (tester) async {
    for (final fades in [false, true]) {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account.ownIdentity.status = const IdentityStatus(
        state: IdentityState.missing,
        backup: BackupState.missing,
      );
      await app.start(size: phone);
      await app.unlock();
      await app.press('Set up');
      final group = testRecoveryKey.split(' ').first;
      expect(find.text(group), findsOneWidget);
      if (fades) {
        await tester.tap(find.bySemanticsLabel('Back'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(find.text(group), findsOneWidget, reason: 'it fades');
      }
      app.controller!.lock().ignore();
      await tester.pump();
      expect(app.phase, isA<Locked>());
      expect(find.text(group), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp(group.split('').join(' '))),
        findsNothing,
      );
      await app.lock();
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final reduces in [false, true]) {
    testWidgets('no word of before is in any frame after the lock or in a '
        'covered app, whenever it comes${reduces ? ', without motion' : ''}', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(
            disableAnimations: reduces,
            reduceMotion: reduces,
          );
      Set<String> words() => {
        for (final text in tester.widgetList<RichText>(find.byType(RichText)))
          text.text.toPlainText(),
      };
      late Set<String> ofTheLock;
      for (final (i, covers) in [
        (null, false),
        for (final frames in [0, 1, 3, 6, 11, 18, 30]) ...[
          (frames, false),
          (frames, true),
        ],
      ]) {
        final app = await AppTester.create(tester);
        await app.createVault();
        app
          ..suspendsInBackground = covers
          ..account.ownIdentity.status = const IdentityStatus(
            state: IdentityState.missing,
            backup: BackupState.missing,
          );
        await app.start(size: phone);
        if (i == null) {
          await app.settle();
          ofTheLock = words();
        } else {
          await app.unlock();
          await app.press('Set up');
          await app.press('I have written it down');
          // Back to the page with the key, in the middle of which it comes.
          await tester.tap(find.bySemanticsLabel('Back'));
          for (var frame = 0; frame < i; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          if (covers) {
            tester.binding
              ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
              ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
            // Without a frame that somebody asks for.
            await tester.idle();
            expect(app.phase, isA<Covered>());
            expect(words(), isEmpty, reason: 'covered after $i frames');
            tester.binding
              ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
              ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await app.settle();
          } else {
            app.controller!.lock().ignore();
            for (var frame = 0; frame < 40; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
              expect(
                words().difference(ofTheLock),
                isEmpty,
                reason: 'frame $frame, locked after $i frames',
              );
            }
          }
          await app.lock();
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('no frame is drawn while a page of the app stands still', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.start(size: phone, brightness: Brightness.dark);
    await app.arrive();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
