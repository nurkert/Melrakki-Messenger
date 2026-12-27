// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/start/environment.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');
const _lena = Person('@whatsapp_1:example.org', 'Lena');
const _self = Person('@whatsapp_9:example.org', 'Anna (WA)');

ChatBridge _bridge({
  List<Person> hidden = const [_bot],
  Set<String> own = const {},
  Set<String> people = const {'@whatsapp_1:example.org'},
  String service = 'whatsapp',
  String name = 'WhatsApp',
}) => ChatBridge(
  service: service,
  name: name,
  bot: _bot,
  hidden: hidden,
  own: own,
  people: people,
  botChatId: 'talk',
);

ChatMember _member(Person person) => ChatMember(
  person: person,
  state: MemberState.joined,
  role: ChatRole.member,
  isMe: person.id == anna,
  reason: null,
  canInvite: false,
  canRemove: false,
  canBan: false,
  canUnban: false,
  roles: const {},
);

Chat _private({ChatBridge? bridge, Message? last}) => chat(
  'lena',
  name: 'Lena',
  people: ['Lena'],
  contactId: _lena.id,
  bridge: bridge ?? _bridge(),
  last: last ?? message('See you', sender: _lena.id, name: 'Lena'),
);

FakeAccount _account(List<Chat> chats, {List<Person> members = const []}) {
  final account =
      FakeAccount(
          chats: chats,
          messages: {
            for (final chat in chats) chat.id: [chat.lastMessage!],
            'talk': [
              message('Hello, I am a bot', sender: _bot.id, name: _bot.name),
            ],
          },
        )
        ..chatsWithBots = [
          chat(
            'talk',
            people: [_bot.name],
            contactId: _bot.id,
            bridge: _bridge(hidden: [], people: {}),
            last: message('Hello, I am a bot', sender: _bot.id),
          ),
        ];
  for (final chat in chats) {
    account.settings[chat.id] = FakeSettings(account, chat)
      ..state = ChatSettingsState(
        name: chat.name,
        isEncrypted: true,
        access: ChatAccess.invited,
        memberCount: members.length + 1,
        members: [
          for (final p in [person(anna), ...members]) _member(p),
        ],
        hasAllMembers: true,
      )
      ..others = const [];
  }
  return account;
}

/// Chats that came through a bridge.
void main() {
  setUpAll(loadPictureFont);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  Finder row(String title) => inDialog(find.widgetWithText(AppRow, title));

  Future<AppTester> open(
    WidgetTester tester,
    FakeAccount account, {
    Look? look,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account;
    look == null
        ? await app.start()
        : await app.start(
            locale: look.locale,
            size: look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    return app;
  }

  Future<void> openDetails(AppTester app, String name) async {
    await app.tap(find.widgetWithText(AppConversationTile, name));
    await app.tap(find.byType(AppTitlePill));
    expect(find.byType(ChatDialog), findsOneWidget);
  }

  testApp('carry the sign of their service, and say it aloud', (tester) async {
    await open(
      tester,
      _account([
        _private(),
        chat('ben', name: 'Ben', contactId: ben, last: message('Hi')),
        chat(
          'odd',
          name: 'Odd',
          bridge: _bridge(service: 'mail', name: 'Pigeons'),
          last: message('Coo'),
        ),
      ]),
    );
    AppAvatar avatar(String name) => tester.widget(
      find.descendant(
        of: find.widgetWithText(AppConversationTile, name),
        matching: find.byType(AppAvatar),
      ),
    );
    expect(avatar('Lena').service, ServiceLook.whatsapp);
    expect(avatar('Lena').icon, isNull, reason: 'a chat with one person');
    expect(avatar('Ben').service, ServiceLook.matrix);
    // No bridge can look like mail or like Matrix itself.
    expect(avatar('Odd').service, ServiceLook.other);
    expect(find.bySemanticsLabel(RegExp('^Lena, WhatsApp, ')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Ben, Hi')), findsOneWidget);
  });

  testApp('of the same name are told apart by their service', (tester) async {
    await open(
      tester,
      _account([
        _private(),
        chat(
          's',
          name: 'Lena',
          contactId: '@signal_1:example.org',
          bridge: _bridge(service: 'signal', name: 'Signal'),
          last: message('Hi'),
        ),
        // Somebody who only calls themselves so.
        chat('m', name: 'Lena', contactId: mira, last: message('Hi')),
      ]),
    );
    final tiles = tester.widgetList<AppConversationTile>(
      find.byType(AppConversationTile),
    );
    expect(
      tiles.map(
        (tile) => tile.address?.replaceAll(RegExp('[\u2066-\u2069]'), ''),
      ),
      ['WhatsApp', 'Signal', mira],
    );
  });

  testApp('hide the bot, and show it under Technical', (tester) async {
    final app = await open(
      tester,
      _account([_private()], members: [_bot, _lena]),
    );
    await openDetails(app, 'Lena');
    expect(inDialog(find.text('WhatsApp')), findsOneWidget);
    // The bridge can read along, and that is said openly.
    expect(inDialog(find.text('Encrypted up to the bridge')), findsOneWidget);
    expect(inDialog(find.textContaining('could read them')), findsOneWidget);
    expect(inDialog(find.text('Encrypted')), findsNothing);
    expect(tester.widget<AppRow>(row('People')).value, '2');
    await app.tap(row('People'));
    expect(inDialog(find.text('Lena')), findsWidgets);
    expect(inDialog(find.textContaining('bridge bot')), findsNothing);

    await app.tap(row('Also here: the connection to WhatsApp'));
    expect(inDialog(find.textContaining(_bot.id)), findsNWidgets(2));
    expect(inDialog(find.textContaining('read along')), findsOneWidget);
    await app.tap(row('Open the chat with the bot'));
    expect(find.byType(ChatDialog), findsNothing);
    expect(find.text('Hello, I am a bot'), findsOneWidget);
    expect(
      find.widgetWithText(AppTitlePill, _bot.name),
      findsOneWidget,
      reason: 'it has a name although it is in no list',
    );
    expect(find.widgetWithText(AppConversationTile, _bot.name), findsNothing);
    await app.tap(find.byType(AppTitlePill));
    expect(find.byType(ChatDialog), findsOneWidget);
  });

  testApp('show everybody beside a stranger', (tester) async {
    final app = await open(
      tester,
      _account(
        [
          chat(
            'g',
            name: 'Hiking',
            people: ['Lena', _bot.name, 'Mira'],
            isDirect: false,
            bridge: _bridge(hidden: [], people: {}),
            last: message('Hi'),
          ),
        ],
        members: [_bot, _lena, person(mira)],
      ),
    );
    await openDetails(app, 'Hiking');
    expect(inDialog(find.text('Encrypted up to the bridge')), findsOneWidget);
    expect(tester.widget<AppRow>(row('People')).value, '4');
    await app.tap(row('People'));
    expect(inDialog(find.text(_bot.name)), findsOneWidget);
    expect(row('Also here: the connection to WhatsApp'), findsNothing);
  });

  testApp('let the user say who they are at the service', (tester) async {
    Chat hiking({required bool isKnown}) => chat(
      'g',
      name: 'Hiking',
      people: ['Lena', if (!isKnown) _self.name],
      isDirect: false,
      bridge: _bridge(
        hidden: [_bot, if (isKnown) _self],
        own: {if (isKnown) _self.id},
        people: {_lena.id, if (!isKnown) _self.id},
      ),
      last: message('Sent from my phone', sender: _self.id, name: _self.name),
    );
    final account = _account(
      [hiking(isKnown: false)],
      members: [_bot, _lena, _self],
    );
    account.onOwn = (_, {required isOwn}) =>
        account.chats = [hiking(isKnown: isOwn)];
    final app = await open(tester, account);
    expect(find.textContaining('Anna (WA)'), findsWidgets);
    await openDetails(app, 'Hiking');
    await app.tap(row('People'));
    await app.tap(inDialog(find.text(_self.name)));
    await app.tap(row('This is me'));
    expect(account.calls, contains('setOwn g ${_self.id} true'));
    expect(inDialog(find.textContaining('only once')), findsOneWidget);
    expect(inDialog(find.text(_self.name)), findsNothing);
    await app.tap(row('Also here: the connection to WhatsApp'));
    await app.tap(row('This is not me'));
    expect(account.calls, contains('setOwn g ${_self.id} false'));
    expect(row('This is not me'), findsNothing);
  });

  testApp('call what the user wrote elsewhere their own', (tester) async {
    final app = await open(
      tester,
      _account([
        _private(
          bridge: _bridge(hidden: [_bot, _self], own: {_self.id}),
          last: message('from my phone', sender: _self.id, name: _self.name),
        ),
      ]),
    );
    expect(find.text('You: from my phone'), findsOneWidget);
    await app.tap(find.widgetWithText(AppConversationTile, 'Lena'));
    expect(find.text('You'), findsOneWidget);
    expect(find.textContaining('Anna (WA)'), findsNothing);
  });

  testApp('name the bot where it writes itself', (tester) async {
    final app = await open(
      tester,
      _account([
        _private(
          last: message('Not delivered', sender: _bot.id, name: _bot.name),
        ),
      ]),
    );
    expect(
      find.textContaining('bridge bot\u2069: Not delivered'),
      findsOneWidget,
    );
    await app.tap(find.widgetWithText(AppConversationTile, 'Lena'));
    expect(find.textContaining('bridge bot'), findsWidgets);
  });

  test('the profiles of the app are all found', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final book = await loadBridgeProfiles();
    expect(book.problems, isEmpty);
    expect(book.profiles, hasLength(8));
  });

  for (final look in looks) {
    testWidgets(
      'pictures ${look.name}',
      (tester) async {
        final app = await open(
          tester,
          _account(
            [
              _private(
                bridge: _bridge(hidden: [_bot, _self], own: {_self.id}),
              ),
              chat(
                'odd',
                name: 'Pigeon post',
                isDirect: false,
                bridge: _bridge(service: 'odd', name: 'Pigeons'),
                last: message('Coo'),
              ),
            ],
            members: [_bot, _lena, _self],
          ),
          look: look,
        );
        await app.picture('bridged list ${look.name}');
        await openDetails(app, 'Lena');
        await app.picture('bridged details ${look.name}');
        final german = look.locale.languageCode == 'de';
        final technical = row(german ? 'Technisches' : 'Technical');
        await tester.ensureVisible(technical);
        await app.settle();
        await app.tap(technical);
        await app.picture('bridged technical ${look.name}');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }
}
