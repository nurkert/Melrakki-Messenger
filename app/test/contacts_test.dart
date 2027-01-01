// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/address_book/address_book.dart';
import 'package:app/src/address_book/book_pictures.dart';
import 'package:app/src/address_book/contacts_dialog.dart';
import 'package:app/src/address_book/system_contacts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_contacts.dart';

/// The contacts of the device. Every entry is invented.
void main() {
  final en = AppLocalizationsEn();
  const whatsApp = '@whatsapp_4915550100200:example.test';
  const signalId = '@signal_lena:example.test';
  const instagram = '@instagram_1:example.test';
  ChatBridge at(String service, String name) => ChatBridge(
    service: service,
    name: name,
    bot: Person('@${service}bot:example.test', 'Bot'),
  );

  List<Chat> chats() => [
    chat(
      'wa',
      people: ['Len 🌊'],
      contactId: whatsApp,
      number: '+4915550100200',
      bridge: at('whatsapp', 'WhatsApp'),
      last: message('from WhatsApp', sender: whatsApp),
    ),
    chat(
      'signal',
      people: ['lb'],
      contactId: signalId,
      number: '+4915550100300',
      bridge: at('signal', 'Signal'),
      last: message('from Signal', sender: signalId),
    ),
    chat(
      'insta',
      people: ['lena 🌸'],
      contactId: instagram,
      bridge: at('instagram', 'Instagram'),
      last: message('from Instagram', sender: instagram),
    ),
  ];

  late FakeContacts contacts;

  ProviderContainer inside(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppSplit)));

  Future<AppTester> open(
    WidgetTester tester, {
    bool isOn = true,
    List<String> joined = const [],
    Size size = phone,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(chats: chats());
    if (joined.isNotEmpty) await app.account.joins.join(joined);
    await app.start(size: size);
    await app.unlock();
    await app.settle();
    if (isOn) {
      await inside(tester).read(addressBookProvider.notifier).turnOn();
      await app.settle();
    }
    return app;
  }

  setUp(() {
    contacts = FakeContacts()
      ..entries = [
        FakeContacts.entry(
          'lena',
          'Lena Brandt',
          // As people write them.
          numbers: ['01555 0100200', '+49 1555 0100300'],
          addresses: ['lena@example.org'],
          picture: '4-2',
        ),
        FakeContacts.entry('ben', 'Ben Ahrens', numbers: ['+49 1555 0100400']),
      ];
  });

  final onApple = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  });
  final onIPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

  Chat named(AppTester app, String id) =>
      inside(app.tester)
          .read(chatsProvider)
          .firstWhere((chat) => chat.id == id);

  testWidgets('nothing is asked or read before a press', (tester) async {
    final app = await open(tester, isOn: false);
    expect(contacts.calls, isEmpty);
    expect(named(app, 'wa').entry, isNull);
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    // Our own sentence stands there first, and only the press asks.
    expect(find.text(en.contactsPrivate), findsOneWidget);
    expect(contacts.calls.toSet(), {'access'});
    await app.tap(find.byType(AppSwitchRow));
    expect(contacts.calls, containsAllInOrder(['ask', 'access', 'read']));
    expect(named(app, 'wa').entry!.name, 'Lena Brandt');
    expect(find.text('Lena Brandt'), findsWidgets);
  }, variant: onApple);

  testWidgets('a number gives the name and the picture in the list', (
    tester,
  ) async {
    final app = await open(tester);
    final names = tester
        .widgetList<AppConversationTile>(find.byType(AppConversationTile))
        .map((tile) => tile.name);
    expect(names, ['Lena Brandt', 'Lena Brandt', 'lena 🌸']);
    expect(contacts.calls, contains('picture lena'));
    final pictures = inside(tester).read(shownPicturesProvider);
    expect(
      pictures.has(named(app, 'wa').pictureId!, ProfileSize.small),
      isTrue,
    );
  }, variant: onIPhone);

  testWidgets('whoever is joined is called as in the contacts, and found so', (
    tester,
  ) async {
    final app = await open(tester, joined: [instagram, whatsApp]);
    final tile = tester.widget<AppConversationTile>(
      find.byType(AppConversationTile).first,
    );
    expect(tile.name, 'Lena Brandt');
    expect(named(app, 'insta').entry!.id, 'lena');
    inside(tester).read(chatSearchProvider.notifier).search('brandt');
    final found = inside(tester).read(shownChatsProvider);
    expect(found.any((chat) => chat.holds('insta')), isTrue);
    inside(tester).read(chatSearchProvider.notifier).search('🌸');
    expect(inside(tester).read(shownChatsProvider), hasLength(1));
  }, variant: onIPhone);

  testWidgets('several chats of one entry are joined with one press', (
    tester,
  ) async {
    final app = await open(tester);
    expect(app.account.joins.now.all, isEmpty);
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    expect(find.byType(WayToChoose), findsNWidgets(2));
    expect(app.account.joins.now.all, isEmpty);
    // One alone is nobody to put together with.
    await app.tap(find.byType(WayToChoose).last);
    expect(
      tester
          .widget<AppButton>(find.widgetWithText(AppButton, en.joinPerson))
          .onPressed,
      isNull,
    );
    await app.tap(find.byType(WayToChoose).last);
    await app.press(en.joinPerson);
    expect(app.account.joins.now.all.single.contacts, [whatsApp, signalId]);
    expect(find.byType(WayToChoose), findsNothing);
    expect(find.text(en.contactsSeveralNone), findsOneWidget);
  }, variant: onIPhone);

  Future<void> openPerson(AppTester app, String id) async {
    inside(app.tester).read(openChatProvider.notifier).open(id);
    await app.settle();
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
  }

  testWidgets('the same name is only shown first, and the user says yes', (
    tester,
  ) async {
    contacts.entries = [FakeContacts.entry('flower', 'Lena 🌸')];
    final app = await open(tester);
    expect(named(app, 'insta').entry, isNull);
    await openPerson(app, 'insta');
    expect(find.text(en.contactsSameName), findsOneWidget);
    await app.tap(find.text(en.contactsSameName));
    expect(named(app, 'insta').entry, isNull);
    expect(find.text(en.contactsAskText), findsOneWidget);
    await app.press(en.contactsYes);
    expect(named(app, 'insta').entry!.id, 'flower');
    expect(find.text(en.contactsChosen), findsOneWidget);
    await app.press(en.contactsNot);
    expect(named(app, 'insta').entry, isNull);
  }, variant: onIPhone);

  testWidgets('an entry can be looked for by hand', (tester) async {
    final app = await open(tester);
    await openPerson(app, 'insta');
    expect(find.text(en.contactsSameName), findsNothing);
    await app.tap(find.text(en.contactsChoose));
    await tester.enterText(find.byType(AppTextInput).last, 'brandt');
    await app.settle();
    expect(find.text('Ben Ahrens'), findsNothing);
    await app.tap(find.text('Lena Brandt').last);
    await app.press(en.contactsYes);
    expect(named(app, 'insta').entry!.id, 'lena');
    // Now the others of the entry are proposed, and nothing is joined yet.
    expect(find.byType(WayToChoose), findsNWidgets(2));
    expect(app.account.joins.now.all, isEmpty);
    await app.press(en.joinPerson);
    expect(app.account.joins.now.all.single.contacts.toSet(), {
      instagram,
      whatsApp,
      signalId,
    });
  }, variant: onIPhone);

  testWidgets('what the service says stays in the details', (tester) async {
    final app = await open(tester);
    inside(tester).read(openChatProvider.notifier).open('wa');
    await app.settle();
    await app.run(AppAction.chatDetails);
    expect(find.textContaining('Len 🌊'), findsWidgets);
  }, variant: onIPhone);

  testWidgets('a notice knows nothing of the contacts', (tester) async {
    final app = await open(tester);
    app.account.tell('wa', [message('new', sender: whatsApp)]);
    await tester.pump(NoticeKeeper.pause);
    await app.settle();
    expect(app.notices.shown, isNotEmpty);
    for (final notice in app.notices.shown) {
      expect('$notice', isNot(contains('Brandt')));
    }
  }, variant: onIPhone);

  testWidgets('the copy waits in the vault and goes with the switch', (
    tester,
  ) async {
    final app = await open(tester);
    LocalStore store() => inside(tester).read(localStoreProvider);
    expect(store()['contacts'], contains('Lena Brandt'));
    await app.lock();
    contacts.calls.clear();
    await app.unlock();
    await app.settle();
    expect(named(app, 'wa').entry!.name, 'Lena Brandt');
    expect(contacts.calls, isNot(contains('ask')));

    final keeper = inside(tester).read(addressBookProvider.notifier);
    keeper.choose(
      named(app, 'insta'),
      inside(tester).read(addressBookProvider)!.book['lena'],
    );
    expect(store()['contacts_chosen'], isNotNull);
    await tester.runAsync(keeper.turnOff);
    await app.settle();
    expect(store()['contacts'], isNull);
    expect(store()['contacts_chosen'], isNull);
    expect(named(app, 'wa').entry, isNull);
    contacts.change();
    await app.settle();
    expect(inside(tester).read(addressBookProvider)!.isOn, isFalse);
  }, variant: onIPhone);

  testWidgets('a no is said once, and not asked again', (tester) async {
    contacts.answer = 'denied';
    final app = await open(tester, isOn: false);
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    await app.tap(find.byType(AppSwitchRow));
    expect(find.text(en.contactsDeniedTitle), findsOneWidget);
    expect(contacts.calls, isNot(contains('read')));
    expect(inside(tester).read(addressBookProvider)!.isOn, isFalse);
    await app.press(en.noticesOpenSettings);
    expect(contacts.calls, contains('settings'));
    await app.tap(find.bySemanticsLabel(en.close).last);
    await app.tap(find.bySemanticsLabel(en.close).last);
    await openPerson(app, 'insta');
    expect(find.text(en.contactsUse), findsNothing);
  }, variant: onIPhone);

  testWidgets('access that is taken back deletes the copy', (tester) async {
    final app = await open(tester);
    contacts.access = 'denied';
    await tester.runAsync(
      inside(tester).read(addressBookProvider.notifier).refresh,
    );
    await app.settle();
    expect(named(app, 'wa').entry, isNull);
    final store = inside(tester).read(localStoreProvider);
    expect(store['contacts'], isNot(contains('Lena')));
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    expect(find.text(en.contactsDeniedTitle), findsOneWidget);
  }, variant: onIPhone);

  testWidgets('some entries are enough', (tester) async {
    contacts
      ..answer = 'limited'
      ..entries = [contacts.entries.first];
    final app = await open(tester);
    expect(named(app, 'wa').entry!.name, 'Lena Brandt');
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    expect(find.text(en.contactsLimited), findsOneWidget);
  }, variant: onIPhone);

  testWidgets('a change in the contacts arrives', (tester) async {
    final app = await open(tester);
    contacts.entries = [
      FakeContacts.entry('lena', 'Lena Vogt', numbers: ['+4915550100200']),
    ];
    contacts.change();
    await tester.pump(const Duration(seconds: 2));
    await app.settle();
    expect(named(app, 'wa').entry!.name, 'Lena Vogt');
  }, variant: onIPhone);

  testWidgets(
    'elsewhere there is no switch that does nothing',
    (tester) async {
      final app = await open(tester, isOn: false, size: desktop);
      expect(inside(tester).read(addressBookProvider), isNull);
      await app.run(AppAction.openAccount);
      expect(find.text(en.contactsHint), findsNothing);
      expect(contacts.calls, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );
}
