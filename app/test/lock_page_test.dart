// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How the lock page looks and moves. What it protects is in lock_test.dart.
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/lock/lock_screen.dart';
import 'package:app/src/lock/unlock_controller.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/layers/app_place.dart' show AppPlaceState;
import 'package:app_vault/app_vault.dart' show Slot;
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _frame = Duration(milliseconds: 16);
final _onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  AppPlaceState place(WidgetTester tester) =>
      tester.state(find.byType(AppPlace));
  Finder button(String label) => find.widgetWithText(AppButton, label);

  /// Refused once by the system, so that the page stands there.
  Future<AppTester> refused(
    WidgetTester tester, {
    Size size = phone,
    EdgeInsets safe = EdgeInsets.zero,
  }) async {
    final app = await AppTester.create(tester);
    app
      ..deviceKeys = TestDeviceKeys()
      ..newAccount = () => FakeAccount(
        chats: [chat('a', name: 'Ben Brandt', last: message('a last word'))],
      );
    await app.createVault(deviceSlot: true);
    app.deviceKeys!.refuses = true;
    await app.start(size: size, safe: safe);
    await app.until(
      () => find.text('Use the passphrase').evaluate().isNotEmpty,
    );
    return app;
  }

  Future<void> press(AppTester app, String label) async {
    await app.tester.tap(button(label));
    await app.tester.pump();
  }

  /// Until the vault is open, without a frame that shows more than that.
  Future<void> opened(AppTester app) async {
    for (var i = 0; app.phase is! Unlocked; i++) {
      if (i > 500) fail('never opens');
      await app.tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await app.tester.pump(const Duration(milliseconds: 1));
    }
  }

  testWidgets('the sign stands still while words and buttons go and come', (
    tester,
  ) async {
    final app = await refused(tester);
    final sign = place(tester).sign;
    expect(sign.center, phone.center(Offset.zero));
    final title = find.textContaining('is locked');
    final (words, way) = (
      tester.getRect(title),
      tester.getRect(button('Use the passphrase')),
    );
    final answer = Completer<void>();
    app.deviceKeys!.thinking = answer.future;
    await press(app, 'Open with biometrics');
    for (var i = 0; i < 12; i++) {
      expect(place(tester).sign, sign);
      expect(tester.getRect(title), words, reason: 'they fade in their place');
      expect(tester.getRect(button('Use the passphrase')), way);
      await tester.pump(_frame);
    }
    expect(find.byType(AppCover), findsNothing, reason: 'nothing pops up');
    answer.complete();
    await app.until(() => find.byType(AppNotice).evaluate().isNotEmpty);
    expect(place(tester).sign, sign);
  }, variant: _onPhone);

  testWidgets('with a keyboard on a small phone the field and its button stay '
      'in sight, and the sign comes back afterwards', (tester) async {
    const size = Size(320, 568);
    final app = await refused(
      tester,
      size: size,
      safe: const EdgeInsets.only(top: 20),
    );
    final sign = place(tester).sign;
    await app.press('Use the passphrase');
    await app.keyboard(253);
    void fits() {
      final field = tester.getRect(find.byType(AppTextField));
      final open = tester.getRect(button('Unlock'));
      expect(open.bottom, lessThan(size.height - 253));
      expect(field.top, greaterThan(20));
      expect(
        tester.getRect(find.byType(EditableText)).bottom,
        lessThan(open.top),
      );
      if (place(tester).sign.width > 0) {
        expect(place(tester).sign.top, greaterThanOrEqualTo(20));
        expect(
          place(tester).sign.bottom,
          lessThanOrEqualTo(place(tester).rect.top),
        );
      }
    }

    fits();
    await app.keyboard(0);
    await app.tap(find.bySemanticsLabel('Back'));
    expect(place(tester).sign, sign);
    await app.press('Use the passphrase');
    await app.keyboard(253);
    await tester.enterText(find.byType(EditableText), 'wrong');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.until(
      () => find.textContaining('not right').evaluate().isNotEmpty,
    );
    fits();
  }, variant: _onPhone);

  group('says everything in German and large', () {
    for (final (size, scale) in const [
      (Size(320, 568), 1.0),
      (Size(360, 740), 2.0),
      (Size(844, 390), 1.0),
      (Size(390, 844), 3.0),
    ]) {
      for (final ways in [
        {Slot.device, Slot.passphrase, Slot.recovery},
        {Slot.passphrase, Slot.recovery},
        {Slot.recovery},
      ]) {
        testWidgets('$size, $scale, ${ways.length} ways', variant: _onPhone, (
          tester,
        ) async {
          final app = await AppTester.create(tester);
          await app.createVault();
          await app.start(size: size, textScale: scale);
          for (final state in [
            for (final problem in UnlockProblem.values)
              UnlockState(problem: problem),
            const UnlockState(wait: Duration(minutes: 59, seconds: 59)),
            const UnlockState(isBusy: true),
            null,
          ]) {
            final screen = LockScreen(
              key: UniqueKey(),
              ways: ways,
              wasOpen: true,
              isInterrupted: state == null,
            );
            await app.showAlone(screen, locale: const Locale('de'));
            if (state != null) {
              app.container!
                      .read(unlockProvider.notifier)
                      // The page has no other way to every state.
                      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
                      .state =
                  state;
              await app.settle();
            }
            expect(tester.takeException(), isNull, reason: '$state');
            final open = tester.getRect(
              find
                  .descendant(
                    of: find.byType(AppSheet),
                    matching: find.byType(AppButton),
                  )
                  .last,
            );
            expect((Offset.zero & size).overlaps(open), isTrue);
            final (:sign, :rect) = (
              sign: place(tester).sign,
              rect: place(tester).rect,
            );
            expect(rect.top, greaterThanOrEqualTo(0));
            expect(rect.bottom, lessThanOrEqualTo(size.height));
            if (sign.width > 0) expect(sign.bottom, lessThan(rect.top));
          }
          await app.container!.read(appControllerProvider.notifier).lock();
        });
      }
    }
  });

  testWidgets('a screen reader hears title, notice, field, button and ways', (
    tester,
  ) async {
    final app = await refused(tester);
    await app.press('Open with biometrics');
    await app.until(() => find.byType(AppNotice).evaluate().isNotEmpty);
    List<String> heard(List<String> parts) {
      final all = [
        for (final node in tester.semantics.simulatedAccessibilityTraversal())
          node.label,
      ].join('\n');
      return [...parts]..sort((a, b) => all.indexOf(a) - all.indexOf(b));
    }

    var order = [
      'is locked',
      'did not confirm',
      'Open with biometrics',
      'Use the passphrase',
    ];
    expect(heard([...order.reversed]), order);
    await app.press('Use the passphrase');
    final texts = AppLocalizations.of(tester.element(find.byType(AppSheet)));
    order = ['is locked', texts.lockText, texts.passphrase, 'Unlock'];
    expect(heard([...order.reversed]), order);
  }, variant: _onPhone);

  for (final reduces in [false, true]) {
    testWidgets('leads into the chats without a landscape in between'
        '${reduces ? ', without motion' : ''}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(
            disableAnimations: reduces,
            reduceMotion: reduces,
          );
      final app = await refused(tester);
      app.deviceKeys!.refuses = false;
      await press(app, 'Open with biometrics');
      await opened(app);
      final at = place(tester);
      final sign = at.sign;
      var shown = at.signShown;
      for (var i = 0; !at.isCovered; i++) {
        if (i > 60) fail('takes too long');
        expect(at.plain, 1, reason: 'frame $i');
        expect(at.sign, sign);
        expect(at.signShown, lessThanOrEqualTo(shown));
        shown = at.signShown;
        await tester.pump(_frame);
      }
      expect(shown, 0);
      expect(find.text('Ben Brandt'), findsOneWidget);

      // And back: the first frame has nothing but the page.
      tester.binding.scheduleFrame();
      await tester.pump();
      app.controller!.lock().ignore();
      await tester.pump();
      expect(find.text('Ben Brandt'), findsNothing);
      expect((at.plain, at.presence.value), (1, 0));
      expect(at.sign, sign);
      await app.settle();
      expect(at.signShown, 1);
    }, variant: _onPhone);
  }

  testWidgets('in a window the sign is gone before the other fox comes', (
    tester,
  ) async {
    final app = await refused(tester, size: desktop);
    final at = place(tester);
    expect(at.sign.center, desktop.center(Offset.zero));
    expect(at.rect.center.dx, desktop.width / 2);
    expect(at.rect.top - at.sign.bottom, lessThan(24), reason: 'one group');
    app.deviceKeys!.refuses = false;
    await press(app, 'Open with Touch ID');
    await opened(app);
    for (var i = 0; at.plain > 0; i++) {
      if (i > 60) fail('takes too long');
      if (at.plain < 0.8) expect(at.signShown, 0);
      expect(at.rect, const Rect.fromLTWH(10, 10, 308, 780));
      await tester.pump(_frame);
    }
    app.controller!.lock().ignore();
    await tester.pump();
    expect((at.plain, at.presence.value), (1, 0));
    await app.settle();
  }, variant: _onMac);
}
