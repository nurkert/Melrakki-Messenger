// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations by mail that the user makes one, and takes apart again.

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_join_dialog.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/mail/mail_texts.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

const _hut = 'mail:one:1', _hutNews = 'mail:one:2', _lea = 'mail:one:3';

FakeMailItem _mail(String subject, int minutes) => FakeMailItem(
  'Text of $subject',
  subject: subject,
  time: DateTime.now().subtract(Duration(minutes: minutes)),
);

FakeMailDesk _desk() => FakeMailDesk(
  talks: [
    FakeMailTalk(_hut, 'info@example.net', name: 'Hut', mails: [_mail('A', 9)]),
    FakeMailTalk(
      _hutNews,
      'news@example.com',
      name: 'Hut',
      mails: [_mail('B', 5)],
    ),
    FakeMailTalk(
      _lea,
      'lea@example.org',
      name: 'Lea Lindner',
      mails: [_mail('C', 1)],
    ),
    FakeMailTalk(
      'mail:one:4',
      '',
      kind: ConversationKind.unclear,
      mails: [_mail('D', 20)],
    ),
  ],
);

void main() {
  final en = AppLocalizationsEn();
  final line = find.byType(MailTile);
  final rows = find.byType(AppPersonRow);
  Finder button(String label) => find.widgetWithText(AppButton, label);

  Future<AppTester> start(
    WidgetTester tester,
    FakeMailDesk desk, {
    Size size = desktop,
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    final app = await AppTester.create(tester);
    app.mail = desk;
    await app.createVault();
    await app.start(size: size, textScale: textScale, locale: locale);
    await app.unlock();
    await app.settle();
    return app;
  }

  /// Without the signs that keep what others have written in its direction.
  final signs = RegExp('[\u2066-\u2069\u200E]');
  String bare(String text) => text.replaceAll(signs, '');
  Finder says(String text) =>
      find.byWidgetPredicate((w) => w is Text && bare(w.data ?? '') == text);

  Finder tileOf(String id) =>
      find.byWidgetPredicate((w) => w is MailTile && w.talk.id == id);

  Future<void> openMenu(AppTester app, String id) async {
    await app.tester.tap(tileOf(id), buttons: kSecondaryButton);
    await app.settle();
  }

  Future<void> openJoin(AppTester app, String id) async {
    await openMenu(app, id);
    await app.tap(find.text(en.mailJoin));
  }

  testWidgets('likely ones come first, and one press joins', (tester) async {
    final desk = _desk();
    final app = await start(tester, desk);
    expect(line, findsNWidgets(4));
    await openJoin(app, _hut);
    expect(says(en.mailJoinText('Hut')), findsOneWidget);
    // Not itself, and not the unclear ones.
    expect(rows, findsNWidgets(2));
    final first = tester.widget<AppPersonRow>(rows.first);
    expect(bare(first.title), 'Hut');
    expect(bare(first.text!), 'news@example.com\n${en.mailJoinAlike}');
    final last = tester.widget<AppPersonRow>(rows.last);
    expect(bare(last.text!), 'lea@example.org');
    await app.tap(rows.first);
    expect(desk.said, contains('join $_hut $_hutNews'));
    expect(find.byType(MailJoinDialog), findsNothing);
    expect(line, findsNWidgets(3));
    expect(says(en.toastJoined('Hut')), findsOneWidget);
    await app.run(AppAction.undo);
    expect(line, findsNWidgets(4));
  });

  testWidgets('is separated in the menu and in the same place', (tester) async {
    final desk = _desk();
    final app = await start(tester, desk);
    await openMenu(app, _hut);
    expect(find.text(en.separatePerson), findsNothing);
    await app.tap(find.text(en.mailJoin));
    await app.tap(rows.first);
    await openMenu(app, _hut);
    await app.tap(find.text(en.separatePerson));
    expect(says(en.mailSeparated('Hut')), findsOneWidget);
    await app.run(AppAction.undo);
    await openJoin(app, _hut);
    expect(says('info@example.net\nnews@example.com'), findsOneWidget);
    await app.tap(button(en.separatePerson));
    expect(desk.said.where((said) => said == 'separate $_hut'), hasLength(2));
    expect(find.byType(MailJoinDialog), findsNothing);
  });

  testWidgets('the search finds by name and address', (tester) async {
    final app = await start(tester, _desk());
    await openJoin(app, _hut);
    final field = find.descendant(
      of: find.byType(AppSearchField).last,
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'lea@');
    await app.settle();
    expect(rows, findsOneWidget);
    await tester.enterText(field, 'nobody');
    await app.settle();
    expect(rows, findsNothing);
    expect(find.text(en.forwardNothing), findsOneWidget);
  });

  testWidgets('what is read and written goes along', (tester) async {
    final app = await start(tester, _desk());
    final content = (app.phase as Unlocked).content;
    content.read(openChatProvider.notifier).open(_hutNews);
    content.read(localStoreProvider)[mailDraftName(_hutNews)] = 'not sent yet';
    await app.settle();
    await openJoin(app, _hutNews);
    await app.tap(rows.first);
    expect(content.read(openChatProvider), _hut);
    expect(content.read(localStoreProvider)[mailDraftName(_hutNews)], isNull);
    expect(
      content.read(localStoreProvider)[mailDraftName(_hut)],
      'not sent yet',
    );
  });

  testWidgets('a failure leaves everything as it is', (tester) async {
    final desk = _desk()..joinFailure = MailFailure.unexpected;
    final app = await start(tester, desk);
    await openJoin(app, _hut);
    await app.tap(rows.first);
    expect(find.byType(MailJoinDialog), findsOneWidget);
    expect(line, findsNWidgets(4));
    expect(find.text(en.mailFailUnexpected), findsOneWidget);
  });

  testWidgets('nothing can be joined with the unclear senders', (tester) async {
    final app = await start(tester, _desk());
    await openMenu(app, 'mail:one:4');
    expect(find.text(en.mailTrash), findsOneWidget);
    expect(find.text(en.mailJoin), findsNothing);
  });

  testWidgets('two with the same name show their addresses', (tester) async {
    await start(tester, _desk());
    String? addressOf(String id) => tester
        .widget<AppConversationTile>(
          find.descendant(
            of: tileOf(id),
            matching: find.byType(AppConversationTile),
          ),
        )
        .address;
    expect(addressOf(_hut), contains('info@example.net'));
    expect(addressOf(_hutNews), contains('news@example.com'));
    expect(addressOf(_lea), isNull);
  });

  testWidgets('has room on a small phone with large German text', (
    tester,
  ) async {
    final desk = _desk();
    desk.stored.first.addresses = [
      for (var i = 0; i < 9; i++) 'a.rather.long.address.$i@example.net',
    ];
    final app = await start(
      tester,
      desk,
      size: const Size(360, 740),
      textScale: 2,
      locale: const Locale('de'),
    );
    await tester.longPress(tileOf(_hut));
    await app.settle();
    await app.tap(find.text('Zusammenlegen mit …'));
    expect(find.byType(MailJoinDialog), findsOneWidget);
    expect(
      find.textContaining('und 5 weitere Adressen', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('how somebody is called in a notice', () {
    for (final (name, address, said) in [
      ('Hut', 'noreply@mail.example.org', 'Hut noreply@mail.example.org'),
      ('', 'noreply@mail.example.org', 'example.org noreply@mail.example.org'),
      ('0', 'lea@example.org', 'lea@example.org'),
      (
        'lea@example.org',
        'lea_at_example_org_24abcdefgh1998_1dc45c31@icloud.com',
        'lea@example.org',
      ),
    ]) {
      expect(bare(en.mailNoticeSender(MailContact(address, name))), said);
    }
  });
}
