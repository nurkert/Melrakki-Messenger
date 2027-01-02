// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/notices/system_notices.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/start/environment.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');
const _lena = Person('@whatsapp_1:example.org', 'Lena');
const _self = Person('@whatsapp_9:example.org', 'Anna Berg');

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
      // The signs at the pictures say the services already.
      [null, null, mira],
    );
    for (final service in ['WhatsApp', 'Signal']) {
      expect(find.text(service), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Lena, .*$service')), findsOne);
    }
  });

  testApp('two accounts of one service show no number in the list', (
    tester,
  ) async {
    Chat lena(String id, String tail) => chat(
      id,
      name: 'Lena',
      contactId: '@whatsapp_$id:example.org',
      contactMark: PersonMark(tail, service: 'WhatsApp'),
      bridge: _bridge(),
      last: message('Hi'),
    );
    await open(tester, _account([lena('1', '5249'), lena('2', '7710')]));
    for (final tail in ['5249', '7710']) {
      expect(find.textContaining(tail), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Lena, .*$tail')), findsOne);
    }
    expect(find.text('WhatsApp'), findsNothing);
  });

  testApp('one in which nobody has written gives no mark to its namesake', (
    tester,
  ) async {
    Chat lena(String id, String tail, Message? last) => chat(
      id,
      name: 'Lena',
      contactId: '@whatsapp_$id:example.org',
      contactMark: PersonMark(tail, service: 'WhatsApp'),
      bridge: _bridge(),
      last: last,
    );
    final account = FakeAccount(
      chats: [lena('1', '5249', message('Hi')), lena('2', '7710', null)],
      messages: {
        '1': [message('Hi')],
      },
    );
    final app = await open(tester, account);
    expect(find.bySemanticsLabel(RegExp('^Lena, .*5249')), findsNothing);
    await app.tap(find.byType(AppConversationTile).first);
    expect(
      tester.widget<AppTitlePill>(find.byType(AppTitlePill)).subtitle,
      'WhatsApp',
    );
  });

  testApp('a call is a quiet line, with the words of the bridge behind it', (
    tester,
  ) async {
    const said = 'Incoming call. Use the WhatsApp app to answer.';
    Message call(DateTime time, {CallStep step = CallStep.incoming}) => message(
      '',
      sender: _lena.id,
      name: 'Lena',
      time: time,
      content: CallContent(step: step, service: 'WhatsApp', said: said),
    );
    final now = DateTime.now();
    final talk = [
      call(now),
      call(now.subtract(const Duration(hours: 1)), step: CallStep.missed),
      message(
        'Hello',
        sender: _lena.id,
        name: 'Lena',
        time: now.subtract(const Duration(hours: 2)),
      ),
      call(now.subtract(const Duration(hours: 3))),
    ];
    final account = _account([_private(last: talk.first)]);
    account.timelines['lena'] = FakeTimeline(talk);
    final app = await open(tester, account);
    expect(
      find.descendant(
        of: find.byType(AppConversationTile),
        matching: find.text('Call'),
      ),
      findsOne,
    );
    await app.tap(find.byType(AppConversationTile));
    expect(find.byType(AppBubble), findsOneWidget);
    final lines = [
      for (final line in tester.widgetList<AppEventLine>(
        find.byType(AppEventLine),
      ))
        line.text.replaceAll(RegExp('[\u2066-\u2069]'), ''),
    ];
    expect(lines, hasLength(3));
    // Only the one of this moment can still be taken.
    expect(lines.where((l) => l.startsWith('Call · answer in WhatsApp')), [
      anything,
    ]);
    expect(lines.where((line) => line.startsWith('Missed call · ')), [
      anything,
    ]);
    expect(find.textContaining('Use the WhatsApp app'), findsNothing);
    await app.tap(find.byType(AppEventLine).first);
    expect(inDialog(find.textContaining(said)), findsOneWidget);
  });

  testApp('a service without a sign of its own is named in the list', (
    tester,
  ) async {
    await open(
      tester,
      _account([
        for (final name in ['Carrier', 'Pigeon'])
          chat(
            name,
            name: 'Lena',
            contactId: '@${name.toLowerCase()}_1:example.org',
            bridge: _bridge(service: name.toLowerCase(), name: name),
            last: message('Hi'),
          ),
      ]),
    );
    expect(find.textContaining('Carrier'), findsOne);
    expect(find.textContaining('Pigeon'), findsOne);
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
    // It does not, while it gets no keys.
    app.account.timelines['lena']!.bridge = BridgeCheck(
      bot: _bot,
      service: 'WhatsApp',
      trust: BridgeTrust.unsigned,
    );
    await app.settle();
    expect(inDialog(find.textContaining('read along')), findsNothing);
    expect(inDialog(find.textContaining('gets no keys now')), findsOneWidget);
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
    expect(find.textContaining('Anna Berg'), findsWidgets);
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
    expect(find.textContaining('Anna Berg'), findsNothing);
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

  group('before everybody is known', () {
    Chat early(Message last) => chat(
      'lena',
      people: ['Lena'],
      count: 3,
      isDirect: false,
      likelyId: _lena.id,
      bridge: _bridge(hidden: [], people: {}),
      last: last,
    );
    Chat settled(Message last) => chat(
      'lena',
      people: ['Lena'],
      count: 2,
      contactId: _lena.id,
      bridge: _bridge(),
      last: last,
    );
    final talk = [
      message('See you', sender: _lena.id, name: 'Lena'),
      message('At eight', sender: anna, name: 'Anna'),
      message('A longer one ' * 20, sender: _lena.id, name: 'Lena'),
    ];

    /// Where everything stands that somebody reads.
    List<Object?> look(WidgetTester tester) => [
      for (final type in [AppBubble, AppAvatar, RichText])
        for (final element in find.byType(type).evaluate())
          (
            type,
            tester.getRect(find.byElementPredicate((e) => e == element)),
            switch (element.widget) {
              AppBubble(:final sender, :final isInGroup) => (sender, isInGroup),
              AppAvatar(:final id, :final name, :final icon) => (
                id,
                name,
                icon,
              ),
              RichText(:final text) => text.toPlainText(),
              _ => null,
            },
          ),
    ];

    for (final what in ['phone', 'computer']) {
      testApp('a private chat stays as it is ($what)', (tester) async {
        final account = _account([early(talk.first)]);
        account.timelines['lena'] = FakeTimeline(talk);
        final app = await open(
          tester,
          account,
          look: what == 'phone' ? looks.first : null,
        );
        await app.tap(find.byType(AppConversationTile).first);
        final first = look(tester);
        final bubbles = tester.widgetList<AppBubble>(find.byType(AppBubble));
        expect(bubbles, hasLength(3));
        for (final bubble in bubbles) {
          expect(bubble.sender, isNull);
          expect(bubble.isInGroup, isFalse);
        }
        expect(
          tester.widget<AppTitlePill>(find.byType(AppTitlePill)).subtitle,
          'WhatsApp',
        );
        account.chats = [settled(talk.first)];
        await app.settle();
        expect(look(tester), first);
      });
    }

    testApp('a stranger has a name at once, and the details name everybody', (
      tester,
    ) async {
      const stranger = Person('@mallory:example.org', 'Mallory');
      final last = message(
        'I am here',
        sender: stranger.id,
        name: stranger.name,
      );
      final account = _account([early(last)], members: [_bot, _lena, stranger]);
      account.timelines['lena'] = FakeTimeline([last, ...talk]);
      final app = await open(tester, account);
      expect(
        find.descendant(
          of: find.byType(AppConversationTile),
          matching: find.textContaining('Mallory'),
        ),
        findsOneWidget,
      );
      await app.tap(find.byType(AppConversationTile));
      expect(
        tester
            .widgetList<AppBubble>(find.byType(AppBubble))
            .map((bubble) => bubble.sender?.name)
            .nonNulls,
        [contains('Mallory')],
      );
      await app.tap(find.byType(AppTitlePill));
      expect(inDialog(find.text('Encrypted up to the bridge')), findsOneWidget);
      expect(tester.widget<AppRow>(row('People')).value, '4');
      expect(row('Also here: the connection to WhatsApp'), findsNothing);
      await app.tap(row('People'));
      expect(inDialog(find.text(_bot.name)), findsOneWidget);
      expect(inDialog(find.text('Mallory')), findsOneWidget);
    });
  });

  group('a private chat is one in every place:', () {
    AppAvatar avatarIn(WidgetTester tester, Finder place) => tester
        .widgetList<AppAvatar>(
          find.descendant(of: place, matching: find.byType(AppAvatar)),
        )
        .first;

    void expectPerson(AppAvatar avatar) {
      expect(avatar.id, _lena.id, reason: 'the colour of the person');
      expect(avatar.icon, isNull);
      expect(avatar.service, ServiceLook.whatsapp);
      expect(initialsOf(avatar.name), 'LB');
    }

    Chat lena({int? pinOrder}) => chat(
      'lena',
      name: 'Lena Brandt',
      people: ['Lena Brandt'],
      contactId: _lena.id,
      bridge: _bridge(),
      pinOrder: pinOrder,
      unread: 1,
      last: message('See you', sender: _lena.id, name: 'Lena Brandt'),
    );

    testApp('list, title and conversation', (tester) async {
      final app = await open(tester, _account([lena()]));
      final row = find.byType(AppConversationTile);
      expectPerson(avatarIn(tester, row));
      expect(
        find.descendant(of: row, matching: find.text('See you')),
        findsOneWidget,
        reason: 'no name before it',
      );
      await app.tap(row);
      final title = find.byType(AppTitlePill);
      expectPerson(avatarIn(tester, title));
      expect(tester.widget<AppTitlePill>(title).subtitle, 'WhatsApp');
      expect(tester.widget<AppBubble>(find.byType(AppBubble)).sender, isNull);
    });

    testApp('at the top of the list', (tester) async {
      await open(tester, _account([lena(pinOrder: 0)]));
      final tile = find.byType(AppPinnedTile);
      expectPerson(avatarIn(tester, tile));
      expect(tester.widget<AppPinnedTile>(tile).spoken, [
        'WhatsApp',
        '1 unread message',
        'See you',
      ]);
    });

    testApp('search', (tester) async {
      final account = _account([lena()]);
      account.search.hits = [
        for (final (id, sender) in [('1', _lena), ('2', _bot)])
          SearchHit(
            chatId: 'lena',
            messageId: id,
            senderId: sender.id,
            senderName: sender.name,
            time: DateTime.now(),
            text: 'zebra $id',
          ),
      ];
      final app = await open(tester, account);
      await tester.enterText(find.byType(EditableText).first, 'zebra');
      await app.settle();
      final hits = find.byType(AppSearchHit);
      expect(hits, findsNWidgets(2));
      expectPerson(avatarIn(tester, hits.first));
      final senders = [
        for (final hit in tester.widgetList<AppSearchHit>(hits)) hit.sender,
      ];
      expect(senders.first, isEmpty);
      expect(senders.last, contains('bridge bot'));
      await tester.enterText(find.byType(EditableText).first, 'lena');
      await app.settle();
      expectPerson(avatarIn(tester, find.byType(AppConversationTile)));
    });

    testApp('"new chat" finds the one there is', (tester) async {
      final app = await open(tester, _account([lena()]));
      await app.tap(find.bySemanticsLabel('New chat').first);
      final field = find.widgetWithText(
        AppTextField,
        'Name, Matrix ID or link',
      );
      await tester.enterText(
        find.descendant(of: field, matching: find.byType(EditableText)),
        'lena',
      );
      await app.settle();
      expect(inDialog(find.text('You have a chat')), findsOneWidget);
      await app.tap(inDialog(find.text('Lena Brandt')));
      expect(find.byType(AppDialog), findsNothing);
      expect(find.byType(AppComposer), findsOneWidget);
      expect(app.account.chats, hasLength(1));
    });

    testApp('notices', (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = _account([
        lena(),
        chat(
          'g',
          name: 'Hiking',
          people: ['Lena'],
          isDirect: false,
          bridge: _bridge(),
          last: message('Hi'),
        ),
      ]);
      app.notices.allows = NoticePermission.granted;
      await app.start();
      await app.unlock();
      await app.tap(find.bySemanticsLabel('Account'));
      await app.tap(row('Notifications'));
      await app.tap(inDialog(find.text('With name and text')));
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
      Future<void> tell(String id, List<Message> messages) async {
        app.account.tell(id, messages);
        await tester.pump(NoticeKeeper.pause);
        await app.settle();
      }

      final hello = message('Hello', sender: _lena.id, name: _lena.name);
      final note = message('Relayed', sender: _bot.id, name: _bot.name);
      await tell('lena', [note]);
      expect(app.notices.shown, isEmpty);
      await tell('lena', [hello]);
      await tell('lena', [note, hello]);
      expect(app.notices.lines, ['Lena Brandt | Hello']);
      await tell('g', [hello]);
      await tell('g', [note, hello]);
      expect(app.notices.lines.last, 'Hiking | \u2068Lena\u2069: Hello');
    });
  });

  group('the switch', () {
    Chat seen({required bool hides}) => hides
        ? _private()
        : chat(
            'lena',
            name: 'Lena',
            people: ['Lena', _bot.name],
            isDirect: false,
            bridge: _bridge(hidden: [], people: {}),
            last: message('See you', sender: _lena.id, name: 'Lena'),
          );

    testApp('shows everybody at once, and holds after a lock', (tester) async {
      final account = _account([seen(hides: true)]);
      final bots = account.chatsWithBots;
      account.onHidesBots = ({required hides}) {
        account.chatsWithBots = hides ? bots : [];
        return [
          seen(hides: hides),
          if (!hides) chat('talk', people: [_bot.name], isWithBot: true),
        ];
      };
      final app = await open(tester, account);
      Future<void> flip() async {
        await app.tap(find.bySemanticsLabel('Account'));
        await app.tap(row('Chats from other services'));
        await app.tap(
          find.widgetWithText(AppSwitchRow, 'Show them like all others'),
        );
      }

      await flip();
      expect(account.hidesBots, isFalse);
      expect(find.textContaining('Lena\u2069: See you'), findsOneWidget);
      expect(find.text('Only for the connection to a service'), findsOneWidget);
      await app.lock();
      final next = app.account = _account([seen(hides: true)]);
      await app.unlock();
      expect(next.hidesBots, isFalse, reason: 'before the list is seen');
      await flip();
      expect(next.hidesBots, isTrue);
    });

    testApp('is followed by what is open', (tester) async {
      final account = _account([seen(hides: true)], members: [_bot, _lena]);
      final bots = account.chatsWithBots;
      account.onHidesBots = ({required hides}) {
        account.chatsWithBots = hides ? bots : [];
        return [
          seen(hides: hides),
          if (!hides) chat('talk', people: [_bot.name], isWithBot: true),
        ];
      };
      final app = await open(tester, account);
      Future<void> set({required bool hides}) async {
        account.hidesBots = hides;
        await app.settle();
      }

      // The people of the chat info.
      await openDetails(app, 'Lena');
      expect(tester.widget<AppRow>(row('People')).value, '2');
      await app.tap(row('People'));
      expect(inDialog(find.text(_bot.name)), findsNothing);
      await set(hides: false);
      expect(inDialog(find.text(_bot.name)), findsOneWidget);
      expect(row('Also here: the connection to WhatsApp'), findsNothing);
      await set(hides: true);
      expect(inDialog(find.text(_bot.name)), findsNothing);

      // The chat with the bot stays open, and only there are its words.
      await app.tap(row('Also here: the connection to WhatsApp'));
      await app.tap(row('Open the chat with the bot'));
      for (final hides in [false, true]) {
        await set(hides: hides);
        expect(find.widgetWithText(AppTitlePill, _bot.name), findsOneWidget);
        expect(find.text('Hello, I am a bot'), findsOneWidget);
        expect(
          find.text('Only for the connection to a service'),
          hides ? findsNothing : findsOneWidget,
        );
      }
    });

    testApp('is offered also without such a chat', (tester) async {
      final app = await open(
        tester,
        FakeAccount(
          chats: [chat('b', name: 'Ben', last: message('Hi'))],
        ),
      );
      await app.tap(find.bySemanticsLabel('Account'));
      expect(row('Chats from other services'), findsOneWidget);
    });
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
