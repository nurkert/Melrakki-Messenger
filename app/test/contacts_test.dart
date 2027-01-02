// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/address_book/address_book.dart';
import 'package:app/src/address_book/book_pictures.dart';
import 'package:app/src/address_book/book_shelf.dart';
import 'package:app/src/address_book/contacts_dialog.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_contacts.dart';
import 'support/fake_mail.dart';
import 'support/sample_faces.dart';

/// A picture of one point.
const _onePixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// The contacts of the device. Every entry is invented.
void main() {
  final en = AppLocalizationsEn();
  const whatsApp = '@whatsapp_4915550100200:example.test';
  const signalId = '@signal_lena:example.test';
  const instagram = '@instagram_1:example.test';
  ChatBridge at(String service, String name, {String? ownNumber}) => ChatBridge(
    ownNumber: ownNumber,
    service: service,
    name: name,
    bot: Person('@${service}bot:example.test', 'Bot'),
  );

  /// The number of the user at WhatsApp, if the bridge says it.
  String? ownNumber;

  List<Chat> chats() => [
    chat(
      'wa',
      people: ['Len 🌊'],
      contactId: whatsApp,
      number: '+4915550100200',
      bridge: at('whatsapp', 'WhatsApp', ownNumber: ownNumber),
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
    FakeMailDesk? mail,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(chats: mail == null ? chats() : const []);
    app.mail = mail;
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
    ownNumber = '+4915550100900';
    contacts = FakeContacts()
      ..picture = base64Decode(_onePixel)
      ..entries = [
        FakeContacts.entry(
          'lena',
          'Lena Brandt',
          // As people write them.
          numbers: ['01555 0100200', '+49 1555 0100300'],
          addresses: ['lena@example.org'],
          hasPicture: true,
        ),
        FakeContacts.entry('ben', 'Ben Ahrens', numbers: ['+49 1555 0100400']),
      ];
  });

  /// Waits for [work], of which a part happens outside of the time of a test.
  Future<void> whole(AppTester app, Future<void> work) async {
    var isDone = false;
    unawaited(work.whenComplete(() => isDone = true));
    await app.until(() => isDone);
  }

  Future<void> refresh(AppTester app) => whole(
    app,
    inside(app.tester).read(addressBookProvider.notifier).refresh(),
  );

  final everywhere = const TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.android,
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
    await app.tap(find.widgetWithText(AppSwitchRow, en.contactsUse));
    expect(contacts.calls, containsAllInOrder(['ask', 'access', 'read']));
    expect(named(app, 'wa').entry!.name, 'Lena Brandt');
    expect(find.text('Lena Brandt'), findsWidgets);
    // No notes, birthdays or places, never a right to write, and no change.
    expect(contacts.asked, {
      'phone',
      'email',
      'organization',
      'photoThumbnail',
    });
    expect(contacts.rights, {'read'});
    expect(contacts.calls.toSet(), {'access', 'ask', 'read', 'pictures lena'});
  }, variant: everywhere);

  testWidgets('a number gives the name and the picture in the list', (
    tester,
  ) async {
    final app = await open(tester);
    final names = tester
        .widgetList<AppConversationTile>(find.byType(AppConversationTile))
        .map((tile) => tile.name);
    expect(names, ['Lena Brandt', 'Lena Brandt', 'lena 🌸']);
    expect(contacts.calls, contains('pictures lena'));
    await app.until(() => named(app, 'wa').pictureId != null);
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

  testWidgets('the same name is only a question, in the details and once', (
    tester,
  ) async {
    contacts.entries = [FakeContacts.entry('flower', 'Lena 🌸')];
    final app = await open(tester);
    expect(named(app, 'insta').entry, isNull);
    inside(tester).read(openChatProvider.notifier).open('insta');
    await app.settle();
    await app.run(AppAction.chatDetails);
    expect(find.text(en.contactsOffer('\u2068Lena 🌸\u2069')), findsOneWidget);
    expect(named(app, 'insta').entry, isNull);
    await app.press(en.contactsYes);
    expect(named(app, 'insta').entry!.id, 'flower');
    expect(find.text(en.contactsSameName), findsNothing);
    await app.tap(find.text(en.samePerson));
    expect(find.text(en.contactsChosen), findsOneWidget);
    await app.press(en.contactsNot);
    expect(named(app, 'insta').entry, isNull);
    // After a no nobody asks again.
    expect(find.text(en.contactsSameName), findsNothing);
    expect(find.text(en.contactsChoose), findsOneWidget);
  }, variant: onIPhone);

  testWidgets('all of the same name are on one page, and none is chosen', (
    tester,
  ) async {
    contacts.entries = [
      FakeContacts.entry('flower', 'Lena 🌸'),
      FakeContacts.entry('wave', 'len 🌊'),
      FakeContacts.entry('two', 'LB'),
      FakeContacts.entry('three', 'lb'),
    ];
    final app = await open(tester);
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    expect(find.text(en.contactsAlike), findsOneWidget);
    AppButton button(String label) =>
        tester.widget(find.widgetWithText(AppButton, label));
    expect(button(en.contactsAssign).onPressed, isNull);
    await app.press(en.contactsAll);
    expect(named(app, 'wa').entry, isNull);
    await app.press(en.contactsAssign);
    expect(named(app, 'wa').entry!.id, 'wave');
    expect(named(app, 'insta').entry!.id, 'flower');
    // Two contacts are called like this one.
    expect(named(app, 'signal').entry, isNull);
    expect(find.text(en.contactsAlike), findsNothing);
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

  testWidgets('on a phone in English numbers without a country fit by the '
      'country of the others, and never by the language', (tester) async {
    ownNumber = null;
    final app = await open(tester);
    // Two numbers with a country are too few to tell.
    expect(named(app, 'wa').entry, isNull);
    expect(named(app, 'signal').entry!.id, 'lena');
    contacts.entries = [
      ...contacts.entries,
      for (var i = 0; i < 3; i++)
        FakeContacts.entry('$i', 'Nr $i', numbers: ['+49 1555 010050$i']),
      FakeContacts.entry('us', 'Avery Cole', numbers: ['+1 212 555 0100']),
    ];
    await refresh(app);
    await app.settle();
    expect(named(app, 'wa').entry!.id, 'lena');
  }, variant: onIPhone);

  Future<int> shelved(AppTester app) async =>
      (await app.tester.runAsync(() async {
        final database = inside(app.tester).read(localStoreProvider).database;
        final tables = await database.query(
          'sqlite_master',
          where: "name = 'contact_pictures'",
        );
        return tables.isEmpty
            ? -1
            : (await database.query('contact_pictures')).length;
      }))!;

  testWidgets(
    'who stands there is called and looks so from the first frame on',
    (tester) async {
      contacts
        ..picture = await tester.runAsync(() => facePng(Face.lena))
        ..entries.first['hasPicture'] = true;
      final app = await open(tester);
      await app.until(() => named(app, 'wa').pictureId != null);
      expect(await shelved(app), 1);
      await app.lock();
      // The system does not answer at all.
      contacts
        ..holds = Completer<void>().future
        ..calls.clear();
      await app.unlock();
      final tiles = tester.widgetList<AppConversationTile>(
        find.byType(AppConversationTile),
      );
      expect(tiles.map((tile) => tile.name), isNot(contains('Len 🌊')));
      expect(tiles.first.name, 'Lena Brandt');
      final avatar = tester.widget<AppAvatar>(
        find.descendant(
          of: find.byType(AppConversationTile).first,
          matching: find.byType(AppAvatar),
        ),
      );
      expect(avatar.picture, isNotNull);
      // Small, and drawn anew.
      expect(avatar.picture!.width, lessThanOrEqualTo(BookShelf.side));
      expect(contacts.calls, isNot(contains(startsWith('pictures'))));
      expect(inside(tester).read(addressBookProvider)!.isReading, isTrue);
    },
    variant: onIPhone,
  );

  testWidgets('a picture goes with the contact, its own, and the switch', (
    tester,
  ) async {
    contacts.picture = await tester.runAsync(() => facePng(Face.lena));
    final app = await open(tester);
    await app.until(() => named(app, 'wa').pictureId != null);
    final before = named(app, 'wa').pictureId;
    contacts.picture = await tester.runAsync(() => facePng(Face.mira));
    await refresh(app);
    expect(named(app, 'wa').pictureId, allOf(isNotNull, isNot(before)));
    expect(await shelved(app), 1);
    // No picture at all, whatever somebody has sent.
    contacts.picture = utf8.encode('<svg>');
    await refresh(app);
    expect(named(app, 'wa').pictureId, isNull);
    expect(await shelved(app), 0);
    contacts.picture = await tester.runAsync(() => facePng(Face.lena));
    await refresh(app);
    expect(await shelved(app), 1);
    await whole(
      app,
      inside(tester).read(addressBookProvider.notifier).turnOff(),
    );
    expect(await shelved(app), -1);
  }, variant: onIPhone);

  testWidgets('a mail has the name, and a forged one does not', (tester) async {
    FakeMailItem mail(String text, {SenderMark mark = SenderMark.none}) =>
        FakeMailItem(text, time: DateTime(2026, 5, 1, 9), mark: mark);
    contacts.entries = [
      FakeContacts.entry(
        'lena',
        'Lena Brandt',
        addresses: ['lena@example.org', 'work@example.net'],
      ),
      FakeContacts.entry('ben', 'Ben Ahrens', addresses: ['ben@example.org']),
    ];
    final desk = FakeMailDesk(
      talks: [
        FakeMailTalk(
          'mail:1',
          'lena@example.org',
          name: 'L. B.',
          mails: [mail('A')],
        ),
        FakeMailTalk(
          'mail:2',
          'work@example.net',
          name: 'Office',
          mails: [mail('B')],
        ),
        FakeMailTalk(
          'mail:3',
          'ben@example.org',
          name: 'Ben',
          mails: [mail('C', mark: SenderMark.notConfirmed)],
        ),
      ],
    );
    final app = await open(tester, mail: desk);
    List<String?> names() => [
      for (final talk in inside(tester).read(mailTalksProvider)) talk.shownName,
    ];
    // What the forged one calls itself would look like him.
    expect(names(), ['Lena Brandt', 'Lena Brandt', null]);
    final list = [
      for (final tile in tester.widgetList<AppConversationTile>(
        find.byType(AppConversationTile),
      ))
        '${tile.name} ${tile.preview}',
    ];
    expect(
      list,
      contains(
        allOf(contains('ben@example.org'), contains('Sender not confirmed')),
      ),
    );
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    expect(find.textContaining('work@example.net'), findsWidgets);
    await app.press(en.joinPerson);
    final one = inside(tester).read(mailTalksProvider);
    expect(one, hasLength(2));
    expect(one.first.addresses, hasLength(2));
    // The name from the contacts is not stored with the mails.
    expect(one.map((talk) => talk.ownName), isNot(contains('Lena Brandt')));
  }, variant: onIPhone);

  testWidgets('conversations by mail that were joined here have a way back', (
    tester,
  ) async {
    FakeMailItem mail(String text) =>
        FakeMailItem(text, time: DateTime(2026, 5, 1, 9));
    contacts.entries = [
      FakeContacts.entry(
        'lena',
        'Lena Brandt',
        addresses: ['lena@example.org', 'work@example.net'],
      ),
    ];
    final app = await open(
      tester,
      mail: FakeMailDesk(
        talks: [
          FakeMailTalk(
            'mail:1',
            'lena@example.org',
            name: 'L. B.',
            mails: [mail('A')],
          ),
          FakeMailTalk(
            'mail:2',
            'work@example.net',
            name: 'Office',
            mails: [mail('B')],
          ),
        ],
      ),
    );
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    await app.press(en.joinPerson);
    expect(inside(tester).read(mailTalksProvider), hasLength(1));
    expect(inside(tester).read(mailToastProvider)?.undo, isNotNull);
    await whole(app, inside(tester).read(mailToastProvider.notifier).undo());
    await app.settle();
    expect(inside(tester).read(mailTalksProvider), hasLength(2));
  }, variant: onIPhone);

  testWidgets('whoever was separated is not proposed, nor joined with others', (
    tester,
  ) async {
    final app = await open(tester, joined: [whatsApp, signalId]);
    await app.account.joins.separate(signalId);
    await app.settle();
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    expect(find.text(en.contactsSeveralNone), findsOneWidget);
    expect(find.byType(WayToChoose), findsNothing);
    expect(find.widgetWithText(AppButton, en.joinPerson), findsNothing);
  }, variant: onIPhone);

  testWidgets('a mail that was separated is not proposed again', (
    tester,
  ) async {
    final app = await open(
      tester,
      mail: FakeMailDesk(
        talks: [
          FakeMailTalk(
            'mail:1',
            'lena@example.org',
            name: 'L. B.',
            mails: [FakeMailItem('A', time: DateTime(2026, 5, 1, 9))],
          ),
        ],
      ),
    );
    app.account.chats = chats();
    await app.settle();
    // The own number at WhatsApp says the country of the others.
    await refresh(app);
    await app.settle();
    List<MailTalk> proposed() => [
      for (final one in inside(tester).read(bookProposalsProvider))
        ...one.talks,
    ];
    expect(proposed(), hasLength(1));
    final mail = mailContact('lena@example.org');
    Future<void> part(String one, String other) async {
      await app.account.joins.join([one, other]);
      await app.account.joins.separate(other);
      await app.settle();
    }

    await part(whatsApp, mail);
    await part(whatsApp, signalId);
    // It can still be with the other chat of the entry, and there only.
    final left = inside(tester).read(bookProposalsProvider).single;
    expect(left.ways.map((way) => way.id), ['signal']);
    expect(left.talks, hasLength(1));
    await openPerson(app, 'wa');
    expect(find.byType(MailToChoose), findsNothing);
    expect(find.byType(WayToChoose), findsNothing);
    await part(signalId, mail);
    expect(proposed(), isEmpty);
  }, variant: onIPhone);

  testWidgets('what the service says stays in the details', (tester) async {
    final app = await open(tester);
    inside(tester).read(openChatProvider.notifier).open('wa');
    await app.settle();
    await app.run(AppAction.chatDetails);
    expect(find.textContaining('Len 🌊'), findsWidgets);
  }, variant: onIPhone);

  testWidgets('a notice knows nothing of the contacts, but the name by hand', (
    tester,
  ) async {
    final app = await open(tester);
    inside(tester).read(noticeLevelProvider.notifier).set(NoticeLevel.full);
    Future<String> told() async {
      app.account.tell('wa', [message('new', sender: whatsApp)]);
      await tester.pump(NoticeKeeper.pause);
      await app.settle();
      return app.notices.lines.last;
    }

    expect(named(app, 'wa').entry!.name, 'Lena Brandt');
    expect(await told(), contains('Len 🌊'));
    // Nor when the service calls them otherwise while it is still shown.
    app.account.chats = [
      for (final one in app.account.chats)
        one.id != 'wa'
            ? one
            : chat(
                'wa',
                people: ['Leni 🌊'],
                unread: 1,
                contactId: whatsApp,
                number: '+4915550100200',
                bridge: one.bridge,
                last: one.lastMessage,
              ),
    ];
    await tester.pump(NoticeKeeper.pause);
    await app.settle();
    expect(app.notices.lines.last, contains('Leni 🌊'));
    await app.account.joins.rename({whatsApp}, 'Schwester');
    await app.settle();
    expect(await told(), contains('Schwester'));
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
    await whole(app, keeper.turnOff());
    await app.settle();
    expect(store()['contacts'], isNull);
    expect(store()['contacts_chosen'], isNull);
    expect(named(app, 'wa').entry, isNull);
    contacts.change();
    await app.settle();
    expect(inside(tester).read(addressBookProvider)!.isOn, isFalse);
  }, variant: onIPhone);

  /// Somebody whom WhatsApp knows by an ID of its own, and the bridge by their
  /// number.
  const inner = '@whatsapp_lid-91827364551234:example.test';
  Future<AppTester> openInner(WidgetTester tester, {bool isOn = true}) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat(
          'wa',
          people: ['🌊'],
          contactId: inner,
          bridge: at('whatsapp', 'WhatsApp', ownNumber: ownNumber),
          last: message('from WhatsApp', sender: inner),
        ),
        // With newer messages, and not the same person.
        chat('matrix', people: ['Mira'], contactId: '@mira:example.test'),
        ...chats().where((chat) => chat.id == 'signal'),
      ],
    )..numbers.said = {inner: '+4915550100200'};
    await app.start();
    await app.unlock();
    await app.settle();
    if (isOn) {
      await inside(tester).read(addressBookProvider.notifier).turnOn();
      await app.settle();
    }
    return app;
  }

  testWidgets('a bridge names the number of somebody whose ID is none', (
    tester,
  ) async {
    final app = await openInner(tester, isOn: false);
    LocalStore store() => inside(tester).read(localStoreProvider);
    // Nobody is asked as long as the switch is off.
    expect(app.account.numbers.asked, 0);
    expect(named(app, 'wa').number, isNull);
    expect(named(app, 'wa').people, ['🌊']);

    await inside(tester).read(addressBookProvider.notifier).turnOn();
    await app.settle();
    expect(app.account.numbers.asked, 1);
    expect(named(app, 'wa').entry!.id, 'lena');
    await app.until(() => named(app, 'wa').pictureId != null);
    final names = tester
        .widgetList<AppConversationTile>(find.byType(AppConversationTile))
        .map((tile) => tile.name);
    expect(names, ['Lena Brandt', 'Mira', 'Lena Brandt']);

    // The other service comes first, and nothing is joined by itself.
    await openPerson(app, 'wa');
    final proposed = tester.widgetList<WayToChoose>(find.byType(WayToChoose));
    expect(proposed.map((way) => way.chat.id), contains('signal'));
    expect(proposed.map((way) => way.chat.id), isNot(contains('matrix')));
    expect(app.account.joins.now.all, isEmpty);
    await app.press(en.joinPerson);
    expect(app.account.joins.now.all.single.contacts.toSet(), {
      inner,
      signalId,
    });
    expect(store()['bridge_numbers'], contains('+4915550100200'));
    // The line of both reads the picture of the contact once more.
    await app.pictures();
  }, variant: onIPhone);

  testWidgets('what a bridge has said waits in the vault, and goes with the '
      'switch', (tester) async {
    final app = await openInner(tester);
    LocalStore store() => inside(tester).read(localStoreProvider);
    await app.lock();
    // Nobody answers after this start.
    contacts.holds = Completer<void>().future;
    app.account.numbers.said = const {};
    await app.unlock();
    expect(named(app, 'wa').entry!.id, 'lena');
    contacts.holds = null;
    await whole(
      app,
      inside(tester).read(addressBookProvider.notifier).turnOff(),
    );
    await app.settle();
    expect(store()['bridge_numbers'], isNull);
    expect(named(app, 'wa').number, isNull);
    expect(named(app, 'wa').entry, isNull);
  }, variant: onIPhone);

  testWidgets('access that is taken back takes the numbers of bridges along', (
    tester,
  ) async {
    final app = await openInner(tester);
    final store = inside(tester).read(localStoreProvider);
    expect(store['bridge_numbers'], isNotNull);
    contacts.access = 'permanentlyDenied';
    await refresh(app);
    await app.settle();
    expect(store['bridge_numbers'], isNull);
    expect(named(app, 'wa').number, isNull);
    final asked = app.account.numbers.asked;
    await refresh(app);
    expect(app.account.numbers.asked, asked);
    contacts.access = 'granted';
    await refresh(app);
    await app.settle();
    expect(named(app, 'wa').entry!.id, 'lena');
  }, variant: onIPhone);

  testWidgets('a no is said once, and not asked again', (tester) async {
    contacts.answer = 'permanentlyDenied';
    final app = await open(tester, isOn: false);
    await app.run(AppAction.openAccount);
    await app.tap(find.text(en.contacts));
    await app.tap(find.widgetWithText(AppSwitchRow, en.contactsUse));
    expect(find.text(en.contactsDeniedTitle), findsOneWidget);
    expect(contacts.calls, isNot(contains('read')));
    expect(contacts.asked, isEmpty);
    expect(inside(tester).read(addressBookProvider)!.isOn, isFalse);
    await app.press(en.noticesOpenSettings);
    expect(contacts.calls, contains('settings'));
    for (var i = 0; i < 2; i++) {
      Navigator.pop(tester.element(find.byType(AppDialog).last));
      await app.settle();
    }
    await openPerson(app, 'insta');
    expect(find.text(en.contactsUse), findsNothing);
  }, variant: onIPhone);

  testWidgets('after a no on Android nobody is asked again in passing', (
    tester,
  ) async {
    contacts
      ..answer = 'permanentlyDenied'
      // It does not tell a no for good from a question nobody has asked.
      ..forgetsNo = true;
    final app = await open(tester);
    expect(inside(tester).read(addressBookProvider)!.isOn, isFalse);
    await app.lock();
    await app.unlock();
    await app.settle();
    await openPerson(app, 'insta');
    expect(find.text(en.contactsUse), findsNothing);
    // The switch still can, after the system was told in its settings.
    contacts.access = 'granted';
    await inside(tester).read(addressBookProvider.notifier).turnOn();
    await app.settle();
    expect(named(app, 'wa').entry!.name, 'Lena Brandt');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('access that is taken back deletes the copy', (tester) async {
    final app = await open(tester);
    contacts.access = 'permanentlyDenied';
    await refresh(app);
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
    // The word of the system comes from outside of the time of the test.
    await app.until(() => contacts.heard);
    await tester.pump(const Duration(seconds: 2));
    await app.settle();
    expect(named(app, 'wa').entry!.name, 'Lena Vogt');
  }, variant: onIPhone);

  testWidgets(
    'a file takes the place of the contacts where the system has none',
    (tester) async {
      final app = await open(tester, isOn: false, size: desktop);
      Future<void> choose(String text) async {
        app.files.chosen = PickedFiles([
          ChosenFile.ofBytes('people.vcf', utf8.encode(text)),
        ]);
        await app.tap(
          find.widgetWithText(
            AppButton,
            inside(tester).read(addressBookProvider)!.isOn
                ? en.contactsOtherFile
                : en.contactsFile,
          ),
        );
        await app.until(
          () => !inside(tester).read(addressBookProvider)!.isReading,
        );
        await app.settle();
      }

      await app.run(AppAction.openAccount);
      await app.tap(find.text(en.contacts));
      expect(find.byType(AppSwitchRow), findsWidgets);
      await choose('no contacts in here');
      expect(find.text(en.contactsNoFile), findsOneWidget);
      expect(inside(tester).read(addressBookProvider)!.isOn, isFalse);
      await choose(
        'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Lena Brandt\r\n'
        'TEL;TYPE=CELL:+49 1555 0100200\r\nEMAIL:lena@example.org\r\n'
        'NOTE:secret\r\nEND:VCARD\r\n',
      );
      expect(find.text(en.contactsNoFile), findsNothing);
      expect(named(app, 'wa').entry!.name, 'Lena Brandt');
      final store = inside(tester).read(localStoreProvider);
      expect(store['contacts'], isNot(contains('secret')));
      // The package is never asked there: it does not know these systems.
      expect(contacts.calls, isEmpty);

      // What the user has said of an entry holds in the next file, where it has
      // one number more. Of two who could be meant it is neither.
      String card(String name, List<String> lines) =>
          'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:$name\r\n'
          '${lines.join('\r\n')}\r\nEND:VCARD\r\n';
      final keeper = inside(tester).read(addressBookProvider.notifier);
      BookEntry entry(String name) =>
          inside(tester)
              .read(addressBookProvider)!
              .book
              .entries
              .singleWhere((entry) => entry.name == name);
      await choose(
        card('Lena Brandt', ['TEL:+4915550100200']) +
            card('Mira', ['TEL:+4915550100700']),
      );
      keeper
        ..choose(named(app, 'insta'), entry('Lena Brandt'))
        ..choose(named(app, 'signal'), entry('Mira'));
      await app.settle();
      await choose(
        card('Lena Brandt', ['TEL:+4915550100200', 'TEL:+4915550100600']) +
            card('Mira', ['TEL:+4915550100701']) +
            card('Mira', ['TEL:+4915550100702']),
      );
      expect(named(app, 'insta').entry?.name, 'Lena Brandt');
      expect(named(app, 'signal').entry, isNull);
      // With the file from before they are back.
      await choose(card('Mira', ['TEL:+4915550100700']));
      expect(named(app, 'signal').entry?.name, 'Mira');

      await app.tap(find.widgetWithText(AppSwitchRow, en.contactsUse));
      expect(named(app, 'wa').entry, isNull);
      expect(store['contacts'], isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );
}
