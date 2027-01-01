// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Several conversations by mail are selected in the list, and something is done
// with all of them at once.

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_tile.dart';
import 'package:app/src/mail/mail_selection.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';

const _mine = OwnMailAccount(
  id: 'one',
  address: ownMail,
  state: MailAccountState.online,
);
const _other = OwnMailAccount(
  id: 'two',
  address: 'anna@example.net',
  state: MailAccountState.online,
);

FakeMailDesk _desk() {
  FakeMailTalk talk(int i, {String account = 'one', bool isUnread = false}) =>
      FakeMailTalk(
        'mail:$account:$i',
        'p$i@example.net',
        name: 'P$i',
        accountId: account,
        mails: [
          FakeMailItem(
            'Text',
            subject: 'Subject $i',
            time: DateTime.now().subtract(Duration(minutes: i)),
            isUnread: isUnread,
          ),
        ],
      );
  return FakeMailDesk(
    accounts: const [_mine, _other],
    talks: [
      talk(1, isUnread: true),
      talk(2),
      talk(3),
      talk(4, account: 'two'),
    ],
  );
}

void main() {
  final en = AppLocalizationsEn();
  final bar = find.byType(AppSelectionBar);
  Finder tileOf(int i) =>
      find.byWidgetPredicate((w) => w is MailTile && w.talk.id.endsWith(':$i'));
  AppIconButton button(WidgetTester tester, String label) =>
      tester.widget<AppIconButton>(
        find.descendant(
          of: bar,
          matching: find.byWidgetPredicate(
            (w) => w is AppIconButton && w.label == label,
          ),
        ),
      );
  bool? isChosen(WidgetTester tester, int i) => tester
      .widget<AppConversationTile>(
        find.descendant(
          of: tileOf(i),
          matching: find.byType(AppConversationTile),
        ),
      )
      .isChosen;

  Future<AppTester> start(
    WidgetTester tester,
    FakeMailDesk desk, {
    Size size = const Size(390, 800),
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    final app = await AppTester.create(tester);
    app
      ..mail = desk
      ..account = FakeAccount(
        chats: [chat('ben', name: 'Ben', last: message('hello'))],
      );
    await app.createVault();
    await app.start(size: size, textScale: textScale, locale: locale);
    await app.unlock();
    await app.settle();
    return app;
  }

  Future<void> select(
    AppTester app,
    List<int> which, {
    String label = 'Select several',
  }) async {
    await app.tester.longPress(tileOf(which.first));
    await app.settle();
    await app.tap(find.text(label));
    for (final i in which.skip(1)) {
      await app.tap(tileOf(i));
    }
  }

  Future<void> press(AppTester app, String label) async {
    button(app.tester, label).onPressed!();
    await app.settle();
  }

  testWidgets('a press checks a row and opens nothing', (tester) async {
    final app = await start(tester, _desk());
    final content = (app.phase as Unlocked).content;
    await select(app, [1, 3]);
    expect(
      [
        for (final i in [1, 2, 3]) isChosen(tester, i),
      ],
      [
        true, false, true, //
      ],
    );
    expect(find.text(en.mailSelected(2)), findsOneWidget);
    expect(content.read(openChatProvider), isNull);
    // The field for the search is where the bar is now.
    expect(find.byType(AppSearchField), findsNothing);
    // A chat cannot be checked.
    await tester.tap(find.byType(ChatTile), warnIfMissed: false);
    await app.settle();
    expect(content.read(openChatProvider), isNull);
    await app.tap(tileOf(1));
    await app.tap(tileOf(3));
    expect(find.text(en.mailSelected(0)), findsOneWidget);
    expect(button(tester, en.mailArchive).onPressed, isNull);
    await press(app, en.mailSelectEnd);
    expect(bar, findsNothing);
    expect(isChosen(tester, 1), isNull);
    await app.tap(tileOf(2));
    expect(content.read(openChatProvider), 'mail:one:2');
  });

  testWidgets('all of them go to the trash, and come back together', (
    tester,
  ) async {
    final desk = _desk();
    final app = await start(tester, desk);
    await select(app, [1, 2, 4]);
    await press(app, en.mailTrash);
    expect(bar, findsNothing);
    expect(find.byType(MailTile), findsOneWidget);
    expect(find.text(en.mailTrashed(3)), findsOneWidget);
    await app.run(AppAction.undo);
    expect(find.byType(MailTile), findsNWidgets(4));
  });

  testWidgets('are joined, but never those of two accounts', (tester) async {
    final desk = _desk();
    final app = await start(tester, desk);
    await select(app, [2, 1, 3]);
    await press(app, en.joinPerson);
    // Under the name of the first one that was checked.
    expect(desk.said, contains('join mail:one:2 mail:one:1 mail:one:3 as P2'));
    await app.run(AppAction.undo);
    await select(app, [2, 4]);
    expect(button(tester, en.joinPerson).onPressed, isNull);
    await app.tap(tileOf(4));
    expect(button(tester, en.joinPerson).onPressed, isNull);
  });

  testWidgets('are read, and unread again', (tester) async {
    final desk = _desk();
    final app = await start(tester, desk);
    await select(app, [1, 2]);
    await press(app, en.menuMarkRead);
    expect(desk.talks.every((talk) => talk.unread == 0), isTrue);
    await select(app, [1, 2]);
    await press(app, en.menuMarkUnread);
    expect(desk.talks.where((talk) => talk.unread > 0), hasLength(2));
  });

  testWidgets('Back and Esc end it', (tester) async {
    final app = await start(tester, _desk());
    await select(app, [1]);
    await tester.binding.handlePopRoute();
    await app.settle();
    expect(bar, findsNothing);
    final content = (app.phase as Unlocked).content;
    content.read(mailSelectionProvider.notifier).start('mail:one:1');
    await app.settle();
    Focus.of(
      tester.element(
        find.descendant(of: bar, matching: find.byType(AppIcon)).first,
      ),
    ).requestFocus();
    await app.settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(bar, findsNothing);
  });

  for (final size in [const Size(360, 740), desktop]) {
    testWidgets('has room with large German text ($size)', (tester) async {
      final app = await start(
        tester,
        _desk(),
        size: size,
        textScale: 2,
        locale: const Locale('de'),
      );
      final content = (app.phase as Unlocked).content;
      content.read(mailSelectionProvider.notifier).start('mail:one:1');
      await app.settle();
      expect(bar, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
