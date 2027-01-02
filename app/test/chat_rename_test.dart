// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/address_book/address_book.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/people/chat_rename_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_contacts.dart';

/// What the user calls people and groups, for themself alone.
void main() {
  final en = AppLocalizationsEn();
  const whatsApp = '@whatsapp_1:example.test';
  const instagram = '@instagram_1:example.test';
  ChatBridge at(String name) => ChatBridge(
    service: name.toLowerCase(),
    name: name,
    bot: Person('@${name.toLowerCase()}bot:example.test', 'Bot'),
  );

  Future<AppTester> open(WidgetTester tester, {bool isJoined = true}) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat(
          'insta',
          people: ['lenab'],
          contactId: instagram,
          bridge: at('Instagram'),
          last: message('from Instagram', sender: instagram),
        ),
        chat(
          'wa',
          people: ['L. 🌊'],
          contactId: whatsApp,
          number: '+4915550100200',
          bridge: at('WhatsApp'),
          last: message('from WhatsApp', sender: whatsApp),
        ),
        chat('hut', name: 'Hut', isDirect: false, last: message('Hi')),
      ],
    );
    if (isJoined) await app.account.joins.join([instagram, whatsApp]);
    await app.start(size: desktop);
    await app.unlock();
    await app.settle();
    return app;
  }

  ProviderContainer inside(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppSplit)));
  List<String> names(WidgetTester tester) => [
    for (final tile in tester.widgetList<AppConversationTile>(
      find.byType(AppConversationTile),
    ))
      tile.name,
  ];
  Future<void> rename(AppTester app, String id) async {
    openChatRename(app.tester.element(find.byType(AppSplit)), id).ignore();
    await app.settle();
  }

  testWidgets('comes before everything, and can be taken back', (tester) async {
    final app = await open(tester);
    await rename(app, 'insta');
    expect(find.text(en.renameHint), findsOneWidget);
    await tester.enterText(find.byType(AppTextInput).last, 'Lena');
    await app.press(en.save);
    expect(names(tester).first, 'Lena');
    expect(app.account.joins.now.names[whatsApp], 'Lena');
    await app.run(AppAction.undo);
    expect(names(tester), isNot(contains('Lena')));
    expect(app.account.joins.now.names.isEmpty, isTrue);
  });

  testWidgets('can be one that a service or the contacts say, with one press', (
    tester,
  ) async {
    FakeContacts().entries = [
      FakeContacts.entry('lena', 'Lena Brandt', numbers: ['+4915550100200']),
    ];
    final app = await open(tester);
    await inside(tester).read(addressBookProvider.notifier).turnOn();
    await app.settle();
    expect(names(tester).first, 'Lena Brandt');
    await rename(app, 'wa');
    final rows = tester
        .widgetList<AppPersonRow>(find.byType(AppPersonRow))
        .map((row) => (row.title, row.text));
    expect(rows, [
      ('Lena Brandt', en.contacts),
      ('lenab', '\u2068Instagram\u2069'),
      ('L. 🌊', '\u2068WhatsApp\u2069'),
    ]);
    await app.tap(find.widgetWithText(AppPersonRow, 'lenab'));
    expect(names(tester).first, 'lenab');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('of a group is not the name of the group', (tester) async {
    final app = await open(tester);
    await rename(app, 'hut');
    expect(find.text(en.renameGroupHint), findsOneWidget);
    expect(find.byType(AppPersonRow), findsNothing);
    await tester.enterText(find.byType(AppTextInput).last, 'Winter');
    await app.press(en.save);
    expect(names(tester), contains('Winter'));
    final hut = app.account.chats.firstWhere((chat) => chat.id == 'hut');
    expect(hut.name, 'Hut');
    inside(tester).read(openChatProvider.notifier).open('hut');
    await app.settle();
    await app.run(AppAction.chatDetails);
    expect(
      find.textContaining(en.renameGroupReal('\u2068Hut\u2069')),
      findsOneWidget,
    );
  });

  testWidgets('empty is by itself again, and the details say the real one', (
    tester,
  ) async {
    final app = await open(tester, isJoined: false);
    await app.account.joins.rename({instagram}, 'Lena');
    await app.settle();
    expect(names(tester), contains('Lena'));
    inside(tester).read(openChatProvider.notifier).open('insta');
    await app.settle();
    await app.run(AppAction.chatDetails);
    expect(
      find.textContaining(en.contactsNameThere('\u2068lenab\u2069')),
      findsOneWidget,
    );
    await app.tap(find.widgetWithText(AppRow, en.mailRename));
    await tester.enterText(find.byType(AppTextInput).last, '');
    await app.press(en.save);
    expect(app.account.joins.now.names.isEmpty, isTrue);
  });

  testWidgets('is found in the search', (tester) async {
    final app = await open(tester);
    await app.account.joins.rename({instagram, whatsApp}, 'Schwester');
    await app.settle();
    inside(tester).read(chatSearchProvider.notifier).search('schwest');
    expect(inside(tester).read(shownChatsProvider), hasLength(1));
    inside(tester).read(chatSearchProvider.notifier).search('lenab');
    expect(inside(tester).read(shownChatsProvider), hasLength(1));
  });
}
