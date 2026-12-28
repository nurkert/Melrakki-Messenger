// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Every page about the protection in both languages, light and dark, on a phone
// and a computer, and with large text on a small phone. Nothing may overflow,
// and a finger needs room. With PICTURES they are written to that folder.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/protection/protection.dart';
import 'package:app/src/protection/protection_screens.dart';
import 'package:app/src/protection/unprotect_dialog.dart';
import 'package:app/src/setup/setup_controller.dart';
import 'package:app/src/setup/setup_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

typedef _Look = ({
  String name,
  TargetPlatform system,
  Size size,
  double scale,
  Brightness brightness,
  Locale locale,
});

const _looks = <_Look>[
  (
    name: 'phone-light-de',
    system: TargetPlatform.iOS,
    size: phone,
    scale: 1,
    brightness: Brightness.light,
    locale: Locale('de'),
  ),
  (
    name: 'phone-dark-en',
    system: TargetPlatform.iOS,
    size: phone,
    scale: 1,
    brightness: Brightness.dark,
    locale: Locale('en'),
  ),
  (
    name: 'computer-light-en',
    system: TargetPlatform.macOS,
    size: desktop,
    scale: 1,
    brightness: Brightness.light,
    locale: Locale('en'),
  ),
  (
    name: 'computer-dark-de',
    system: TargetPlatform.macOS,
    size: desktop,
    scale: 1,
    brightness: Brightness.dark,
    locale: Locale('de'),
  ),
  (
    name: 'small-130-de',
    system: TargetPlatform.android,
    size: Size(360, 640),
    scale: 1.3,
    brightness: Brightness.light,
    locale: Locale('de'),
  ),
  (
    name: 'small-200-de',
    system: TargetPlatform.android,
    size: Size(360, 640),
    scale: 2,
    brightness: Brightness.dark,
    locale: Locale('de'),
  ),
];

void main() {
  setUpAll(loadPictureFont);

  testWidgets(
    'from right to left the pages hold as well',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: phone);
      for (final (name, page) in [
        (
          'said',
          ProtectionSaidScreen(
            news: const ProtectionNews(
              ProtectionOutcome.added,
              wasAdding: true,
              hasRemains: true,
            ),
            onRead: () async {},
            onRetry: () async {},
          ),
        ),
        ('ended', EndedAgainScreen(onOpen: () async {}, onErase: () async {})),
        ('changing', const ChangingProtectionScreen(isAdding: true)),
      ]) {
        await app.showMirrored(page);
        expect(tester.takeException(), isNull, reason: name);
        await app.picture('23-mirrored-$name');
      }
      final setup = app.container!.listen(setupProvider, (_, _) {});
      app.container!.read(setupProvider.notifier)
        ..begin()
        ..protectNow()
        ..choosePassphrase(testPassphrase)
        ..repeatPassphrase(testPassphrase)
        ..keyKept();
      await app.showMirrored(const SetupScreen());
      // The groups of a key are read from left to right everywhere.
      final field = tester.widget<AppKeyField>(find.byType(AppKeyField));
      final dots = find.text('····');
      expect(dots, findsNWidgets(13 - field.places!.length));
      expect(Directionality.of(tester.element(dots.first)), TextDirection.ltr);
      await app.picture('23-mirrored-check');
      setup.close();
    },
  );

  for (final look in _looks) {
    final only = TargetPlatformVariant.only(look.system);
    final texts = lookupAppLocalizations(look.locale);

    Future<AppTester> begin(WidgetTester tester, {bool? isProtected}) async {
      final app = await AppTester.create(tester);
      app
        ..newAccount = FakeAccount.new
        ..deviceKeys = TestDeviceKeys();
      if (isProtected ?? false) await app.createVault();
      if (isProtected == false) await app.createOpenVault();
      return app;
    }

    Future<void> start(AppTester app) => app.start(
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
      locale: look.locale,
    );

    Future<void> shoot(AppTester app, String name) =>
        // Large text scrolls, and then an edge cuts through something.
        app.picture('$name-${look.name}', isCut: look.scale > 1);

    void answerCopies(WidgetTester tester) {
      const channel = MethodChannel('app/device_help');
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (_) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    testWidgets('the first start, ${look.name}', variant: only, (tester) async {
      answerCopies(tester);
      final app = await begin(tester);
      await start(app);
      await shoot(app, '01-welcome');
      await app.press(texts.welcomeBegin);
      await shoot(app, '02-choice');
      await app.press(texts.protectNotNow);
      await shoot(app, '03-later');
      await app.press(texts.protectNow);
      await app.choosePassphrase();
      final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
      await app.press(texts.keyCopy);
      await shoot(app, '04-key');
      await app.press(texts.setupKeyWritten);
      await shoot(app, '05-check');
      final places = tester
          .widget<AppKeyField>(find.byType(AppKeyField))
          .places!;
      final groups = key.split('-');
      await tester.enterText(
        find.byType(EditableText),
        '${groups[places[0]]}-ZZZZ',
      );
      await app.press(texts.setupCreate);
      await shoot(app, '06-check-wrong');
      await tester.enterText(find.byType(EditableText), key);
      await app.settle();
      await shoot(app, '07-check-whole');
    });

    testWidgets(
      'above the chats and in the account, ${look.name}',
      variant: only,
      (tester) async {
        final app = await begin(tester, isProtected: false);
        StartRecord(app.root, process: '1').opened(null);
        await start(app);
        await app.until(() => app.phase is Unlocked);
        await shoot(app, '08-ended');
        app.container!.read(lastEndProvider.notifier).say(null);
        await app.lock();
        await tester.pumpWidget(const SizedBox());
        app.container!.dispose();
        await start(app);
        await app.until(() => app.phase is Unlocked);
        expect(find.text(texts.protectNote), findsOneWidget);
        await shoot(app, '09-reminder');
        ActionScope.registryOf(tester.element(find.byType(AppSplit)))
            .run(AppAction.openAccount);
        await app.settle();
        await tester.ensureVisible(find.text(texts.protectRowText));
        await app.settle();
        await shoot(app, '10-account');
        await app.tap(find.text(texts.protectRowText));
        expect(find.byType(SetupScreen), findsOneWidget);
        await shoot(app, '11-protect');
      },
    );

    testWidgets('the change and its end, ${look.name}', variant: only, (
      tester,
    ) async {
      final app = await begin(tester);
      await start(app);
      Future<void> show(String name, AppPhase phase) async {
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        app.controller!.state = phase;
        await app.settle();
        await shoot(app, name);
      }

      for (final isAdding in [true, false]) {
        await show(
          '12-changing-${isAdding ? 'add' : 'remove'}',
          ChangingProtection(isAdding: isAdding),
        );
      }
      for (final (name, news) in const [
        (
          '13-no-room',
          ProtectionNews(
            ProtectionOutcome.diskFull,
            wasAdding: true,
            room: 2100000000,
            canRetry: true,
          ),
        ),
        (
          '14-protected',
          ProtectionNews(ProtectionOutcome.added, wasAdding: true),
        ),
        (
          '15-old-key-left',
          ProtectionNews(
            ProtectionOutcome.added,
            wasAdding: true,
            hasRemains: true,
          ),
        ),
        (
          '16-gone',
          ProtectionNews(ProtectionOutcome.removed, wasAdding: false),
        ),
      ]) {
        await show(name, ProtectionSaid(news));
      }
      await show('17-key-not-released', const KeyNotReleased());
      await show('20-not-all-gone', const KeyNotReleased(eraseFailed: true));
      await show('21-cannot-read', const StartFailed(canErase: true));
      app.container!
          .read(lastEndProvider.notifier)
          .say(const LastEnd(report: 'invented'));
      await show('22-ended-again', const EndedAgain());
      expect(tester.takeException(), isNull);
    });

    testWidgets('taking it away, ${look.name}', variant: only, (tester) async {
      final app = await begin(tester, isProtected: true);
      await start(app);
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await app.press(texts.lockOpen);
      await app.until(() => app.phase is Unlocked);
      ActionScope.registryOf(tester.element(find.byType(AppSplit)))
          .run(AppAction.openAccount);
      await app.settle();
      await app.tap(find.text(texts.unprotectTitle));
      await app.until(
        () => find
            .descendant(
              of: find.byType(UnprotectDialog),
              matching: find.byType(EditableText),
            )
            .evaluate()
            .isNotEmpty,
      );
      await shoot(app, '18-take-away');
      await app.tap(find.text(texts.lockUseRecovery));
      await shoot(app, '19-take-away-key');
    });
  }
}
