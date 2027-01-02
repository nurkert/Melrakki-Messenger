// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The question whose notes about senders count: one line above the list, its
// page, and the way back on the page of the account.
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_checker.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

const _own = MailChecker('mx.example.org', isOfProvider: true, asks: true);
const _foreign = MailChecker('in.example.net', isOfProvider: false, asks: true);

FakeMailDesk _desk(MailChecker? checker, {bool isFirstSync = false}) =>
    FakeMailDesk(
      accounts: [
        OwnMailAccount(
          id: 'one',
          address: ownMail,
          name: 'Anna',
          state: MailAccountState.online,
          isFirstSync: isFirstSync,
          settings: ownSettings,
          checker: checker,
        ),
      ],
      talks: [
        FakeMailTalk(
          'mail:one:1',
          'lea@example.net',
          name: 'Lea Lindner',
          mails: [
            FakeMailItem(
              'See you there.',
              time: DateTime.now().subtract(const Duration(minutes: 5)),
              mark: SenderMark.notConfirmed,
            ),
          ],
        ),
      ],
    );

Future<AppTester> _start(
  WidgetTester tester,
  FakeMailDesk desk, {
  Size size = desktop,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) async {
  final app = await AppTester.create(tester);
  app.mail = desk;
  await app.createVault();
  await app.start(
    size: size,
    textScale: textScale,
    brightness: brightness,
    locale: locale,
  );
  await app.unlock();
  await app.settle();
  return app;
}

/// Without the signs around a name from elsewhere.
Finder _bare(String part) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '').contains(part),
);

final _line = find.descendant(
  of: find.byType(MailCheckerNote),
  matching: find.byType(AppNoticeLine),
);

Finder _button(String label) =>
    find.byWidgetPredicate((w) => w is AppButton && w.label == label);

void main() {
  setUpAll(loadPictureFont);

  testWidgets('one line asks, and a yes ends it', (tester) async {
    final desk = _desk(_own);
    final app = await _start(tester, desk);
    expect(_line, findsOneWidget);
    await app.tap(find.text('Look'));
    await app.settle();
    expect(_bare('mx.example.org looks at every mail for'), findsOneWidget);
    expect(find.text('This name belongs to your mail provider.'), findsOne);
    expect(
      tester.widget<AppButton>(_button('Yes, they count')).kind,
      AppButtonKind.primary,
    );
    // Nothing happens before the press.
    expect(desk.said, isEmpty);
    await app.press('Yes, they count');
    await app.settle();
    expect(desk.said, ['yes to mx.example.org']);
    // The page of the account says what holds now.
    expect(_bare('mx.example.org'), findsOneWidget);
    expect(find.text('Servers'), findsOneWidget);
    expect(_line, findsNothing);
  });

  testWidgets('a name of somebody else is no recommendation', (tester) async {
    final desk = _desk(_foreign);
    final app = await _start(tester, desk);
    await app.tap(find.text('Look'));
    await app.settle();
    expect(
      _bare('another name than that of your mail server, imap.example.org'),
      findsOneWidget,
    );
    expect(
      tester.widget<AppButton>(_button('Yes, they count')).kind,
      AppButtonKind.secondary,
    );
    await app.press('No');
    await app.settle();
    expect(desk.said, ['no to in.example.net']);
    expect(find.text('Only this device'), findsOneWidget);
    expect(_line, findsNothing);
  });

  for (final isOnPage in [false, true]) {
    testWidgets('"later" closes the ${isOnPage ? 'dialog' : 'line'}', (
      tester,
    ) async {
      final desk = _desk(_own);
      final app = await _start(tester, desk);
      if (isOnPage) {
        await app.tap(find.text('Look'));
        await app.settle();
        await app.press('Later');
      } else {
        await app.tap(
          find.descendant(
            of: find.byType(MailCheckerNote),
            matching: find.bySemanticsLabel('Later'),
          ),
        );
      }
      await app.settle();
      expect(desk.said, ['later to mx.example.org']);
      expect(find.byType(MailAccountsDialog), findsNothing);
      expect(_line, findsNothing);
    });
  }

  testWidgets('on the page of the account it is seen and taken back', (
    tester,
  ) async {
    final desk = _desk(
      const MailChecker('mx.example.org', isOfProvider: true, isTrusted: true),
    );
    final app = await _start(tester, desk);
    expect(_line, findsNothing);
    await app.run(AppAction.openAccount);
    await app.tap(find.byType(MailRow));
    await app.tap(_bare(ownMail).last);
    await app.settle();
    expect(_bare('mx.example.org'), findsOneWidget);
    await app.tap(find.text('Who checks senders'));
    await app.settle();
    expect(_bare('Its notes count here because you agreed.'), findsOneWidget);
    expect(_button('Later'), findsNothing);
    desk.answerFailure = MailFailure.gone;
    await app.press('Let them count no more');
    await app.settle();
    expect(find.byType(AppNotice), findsNWidgets(2), reason: 'it says why');
    desk.answerFailure = null;
    await app.press('Let them count no more');
    await app.settle();
    expect(desk.said.last, 'no to mx.example.org');
    expect(find.text('Only this device'), findsOneWidget);
    // Whoever has said no can still say yes, and is not asked for a "later".
    await app.tap(find.text('Who checks senders'));
    await app.settle();
    expect(_button('Later'), findsNothing);
    expect(_button('No'), findsNothing);
    await app.press('Yes, they count');
    await app.settle();
    expect(desk.said.last, 'yes to mx.example.org');
  });

  for (final (why, desk) in [
    ('without a question', _desk(null)),
    ('while the first mails come', _desk(_own, isFirstSync: true)),
  ]) {
    testWidgets('no line $why', (tester) async {
      await _start(tester, desk);
      expect(_line, findsNothing);
    });
  }

  testWidgets('the page of the account has the switch for what arrives', (
    tester,
  ) async {
    final desk = _desk(null);
    final app = await _start(tester, desk);
    await app.run(AppAction.openAccount);
    await app.tap(find.byType(MailRow));
    await app.tap(_bare(ownMail).last);
    await app.settle();
    await app.tap(find.text('Check senders when mail arrives'));
    await app.settle();
    expect(desk.said, ['ask for keys: false']);
    expect(
      tester
          .widget<AppSwitchRow>(
            find.byWidgetPredicate(
              (w) =>
                  w is AppSwitchRow &&
                  w.label == 'Check senders when mail arrives',
            ),
          )
          .value,
      isFalse,
    );
  });

  testWidgets('a question that goes while its page is open leaves the page of '
      'the account', (tester) async {
    final desk = _desk(_own);
    final app = await _start(tester, desk);
    await app.tap(find.text('Look'));
    await app.settle();
    desk
      ..accounts = _desk(null).accounts
      ..tell();
    await app.settle();
    expect(tester.takeException(), isNull);
    expect(find.text('Servers'), findsOneWidget);
  });

  for (final (name, size, scale, brightness, locale) in [
    ('phone-light', phone, 1.0, Brightness.light, 'en'),
    ('phone-dark', phone, 1.0, Brightness.dark, 'de'),
    ('computer-light', desktop, 1.0, Brightness.light, 'de'),
    ('computer-dark', desktop, 1.0, Brightness.dark, 'en'),
    ('small-large', const Size(360, 740), 2.0, Brightness.light, 'de'),
  ]) {
    testWidgets('fits everywhere: $name', (tester) async {
      final app = await _start(
        tester,
        _desk(_foreign),
        size: size,
        textScale: scale,
        brightness: brightness,
        locale: Locale(locale),
      );
      await app.picture('checker-line-$name');
      await app.tap(find.text(locale == 'de' ? 'Ansehen' : 'Look'));
      await app.settle();
      await app.picture('checker-foreign-$name');
      final yes = _button(
        locale == 'de' ? 'Ja, sie gelten' : 'Yes, they count',
      );
      await tester.ensureVisible(yes);
      await app.tap(yes);
      await app.settle();
      await app.picture('checker-account-$name');
      await app.tap(
        find.text(locale == 'de' ? 'Wer Absender prüft' : 'Who checks senders'),
      );
      await app.settle();
      await app.picture('checker-trusted-$name');
      expect(tester.takeException(), isNull);
    });
  }
}
