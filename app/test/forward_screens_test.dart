// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the app says while a vault is brought to a new version and if that does
// not work: both languages, light and dark, a phone and a computer, large text
// on a small phone, and from right to left. With PICTURES they are written
// there.
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/forward_screens.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

const _small = Size(360, 640);

const _failures = [
  VaultNotForward(NotForward.noRoom, missing: 148000000),
  VaultNotForward(NotForward.noRoom),
  VaultNotForward(NotForward.notCopied),
  VaultNotForward(NotForward.putBack),
  VaultNotForward(NotForward.givenUp),
  VaultNotForward(NotForward.unfinished),
  VaultNotForward(NotForward.copyStays),
];

NotForwardScreen _screen(
  VaultNotForward failure, {
  Future<void> Function()? onRetry,
  Future<void> Function()? onWithoutCopy,
  bool isProtected = true,
}) => NotForwardScreen(
  failure: failure,
  onRetry: onRetry ?? () async {},
  onWithoutCopy: onWithoutCopy ?? () async {},
  onLock: isProtected ? () async {} : null,
  onErase: () async {},
);

Widget _navigator(Widget screen) => Navigator(
  // Each page begins anew.
  key: UniqueKey(),
  onGenerateRoute: (_) =>
      PageRouteBuilder<void>(pageBuilder: (_, _, _) => screen),
);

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
      'computer-dark-en',
      TargetPlatform.macOS,
      desktop,
      1.0,
      Brightness.dark,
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
    (
      'small-200-en',
      TargetPlatform.android,
      _small,
      2.0,
      Brightness.light,
      'en',
    ),
  ]) {
    for (final isMirrored in [false, if (scale == 2) true]) {
      final file = '$name${isMirrored ? '-mirrored' : ''}';
      testWidgets(
        'every page holds, $file',
        variant: TargetPlatformVariant.only(system),
        (tester) async {
          final app = await AppTester.create(tester);
          await app.start(size: size, textScale: scale, brightness: brightness);
          Future<void> show(Widget screen, String page) async {
            await app.showAlone(
              _navigator(screen),
              locale: Locale(language),
              direction: isMirrored ? TextDirection.rtl : TextDirection.ltr,
            );
            expect(tester.takeException(), isNull, reason: page);
            await app.picture('$page-$file', isCut: true);
          }

          await show(const BringingForwardScreen(), '0-busy');
          for (final (i, failure) in _failures.indexed) {
            await show(_screen(failure), '${i + 1}-${failure.reason.name}');
          }
          for (final isDamaged in [true, false]) {
            await show(
              CopyLeftScreen(
                isDamaged: isDamaged,
                onRetry: () {},
                onErase: () async {},
              ),
              '8-left-$isDamaged',
            );
          }
          await show(_screen(_failures.first), '8-before');
          await app.tap(
            find.text(
              language == 'de'
                  ? 'Ohne Kopie weitermachen'
                  : 'Go on without a copy',
            ),
          );
          expect(tester.takeException(), isNull);
          await app.picture('9-without-$file', isCut: true);
        },
      );
    }
  }

  testWidgets('each page offers what helps there, and no more', (tester) async {
    final app = await AppTester.create(tester);
    await app.start();
    for (final failure in _failures) {
      for (final isProtected in [true, false]) {
        await app.showAlone(
          _navigator(_screen(failure, isProtected: isProtected)),
        );
        final name = '$failure';
        expect(find.text('Try again'), findsOneWidget, reason: name);
        expect(
          find.text('Go on without a copy'),
          failure.reason == NotForward.noRoom ||
                  failure.reason == NotForward.notCopied
              ? findsOneWidget
              : findsNothing,
          reason: name,
        );
        expect(
          find.text(isProtected ? 'Lock' : 'Erase everything'),
          findsOneWidget,
          reason: name,
        );
      }
    }
  });

  testWidgets('only the button of the question goes on without a copy', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.start();
    var without = 0;
    await app.showAlone(
      _navigator(
        _screen(_failures.first, onWithoutCopy: () async => without++),
      ),
    );
    final texts = tester.widgetList<Text>(find.byType(Text));
    expect(texts.map((t) => t.data).join(' '), matches(RegExp(r'148\sMB')));
    await app.tap(find.text('Go on without a copy'));
    await app.press('Cancel');
    expect(without, 0);
    await app.tap(find.text('Go on without a copy'));
    await app.press('Go on without it');
    expect(without, 1);
  });

  testWidgets('a screen reader hears that something is being done', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.start();
    final handle = tester.ensureSemantics();
    await app.showAlone(_navigator(const BringingForwardScreen()));
    expect(
      find.bySemanticsLabel(RegExp('Getting ready for the new version')),
      findsWidgets,
    );
    expect(app.phase, isNot(isA<Unlocked>()));
    handle.dispose();
  });
}
