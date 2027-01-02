// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/start/app_controller.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

void main() {
  const title = 'A newer version has been here';

  for (final file in [VaultSession.mainDatabase, 'matrix_work', 'mail_1']) {
    testWidgets('says that a newer version has written $file', (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      final before = await app.useWithNewerApp(file: file);
      await app.start();
      expect(app.phase, isA<Locked>());
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await app.press('Unlock');
      await app.until(() => app.phase is WrittenByNewer);
      expect(find.text(title), findsOneWidget);
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
      // The way to it is on the lock screen.
      expect(find.text('Erase everything'), findsNothing);
      expect(app.accountProfiles, isEmpty);
      expect(app.databases(), before);

      await app.press('Try again');
      await app.until(() => app.phase is Locked);
      expect(find.byType(EditableText), findsOneWidget);
    });
  }

  testWidgets('says it without a question where nothing is protected', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createOpenVault();
    final before = await app.useWithNewerApp();
    await app.start();
    expect(app.phase, isA<WrittenByNewer>());
    expect((app.phase as WrittenByNewer).canErase, isTrue);
    expect(find.text(title), findsOneWidget);
    expect(app.databases(), before);
    await app.press('Try again');
    await app.until(() => app.phase is WrittenByNewer);
    expect(app.databases(), before);
  });

  testWidgets('a lock of the computer meanwhile says nothing', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    await app.useWithNewerApp();
    await app.start();
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await tester.tap(find.text('Unlock'));
    app.computerLocks.add(null);
    await app.until(
      () => app.phase is! Locked || (app.phase as Locked).isInterrupted,
    );
    expect(app.phase, isA<Locked>());
    expect(find.text(title), findsNothing);
  });
}
