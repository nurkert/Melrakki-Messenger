// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What closing the window does on a computer, and what goes on without it.
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:app/src/brand.g.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/media/recording.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/notices/system_notices.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show LockPolicy;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

final _linux = TargetPlatformVariant.only(TargetPlatform.linux);
final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

const _goesOn = '${Brand.shortName} goes on in the background';

void main() {
  Future<AppTester> open(
    WidgetTester tester, {
    void Function(AppTester app)? prepare,
    bool isProtected = true,
  }) async {
    final app = await AppTester.create(tester);
    await (isProtected ? app.createVault() : app.createOpenVault());
    app
      ..account = FakeAccount(
        chats: [
          chat('a', name: 'Ben', contactId: ben, last: message('Hi')),
          chat('b', name: 'Harz', isDirect: false),
        ],
      )
      ..idle = Duration.zero
      ..sound = FakeSound(tester)
      ..window = {...?app.window, 'drag': true};
    prepare?.call(app);
    await app.start();
    isProtected
        ? await app.unlock()
        : await app.until(() => app.phase is Unlocked);
    await app.settle();
    return app;
  }

  /// The system asks whether the window may close, as Flutter does on Linux.
  /// What the runner says about it follows.
  Future<AppExitResponse> close(AppTester app) async {
    AppExitResponse? said;
    unawaited(
      app.tester.binding.handleRequestAppExit().then((answer) => said = answer),
    );
    await app.until(() => said != null);
    if (said == AppExitResponse.cancel) {
      expect(app.windowCalls.last.method, 'hide');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        app.tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.report({'open': false});
    }
    return said!;
  }

  Future<void> reopen(AppTester app) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      app.tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.report({'open': true});
  }

  Future<void> tell(AppTester app, String chat) async {
    app.account.tell(chat, [message('Are you there?')]);
    await app.tester.pump(NoticeKeeper.pause);
    await app.settle();
  }

  group('on Linux', () {
    testWidgets('the app goes on and says so, once', variant: _linux, (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(find.text('Ben').first);
      expect(await close(app), AppExitResponse.cancel);
      expect(app.phase, isA<Unlocked>());
      expect(app.notices.lines.single, startsWith(_goesOn));

      // Also of the chat that is still open behind the closed window.
      await tell(app, 'a');
      expect(app.notices.lines, hasLength(2));
      app.notices.click('New message');
      await reopen(app);
      final content = (app.phase as Unlocked).content;
      expect(content.read(openChatProvider), 'a');
      expect(app.notices.shown, isEmpty);

      expect(await close(app), AppExitResponse.cancel);
      expect(app.notices.shown, isEmpty);
      await reopen(app);
      expect(app.endings, 0);
    });

    testWidgets('it ends with the lock', variant: _linux, (tester) async {
      final app = await open(tester);
      await close(app);
      await tell(app, 'a');
      app.computerLocks.add(null);
      await app.until(() => app.endings > 0);
      expect(app.endings, 1);
      expect(app.phase, isA<Locked>());
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('a lock in an open window does not end it', variant: _linux, (
      tester,
    ) async {
      final app = await open(tester);
      await close(app);
      await reopen(app);
      app.computerLocks.add(null);
      await app.until(() => app.phase is Locked);
      expect(app.endings, 0);
      // There is nothing to hear of now.
      expect(await close(app), AppExitResponse.exit);
    });

    final reasons = <String, void Function(AppTester app)>{
      'nothing shows notices': (app) =>
          app.notices.allows = NoticePermission.missing,
      'the desktop does not say that somebody is there': (app) =>
          app.idle = null,
      'only use of the app keeps it open': (app) =>
          app.policy = LockPolicy.workplace,
    };
    for (final MapEntry(key: reason, value: prepare) in reasons.entries) {
      testWidgets('it ends if $reason', variant: _linux, (tester) async {
        final app = await open(tester, prepare: prepare);
        expect(await close(app), AppExitResponse.exit);
        expect(app.phase, isA<Locked>());
      });
    }

    testWidgets('it ends for whoever wants no notices', variant: _linux, (
      tester,
    ) async {
      final app = await open(tester);
      final content = (app.phase as Unlocked).content;
      content.read(noticeLevelProvider.notifier).set(NoticeLevel.off);
      await app.settle();
      expect(await close(app), AppExitResponse.exit);
    });

    testWidgets('without protection it needs nobody', variant: _linux, (
      tester,
    ) async {
      final app = await open(
        tester,
        isProtected: false,
        prepare: (app) => app.idle = null,
      );
      expect(await close(app), AppExitResponse.cancel);
    });

    testWidgets('"Quit" ends it also where closing does not', variant: _linux, (
      tester,
    ) async {
      final app = await open(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await app.until(() => app.endings > 0);
      expect(app.endings, 1);
      expect(app.phase, isA<Locked>());
    });
  });

  testWidgets(
    'the settings say what closing the window does',
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
    (tester) async {
      final app = await open(tester);
      await app.tap(find.bySemanticsLabel('Account'));
      await app.tap(find.widgetWithText(AppRow, 'Notifications'));
      final ends = defaultTargetPlatform == TargetPlatform.windows;
      expect(
        find.textContaining('Closing the window does not'),
        ends ? findsNothing : findsOneWidget,
      );
      expect(
        find.textContaining('Closing the window ends'),
        ends ? findsOneWidget : findsNothing,
      );
      // The row of the contacts behind it is off as well.
      await app.tap(find.text('Off').last);
      expect(find.textContaining('Closing the window'), findsNothing);
    },
  );

  testWidgets('a recording ends with the window, and is kept', variant: _mac, (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Ben').first);
    final content = (app.phase as Unlocked).content;
    final recording = content.read(recordingProvider.notifier);
    await tester.runAsync(() => recording.start('a', isHeld: false));
    await app.until(() => app.sound!.microphone.isOn);
    app.sound!.microphone.speak(const Duration(seconds: 5));
    await app.settle();
    // Hidden or minimized, it goes on.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await app.settle();
    expect(app.sound!.microphone.isOn, isTrue);

    await app.report({'open': false});
    await app.until(
      () => content.read(recordingProvider).kept.containsKey('a'),
    );
    expect(app.sound!.microphone.isOn, isFalse);
    await reopen(app);
  });

  testWidgets('on a Mac the menu brings the window back', variant: _mac, (
    tester,
  ) async {
    final app = await open(tester);
    final registry = ActionScope.registryOf(
      tester.element(find.byType(AppStage).first),
    );
    expect(registry.canRun(AppAction.showWindow), isFalse);
    await app.report({'open': false});
    expect(registry.canRun(AppAction.closeWindow), isFalse);
    // The Dock shows that the app is there.
    expect(app.notices.shown, isEmpty);
    registry.run(AppAction.showWindow);
    await app.settle();
    expect(app.windowCalls.last.method, 'present');
    await app.report({'open': true});
    expect(registry.canRun(AppAction.showWindow), isFalse);
    expect(registry.canRun(AppAction.closeWindow), isTrue);
  });
}
