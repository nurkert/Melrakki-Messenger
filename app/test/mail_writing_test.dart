// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What belongs to a mail that somebody writes besides its words: from which
// address it goes out, who gets a copy, and what it passes on.

import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_write_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

const _lea = 'mail:one:1';
const _shop = OwnMailAddress(
  id: 'shop',
  address: 'shop@example.org',
  name: 'Anna’s shop',
);

DateTime _ago(int minutes) =>
    DateTime.now().subtract(Duration(minutes: minutes));

OwnMailAccount _account({List<OwnMailAddress> aliases = const []}) =>
    OwnMailAccount(
      id: 'one',
      address: ownMail,
      name: 'Anna',
      state: MailAccountState.online,
      settings: ownSettings,
      aliases: aliases,
    );

FakeMailDesk _desk({
  List<OwnMailAddress> aliases = const [_shop],
  List<FakeMailItem>? mails,
}) => FakeMailDesk(
  accounts: [_account(aliases: aliases)],
  talks: [
    FakeMailTalk(
      _lea,
      'lea@example.net',
      name: 'Lea Lindner',
      mails:
          mails ??
          [
            FakeMailItem(
              'Is the lamp still there?',
              time: _ago(1),
              to: const [MailContact('shop@example.org')],
            ),
            FakeMailItem('I have a lamp', time: _ago(5), isOwn: true),
          ],
    ),
  ],
);

/// The ways in which each new screen is looked at.
const _looks = [
  ('phone-light', phone, 1.0, Brightness.light, 'en'),
  ('phone-dark', phone, 1.0, Brightness.dark, 'de'),
  ('small-large', Size(360, 740), 2.0, Brightness.light, 'de'),
  ('computer-light', desktop, 1.0, Brightness.light, 'de'),
  ('computer-dark', desktop, 1.0, Brightness.dark, 'en'),
];

Future<AppTester> _start(
  WidgetTester tester,
  FakeMailDesk desk, {
  (String, Size, double, Brightness, String)? look,
}) async {
  final app = await AppTester.create(tester);
  app.mail = desk;
  await app.createVault();
  await app.start(
    size: look?.$2 ?? desktop,
    textScale: look?.$3 ?? 1,
    brightness: look?.$4 ?? Brightness.light,
    locale: Locale(look?.$5 ?? 'en'),
  );
  await app.unlock();
  await app.settle();
  return app;
}

Future<void> _open(AppTester app) async {
  (app.phase as Unlocked).content.read(openChatProvider.notifier).open(_lea);
  await app.settle();
  await app.until(() => find.byType(AppComposer).evaluate().isNotEmpty);
}

Future<void> _openAccount(AppTester app) async {
  unawaited(openMailAccounts(app.tester.element(find.byType(AppSplit))));
  await app.settle();
  await app.tap(find.byType(AppRow).first);
  await app.settle();
}

Future<void> _write(AppTester app) async {
  await app.run(AppAction.newConversation);
  await app.settle();
  await app.tap(
    find.descendant(of: find.byType(MailWish), matching: find.byType(AppRow)),
  );
  await app.settle();
  expect(find.byType(MailWriteDialog), findsOneWidget);
}

Finder _field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
  matching: find.byType(EditableText),
);

Finder get _composer => find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);

Finder _bare(String words) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '').contains(words),
);

Future<void> _tap(AppTester app, Finder what) async {
  await app.tester.ensureVisible(what);
  await app.settle();
  await app.tester.tap(what);
  await app.settle();
}

void main() {
  setUpAll(loadPictureFont);

  group('own addresses', () {
    testWidgets('are added, changed and removed', (tester) async {
      final desk = _desk(aliases: const []);
      final app = await _start(tester, desk);
      await _openAccount(app);
      await _tap(app, find.text('Your other addresses'));
      await _tap(app, find.text('Add an address'));
      await _tap(app, find.text('Save'));
      expect(find.text('This is not a mail address.'), findsOneWidget);
      await tester.enterText(_field('Email address'), 'shop@example.org');
      // The name is there already.
      expect(
        tester
            .widget<EditableText>(_field('Your name, as others see it'))
            .controller
            .text,
        'Anna',
      );
      await tester.enterText(_field('Signature'), 'The shop');
      await app.settle();
      desk.aliasFailure = MailFailure.alreadyAdded;
      await _tap(app, find.text('Save'));
      expect(find.text('This address is here already.'), findsOneWidget);
      desk.aliasFailure = null;
      await _tap(app, find.text('Save'));
      expect(desk.said.last, 'alias shop@example.org "Anna" "The shop"');

      await _tap(app, _bare('shop@example.org'));
      await tester.enterText(_field('Signature'), '');
      await _tap(app, find.text('Save'));
      expect(desk.accounts.single.aliases.single.signature, '');
      await _tap(app, _bare('shop@example.org'));
      await _tap(app, find.text('Remove address'));
      expect(desk.accounts.single.aliases, isEmpty);
      expect(_bare('shop@example.org'), findsNothing);
    });

    testWidgets('a hidden one is proposed and waits for a press', (
      tester,
    ) async {
      final desk = _desk(aliases: const [])
        ..proposed = ['dusty.kiwi_0x@icloud.com'];
      final app = await _start(tester, desk);
      await _openAccount(app);
      await _tap(app, find.text('Your other addresses'));
      expect(find.text('Perhaps yours too'), findsOneWidget);
      await _tap(app, _bare('dusty.kiwi_0x@icloud.com'));
      // One more press, with everything in sight.
      expect(desk.accounts.single.aliases, isEmpty);
      await _tap(app, find.text('Save'));
      expect(desk.accounts.single.aliases, hasLength(1));
      expect(find.text('Perhaps yours too'), findsNothing);
    });

    testWidgets('an answer goes out from where the mail was sent to', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app);
      await tester.enterText(_composer, 'Yes');
      await app.settle();
      expect(_bare('From shop@example.org'), findsOneWidget);
      await _tap(app, _bare('From shop@example.org'));
      await _tap(app, _bare(ownMail).last);
      expect(_bare('From $ownMail'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Send mail'));
      await app.settle();
      expect(desk.said, contains('answer "Hut" "Yes" from $ownMail'));
      // What is taken back goes out from there again.
      await _tap(app, find.text('Take back'));
      expect(_bare('From $ownMail'), findsOneWidget);
    });

    testWidgets('with one address nothing of it is there', (tester) async {
      final app = await _start(tester, _desk(aliases: const []));
      await _open(app);
      await tester.enterText(_composer, 'Yes');
      await app.settle();
      expect(_bare('From '), findsNothing);
      await _write(app);
      expect(find.text('From'), findsNothing);
    });

    testWidgets('a new mail lets one choose, and remembers it', (tester) async {
      var desk = _desk();
      final app = await _start(tester, desk);
      await _write(app);
      await _tap(app, find.text('From'));
      await _tap(app, _bare('shop@example.org').last);
      await tester.enterText(_field('To'), 'ben@example.org');
      await tester.enterText(_field('Subject'), 'Lamp');
      await tester.enterText(_field('Text'), 'Hello');
      await app.settle();
      await app.lock();
      desk = _desk();
      app.mail = desk;
      await app.unlock();
      await app.settle();
      await _write(app);
      expect(_bare('shop@example.org'), findsOneWidget);
      await _tap(app, find.text('Send mail'));
      expect(
        desk.said,
        contains('write ben@example.org "Lamp" "Hello" from shop@example.org'),
      );
    });

    testWidgets('a server that refuses one is understood', (tester) async {
      final app = await _start(
        tester,
        _desk(
          mails: [
            FakeMailItem(
              'Yes',
              time: _ago(1),
              isOwn: true,
              sending: MailSendState.notSent,
              problem: MailFailure.senderRefused,
            ),
          ],
        ),
      );
      await _open(app);
      expect(
        find.textContaining('does not let you write from this address'),
        findsOneWidget,
      );
      expect(find.text('Take back'), findsOneWidget);
    });
  });

  for (final look in _looks) {
    testWidgets('own addresses look right, ${look.$1}', (tester) async {
      final desk = _desk()
        ..proposed = ['dusty.kiwi_0x@icloud.com', 'plain-lake.4t@icloud.com'];
      final app = await _start(tester, desk, look: look);
      await _openAccount(app);
      final aliases = find.byWidgetPredicate(
        (w) => w is AppRow && w.text?.contains('shop@') == true,
      );
      await _tap(app, aliases);
      await app.picture('aliases-${look.$1}');
      await _tap(app, _bare('shop@example.org').last);
      await app.picture('alias-${look.$1}');
      expect(tester.takeException(), isNull);
      while (find.byType(AppDialog).evaluate().isNotEmpty) {
        await app.run(AppAction.goBack);
        await app.settle();
      }
      await _open(app);
      await tester.enterText(_composer, 'Yes, it is.');
      await app.settle();
      await app.picture('answer-from-${look.$1}');
      await _write(app);
      await app.picture('new-from-${look.$1}');
      expect(tester.takeException(), isNull);
    });
  }
}
