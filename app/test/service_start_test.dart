// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/home_screen.dart';
import 'package:app/src/home/new_chat_dialog.dart';
import 'package:app/src/services/service_start.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../packages/app_bridges/test/invented_bot.dart';
import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _link = 'https://example.com/join/garden';
const _one = {'15550100': 'CONNECTED'};
const _both = {'15550100': 'CONNECTED', '15550101': 'CONNECTED'};

String _file(String path) =>
    File('../packages/app_bridges/$path').readAsStringSync();

String _user(String id) => '@example_$id:matrix.test';

final class _Chats implements BotChats, GroupRooms, GroupRoom, ServiceChats {
  _Chats(this.bot);

  final InventedBot bot;
  final all = <ServiceChat>[];
  var rooms = 0;
  Set<String> invited = const {};
  // Closed with the test.
  // ignore: close_sinks
  final _changes = StreamController<void>.broadcast(sync: true);

  void add(ServiceChat chat) {
    all.add(chat);
    _changes.add(null);
  }

  @override
  Future<BotChatOpening> open(
    String _, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  }) async => BotChatOpened(bot, isNew: false);
  @override
  Future<List<BotDevice>> botDevices(String bot) async => const [];
  @override
  Future<bool> checkByHand(String bot, BotDevice device) async => true;

  @override
  Future<GroupRoom> makeGroupRoom(
    String _,
    Set<String> people, {
    required String? name,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  }) async {
    rooms++;
    invited = people;
    return this;
  }

  @override
  String get chat => '!group:matrix.test';
  @override
  late final BotRoom talk = InventedBot(accounts: bot.accounts)
    ..notAdded = bot.notAdded
    ..onGroup = bot.onGroup;
  @override
  void keep() {}
  @override
  void leaveOpen() {}
  @override
  Future<void> giveUp() async {}

  @override
  List<ServiceChat> of(ConfirmedBridge bridge) => [...all];
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Person person(String user, String said) =>
      Person(user, said, mark: const PersonMark('0111', service: 'Example'));
}

final class _World {
  _World(this.app, this.bot, this.chats, this.account, this.bridge);

  final AppTester app;
  final InventedBot bot;
  final _Chats chats;
  final FakeAccount account;
  final String bridge;

  static Future<_World> open(
    WidgetTester tester, {
    Map<String, String> accounts = _one,
    Size size = desktop,
    Locale locale = const Locale('en'),
    double textScale = 1,
    Brightness brightness = Brightness.light,
    bool canGroup = true,
    String Function(String profile)? changed,
  }) async {
    final bot = InventedBot(accounts: {...accounts});
    final book = ProfileBook.read({
      'mautrix-bridgev2.json': _file('profiles/mautrix-bridgev2.json'),
      'example.json': (changed ?? (it) => it)(_file('test/data/example.json')),
    });
    final (registry, bridge) = await confirmedForTest(
      bot: InventedBot.bot,
      book: book,
    );
    final chats = _Chats(bot);
    final connections = OpenConnections(
      registry: () => registry,
      profiles: () async => book,
      chats: chats,
      looksLikeOwnKey: (_) => false,
      places: chats,
      groups: canGroup ? chats : null,
      now: () => bot.time,
    );
    final id = bridge.id.value;
    final account =
        FakeAccount(
            chats: [
              chat('one', name: 'Anna', people: ['Anna']),
              for (final (number, name) in [('0112', 'Max'), ('0113', 'Mia')])
                chat(
                  'service$number',
                  people: [name],
                  contactId: _user('1555$number'),
                  contactMark: PersonMark(number, service: 'Example'),
                ),
            ],
          )
          ..services.shown = [
            ShownService(
              id: id,
              service: 'example',
              name: 'Example',
              bot: InventedBot.bot,
              canSignIn: true,
              hasAccounts: true,
            ),
          ];
    account.connections.real[id] = connections[bridge.id]!;
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = account
      ..clock = () => bot.time;
    await app.start(
      size: size,
      locale: locale,
      textScale: textScale,
      brightness: brightness,
    );
    await app.unlock();
    await app.settle();
    final world = _World(app, bot, chats, account, id);
    bot.onStart = (person) => world.brings(person);
    return world;
  }

  void brings(String person, {String id = '!chat:matrix.test'}) {
    account.addChat(
      chat(
        id,
        people: ['Erika'],
        contactId: _user(person),
        contactMark: const PersonMark('0111', service: 'Example'),
      ),
    );
    chats.add(
      ServiceChat(id: id, contact: _user(person), people: {_user(person)}),
    );
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  Finder says(String text) => inDialog(find.textContaining(text));
  Finder row(String text) => inDialog(
    find.ancestor(of: find.textContaining(text), matching: find.byType(AppRow)),
  );
  Finder person(String text) => inDialog(
    find.ancestor(
      of: find.textContaining(text),
      matching: find.byType(AppPersonRow),
    ),
  );
  Finder button(String label) =>
      inDialog(find.widgetWithText(AppButton, label));

  Future<void> wait([int seconds = 10]) async {
    for (var i = 0; i < seconds; i++) {
      await app.tester.pump(const Duration(seconds: 1));
    }
    await app.settle();
  }

  Future<void> type(String text) async {
    await app.tester.enterText(inDialog(find.byType(EditableText)).first, text);
    await wait(2);
  }

  Future<void> look(String text) async {
    await app.run(AppAction.newConversation);
    await type(text);
  }

  Future<void> tap(Finder finder) async {
    await app.tester.ensureVisible(finder);
    await app.tap(finder);
    await wait();
  }

  bool get isClosed => find.byType(NewChatDialog).evaluate().isEmpty;
  String? get opened =>
      ProviderScope.containerOf(app.tester.element(find.byType(HomeScreen)))
          .read(openChatProvider);
}

void main() {
  setUpAll(loadPictureFont);

  testApp('by number: asked only on a tap, then the chat is open', (t) async {
    final w = await _World.open(t);
    await w.look('0171 5550111');
    expect(w.says('Begin with the code of the country'), findsOneWidget);
    await w.type('+49 0171 5550111');
    expect(w.says('Leave out the 0'), findsOneWidget);
    await w.type('+1 (555) 010-0111');
    expect(w.row('Look for'), findsOneWidget);
    expect(w.says('+1 555 010 0111'), findsWidgets);
    expect(w.bot.sent, isEmpty);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await w.wait();
    expect(w.bot.sent, isEmpty, reason: 'Enter in the field asks nobody');
    await w.tap(w.row('Look for'));
    expect(w.bot.sent.last, 'resolve-identifier 15550100 +15550100111');
    expect(w.bot.started, isEmpty);
    await w.tap(w.person('Erika'));
    expect(w.bot.started, ['15550100111']);
    expect(w.isClosed, isTrue);
    expect(w.opened, '!chat:matrix.test');
  });

  testApp('by name, and a chat that is there already', (t) async {
    final w = await _World.open(t);
    w.brings('15550111');
    await w.look('Erika');
    await w.tap(w.row('Look for'));
    expect(w.says('You have a chat'), findsOneWidget);
    await w.tap(w.person('Erika'));
    expect(w.opened, '!chat:matrix.test');
  });

  testApp('nobody there', (t) async {
    final w = await _World.open(t);
    await w.look('+15550190');
    await w.tap(w.row('Look for'));
    expect(w.says('Nobody was found'), findsOneWidget);
    expect(w.bot.started, isEmpty);
  });

  testApp('two accounts: the user chooses, and nobody is asked before', (
    t,
  ) async {
    final w = await _World.open(t, accounts: _both);
    await w.look('+15550111');
    await w.tap(w.row('Look for'));
    expect(w.says('Which account'), findsOneWidget);
    expect(w.bot.sent, isNot(contains(startsWith('resolve'))));
    await w.tap(w.row('+15550101'));
    expect(w.bot.sent.last, 'resolve-identifier 15550101 +15550111');
    expect(w.says('With your account'), findsOneWidget);
  });

  testApp('two connections to one service: each has its address', (t) async {
    final w = await _World.open(t);
    const other = '@other:matrix.test';
    w.account.connections.real['other'] = w.account.connections.real[w.bridge]!;
    w.account.services.shown = [
      ...w.account.services.shown,
      const ShownService(
        id: 'other',
        service: 'example',
        name: 'Example',
        bot: other,
        canSignIn: true,
      ),
    ];
    await w.look('+15550111');
    expect(w.row('Look for'), findsNWidgets(2));
    expect(w.says(other), findsOneWidget);
    expect(w.says(InventedBot.bot), findsOneWidget);
    expect(w.bot.sent, isEmpty, reason: 'none is chosen in advance');
  });

  testApp('one of two accounts is signed out: which one acts is said', (
    t,
  ) async {
    final w = await _World.open(
      t,
      accounts: {'15550100': 'BAD_CREDENTIALS', '15550101': 'CONNECTED'},
    );
    await w.look('+15550111');
    await w.tap(w.row('Look for'));
    expect(w.says('With your account'), findsOneWidget);
    expect(w.bot.sent.last, 'resolve-identifier 15550101 +15550111');
  });

  testApp('somebody without a user cannot be put into a group', (t) async {
    final w = await _World.open(t);
    w.bot.personOf = (_) => '@admin:matrix.test';
    await w.app.run(AppAction.newConversation);
    await w.tap(w.row('New group'));
    await w.type('+15550111');
    await w.tap(w.row('Look for'));
    expect(w.says('not possible'), findsOneWidget);
  });

  testApp('nobody can press what the connection cannot begin', (t) async {
    final w = await _World.open(
      t,
      changed: (it) => it.replaceAll(
        '"accepts": ["phone", "id"]',
        '"accepts": ["phone", "id"], "pattern": "[0-9+]+"',
      ),
    );
    w.account.directory.people.add(
      Person(
        _user('lid-7'),
        'Channel',
        mark: const PersonMark('7', service: 'Example'),
      ),
    );
    await w.look('Channel');
    expect(w.person('Channel'), findsOneWidget);
    expect(t.widget<AppPersonRow>(w.person('Channel')).onPressed, isNull);
    expect(w.says('not possible'), findsOneWidget);
  });

  testApp('no account that works, and none at all', (t) async {
    final w = await _World.open(t, accounts: {'15550100': 'BAD_CREDENTIALS'});
    await w.look('+15550111');
    await w.tap(w.row('Look for'));
    expect(w.says('No account of yours'), findsOneWidget);
    expect(w.button('To the connection'), findsOneWidget);
    expect(w.bot.sent, isNot(contains(startsWith('resolve'))));
  });

  testApp('a lost answer: look first, and send only when asked to', (t) async {
    final w = await _World.open(t);
    w.bot
      ..onStart = null
      ..losing.add('start-chat');
    await w.look('+15550111');
    await w.tap(w.row('Look for'));
    await w.tap(w.person('Erika'));
    await w.wait(90);
    expect(w.says('No answer came'), findsOneWidget);
    await w.tap(w.button('Look again'));
    expect(w.bot.started, hasLength(1));
    w.brings('15550111');
    await w.tap(w.button('Look again'));
    expect(w.bot.started, hasLength(1));
    expect(w.opened, '!chat:matrix.test');
    // An answer that is late can still come.
    await w.wait(120);
  });

  testApp('by link: said before, joined after a yes', (t) async {
    final w = await _World.open(t);
    await w.look(_link);
    await w.tap(w.row('Look at this link'));
    expect(w.says('does not say before joining'), findsOneWidget);
    expect(w.bot.joined, isEmpty);
    await w.tap(w.button('Join'));
    await w.wait(30);
    expect(w.bot.joined, [_link]);
    expect(w.says('That worked'), findsOneWidget);
  });

  testApp('a link that only the app of the service can open', (t) async {
    final w = await _World.open(t);
    await w.look('https://example.com/only-app/x');
    expect(w.row('Look at this link'), findsNothing);
    expect(w.row('Open this link in'), findsOneWidget);
    expect(w.bot.sent, isEmpty);
  });

  testApp('a group: within the service, with who is missing', (t) async {
    final w = await _World.open(t);
    w.bot
      ..notAdded = ['15550113']
      ..onGroup = () {
        w.account.addChat(chat(w.chats.chat, name: 'Garden', isDirect: false));
        w.chats.add(
          ServiceChat(
            id: w.chats.chat,
            title: 'Garden',
            people: {_user('15550112'), _user('15550113')},
          ),
        );
      };
    await w.app.run(AppAction.newConversation);
    await w.tap(w.row('New group'));
    await w.tap(w.person('Max'));
    expect(w.says('A group stays within one service'), findsOneWidget);
    await w.tap(w.button('Continue'));
    // One is too few there.
    expect(w.says('at least 2 people'), findsOneWidget);
    expect(t.widget<AppButton>(w.button('Create group')).onPressed, isNull);
    await w.tap(find.bySemanticsLabel('Back').last);
    await w.tap(w.person('Mia').last);
    await w.tap(w.button('Continue'));
    await w.tap(w.button('Create group'));
    expect(w.says('Give the group a name'), findsOneWidget);
    expect(w.chats.rooms, 0);
    await w.type('Garden');
    await w.tap(w.button('Create group'));
    expect(w.chats.rooms, 1);
    expect(w.chats.invited, {_user('15550112'), _user('15550113')});
    expect(w.says('could not be added'), findsOneWidget);
    expect(w.person('Mia'), findsOneWidget);
    expect(w.person('Max'), findsNothing);
    await w.tap(w.button('To the group'));
    expect(w.opened, w.chats.chat);
  });

  testApp('nobody of the service where it makes no groups', (t) async {
    final w = await _World.open(t, canGroup: false);
    await w.app.run(AppAction.newConversation);
    await w.tap(w.row('New group'));
    expect(t.widget<AppPersonRow>(w.person('Max')).onPressed, isNull);
    await w.type('+15550111');
    expect(w.row('Look for'), findsNothing);
  });

  testApp('without a service nothing of it is there', (t) async {
    final w = await _World.open(t);
    w.account.services.shown = [];
    await w.look('+15550111');
    expect(find.byType(ServiceWishes), findsOneWidget);
    expect(w.row('Look for'), findsNothing);
  });

  for (final (name, size, scale, brightness) in [
    ('phone-light', const Size(390, 844), 1.0, Brightness.light),
    ('phone-dark', const Size(390, 844), 1.0, Brightness.dark),
    ('desktop-light', desktop, 1.0, Brightness.light),
    ('desktop-dark', desktop, 1.0, Brightness.dark),
    ('narrow-200', const Size(360, 740), 2.0, Brightness.light),
  ]) {
    testApp('every page in German, $name', (t) async {
      final w = await _World.open(
        t,
        accounts: _both,
        size: size,
        textScale: scale,
        brightness: brightness,
        locale: const Locale('de'),
      );
      Future<void> picture(String page) async {
        expect(t.takeException(), isNull, reason: page);
        if (drawsLetters) await w.app.picture('start-$page-$name');
      }

      await w.look('+15550111');
      await picture('1-field');
      await w.tap(w.row('suchen'));
      await picture('2-account');
      await w.tap(w.row('+15550100'));
      await picture('3-found');
      w.bot
        ..onStart = null
        ..losing.add('start-chat');
      await w.tap(w.person('Erika'));
      await w.wait(90);
      await picture('4-unsure');
      await w.tap(find.bySemanticsLabel('Zurück').last);
      await w.type(_link);
      await w.tap(w.row('Diesen Link'));
      await w.tap(w.row('+15550100'));
      await picture('5-link');
      await w.tap(find.bySemanticsLabel('Zurück').last);
      await w.type('');
      await w.tap(w.row('Neue Gruppe'));
      await w.tap(w.person('Max'));
      await picture('6-people');
      await w.tap(w.button('Weiter'));
      await w.tap(w.row('+15550100'));
      await picture('7-group');
      await w.tap(find.bySemanticsLabel('Zurück').last);
      await w.tap(w.person('Mia').last);
      await w.tap(w.button('Weiter'));
      await w.tap(w.row('+15550100'));
      await w.type('Garten');
      w.bot.notAdded = ['15550113'];
      await w.tap(w.button('Gruppe erstellen'));
      await w.wait(30);
      expect(w.person('Mia'), findsOneWidget);
      await picture('8-missing');
    });
    testApp('every end in German, $name', (t) async {
      final w = await _World.open(
        t,
        size: size,
        textScale: scale,
        brightness: brightness,
        locale: const Locale('de'),
      );
      Future<void> picture(String page) async {
        expect(t.takeException(), isNull, reason: page);
        if (drawsLetters) await w.app.picture('start-$page-$name');
      }

      await w.look('+15550190');
      await w.tap(w.row('suchen'));
      expect(w.says('niemand gefunden'), findsOneWidget);
      await picture('9-nobody');
      await w.tap(find.bySemanticsLabel('Zurück').last);
      await w.type(_link);
      await w.tap(w.row('Diesen Link'));
      await w.tap(w.button('Beitreten'));
      await w.wait(30);
      expect(w.says('Das hat geklappt'), findsOneWidget);
      await picture('10-later');
      await w.tap(find.bySemanticsLabel('Zurück').last);
      w.bot.losing.add('resolve-identifier');
      await w.type('+15550111');
      await w.tap(w.row('suchen'));
      await w.wait(90);
      expect(w.button('Erneut versuchen'), findsOneWidget);
      await picture('11-failed');
      // An answer that is late can still come.
      await w.wait(120);
    });
  }
}
