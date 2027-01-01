// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

final _bot = here('whatsappbot');
final _lena = here('whatsapp_4915550101');
final _ben = here('whatsapp_4915550102');

/// The user, at the service.
final _self = here('whatsapp_4915550100');
final _mallory = here('mallory');
const _abroad = '@whatsapp_4915550101:elsewhere.test';

/// What a bridge writes, or somebody who wants to be taken for one.
BridgeMark _mark({
  String? by,
  String? bot,
  String protocol = 'whatsapp',
  Object? type,
  Object? older,
  Object? account,
}) => BridgeMark.read(by ?? _bot, {
  'bridgebot': bot ?? _bot,
  'protocol': {'id': protocol, 'displayname': 'WhatsApp'},
  'com.beeper.room_type.v2': ?type,
  'com.beeper.room_type': ?older,
  if (account != null) 'channel': {'id': 'x', 'fi.mau.receiver': account},
})!;

void main() {
  late InventedServer server;
  late MemoryRecords records;
  late BridgeRegistry registry;
  late ConversationResolver resolver;

  Future<ConfirmedBridge> confirm(String name, ServiceId service) async {
    server.add(name);
    final book = ProfileBook.read(bundledProfiles());
    final one = await BridgeSearch(
      server,
      book,
      registry,
    ).typed(here(name), service);
    return registry.confirm(one!, accepted: one.warnings);
  }

  Future<void> open() async {
    registry = await BridgeRegistry.open(
      server,
      records,
      ProfileBook.read(bundledProfiles()),
    );
    resolver = ConversationResolver(registry);
  }

  late ConfirmedBridge bridge;
  setUp(() async {
    server = InventedServer();
    records = MemoryRecords();
    await open();
    bridge = await confirm('whatsappbot', whatsapp);
  });

  ResolvedRoom? resolve(
    List<BridgeMark> marks,
    Set<String>? others, {
    Set<String> former = const {},
    String? creator,
  }) => resolver.resolve(
    RoomFacts(marks: marks, others: others, former: former, creator: creator),
  );

  void expectEverybody(ResolvedRoom? room, {String? reason}) {
    expect(room?.isResolved ?? false, isFalse, reason: reason);
    expect(room?.hidden ?? const <String>{}, isEmpty, reason: reason);
    expect(room?.contact, isNull, reason: reason);
    expect(room?.isBotChat ?? false, isFalse, reason: reason);
  }

  void expectShown(
    ResolvedRoom room, {
    String? contact,
    Set<String> hidden = const {},
    Set<String>? people,
  }) {
    expect(room.contact, contact);
    expect(room.hidden, hidden);
    if (people != null) expect(room.people, people);
  }

  group('a program that does not say what kind a room is', () {
    const second = ServiceId('second');
    const bot = '@doorkeeper:example.test';
    const anna = '@second-15550111:example.test';
    const paul = '@second-15550112:example.test';

    BridgeMark mark({Object? type, String by = bot}) => BridgeMark.read(by, {
      'bridgebot': bot,
      'protocol': {'id': 'example.invalid/second', 'displayname': 'Second'},
      'com.beeper.room_type.v2': ?type,
    })!;

    late BridgeRegistry registry;

    Future<ResolvedRoom? Function(RoomFacts)> known(
      ProfileBook book, {
      String name = 'doorkeeper',
      ServiceId service = second,
    }) async {
      server.add(name);
      registry = await BridgeRegistry.open(server, MemoryRecords(), book);
      final one = await BridgeSearch(
        server,
        book,
        registry,
      ).typed(here(name), service);
      await registry.confirm(one!, accepted: one.warnings);
      return ConversationResolver(registry).resolve;
    }

    test('has its private chats by its profile', () async {
      final resolve = await known(testBook());
      final room = resolve(
        RoomFacts(marks: [mark()], others: {bot, anna}, former: const {bot}),
      )!;
      expectShown(room, contact: anna, hidden: {bot}, people: {anna});
      // The bot need not be there.
      expect(
        resolve(RoomFacts(marks: [mark()], others: {anna}))!.contact,
        anna,
      );
    });

    test('has no others', () async {
      final resolve = await known(testBook());
      for (final (what, room) in [
        ('two people', RoomFacts(marks: [mark()], others: {bot, anna, paul})),
        (
          'a group that others have left',
          RoomFacts(marks: [mark()], others: {bot, anna}, former: {paul}),
        ),
        (
          'one that says that it is another kind',
          RoomFacts(
            marks: [mark(type: 'default')],
            others: {bot, anna},
          ),
        ),
        (
          'a stranger',
          RoomFacts(marks: [mark()], others: {anna, '@eve:example.test'}),
        ),
        ('nobody', RoomFacts(marks: [mark()], others: {bot})),
        ('unknown people', RoomFacts(marks: [mark()], others: null)),
        ('no mark', const RoomFacts(marks: [], others: {bot, anna})),
        (
          'the mark of a stranger',
          RoomFacts(
            marks: [mark(by: '@eve:example.test')],
            others: {bot, anna},
          ),
        ),
      ]) {
        expect(resolve(room)?.contact, isNull, reason: what);
      }
    });

    test('has them only while the bridge is confirmed', () async {
      final resolve = await known(testBook());
      final room = RoomFacts(marks: [mark()], others: {bot, anna});
      expect(resolve(room)!.contact, anna);
      await registry.remove(registry.bridges.single.bridge.id);
      expect(resolve(room), isNull);
    });
  });

  group('a room of the confirmed bridge', () {
    test('is a private chat without its bot', () {
      final room = resolve([_mark(type: 'dm')], {_bot, _lena})!;
      expect(room.bridge, bridge);
      expectShown(room, contact: _lena, hidden: {_bot}, people: {_lena});
      expect(room.isBotChat, isFalse);
    });

    test('is a private chat also where a person has written the mark', () {
      // As Discord does, and there the bot need not be in the room.
      final room = resolve([_mark(by: _lena, type: 'dm')], {_lena})!;
      expectShown(room, contact: _lena, hidden: const {});
    });

    test('is a group with everybody but its bot', () {
      final room = resolve([_mark(type: 'default')], {_ben, _bot, _lena})!;
      expectShown(room, contact: null, hidden: {_bot});
      expect(room.people.toList(), [_lena, _ben], reason: 'a fixed order');
    });

    test('is a private chat by the older word only with one person', () {
      expect(resolve([_mark(older: 'dm')], {_bot, _lena})!.contact, _lena);
      final group = resolve([_mark(older: 'dm')], {_bot, _lena, _ben})!;
      expectShown(group, contact: null, hidden: {_bot});
    });

    test('is no private chat if it does not say so everywhere', () {
      for (final marks in [
        [_mark()],
        [_mark(type: 'group_dm')],
        // The newer word counts, whatever the older one says.
        [_mark(type: 'group_dm', older: 'dm')],
        [_mark(type: 7, older: 'dm')],
        [_mark(type: 'dm'), _mark(type: 'default')],
        [_mark(type: 'default'), _mark(type: 'dm')],
      ]) {
        final room = resolve(marks, {_bot, _lena})!;
        expectShown(room, contact: null, hidden: {_bot}, people: {_lena});
      }
    });

    test('shows everybody while somebody can be missing', () {
      final room = resolve([_mark(type: 'dm')], null)!;
      expect(room.bridge, bridge, reason: 'its bot reads along all the same');
      expectEverybody(room);
    });

    test('shows the bot if there is nobody else', () {
      expectEverybody(resolve([_mark(type: 'dm')], {_bot}));
      expectEverybody(resolve([_mark(type: 'dm')], {}));
    });
  });

  group('the user themself at the service', () {
    test('is shown until the bridge or the user has said who it is', () async {
      final marks = [_mark(type: 'dm')];
      final others = {_bot, _lena, _self};
      final before = resolve(marks, others)!;
      expectShown(
        before,
        contact: null,
        hidden: {_bot},
        people: {_self, _lena},
      );
      await registry.setOwn(bridge.id, _self, isOwn: true);
      final after = resolve(marks, others)!;
      expectShown(after, contact: _lena, hidden: {_bot, _self});
      // After a restart, and after confirming the bridge again.
      registry.close();
      await open();
      expect(resolve(marks, others)!.contact, _lena);
      bridge = await confirm('whatsappbot', whatsapp);
      expect(resolve(marks, others)!.contact, _lena);
      await registry.setOwn(bridge.id, _self, isOwn: false);
      expect(resolve(marks, others)!.contact, isNull);
    });

    test('is the other one in a chat with oneself', () async {
      await registry.setOwn(bridge.id, _self, isOwn: true);
      final room = resolve([_mark(type: 'dm')], {_bot, _self})!;
      expectShown(room, contact: _self, hidden: {_bot});
    });

    test('is nobody who does not belong to the bridge', () async {
      for (final user in [_mallory, _bot, alice, _abroad, 'nobody']) {
        await expectLater(
          registry.setOwn(bridge.id, user, isOwn: true),
          throwsA(isA<NotConfirmed>()),
          reason: user,
        );
      }
      expect(registry.ownOf(bridge), isEmpty);
      await expectLater(
        registry.setOwn(const BridgeId('other'), _self, isOwn: true),
        throwsA(isA<NotConfirmed>()),
      );
      // Not even if it stood in the records.
      final row = records.rows.values.single;
      records.rows[row.id] = StoredBridge(
        id: row.id,
        bot: row.bot,
        service: row.service,
        confirmedAt: row.confirmedAt,
        isForNewChats: row.isForNewChats,
        shown: row.shown.replaceFirst('{', '{"own":["$_mallory",7],'),
      );
      registry.close();
      await open();
      expect(registry.bridges.single.own, {_mallory});
      expect(registry.ownOf(registry.bridges.single.bridge), isEmpty);
      expectEverybody(resolve([_mark(type: 'dm')], {_bot, _lena, _mallory}));
    });

    test('is not known in endless numbers', () async {
      for (var i = 0; i < 50; i++) {
        await registry.setOwn(bridge.id, here('whatsapp_$i'), isOwn: true);
      }
      await expectLater(
        registry.setOwn(bridge.id, _self, isOwn: true),
        throwsA(isA<NotConfirmed>()),
      );
    });

    group('comes from the answer of the bridge', () {
      const login = LoginId('4915550100');
      BridgePerson person(String id, String? user) =>
          BridgePerson(id: id, name: BridgeText('Alice', max: 40), user: user);

      Future<Set<String>> learned(BridgePerson? answer) async {
        final connector = _Connector(bridge, _People(answer));
        await learnOwn(registry, connector, [login]);
        return registry.ownOf(bridge);
      }

      test('for the own account', () async {
        expect(await learned(person(login.value, _self)), {_self});
      });

      test('but not for anybody else', () async {
        expect(await learned(null), isEmpty);
        expect(await learned(person(login.value, null)), isEmpty);
        expect(await learned(person('4915550101', _lena)), isEmpty);
        expect(await learned(person(login.value, _mallory)), isEmpty);
        await learnOwn(registry, _Connector(bridge, null), [login]);
        expect(registry.ownOf(bridge), isEmpty);
      });
    });
  });

  group('the user themself, by the word of the bridge in a private chat', () {
    // An account of WhatsApp is a number, and the person is called otherwise.
    final own = here('whatsapp_lid-100');
    BridgeMark real({Object? type = 'dm', Object? account = '4915550100'}) =>
        _mark(type: type, older: 'dm', account: account);

    String? ownIn({
      List<BridgeMark>? marks,
      Set<String>? others,
      bool isWhole = true,
      Set<String> former = const {},
      String? creator,
      String? by,
      List<String>? users,
    }) {
      final told = resolver.ownIn(
        RoomFacts(
          marks: marks ?? [real()],
          others: isWhole ? others ?? {_bot, _lena, own} : null,
          former: former,
          creator: creator ?? _bot,
          service: ServiceMembers(by ?? _bot, users ?? [own, _bot]),
        ),
      );
      if (told != null) expect(told.$1, bridge);
      return told?.$2;
    }

    test('is the one before the bot', () {
      expect(ownIn(), own);
      expect(ownIn(former: {_ben}), own);
      // An assistant of the service that writes there comes behind the bot.
      expect(ownIn(users: [own, _bot, _ben]), own);
      expect(ownIn(users: [_bot, _ben], others: {_bot, _lena, _ben}), isNull);
    });

    test('is nobody if anything is missing or odd', () {
      for (final (what, told) in [
        ('written by a stranger', ownIn(by: _mallory)),
        ('written by a person of the bridge', ownIn(by: _lena)),
        ('written by the user', ownIn(by: alice)),
        ('the bot from elsewhere', ownIn(by: '@whatsappbot:elsewhere.test')),
        ('alone', ownIn(users: [own])),
        ('nobody', ownIn(users: [])),
        ('two before the bot', ownIn(users: [own, _ben, _bot])),
        ('a stranger', ownIn(users: [_mallory, _bot])),
        ('the bot itself', ownIn(users: [_bot, _bot])),
        ('from another server', ownIn(users: [_abroad, _bot])),
        ('not there', ownIn(others: {_bot, _lena})),
        ('gone', ownIn(others: {_bot, _lena}, former: {own})),
        ('beside a stranger', ownIn(others: {_bot, _lena, own, _mallory})),
        // Somebody with the same bridge has invited the user and has left.
        ('in the chat of somebody else', ownIn(former: {_mallory})),
        ('made by somebody else', ownIn(creator: _mallory)),
        ('not everybody is known', ownIn(isWhole: false)),
        ('no mark', ownIn(marks: [])),
        ('a group', ownIn(marks: [real(type: 'default')])),
        ('a group of two', ownIn(marks: [real(type: 'group_dm')])),
        ('only the older word', ownIn(marks: [real(type: null)])),
        ('no account', ownIn(marks: [real(account: null)])),
        ('an odd account', ownIn(marks: [real(account: 7)])),
        ('an endless account', ownIn(marks: [real(account: 'x' * 201)])),
        ('an empty account', ownIn(marks: [real(account: '')])),
        (
          'a mark of a person',
          ownIn(
            marks: [_mark(by: _lena, type: 'dm', account: '1')],
          ),
        ),
        (
          'one of two marks',
          ownIn(
            marks: [
              real(),
              real(type: 'default'),
            ],
          ),
        ),
      ]) {
        expect(told, isNull, reason: what);
      }
      expect(
        resolver.ownIn(
          RoomFacts(marks: [real()], others: {_bot, _lena, own}, creator: _bot),
        ),
        isNull,
      );
    });

    test('is not learned while the bridge has stopped', () {
      server.newsOf.add(BridgeNews([mark(_bot, 'signal')]));
      expect(ownIn(), isNull);
    });

    test('is kept, unless the user says no', () async {
      await registry.learnOwn(bridge.id, {own, _mallory, _bot});
      expect(registry.ownOf(bridge), {own});
      await registry.setOwn(bridge.id, own, isOwn: false);
      for (var i = 0; i < 2; i++) {
        await registry.learnOwn(bridge.id, {own});
        expect(registry.ownOf(bridge), isEmpty);
        registry.close();
        await open();
        bridge = registry.bridges.single.bridge;
      }
      // Confirming the bridge again does not make it forget that.
      bridge = await confirm('whatsappbot', whatsapp);
      await registry.learnOwn(bridge.id, {own});
      expect(registry.ownOf(bridge), isEmpty);
      await registry.setOwn(bridge.id, own, isOwn: true);
      expect(registry.ownOf(bridge), {own});
      await registry.setOwn(bridge.id, own, isOwn: false);
      await registry.setOwn(bridge.id, own, isOwn: true);
      expect(registry.ownOf(bridge), {own});
    });

    test('is told only once, and never in endless numbers', () async {
      var changes = 0;
      final all = registry.changes.listen((_) => changes++);
      await Future.wait([
        for (var i = 0; i < 3; i++) registry.learnOwn(bridge.id, {own}),
      ]);
      await registry.learnOwn(bridge.id, {own, _mallory});
      await registry.learnOwn(const BridgeId('other'), {own});
      await Future<void>.delayed(Duration.zero);
      expect(changes, 1);
      await registry.learnOwn(bridge.id, {
        for (var i = 0; i < 100; i++) here('whatsapp_$i'),
      });
      expect(registry.ownOf(bridge), hasLength(50));
      registry.close();
      await registry.learnOwn(bridge.id, {_self});
      await all.cancel();
    });
  });

  group('nobody is hidden', () {
    test('beside a stranger, whatever they are called', () {
      for (final stranger in [
        _mallory,
        _abroad,
        '@whatsappbot:elsewhere.test',
        here('signal_1'),
        here('xwhatsapp_1'),
        here('whatsapp_'),
        here('whatsappbot2'),
        'whatsapp_1',
        '',
      ]) {
        for (final others in [
          {_bot, _lena, stranger},
          {stranger, _lena},
          {_bot, stranger},
        ]) {
          final room = resolve([_mark(type: 'dm')], others);
          expectEverybody(room, reason: stranger);
          expect(room!.bridge, bridge);
        }
      }
    });

    test('by a mark of somebody else', () {
      for (final by in [_mallory, _abroad, alice, here('signal_1')]) {
        for (final bot in [_bot, by]) {
          final forged = _mark(by: by, bot: bot, type: 'dm');
          expect(resolve([forged], {_bot, _lena}), isNull, reason: by);
          // Nor does it change what the real one says.
          final real = _mark(type: 'default');
          for (final marks in [
            [forged, real],
            [real, forged],
          ]) {
            expect(resolve(marks, {_bot, _lena})!.contact, isNull);
          }
        }
      }
    });

    test('by the real bot for another service, or for another bot', () {
      expect(resolve([_mark(protocol: 'signal')], {_bot, _lena}), isNull);
      expect(resolve([_mark(bot: _mallory)], {_bot, _lena}), isNull);
    });

    test('where two bridges meet', () async {
      await confirm('signalbot', signal);
      final other = here('signalbot');
      final its = _mark(by: other, bot: other, protocol: 'signal', type: 'dm');
      final others = {_bot, _lena, other, here('signal_1')};
      expect(resolve([_mark(type: 'dm'), its], others), isNull);
      expectEverybody(resolve([_mark(type: 'dm')], others));
      expectEverybody(resolve([its], others));
      // One person of the other bridge is a stranger here.
      expectEverybody(resolve([_mark(type: 'dm')], {_bot, here('signal_1')}));
      expect(resolve([its], {other, here('signal_1')})!.isResolved, isTrue);
    });

    test('while the pattern for its people is unknown', () async {
      const unknown = ServiceId('unknown');
      final its = await confirm('strangebot', unknown);
      final bot = here('strangebot');
      final room = resolve(
        [_mark(by: bot, bot: bot, protocol: 'unknown', type: 'dm')],
        {bot, here('unknown_1')},
      );
      expect(room!.bridge, its);
      expectEverybody(room);
    });

    test('by a bridge that has stopped, or that is gone', () async {
      final marks = [_mark(type: 'dm')];
      final others = {_bot, _lena};
      expect(resolve(marks, others)!.isResolved, isTrue);
      server.newsOf.add(BridgeNews([mark(_bot, 'signal')]));
      expect(resolve(marks, others), isNull);
      expect(resolve([], {_bot}, creator: alice), isNull);
      final stop = registry.bridges.single.stop!;
      bridge = await registry.confirmAgain(bridge.id, seen: stop);
      expect(resolve(marks, others)!.isResolved, isTrue);
      await registry.remove(bridge.id);
      expect(resolve(marks, others), isNull);
      bridge = await confirm('whatsappbot', whatsapp);
      expect(resolve(marks, others)!.isResolved, isTrue);
      registry.close();
      expect(resolve(marks, others), isNull);
    });
  });

  group('the chat with the bot', () {
    test('is recognised if nobody else was ever there', () {
      for (final creator in [alice, _bot]) {
        final room = resolve([], {_bot}, creator: creator)!;
        expect((room.isBotChat, room.bridge), (true, bridge));
        expect(room.isResolved, isFalse);
        expect(room.hidden, isEmpty);
      }
    });

    test('is none where somebody else wrote, made it or is there', () {
      // Whoever invites the bot into a chat and leaves must not hide it.
      expect(resolve([], {_bot}, creator: alice, former: {_mallory}), isNull);
      expect(resolve([], {_bot}, creator: _mallory), isNull);
      expect(resolve([], {_bot}), isNull);
      expect(resolve([], {_bot, _mallory}, creator: alice), isNull);
      expect(resolve([], {_bot, _lena}, creator: alice), isNull);
      expect(resolve([], {_mallory}, creator: alice), isNull);
      expect(resolve([], {}, creator: alice), isNull);
      expect(resolve([], null, creator: alice), isNull);
      // A room that a bridge has made is one for people, if none is there yet.
      expectEverybody(resolve([_mark()], {_bot}, creator: _bot));
      final forged = _mark(by: _mallory);
      expect(resolve([forged], {_bot}, creator: alice), isNull);
    });
  });

  test('no mixture of forged and real parts hides a stranger', () {
    final random = Random(20261227);
    final users = [
      _bot,
      _lena,
      _ben,
      _self,
      _mallory,
      _abroad,
      here('signal_1'),
    ];
    T one<T>(List<T> all) => all[random.nextInt(all.length)];
    var resolved = 0;
    for (var i = 0; i < 20000; i++) {
      final others = {
        for (final user in users)
          if (random.nextBool()) user,
      };
      final marks = [
        for (var n = random.nextInt(5); n > 0; n--)
          _mark(
            by: one(users),
            bot: one(users),
            protocol: one(['whatsapp', 'signal', 'x']),
            type: one([null, 'dm', 'default', 1]),
            older: one([null, 'dm']),
          ),
      ];
      final room = resolve(marks, others, creator: _mallory);
      final counting = marks.where(
        (mark) =>
            {_bot, _lena, _ben, _self}.contains(mark.sender) &&
            mark.bot == _bot &&
            mark.protocol == 'whatsapp',
      );
      final isKnown = others.every({_bot, _lena, _ben, _self}.contains);
      if (counting.isEmpty || !isKnown) {
        expectEverybody(room, reason: '$others ${marks.length}');
      } else if (room!.isResolved) {
        resolved++;
        expect(room.hidden, everyElement(_bot));
        expect({...room.hidden, ...room.people}, others);
      }
      // The order says nothing.
      expect(
        resolve([...marks]..shuffle(random), {
          ...[...others]..shuffle(random),
        }),
        room,
      );
    }
    expect(resolved, greaterThan(50));
  });

  group('before everybody is known', () {
    ResolvedRoom? early(
      Set<String> known, {
      int? count = 2,
      List<BridgeMark>? marks,
      ServiceMembers? service,
    }) => resolver.resolve(
      RoomFacts(
        marks: marks ?? [_mark(type: 'dm')],
        others: null,
        known: known,
        count: count,
        service: service,
      ),
    );

    test('a private chat looks like one, and hides nobody', () {
      for (final known in [
        {_lena},
        {_lena, _bot},
      ]) {
        final room = early(known)!;
        expect(room.likely, _lena);
        expect(room.expected, {_bot, _lena});
        expectEverybody(room);
        expect(room.inFull.likely, isNull);
      }
    });

    test('a private chat without its bot looks like one', () {
      final marks = [_mark(by: _lena, type: 'dm')];
      expect(early({_lena}, count: 1, marks: marks)!.likely, _lena);
      expect(early({_lena, _bot}, marks: marks)!.likely, _lena);
    });

    test('the user at the service is expected by the word of the bot', () {
      final service = ServiceMembers(_bot, [_self, _bot]);
      for (final known in [
        {_lena},
        {_lena, _self},
      ]) {
        final room = early(known, count: 3, service: service)!;
        expect(room.likely, _lena);
        expect(room.expected, {_bot, _lena, _self});
      }
      for (final other in [
        ServiceMembers(_mallory, [_self, _bot]),
        ServiceMembers(_lena, [_self, _bot]),
        ServiceMembers(_bot, [_mallory, _bot]),
        ServiceMembers(_bot, [_bot, _self]),
      ]) {
        expect(early({_lena}, count: 3, service: other)!.likely, isNull);
      }
    });

    test('everybody is named if anything speaks against it', () {
      final against = <String, ResolvedRoom?>{
        'a second person': early({_lena, _ben}, count: 3),
        'a stranger': early({_lena, _mallory}, count: 3),
        'a stranger alone': early({_mallory}),
        'a stranger in the place of the bot': early({_lena, _mallory}),
        'somebody unknown in the place of the bot': early(
          {_lena},
          marks: [_mark(by: _lena, type: 'dm')],
        ),
        'somebody of another server': early({_abroad}),
        'one more is counted': early({_lena}, count: 3),
        'nobody is counted': early({_lena}, count: null),
        'nobody is known yet': early({}),
        'a group': early({_lena}, marks: [_mark(type: 'default')]),
        'no kind is said': early({_lena}, marks: [_mark()]),
        'two marks, one of a group': early(
          {_lena},
          marks: [
            _mark(type: 'dm'),
            _mark(by: _lena, type: 'default'),
          ],
        ),
      };
      against.forEach((what, room) {
        expect(room!.likely, isNull, reason: what);
        expectEverybody(room, reason: what);
      });
      for (final mark in [
        _mark(by: _mallory, type: 'dm'),
        _mark(by: _abroad, type: 'dm'),
        _mark(bot: _mallory, type: 'dm'),
      ]) {
        expect(early({_lena}, marks: [mark]), isNull);
      }
    });
  });
}

final class _People implements PeopleSearch {
  _People(this._answer);

  final BridgePerson? _answer;

  @override
  Future<BridgePerson?> resolve(LoginId login, String identifier) async =>
      _answer;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Connector implements BridgeConnector {
  _Connector(this.bridge, this.people);

  @override
  final ConfirmedBridge bridge;
  @override
  final PeopleSearch? people;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
