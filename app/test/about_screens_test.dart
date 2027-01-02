// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the app says about itself, and the page about a vault of a newer
// version: both languages, light and dark, a phone and a computer, large text on
// a small phone, and from right to left. With PICTURES they are written there.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/about/about_dialog.dart';
import 'package:app/src/about/newer_version.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/start_screens.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/about.dart';
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _small = Size(360, 640);

void main() {
  setUpAll(loadPictureFont);

  for (final (name, system, size, scale, brightness, language) in const [
    (
      'phone-light-de',
      TargetPlatform.android,
      phone,
      1.0,
      Brightness.light,
      'de',
    ),
    (
      'phone-dark-en',
      TargetPlatform.android,
      phone,
      1.0,
      Brightness.dark,
      'en',
    ),
    (
      'computer-light-en',
      TargetPlatform.macOS,
      desktop,
      1.0,
      Brightness.light,
      'en',
    ),
    (
      'computer-dark-de',
      TargetPlatform.linux,
      desktop,
      1.0,
      Brightness.dark,
      'de',
    ),
    (
      'small-130-en',
      TargetPlatform.android,
      _small,
      1.3,
      Brightness.light,
      'en',
    ),
    (
      'small-200-de',
      TargetPlatform.android,
      _small,
      2.0,
      Brightness.dark,
      'de',
    ),
  ]) {
    final only = TargetPlatformVariant.only(system);
    final locale = Locale(language);
    final texts = lookupAppLocalizations(locale);

    Future<void> start(AppTester app) => app.start(
      size: size,
      textScale: scale,
      brightness: brightness,
      locale: locale,
    );
    Future<void> shoot(AppTester app, String page, {bool isCut = false}) async {
      expect(app.tester.takeException(), isNull, reason: page);
      await app.picture('$page-$name', isCut: isCut || scale > 1);
    }

    testWidgets('the app about itself, $name', variant: only, (tester) async {
      addParts();
      final app = await AppTester.create(tester);
      app
        ..account = FakeAccount()
        ..assets = NotedAssets(inventedNotes);
      await app.createOpenVault();
      await start(app);
      await app.until(() => app.phase is Unlocked);
      Future<void> back() => app.tap(find.bySemanticsLabel(texts.back).last);

      await app.run(AppAction.openAccount);
      await tester.ensureVisible(find.text(texts.actionOpenAbout));
      await app.settle();
      await shoot(app, '01-account', isCut: true);
      await app.tap(find.text(texts.actionOpenAbout));
      await shoot(app, '02-about');
      await tester.ensureVisible(find.text(texts.copyDetails));
      await app.settle();
      await shoot(app, '03-about-end', isCut: true);
      await app.tap(find.text(texts.aboutNotes));
      await shoot(app, '04-notes');
      await back();
      await app.tap(find.text(texts.aboutLicence));
      await shoot(app, '05-licence');
      await app.tap(find.text(texts.aboutException));
      await app.until(
        () => find.textContaining('Version 1.0').evaluate().isNotEmpty,
      );
      await shoot(app, '06-exception');
      await back();
      await back();
      await app.tap(find.text(texts.aboutParts));
      await app.until(() => find.text('Aurora').evaluate().isNotEmpty);
      await shoot(app, '07-parts');
      await app.tap(find.text('invented-ropes'));
      await shoot(app, '08-part');
      await back();
      await back();
      await app.tap(find.text(texts.newerLook));
      await shoot(app, '09-before');
      app.newestVersion = () async => throw const NotLooked();
      await app.press(texts.newerAsk('github.com'));
      await shoot(app, '10-failed');
      app.newestVersion = () async => '99.0.0';
      await app.press(texts.tryAgain);
      await shoot(app, '11-found');
    });

    testWidgets('a vault of a newer version, $name', variant: only, (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      await app.createOpenVault();
      await app.useWithNewerApp();
      await start(app);
      expect(app.phase, isA<WrittenByNewer>());
      await shoot(app, '12-newer-vault');
    });
  }

  testWidgets(
    'holds from right to left as well',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      addParts();
      final app = await AppTester.create(tester);
      app.assets = NotedAssets(inventedNotes);
      await app.start(size: _small, textScale: 2);
      await app.showMirrored(NewerVaultScreen(onRetry: () {}));
      await app.picture('20-mirrored-vault', isCut: true);
      await app.showMirrored(
        Navigator(
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (context, _, _) => Center(
              child: AppButton(
                label: 'open',
                onPressed: () => openAbout(context),
              ),
            ),
          ),
        ),
      );
      await app.press('open');
      expect(tester.takeException(), isNull);
      await app.picture('21-mirrored-about', isCut: true);
      await app.tap(find.text('What is in this version'));
      expect(tester.takeException(), isNull);
      await app.picture('22-mirrored-notes', isCut: true);
      await app.tap(find.bySemanticsLabel('Back').last);
      await app.tap(find.text('Licences of what is inside'));
      await app.until(() => find.text('Aurora').evaluate().isNotEmpty);
      await app.tap(find.text('Aurora'));
      expect(
        Directionality.of(tester.element(find.text('Light for everybody.'))),
        TextDirection.ltr,
      );
      await app.picture('23-mirrored-part', isCut: true);
    },
  );
}
