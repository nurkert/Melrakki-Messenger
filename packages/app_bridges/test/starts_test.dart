// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart' show Person;
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'support.dart';

const _one = LoginId('15550100');
const _two = LoginId('15550101');
const _link = 'https://example.com/join/garden';
const _erika = '@example_15550111:matrix.test';
const _max = '@example_15550112:matrix.test';
const _room = '!group:matrix.test';

final class _Chats implements BotChats {
  _Chats(this.bot);
  final InventedBot bot;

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
}

final class _Known implements ServiceChats {
  final all = <ServiceChat>[];
  // Closed with the test.
  // ignore: close_sinks
  final _changes = StreamController<void>.broadcast(sync: true);

  void add(ServiceChat chat) {
    all
      ..removeWhere((one) => one.id == chat.id)
      ..add(chat);
    _changes.add(null);
  }

  @override
  List<ServiceChat> of(ConfirmedBridge bridge) => [...all];
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Person person(String user, String said) => Person(user, said);
}

final class _Rooms implements GroupRooms, GroupRoom {
  _Rooms(this.bot);

  final InventedBot bot;
  final made = <(Set<String>, String?)>[];
  final ends = <String>[];
  late InventedBot room;

  @override
  Future<GroupRoom> makeGroupRoom(
    String _,
    Set<String> people, {
    required String? name,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  }) async {
    made.add((people, name));
    room = InventedBot(accounts: bot.accounts)
      ..groupFault = bot.groupFault
      ..notAdded = bot.notAdded
      ..onGroup = bot.onGroup
      ..losing.addAll(bot.losing);
    return this;
  }

  @override
  String get chat => _room;
  @override
  BotRoom get talk => room;
  @override
  void keep() => ends.add('kept');
  @override
  void leaveOpen() => ends.add('open');
  @override
  Future<void> giveUp() async => ends.add('left');
}

/// A way that hands on whatever it is told, as an API could.
final class _Careless implements BridgeConnector, PeopleSearch, GroupCreation {
  var made = 0;

  @override
  PeopleSearch? get people => this;
  @override
  GroupCreation? get groups => this;
  @override
  GroupNeeds get needs => const GroupNeeds();
  @override
  Future<BridgePerson?> resolve(LoginId login, String identifier) async =>
      BridgePerson(
        id: '1',
        name: BridgeText('Admin'),
        user: '@admin:matrix.test',
      );
  @override
  Future<List<BridgePerson>> search(LoginId login, String query) async => [
    (await resolve(login, query))!,
  ];
  @override
  Future<CreatedGroup> create(
    LoginId login,
    List<String> people, {
    String? name,
  }) async {
    made++;
    return const CreatedGroup(_room);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _World {
  _World(this.async, Map<String, String> accounts)
    : bot = InventedBot(accounts: accounts) {
    unawaited(() async {
      final (made, confirmed) = await confirmedForTest(
        bot: InventedBot.bot,
        book: book,
      );
      registry = made;
      bridge = confirmed;
    }());
    async.flushMicrotasks();
  }

  static final book = testBook();
  final FakeAsync async;
  final InventedBot bot;
  late final BridgeRegistry registry;
  late final ConfirmedBridge bridge;
  final chats = _Known();
  late final rooms = _Rooms(bot);
  late final connections = OpenConnections(
    registry: () => registry,
    profiles: () async => book,
    chats: _Chats(bot),
    looksLikeOwnKey: (_) => false,
    places: chats,
    groups: rooms,
    now: () => bot.time,
  );
  BridgeStarts get starts => connections[bridge.id]!.starts!;

  Object? result(Future<Object?> work, [int seconds = 240]) {
    Object? result = 'nothing';
    work
        .then<void>(
          (value) => result = value,
          onError: (Object e) => result = e is BridgeFailure ? e.reason : e,
        )
        .ignore();
    async.elapse(Duration(seconds: seconds));
    return result;
  }

  List<FoundThere> find(String typed) =>
      result(starts.find(_one, starts.wishesFor(typed).first))!
          as List<FoundThere>;

  /// What the bridge does in the account when it starts a chat.
  void bringsChats({String? contact, String? login}) => bot.onStart = (id) {
    chats.add(
      ServiceChat(
        id: '!chat:matrix.test',
        contact: contact ?? '@example_$id:matrix.test',
        people: {contact ?? '@example_$id:matrix.test'},
        login: login ?? _one.value,
      ),
    );
  };

  void bringsGroup({Set<String> people = const {_erika, _max}}) =>
      bot.onGroup = () =>
          chats.add(ServiceChat(id: _room, people: people, title: 'Garden'));
}

void _test(
  String name,
  void Function(_World world) body, {
  Map<String, String> accounts = const {'15550100': 'CONNECTED'},
}) => test(name, () {
  fakeAsync((async) {
    final world = _World(async, accounts);
    body(world);
    unawaited(world.connections.close());
    async.elapse(const Duration(minutes: 20));
  });
});

BridgePerson _person(String user) => BridgePerson(
  id: user.substring('@example_'.length, user.indexOf(':')),
  name: BridgeText('x'),
  user: user,
);

void main() {
  group('what is offered', () {
    final book = testBook();
    List<(StartKind, String)> wishes(String profile, String typed) {
      late BridgeStarts starts;
      final known = book.profiles.firstWhere(
        (one) => one.service?.value == profile,
      );
      fakeAsync((async) {
        unawaited(() async {
          final (registry, bridge) = await confirmedForTest(
            bot: '@${known.signs.bots.first}:matrix.test',
            service: known.service!,
            book: book,
          );
          starts = BridgeStarts(
            registry: () => registry,
            bridge: () => bridge,
            way: () async => null,
            chats: _Known(),
            makesGroups: true,
            hasOneAccount: () => true,
          );
        }());
        async.flushMicrotasks();
      });
      return [
        for (final wish in starts.wishesFor(typed)) (wish.kind, wish.text),
      ];
    }

    const person = StartKind.person;
    for (final (profile, typed, expected)
        in <(String, String, List<(StartKind, String)>)>[
          ('whatsapp', '+49 0171 1234567', []),
          ('whatsapp', '0171 1234567', []),
          ('whatsapp', '+1 (555) 010-0111', [(person, '+15550100111')]),
          ('whatsapp', '001 555 010 0111', [(person, '+15550100111')]),
          ('instagram', '+1 555 010 0111', []),
          ('discord', '+1 555 010 0111', []),
          ('whatsapp', 'Erika', [(StartKind.search, 'Erika')]),
          ('signal', 'Erika', []),
          ('signal', 'erika.01', [(person, 'erika.01')]),
          ('telegram', '@erika', [(person, '@erika')]),
          ('telegram', 'Erika M', [(StartKind.search, 'Erika M')]),
          ('discord', 'Erika', []),
          (
            'whatsapp',
            'https://chat.whatsapp.com/abc',
            [(StartKind.link, 'https://chat.whatsapp.com/abc')],
          ),
          (
            'telegram',
            'https://t.me/+abcdefgh',
            [(StartKind.link, 'https://t.me/+abcdefgh')],
          ),
          (
            'telegram',
            'https://t.me/erika',
            [
              (person, 'https://t.me/erika'),
              (StartKind.link, 'https://t.me/erika'),
            ],
          ),
          (
            'signal',
            'https://signal.group/#abc',
            [(StartKind.elsewhere, 'https://signal.group/#abc')],
          ),
          ('signal', 'https://user@signal.group/#abc', []),
          ('signal', 'https://signal.group/../x', []),
          (
            'discord',
            'https://discord.gg/abc-1',
            [(StartKind.elsewhere, 'https://discord.gg/abc-1')],
          ),
          ('discord', 'https://discord.com/invite/../login', []),
          // What the bridge itself would not read as a link or a name.
          ('telegram', 'https://t.me/+abc', []),
          ('telegram', 'https://t.me/erika/12', []),
          ('telegram', '@eri', []),
          ('telegram', '@erika_', []),
          ('telegram', 'channel-12345', [(StartKind.search, 'channel-12345')]),
          (
            'telegram',
            't.me/joinchat/abcdefgh',
            [(StartKind.link, 't.me/joinchat/abcdefgh')],
          ),
          ('telegram', 'https://example.org/erika', []),
          ('whatsapp', 'https://chat.whatsapp.com/a\n!wa logout', []),
          ('whatsapp', 'https://chat.whatsapp.com.example.org/abc', []),
          ('whatsapp', 'Erika\n!wa logout', []),
          ('whatsapp', '', []),
        ]) {
      test('at $profile for "${typed.replaceAll('\n', r'\n')}"', () {
        expect(wishes(profile, typed), expected);
      });
    }
  });

  _test('a chat by number: only the bridge\'s own people, then the chat', (w) {
    w.bringsChats();
    expect(w.bot.sent, isEmpty, reason: 'nobody is asked before');
    final found = w.find('+15550111');
    expect(found.single.shown!.id, _erika);
    final result = w.result(w.starts.startChat(_one, found.single.person));
    expect((result! as StartedChat).chat, '!chat:matrix.test');
    expect(w.bot.started, ['15550111']);
    // The second time nobody is asked.
    final again = w.result(w.starts.startChat(_one, found.single.person));
    expect(again, isA<StartedChat>());
    expect(w.bot.started, hasLength(1));
  });

  _test('nobody there, and somebody whom the bridge has not made', (w) {
    expect(w.find('+15550190'), isEmpty);
    w.bot.personOf = (_) => '@admin:matrix.test';
    final one = w.find('+15550111').single;
    expect(one.shown, isNull);
    expect(one.person.user, isNull);
    expect(
      w.result(
        w.starts.startChat(
          _one,
          BridgePerson(
            id: '1',
            name: BridgeText('x'),
            user: '@example_1:other.test',
          ),
        ),
      ),
      FailReason.wrongInput,
    );
    expect(w.bot.started, isEmpty);
  });

  _test('exactly the one who was asked for', (w) {
    final wish = w.starts.wishOf(_erika)!;
    expect(wish.text, '15550111');
    expect(w.result(w.starts.find(_one, wish)), hasLength(1));
    w.bot.personOf = (_) => _max;
    expect(w.result(w.starts.find(_one, wish)), isEmpty);
    expect(w.starts.wishOf('@erika:matrix.test'), isNull);
  });

  _test('a chat that the bridge names and that is with somebody else', (w) {
    w.bringsChats(contact: _max);
    final result = w.result(w.starts.startChat(_one, _person(_erika)));
    expect(result, isA<StartedLater>());
  });

  _test('a lost answer is looked for, and nothing is sent again', (w) {
    w.bot.losing.add('start-chat');
    w.bringsChats();
    expect(
      w.result(w.starts.startChat(_one, _person(_erika))),
      isA<StartedChat>(),
    );
    w.chats.all.clear();
    w.bot
      ..losing.add('start-chat')
      ..onStart = null;
    expect(
      w.result(w.starts.startChat(_one, _person(_erika))),
      isA<StartUnsure>(),
    );
    expect(
      w.result(w.starts.startChat(_one, _person(_erika))),
      isA<StartUnsure>(),
    );
    expect(w.bot.started, hasLength(2));
    w.bringsChats();
    expect(
      w.result(w.starts.startChat(_one, _person(_erika), again: true)),
      isA<StartedChat>(),
    );
    expect(w.bot.started, hasLength(3));
  });

  _test('two taps are one', (w) {
    w.bringsChats();
    unawaited(w.starts.startChat(_one, _person(_erika)));
    w.result(w.starts.startChat(_one, _person(_erika)));
    expect(w.bot.started, hasLength(1));
  });

  _test('of two accounts the chosen one', (w) {
    w.chats.add(
      const ServiceChat(
        id: '!old:matrix.test',
        contact: _erika,
        people: {_erika},
        login: '15550101',
      ),
    );
    w.bringsChats();
    final own = w.result(w.starts.startChat(_two, _person(_erika)));
    expect((own! as StartedChat).chat, '!old:matrix.test');
    expect(w.bot.started, isEmpty);
    final other = w.result(w.starts.startChat(_one, _person(_erika)));
    expect((other! as StartedChat).chat, '!chat:matrix.test');
    expect(w.bot.sent, contains('start-chat 15550100 15550111'));
  }, accounts: {'15550100': 'CONNECTED', '15550101': 'CONNECTED'});

  _test('a chat of nobody knows which account is not opened for another', (w) {
    w.chats.add(
      const ServiceChat(
        id: '!old:matrix.test',
        contact: _erika,
        people: {_erika},
      ),
    );
    w.bot.losing.add('start-chat');
    expect(w.starts.chatWith(_erika, login: _one), isNull);
    expect(
      w.result(w.starts.startChat(_one, _person(_erika))),
      isA<StartUnsure>(),
    );
    w.chats.add(
      const ServiceChat(
        id: '!new:matrix.test',
        contact: _erika,
        people: {_erika},
      ),
    );
    final late = w.result(w.starts.startChat(_one, _person(_erika)));
    expect((late! as StartedChat).chat, '!new:matrix.test');
    expect(w.bot.started, hasLength(1));
  }, accounts: {'15550100': 'CONNECTED', '15550101': 'BAD_CREDENTIALS'});

  _test('with a single account the chat that is there is enough', (w) {
    w.chats.add(
      const ServiceChat(
        id: '!old:matrix.test',
        contact: _erika,
        people: {_erika},
      ),
    );
    w.find('+15550111');
    final result = w.result(w.starts.startChat(_one, _person(_erika)));
    expect((result! as StartedChat).chat, '!old:matrix.test');
    expect(w.bot.started, isEmpty);
  });

  test('only an address of the web goes to the system', () {
    expect('${webLink('t.me/+abc')}', 'https://t.me/+abc');
    expect('${webLink('https://t.me/a')}', 'https://t.me/a');
    for (final odd in [
      'tg://join?invite=a',
      'http://t.me/a',
      'https://a@t.me/b',
      'file:///etc/x',
      'https://',
      '',
    ]) {
      expect(webLink(odd), isNull, reason: odd);
    }
  });

  _test('by link, with a lost answer and a chat that only came by chance', (w) {
    w.bot.onJoin = () => w.chats.add(
      const ServiceChat(id: '!x:matrix.test', people: {_erika}, title: 'Other'),
    );
    expect(w.result(w.starts.join(_one, _link)), isA<StartedLater>());
    w.bot
      ..losing.add('join')
      ..onJoin = null;
    expect(w.result(w.starts.join(_one, _link)), isA<StartUnsure>());
    expect(w.result(w.starts.join(_one, _link)), isA<StartUnsure>());
    expect(w.bot.joined, hasLength(2));
    w.bot.onJoin = () => w.chats.add(
      const ServiceChat(
        id: '!y:matrix.test',
        people: {_erika},
        title: 'Example Group',
      ),
    );
    final result = w.result(w.starts.join(_one, _link, again: true));
    expect((result! as StartedChat).chat, '!y:matrix.test');
    expect(
      w.result(w.starts.join(_one, 'https://example.org/join/x')),
      FailReason.wrongInput,
    );
  });

  group('a group', () {
    _test('in a room of its own, with who is missing', (w) {
      w.bot.notAdded = ['15550112'];
      w.bringsGroup();
      final result = w.result(
        w.starts.createGroup(_one, {_erika, _max}, name: ' Garden '),
      );
      expect((result! as StartedChat).chat, _room);
      expect((result as StartedChat).notAdded, {_max});
      expect(w.rooms.made.single.$2, 'Garden');
      expect(w.rooms.room.sent, ['create-group 15550100']);
      expect(w.bot.sent, isNot(contains(startsWith('create-group'))));
      expect(w.rooms.ends, ['kept']);
    });

    _test('refused: the room goes', (w) {
      w.bot.groupFault = 'Failed to create group: not allowed';
      expect(
        w.result(w.starts.createGroup(_one, {_erika, _max}, name: 'Garden')),
        isA<FailReason>(),
      );
      expect(w.rooms.ends, ['left']);
    });

    _test('too few, a stranger or a wrong name: no room is made', (w) {
      for (final (people, name) in [
        ({_erika}, 'Garden'),
        ({_erika, '@max:matrix.test'}, 'Garden'),
        ({_erika, '@example_1:other.test'}, 'Garden'),
        ({_erika, _max}, ''),
        ({_erika, _max}, 'ä' * 16),
      ]) {
        expect(
          w.result(w.starts.createGroup(_one, people, name: name)),
          FailReason.wrongInput,
        );
      }
      expect(w.rooms.made, isEmpty);
    });

    _test('a lost answer never makes a second one by itself', (w) {
      w.bot.losing.add('create-group');
      StartResult make({bool again = false}) =>
          w.result(
                w.starts.createGroup(
                  _one,
                  {_erika, _max},
                  name: 'Garden',
                  again: again,
                ),
              )!
              as StartResult;
      expect(make(), isA<StartUnsure>());
      expect(w.rooms.ends, ['open']);
      expect(make(), isA<StartUnsure>());
      expect(w.rooms.made, hasLength(1));
      // It was made after all.
      w.chats.add(
        const ServiceChat(id: _room, people: {_erika}, title: 'Garden'),
      );
      final late = make() as StartedChat;
      expect(late.notAdded, {_max});
      expect(w.rooms.made, hasLength(1));
    });

    _test('one that is there since before a restart is no second one', (w) {
      w.chats.add(
        const ServiceChat(id: _room, people: {_erika, _max}, title: 'Garden'),
      );
      Object? make({bool again = false}) => w.result(
        w.starts.createGroup(
          _one,
          {_erika, _max},
          name: 'Garden',
          again: again,
        ),
      );
      expect((make()! as StartedChat).chat, _room);
      expect(w.rooms.made, isEmpty);
      make(again: true);
      expect(w.rooms.made, hasLength(1));
    });

    _test('made, but its chat does not come', (w) {
      Object? make() =>
          w.result(w.starts.createGroup(_one, {_erika, _max}, name: 'Garden'));
      expect(make(), isA<StartedLater>());
      expect(make(), isA<StartedLater>());
      expect(w.rooms.made, hasLength(1));
    });
  });

  _test('nothing leaves once the user has taken the yes back', (w) {
    w.find('+15550111');
    final sent = w.bot.sent.length;
    final starts = w.starts;
    w.result(w.registry.remove(w.bridge.id));
    expect(starts.wishesFor('+15550111'), isEmpty);
    expect(starts.isPerson(_erika), isFalse);
    expect(
      w.result(starts.startChat(_one, _person(_erika))),
      isA<FailReason>(),
    );
    expect(w.bot.sent, hasLength(sent));
  });

  _test('whatever the way says, only people of this bridge count', (w) {
    final way = _Careless();
    final starts = BridgeStarts(
      registry: () => w.registry,
      bridge: () => w.bridge,
      way: () async => way,
      chats: w.chats,
      makesGroups: true,
      hasOneAccount: () => true,
    );
    final one =
        w.result(
              starts.find(_one, const StartWish(StartKind.person, '+15550111')),
            )!
            as List<FoundThere>;
    expect((one.single.shown, one.single.person.user), (null, null));
    expect(
      w.result(starts.find(_one, const StartWish(StartKind.search, 'Admin'))),
      isEmpty,
    );
    expect(
      w.result(starts.createGroup(_one, {'@admin:matrix.test'}, name: 'x')),
      FailReason.wrongInput,
    );
    expect(way.made, 0);
  });

  test('a profile sends nobody to anything but a page of the web', () {
    fakeAsync((async) {
      final book = ProfileBook.read(
        {'mautrix-bridgev2.json': fileText('profiles/mautrix-bridgev2.json')},
        added: {
          'odd.json':
              '{"schema": 1, "id": "odd", "extends": "mautrix-bridgev2", '
              '"service": {"id": "odd", "name": "Odd"}, '
              '"elsewhere": "https://odd\\\\.test/.+|tel://.+"}',
        },
      );
      List<StartWish>? tel, web;
      unawaited(() async {
        final (registry, bridge) = await confirmedForTest(
          service: const ServiceId('odd'),
          book: book,
        );
        final starts = BridgeStarts(
          registry: () => registry,
          bridge: () => bridge,
          way: () async => null,
          chats: _Known(),
          makesGroups: false,
          hasOneAccount: () => true,
        );
        tel = starts.wishesFor('tel://15550100');
        web = starts.wishesFor('https://odd.test/x');
      }());
      async.flushMicrotasks();
      expect(web!.single.kind, StartKind.elsewhere);
      expect(tel, isEmpty);
    });
  });

  test('in the room of a group nothing else runs', () {
    fakeAsync((async) {
      final talk = BotTalk(
        profile: testBook()['example']!,
        room: InventedBot(),
        bot: InventedBot.bot,
        holds: () => true,
        looksLikeOwnKey: (_) => false,
        isNewRoom: true,
      );
      Object? problem;
      talk.run('search', {'account': '1', 'query': 'x'}).onError((e, _) {
        problem = e;
        return NoteReply(BridgeText(''));
      }).ignore();
      async.elapse(const Duration(seconds: 1));
      expect(problem, isA<BridgeFailure>());
      expect(
        () => talk.signIn(const SignInMethod(id: 'x', kind: SignInKind.other)),
        throwsA(isA<BridgeFailure>()),
      );
      unawaited(talk.close());
      async.flushMicrotasks();
    });
  });
}
