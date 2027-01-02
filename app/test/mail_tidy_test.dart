// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Names that the user gives to conversations by mail, and tidying up what
// belongs together.

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/mail/mail_rename_dialog.dart';
import 'package:app/src/mail/mail_texts.dart';
import 'package:app/src/mail/mail_tidy_dialog.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

var _minutes = 0;

/// Three groups of several, and one that stands alone.
FakeMailDesk _desk() {
  _minutes = 0;
  FakeMailTalk talk(int i, String address, String name, {int mails = 1}) =>
      FakeMailTalk(
        'mail:one:$i',
        address,
        name: name,
        mails: [
          for (var n = 0; n < mails; n++)
            FakeMailItem(
              'Text',
              subject: '$name $n',
              time: DateTime.now().subtract(Duration(minutes: ++_minutes)),
            ),
        ],
      );
  return FakeMailDesk(
    talks: [
      talk(1, 'info@example.net', 'Hut Tea Ireland Limited', mails: 3),
      talk(2, 'news@example.com', 'Hut Tea Ireland Limited'),
      talk(3, 'info@example.org', 'Lantern'),
      talk(4, 'x@example.edu', 'Lantern'),
      talk(5, 'y@example.edu', 'Lantern'),
      talk(6, 'lea@example.org', 'Lea Lindner'),
      talk(7, 'lea@example.edu', 'Lea Lindner'),
      talk(8, 'ben@example.org', 'Ben Tal'),
    ],
  );
}

void main() {
  final en = AppLocalizationsEn();
  final line = find.byType(MailTile);
  final cards = find.byType(AppPersonRow);
  final signs = RegExp('[\u2066-\u2069\u200E]');
  Finder says(String text) => find.byWidgetPredicate(
    (w) => w is Text && (w.data ?? '').replaceAll(signs, '') == text,
  );
  Finder button(String label) => find.widgetWithText(AppButton, label);
  Finder tileOf(int i) => find.byWidgetPredicate(
    (w) => w is MailTile && w.talk.id == 'mail:one:$i',
  );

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

  Future<void> rename(AppTester app, int i, String name) async {
    await app.tester.tap(tileOf(i), buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.text(en.mailRename));
    await app.tester.enterText(
      find.descendant(
        of: find.byType(MailRenameDialog),
        matching: find.byType(EditableText),
      ),
      name,
    );
    await app.tap(button(en.save));
  }

  testWidgets('a conversation is called as the user wants', (tester) async {
    final desk = _desk();
    final app = await start(tester, desk);
    await rename(app, 1, '  Hut\u202E  ');
    expect(desk.said, contains('rename mail:one:1 Hut'));
    expect(says(en.mailRenamed('Hut')), findsOneWidget);
    final tile = tester.widget<MailTile>(tileOf(1));
    expect(en.mailTalkName(tile.talk).replaceAll(signs, ''), 'Hut');
    // The dialog says who really writes.
    await app.tester.tap(tileOf(1), buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.text(en.mailRename));
    expect(says('Hut Tea Ireland Limited\ninfo@example.net'), findsOneWidget);
    await app.tap(find.bySemanticsLabel(en.close).last);
    // Empty is the name from the mails.
    await rename(app, 1, ' ');
    expect(desk.said.last, 'rename mail:one:1 null');
    expect(says(en.mailRenamedBack('Hut Tea Ireland Limited')), findsOneWidget);
    await app.run(AppAction.undo);
    expect(tester.widget<MailTile>(tileOf(1)).talk.ownName, 'Hut');
  });

  testWidgets('groups are joined, kept apart and taken back', (tester) async {
    final desk = _desk();
    final app = await start(tester, desk);
    expect(find.text(en.mailTidyNote(3)), findsOneWidget);
    await app.tap(button(en.mailTidyGo));
    expect(cards, findsNWidgets(3));
    final first = tester.widget<AppPersonRow>(cards.first);
    expect(
      first.text!.replaceAll(signs, ''),
      '${en.mailTidyCount(2, 4)}\ninfo@example.net\nnews@example.com',
    );
    // With a name of its own.
    await app.tap(
      find
          .byWidgetPredicate(
            (w) => w is AppIconButton && w.label == en.mailRename,
          )
          .first,
    );
    await tester.enterText(
      find.descendant(
        of: find.byType(MailTidyDialog),
        matching: find.byType(EditableText),
      ),
      'Hut',
    );
    await app.tap(button(en.save));
    await app.tap(button(en.joinPerson).first);
    expect(desk.said, contains('join mail:one:1 mail:one:2 as Hut'));
    expect(find.text(en.mailTidyJoined), findsOneWidget);
    await app.tap(button(en.mailKeepApart).first);
    expect(desk.said, contains('apart Lantern'));
    expect(find.text(en.mailTidyApart), findsOneWidget);
    // One is left, so nothing is for all.
    expect(button(en.mailTidyAll(1)), findsNothing);
    await app.tap(button(en.undo).last);
    expect(desk.apart, isEmpty);
    expect(button(en.mailTidyAll(2)), findsOneWidget);
    await app.tap(button(en.mailTidyAll(2)));
    expect(find.text(en.mailTidyJoined), findsNWidgets(3));
    await app.tap(button(en.undo).first);
    await app.tap(find.bySemanticsLabel(en.close).last);
    // The first group is as before, the others are one each.
    expect(line, findsNWidgets(5));
    // One is left, for which nobody is asked.
    expect(find.text(en.mailTidyNote(1)), findsNothing);
  });

  testWidgets('a failure is said, and nothing is joined', (tester) async {
    final desk = _desk()..joinFailure = MailFailure.unexpected;
    final app = await start(tester, desk);
    await app.tap(button(en.mailTidyGo));
    await app.tap(button(en.joinPerson).first);
    expect(find.text(en.mailFailUnexpected), findsOneWidget);
    expect(find.text(en.mailTidyJoined), findsNothing);
    expect(button(en.joinPerson), findsNWidgets(3));
  });

  testWidgets('the note is closed for good', (tester) async {
    final app = await start(tester, _desk());
    await app.tap(button(en.mailTidyNever));
    expect(find.text(en.mailTidyNote(3)), findsNothing);
    final content = (app.phase as Unlocked).content;
    content.invalidate(mailGroupCountProvider);
    content.invalidate(mailTidyClosedProvider);
    await app.settle();
    expect(find.text(en.mailTidyNote(3)), findsNothing);
  });

  testWidgets('has room on a small phone with large German text', (
    tester,
  ) async {
    final app = await start(
      tester,
      _desk(),
      size: const Size(360, 740),
      textScale: 2,
      locale: const Locale('de'),
    );
    final open = find.widgetWithText(AppButton, 'Aufräumen');
    await tester.ensureVisible(open);
    await app.settle();
    await app.tap(open);
    expect(find.byType(MailTidyDialog), findsOneWidget);
    await app.tap(
      find
          .byWidgetPredicate(
            (w) => w is AppIconButton && w.label == 'Umbenennen',
          )
          .first,
    );
    expect(tester.takeException(), isNull);
  });
}
