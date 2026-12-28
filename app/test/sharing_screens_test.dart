// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the user's devices share, the other version of a text, and the way to a
// new recovery key, in the looks of screens_test.dart, which also says how to
// see the pictures.
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/identity/identity_screen.dart';
import 'package:app/src/sharing/sharing_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

const _narrow = (
  name: 'phone-huge',
  locale: Locale('de'),
  size: Size(360, 640),
  scale: 2.0,
  brightness: Brightness.dark,
);

void main() {
  setUpAll(loadPictureFont);

  for (final look in [...looks, _narrow]) {
    final german = look.locale.languageCode == 'de';
    String t(String en, String de) => german ? de : en;
    final isDesktop = look.size == desktop;
    final variant = TargetPlatformVariant.only(
      isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    );

    Future<AppTester> open(WidgetTester tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      DateTime at(int minutes) =>
          DateTime.now().subtract(Duration(minutes: minutes));
      final last = message(
        t('Who brings the raclette?', 'Wer bringt das Raclette mit?'),
        time: at(4),
      );
      app.account =
          FakeAccount(
              chats: [
                chat(
                  'a',
                  name: t('Harz in January', 'Harz im Januar'),
                  isDirect: false,
                  last: last,
                ),
                chat('b', name: 'Mira'),
              ],
              messages: {
                'a': [
                  last,
                  message(
                    t('I am there at seven', 'Bin um sieben da'),
                    time: at(9),
                  ),
                  message(t('Great', 'Super'), sender: anna, time: at(12)),
                ],
              },
            )
            ..otherDrafts['a'] = Draft(
              t(
                'I can bring ours, but it only has six pans. Somebody would '
                    'have to come by with a second one, and with a long cable, '
                    'because the kitchen has a single socket.',
                'Ich kann unseres mitbringen, der hat aber nur sechs Pfännchen. '
                    'Jemand müsste einen zweiten dabeihaben, und ein langes '
                    'Kabel, weil die Küche nur eine Steckdose hat.',
              ),
            )
            ..storedDrafts[anna] = {
              'a': Draft(t('I can bring ours', 'Ich bringe unseres mit')),
            }
            ..sharing = (FakeSharing()
              ..status = SharingStatus(
                state: SharingState.active,
                lastDone: at(2),
              ));
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      return app;
    }

    testWidgets('the other version ${look.name}', (tester) async {
      final app = await open(tester);
      await app.tap(find.text(t('Harz in January', 'Harz im Januar')).first);
      await app.picture('draft-1-bar-${look.name}', isCut: true);
      final line = find.text(t('Other version', 'Zweite Fassung'));
      line.evaluate().isNotEmpty
          ? await app.tap(line)
          : await app.press(t('Delete', 'Löschen'));
      await app.picture('draft-2-dialog-${look.name}', isCut: true);
      await app.tap(find.widgetWithText(AppButton, t('Swap', 'Tauschen')).last);
      await app.picture('draft-3-swapped-${look.name}', isCut: true);
    }, variant: variant);

    testWidgets('sharing ${look.name}', (tester) async {
      final app = await open(tester);
      await app.tap(find.bySemanticsLabel(t('Account', 'Konto')).first);
      expect(find.byType(AccountDialog), findsOneWidget);
      await tester.ensureVisible(find.byType(SharingRow));
      await app.settle();
      await app.picture('sharing-0-row-${look.name}', isCut: true);
      await app.tap(find.byType(SharingRow));
      final sharing = app.account.sharing!;
      for (final state in SharingState.values) {
        sharing.status = SharingStatus(
          state: state,
          lastDone: DateTime.now().subtract(const Duration(minutes: 2)),
        );
        await app.settle();
        await app.picture('sharing-1-${state.name}-${look.name}', isCut: true);
      }
      sharing.status = const SharingStatus(
        state: SharingState.active,
        full: {SharedKind.drafts},
        newer: {SharedKind.shortcuts},
        unreadable: {SharedKind.pins},
        isRecoverable: false,
      );
      await app.settle();
      await app.picture('sharing-2-trouble-${look.name}', isCut: true);
      await app.press(t('Enter the key', 'Schlüssel eingeben'));
      await app.picture('sharing-3-key-${look.name}', isCut: true);
      await app.tap(find.bySemanticsLabel(t('Back', 'Zurück')).last);
      await app.press(t('Stop sharing', 'Teilen beenden'));
      await app.tap(
        find.text(t('On all your devices', 'Auf allen deinen Geräten')),
      );
      await app.picture('sharing-4-stop-${look.name}', isCut: true);
    }, variant: variant);

    testWidgets('shortcuts from another device ${look.name}', (tester) async {
      final app = await open(tester);
      for (final (action, combo) in [
        (AppAction.openPalette, 'primary+J'),
        (AppAction.newConversation, null),
      ]) {
        app.account.sharing!.receive(
          SharedKind.shortcuts,
          '${keySystem.name}/${action.name}',
          {'combo': combo},
        );
      }
      await app.settle();
      ActionScope.registryOf(tester.element(find.byType(AppStage)))
          .run(AppAction.openShortcuts);
      await app.settle();
      expect(find.text(t('Bring back', 'Zurückholen')), findsOneWidget);
      await app.picture('shortcuts-1-changed-${look.name}', isCut: true);
      await app.press(t('Bring back', 'Zurückholen'));
      await app.picture('shortcuts-2-back-${look.name}', isCut: true);
    }, variant: variant);

    testWidgets('a new recovery key ${look.name}', (tester) async {
      final app = await open(tester);
      final identity = app.account.ownIdentity;
      await app.tap(find.bySemanticsLabel(t('Account', 'Konto')).first);
      await app.tap(
        find.text(t('New recovery key', 'Neuer Schlüssel für dein Konto')),
      );
      await app.picture('renew-1-old-${look.name}', isCut: true);
      final field = find.descendant(
        of: find.byType(IdentityScreen),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, 'old');
      await app.press(t('Continue', 'Weiter'));
      await app.picture('renew-2-sheet-${look.name}', isCut: true);
      await app.press(t('I have kept it', 'Ich habe ihn aufbewahrt'));
      await tester.enterText(field, testRecoveryKey);
      identity.failure = AccountFailure.unreachable;
      final use = t('Use the new key', 'Neuen Schlüssel verwenden');
      await app.press(use);
      await app.picture('renew-3-offline-${look.name}', isCut: true);
      await app.press(use);
      await app.picture('renew-4-done-${look.name}', isCut: true);
      await app.press(t('Done', 'Fertig'));
      identity.status = allDone.copyWith(shownKey: ShownKey.replaced);
      await app.settle();
      await app.picture('renew-5-later-${look.name}', isCut: true);
    }, variant: variant);
  }

  testWidgets('from right to left, and without motion', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    app.account = FakeAccount(chats: [chat('a', name: 'Ben')])
      ..sharing = (FakeSharing()
        ..status = const SharingStatus(
          state: SharingState.active,
          isRecoverable: false,
        ));
    await app.start(size: phone);
    await app.unlock();
    await app.showMirrored(
      UncontrolledProviderScope(
        container: (app.phase as Unlocked).content,
        child: const SharingDialog(),
      ),
    );
    expect(find.byType(AppNotice), findsNWidgets(2));
    await app.picture('sharing-mirrored', isCut: true);
  });
}
