// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations_de.dart';
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/shared/failure_text.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// The chats that are folded away at the end of the list.
void main() {
  final en = AppLocalizationsEn();
  Finder row(String name) => find.widgetWithText(AppConversationTile, name);
  final fold = find.widgetWithText(AppRow, en.quietChats);
  final bridge = ChatBridge(
    service: 'invented',
    name: 'Invented',
    bot: const Person('@bot:example.test', 'Bot'),
  );

  Future<AppTester> open(WidgetTester tester, List<Chat> chats) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: chats,
      messages: {
        for (final chat in chats) chat.id: [message('text')],
      },
    );
    await app.start(size: desktop);
    await app.unlock();
    return app;
  }

  testWidgets('they stand behind one row and come with it', (tester) async {
    final app = await open(tester, [
      chat('a', name: 'Quiet one', isQuiet: true, last: message('new')),
      chat('b', name: 'Loud one', last: message('old')),
    ]);
    expect(row('Loud one'), findsOneWidget);
    expect(row('Quiet one'), findsNothing);
    expect(find.descendant(of: fold, matching: find.text('1')), findsOneWidget);

    await app.tap(fold);
    expect(row('Quiet one'), findsOneWidget);
    expect(
      tester.getTopLeft(row('Quiet one')).dy,
      greaterThan(tester.getTopLeft(fold).dy),
    );
    await app.tap(fold);
    expect(row('Quiet one'), findsNothing);
  });

  testWidgets('a bridged chat where nobody has written is one of them', (
    tester,
  ) async {
    await open(tester, [
      chat('a', name: 'Never', bridge: bridge),
      chat('b', name: 'Nobody looked', bridge: bridge, isLastUnknown: true),
      chat('c', name: 'Own new one'),
      chat('d', name: 'Loud one', bridge: bridge, last: message('old')),
    ]);
    expect(row('Never'), findsNothing);
    expect(row('Nobody looked'), findsOneWidget);
    expect(row('Own new one'), findsOneWidget);
    expect(row('Loud one'), findsOneWidget);
    expect(find.descendant(of: fold, matching: find.text('1')), findsOneWidget);
  });

  testWidgets('without any there is no row', (tester) async {
    await open(tester, [chat('b', name: 'Loud one', last: message('old'))]);
    expect(fold, findsNothing);
  });

  testWidgets('what needs the user is not folded away', (tester) async {
    await open(tester, [
      chat('a', name: 'Named', isQuiet: true, mentions: 1, unread: 1),
      chat(
        'b',
        name: 'Stuck',
        isQuiet: true,
        last: message('x', delivery: Delivery.failed),
      ),
      chat('c', name: 'News', isQuiet: true, unread: 3),
      chat(
        'd',
        name: 'Not there',
        isQuiet: true,
        last: message('x', report: const ServiceReport(ServiceAnswer.refused)),
      ),
    ]);
    expect(row('Not there'), findsOneWidget);
    expect(row('Named'), findsOneWidget);
    expect(row('Stuck'), findsOneWidget);
    expect(row('News'), findsNothing);
    expect(find.text(en.quietUnread(1, 1)), findsOneWidget);
  });

  testWidgets('one from the top goes to the end, and back to its place', (
    tester,
  ) async {
    final app = await open(tester, [
      chat('a', name: 'Top one', pinOrder: 0, last: message('x')),
      chat(
        'b',
        name: 'Second',
        pinOrder: 1,
        last: message('x', time: DateTime(2026)),
      ),
    ]);
    final top = find.widgetWithText(AppPinnedTile, 'Top one');
    await app.tap(top);
    await app.run(AppAction.quietChat);
    expect(top, findsNothing);
    expect(fold, findsOneWidget);
    await app.tap(find.text(en.undo));
    expect(fold, findsNothing);
    expect(
      tester.getTopLeft(top).dx,
      lessThan(
        tester.getTopLeft(find.widgetWithText(AppPinnedTile, 'Second')).dx,
      ),
    );
  });

  testWidgets('a chat of a service goes there only here, and comes back', (
    tester,
  ) async {
    final app = await open(tester, [
      chat('a', name: 'Bridged', bridge: bridge, last: message('x')),
    ]);
    await app.tap(row('Bridged'));
    await app.run(AppAction.quietChat);
    expect(app.account.calls, contains('setQuiet a true'));
    expect(
      tester.getTopLeft(row('Bridged')).dy,
      greaterThan(tester.getTopLeft(fold).dy),
    );
    expect(find.text(en.toastQuietOf(foreignName('Invented'))), findsOneWidget);
    expect(en.toastQuietOf('Invented'), contains('Nothing changes'));
    expect(
      AppLocalizationsDe().toastQuietOf('Invented'),
      contains('ändert sich nichts'),
    );
    await app.tap(find.text(en.undo));
    expect(app.account.calls, contains('setQuiet a false'));
    expect(row('Bridged'), findsOneWidget);
  });

  testWidgets('the open one stays in the list until another is open', (
    tester,
  ) async {
    final app = await open(tester, [
      chat('a', name: 'First', last: message('x')),
      chat('b', name: 'Named', isQuiet: true, mentions: 1, unread: 1),
      chat('c', name: 'Aside', isQuiet: true, last: message('x')),
    ]);
    await app.tap(row('Named'));
    // Reading it ends what kept it among the others.
    app.account.changeChat('b', mentions: 0, unread: 0);
    await app.settle();
    expect(row('Named'), findsOneWidget);
    expect(row('Aside'), findsNothing);
    expect(find.descendant(of: fold, matching: find.text('2')), findsOneWidget);
    await app.tap(row('First'));
    expect(row('Named'), findsNothing);
  });

  testWidgets('one that was replaced is folded away and leads on', (
    tester,
  ) async {
    final app = await open(tester, [
      chat('a', name: 'Old one', goesOnIn: 'b', last: message('x')),
      chat('b', name: 'New one', last: message('x')),
    ]);
    expect(row('Old one'), findsNothing);
    await app.tap(fold);
    await app.tap(row('Old one'));
    expect(find.text(en.goesOnText), findsOneWidget);
    await app.tap(find.widgetWithText(AppButton, en.goesOnOpen));
    expect(find.text(en.goesOnText), findsNothing);
  });
}
