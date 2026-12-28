// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The first start and the lock in every window, with every setting, and in the
// middle of a change. A layout that does not fit throws, which fails here. To
// look at them, see screens_test.dart.
import 'dart:math';

import 'package:app/src/lock/lock_screen.dart';
import 'package:app/src/setup/setup_controller.dart';
import 'package:app/src/setup/setup_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show Slot;
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

void main() {
  setUpAll(loadPictureFont);
  final onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
  final onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

  Finder button(String label) => find.widgetWithText(AppButton, label);

  /// Pictures of a change: so many, one every [ms].
  Future<void> film(
    AppTester app,
    String name, {
    int count = 6,
    int ms = 80,
  }) async {
    for (var i = 0; i < count; i++) {
      await app.tester.pump(Duration(milliseconds: ms));
      await app.picture('mid-$name-$i', isCut: true);
    }
    await app.settle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('changes on a phone, ${brightness.name}', variant: onPhone, (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.deviceKeys = TestDeviceKeys();
      await app.start(size: phone, brightness: brightness);
      final name = 'phone-${brightness.name}';
      await tester.tap(button('Get started'));
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 291 * 2);
      await film(app, '$name-begin');
      await app.press('Protect now');
      await app.choosePassphrase();
      final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
      await app.keyboard(0);
      // Under a finger.
      final finger = await tester.startGesture(const Offset(4, 300));
      for (var i = 0; i < 6; i++) {
        await finger.moveBy(const Offset(40, 0));
        await tester.pump(const Duration(milliseconds: 16));
        if (i.isOdd) await app.picture('mid-$name-finger-$i', isCut: true);
      }
      await finger.moveBy(const Offset(-240, 0));
      await tester.pump(const Duration(milliseconds: 500));
      await finger.up();
      await app.settle();
      await app.press('I have kept it');
      await tester.enterText(find.byType(EditableText), key);
      app.account = FakeAccount(state: AccountState.signedOut);
      await app.press('Finish');
      await app.until(() => app.phase is Unlocked);
      // The moment before the chats.
      app.account.state = AccountState.online;
      await tester.pump();
      await film(app, '$name-end', count: 14, ms: 200);
      await app.arrive();
      await app.picture('mid-$name-chats');
      app.controller!.lock().ignore();
      await tester.pump();
      await film(app, '$name-lock');
      await app.lock();
      await app.unlock();
    });

    testWidgets('changes on a computer, ${brightness.name}', variant: onMac, (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.newAccount = () => FakeAccount(
        chats: [
          for (final name in ['Ben Brandt', 'Mira Yılmaz', 'Hut in January'])
            chat(name, name: name, last: message('A last word')),
        ],
      );
      await app.start(brightness: brightness);
      final name = 'desktop-${brightness.name}';
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      for (var i = 0; app.phase is! Unlocked && i < 500; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      await film(app, '$name-open', count: 8);
      app.controller!.lock().ignore();
      await tester.pump();
      await film(app, '$name-lock');
      await app.lock();
    });
  }

  for (final (name, size) in const [
    ('4-3', Size(1600, 1200)),
    ('very-wide', Size(2560, 900)),
    ('smallest', Size(420, 520)),
    ('tablet-upright', Size(768, 1024)),
    ('strip', Size(1400, 420)),
  ]) {
    testWidgets('fits a window of $name', variant: onMac, (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: size, brightness: Brightness.dark);
      await app.picture('window-$name-1');
      await app.press('Get started');
      await app.press('Protect now');
      await app.picture('window-$name-2');
      await app.choosePassphrase();
      await app.picture('window-$name-3');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fits a phone on its side, also above the keyboard', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.start(size: const Size(844, 390));
    await app.picture('side-1');
    await app.press('Get started');
    await app.press('Protect now');
    await app.keyboard(200);
    await app.picture('side-2');
    final sheet = tester.getRect(find.byType(EditableText));
    expect(sheet.bottom, lessThan(190));
    expect(tester.getRect(button('Continue')).bottom, lessThan(190));
  }, variant: onPhone);

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets(
      'the group that is typed is in view, whichever is asked, at $scale',
      variant: onPhone,
      (tester) async {
        final app = await AppTester.create(tester);
        app.deviceKeys = TestDeviceKeys();
        await app.start(size: const Size(360, 640), textScale: scale);
        await app.press('Get started');
        await app.press('Protect now');
        await app.choosePassphrase();
        final setup = app.container!.read(setupProvider.notifier);
        final chance = setup.chance = _Chosen();
        final seen = <String>{};
        for (var i = 0; i < 80; i++) {
          // Every choice once, and never a group twice in a row, which the app
          // would not ask for.
          chance.choose([i % 4, 4 + i % 5, 9 + (i + i ~/ 20) % 4]);
          // As the button on the page of the key.
          setup.keyKept();
          await app.settle();
          await app.keyboard(260);
          final places = tester
              .widget<AppKeyField>(find.byType(AppKeyField))
              .places!;
          seen.add('$places');
          for (final (n, place) in places.indexed) {
            await tester.enterText(
              find.byType(EditableText),
              '${'ABCD-' * n}AB',
            );
            await app.settle();
            final group = tester.getRect(_group(place));
            expect(group.top, greaterThan(60), reason: '$places, $n');
            expect(
              group.bottom,
              lessThanOrEqualTo(tester.getRect(button('Finish')).top),
              reason: '$places, $n',
            );
          }
          setup.back();
          await app.settle();
        }
        expect(seen, hasLength(80));
      },
    );
  }

  for (final (name, scale, contrast) in [
    ('huge', 2.0, false),
    ('largest', 3.1, false),
    ('contrast', 1.0, true),
  ]) {
    testWidgets('every page at 360 with $name', variant: onPhone, (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(highContrast: contrast);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await AppTester.create(tester);
      app
        ..deviceKeys = TestDeviceKeys()
        ..account = FakeAccount(state: AccountState.signedOut);
      await app.start(
        size: const Size(360, 640),
        textScale: scale,
        locale: const Locale('de'),
      );
      var page = 0;
      Future<void> look(String next) async {
        await app.picture('$name-${page++}', isCut: true);
        final way = button(next).last;
        final needsScrolling = tester.getRect(way).bottom > 640;
        // Either in reach, or at the end of what has to be read.
        if (!needsScrolling) {
          expect(tester.getRect(way).top, greaterThan(60), reason: '$page');
        }
        expect(tester.takeException(), isNull);
        await app.press(next);
      }

      await app.press('Dieses Gerät verwaltet jemand anderes');
      await look('Weiter');
      await app.keyboard(260);
      // Before anything is typed.
      final field = tester.getRect(find.byType(EditableText));
      expect(field.top, greaterThan(60));
      expect(field.bottom, lessThan(tester.getRect(button('Weiter')).top));
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await look('Weiter');
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await look('Weiter');
      final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
      await app.keyboard(0);
      await look('Ich habe ihn aufbewahrt');
      await app.keyboard(260);
      // The group that is typed is in view, and then what is wrong with it.
      void isSeen(Finder finder) {
        final place = tester.getRect(finder);
        expect(place.top, greaterThan(60));
        expect(
          place.bottom,
          lessThanOrEqualTo(tester.getRect(button('Fertigstellen')).top),
        );
      }

      // Without a font every letter is a square, and the button alone fills
      // the room then.
      final isLegible = scale < 3 || drawsLetters;
      final places = tester
          .widget<AppKeyField>(find.byType(AppKeyField))
          .places!;
      await tester.enterText(find.byType(EditableText), 'abc');
      await app.settle();
      if (isLegible) isSeen(_group(places.first));
      // From the fourth letter on it is the next one.
      await tester.enterText(find.byType(EditableText), 'abcd');
      await app.settle();
      if (isLegible) isSeen(_group(places[1]));
      await look('Fertigstellen');
      // With huge text it is higher than the room, and begins at its top.
      final trouble = tester.getRect(
        find.textContaining('ist nicht die gezeigte'),
      );
      expect(trouble.top, inInclusiveRange(60, 240));
      await tester.enterText(find.byType(EditableText), key);
      await look('Fertigstellen');
      await app.until(() => app.phase is Unlocked);
      final desk = FakeSignUp(SignUpNeed.values);
      app.account.desk = desk;
      await app.tap(find.bySemanticsLabel(RegExp('^Anbieter ')));
      await app.keyboard(260);
      await tester.enterText(find.byType(EditableText), 'example.org');
      await look('Übernehmen');
      await app.keyboard(0);
      await look('Ich habe schon eins');
      await app.keyboard(260);
      await tester.enterText(find.byType(EditableText).last, 'invented');
      await app.picture('$name-${page++}', isCut: true);
      expect(tester.takeException(), isNull);
      await app.tap(find.bySemanticsLabel('Zurück'));
      await app.keyboard(0);
      await look('Konto erstellen');
      await app.keyboard(260);
      await tester.enterText(find.byType(EditableText), 'friend');
      await look('Weiter');
      await app.keyboard(0);
      await app.tap(find.text('Ich habe es gelesen und stimme zu'));
      await look('Weiter');
      await app.keyboard(260);
      await tester.enterText(find.byType(EditableText), 'anna@example.org');
      await look('Mail schicken');
      await app.keyboard(0);
      await look('Weiter');
      await app.keyboard(260);
      await tester.enterText(find.byType(EditableText).first, 'mira');
      await tester.pump(const Duration(seconds: 1));
      await tester.enterText(find.byType(EditableText).last, 'invented');
      await app.picture('$name-${page++}', isCut: true);
      expect(tester.takeException(), isNull);
      await app.keyboard(0);
      app.account.ownIdentity.status = const IdentityStatus(
        state: IdentityState.missing,
        backup: BackupState.missing,
      );
      app.account.state = AccountState.online;
      await app.settle();
      await look('Einrichten');
      await look('Ich habe ihn aufbewahrt');
      await app.keyboard(260);
      await tester.enterText(find.byType(EditableText), testRecoveryKey);
      await look('Einrichten');
      await app.keyboard(0);
      await look('Fertig');
      await app.arrive();
      await app.lock();
      await app.settle();
      await app.picture('$name-${page++}', isCut: true);
      await app.press('Passwort verwenden');
      await app.press('Passwort vergessen');
      await app.picture('$name-${page++}', isCut: true);
    });
  }

  for (final (name, size, locale, scale, brightness) in [
    ('phone', const Size(360, 740), const Locale('de'), 2.0, Brightness.dark),
    (
      'phone en',
      const Size(360, 740),
      const Locale('en'),
      2.0,
      Brightness.light,
    ),
    ('desktop', desktop, const Locale('en'), 1.0, Brightness.light),
  ]) {
    testWidgets('the lock says that it was interrupted, $name', (tester) async {
      for (final ways in [
        {Slot.passphrase, Slot.recovery},
        {Slot.device, Slot.passphrase, Slot.recovery},
      ]) {
        final app = await AppTester.create(tester);
        await app.start(
          size: size,
          locale: locale,
          textScale: scale,
          brightness: brightness,
        );
        await app.showAlone(
          LockScreen(ways: ways, isInterrupted: true),
          locale: locale,
        );
        expect(find.byType(AppNotice), findsOneWidget);
        await app.picture(
          'interrupted-${name.replaceAll(' ', '-')}-${ways.length}',
          isCut: true,
        );
        expect(tester.takeException(), isNull);
      }
    }, variant: name == 'desktop' ? onMac : onPhone);
  }

  testWidgets('from right to left the sheet stands at the left', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.start();
    await app.showMirrored(const SetupScreen());
    expect(tester.getRect(button('Get started')).right, lessThan(640));
    await app.picture('mirrored-1');
    await app.press('Get started');
    await app.press('Protect now');
    await app.picture('mirrored-2');
    final back = tester.getCenter(find.bySemanticsLabel('Back'));
    expect(back.dx, greaterThan(640));
    await app.showMirrored(const LockScreen(ways: {Slot.passphrase}));
    await app.picture('mirrored-lock');
  }, variant: onMac);
}

/// Where group [place] of the key is typed.
Finder _group(int place) => find.byWidgetPredicate(
  (widget) => widget is MetaData && widget.metaData == place,
);

/// Chooses what a test says, of what is left to choose from.
final class _Chosen implements Random {
  List<int> _before = const [];
  List<int> _next = const [];
  var _part = 0;

  /// The places in the key, one from each third.
  void choose(List<int> places) {
    _before = _next;
    _next = places;
    _part = 0;
  }

  @override
  int nextInt(int max) {
    final from = const [0, 4, 9][_part];
    final place = _next[_part];
    final isLater = _before.isNotEmpty && _before[_part] < place;
    _part++;
    return place - from - (isLater ? 1 : 0);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
