// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show StoredBridge;
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/bot_logins.dart' show BotLogins;
import 'package:flutter_test/flutter_test.dart';

import 'support/bridge_book.dart';
import 'support/bridged_world.dart';
import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const _dm = '!dm:example.test';
const _group = '!group:example.test';
const _talk = '!talk:example.test';
const _signal = '@signalbot:example.test';

/// The one question about bridges, what their bots say about accounts, and the
/// chats they bring, against a server that is told what to say.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;
  late Map<String, String> keys;

  Future<void> open({
    DeviceProfile profile = const PersonalProfile(),
    Set<String>? chosenChats,
  }) async => account = await storage.openAccount(
    httpClient: server,
    loadProfiles: loadBook,
    profile: profile,
    chosenChats: chosenChats,
  );

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    keys = {};
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    server.overrides['/register/available'] = (_) =>
        (403, {'errcode': 'M_FORBIDDEN'});
    server.overrides['/keys/query'] = (call) => (
      200,
      {
        'device_keys': {
          for (final user in (call.body['device_keys']! as Map).keys)
            user: <String, Object?>{},
        },
        'master_keys': {
          for (final MapEntry(key: user, value: key) in keys.entries)
            if ((call.body['device_keys']! as Map).containsKey(user))
              user: {
                'user_id': user,
                'usage': ['master'],
                'keys': {'ed25519:$key': key},
              },
        },
      },
    );
    world = BridgedWorld(server);
    await open();
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Future<ServicesNow> services(bool Function(ServicesNow now) test) =>
      until(account.services.changes, () => account.services.now, test);

  /// Signs in with [rooms] and looks who is there, as the list does.
  Future<List<FoundService>> start(
    Map<String, Map<String, Object?>> rooms,
  ) async {
    server.push({
      'rooms': {'join': rooms},
    });
    await account.signInTo(server);
    await services((now) => now.unanswered.isNotEmpty);
    await account.services.look();
    return account.services.now.found!;
  }

  Map<String, Object?> talk({
    List<Map<String, Object?>> timeline = const [],
    String of = bot,
    String id = _talk,
  }) => world.room(id, others: [of], marks: [], name: null, timeline: timeline);

  /// Lets everything come to rest that a sync has begun.
  Future<void> settle() async {
    final done = '!done${server.calls.length}:example.test';
    world.push({
      done: world.room(done, others: [ben], marks: []),
    });
    await account.looks(done, (_) => true);
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }

  /// What went to the server that could be seen by anybody else.
  Iterable<String> written() => [
    for (final call in server.calls)
      if (call.method != 'GET' &&
          !call.path.endsWith('/filter') &&
          !call.path.startsWith('/keys/') &&
          !call.path.startsWith('/login') &&
          !call.path.startsWith('/user/'))
        '${call.method} ${call.path}',
  ];

  group('the question', () {
    test('comes from the chats alone, and nobody hears of it', () async {
      final found = await start({
        _dm: world.room(_dm),
        _group: world.room(
          _group,
          marks: [markBy(_signal, names: _signal, protocol: 'signal')],
          others: [_signal, '@signal_1:example.test'],
        ),
        // Somebody names the bot, or one of another server.
        '!x:example.test': world.room(
          '!x:example.test',
          others: [mallory],
          marks: [
            markBy(mallory, names: '@telegrambot:example.test'),
            markBy(
              '@whatsappbot:elsewhere.test',
              names: '@whatsappbot:elsewhere.test',
              key: 'far',
            ),
          ],
        ),
      });
      expect(account.services.now.unanswered, {bot, _signal});
      expect(found.map((one) => one.bot), unorderedEquals([bot, _signal]));
      expect(found.every((one) => one.isSure), isTrue);
      expect(account.chat(_dm)!.isDirect, isFalse, reason: 'nobody said yes');
      expect(written(), isEmpty);
    });

    test('one yes for each makes the chats native, also later on', () async {
      final found = await start({
        _dm: world.room(_dm),
        _group: world.room(
          _group,
          others: [bot, lena, ben],
          marks: [markBy(bot, type: 'default')],
          name: null,
        ),
        _talk: talk(),
      });
      expect(await account.services.show(found.single), isNull);
      expect((await account.looks(_dm, (c) => c.isDirect)).people, ['Lena']);
      await account.looks(_group, (c) => c.bridge?.people.length == 2);
      expect(account.chat(_talk), isNull, reason: 'only the bot is there');
      expect(account.botChat(_talk), isNotNull);
      final now = account.services.now;
      expect(now.unanswered, isEmpty);
      expect(now.found, isEmpty);
      expect((now.shown.single.name, now.shown.single.bot), ('WhatsApp', bot));
      expect(written(), isEmpty, reason: 'not even now');

      await account.close();
      server.isOnline = false;
      await open();
      expect(account.chat(_dm)!.isDirect, isTrue);
      expect(account.services.now.shown.single.bot, bot);
      expect(account.services.now.unanswered, isEmpty);
    });

    test('six bridges at once, by the profiles of the app', () async {
      await account.close();
      final book = appBook();
      account = await storage.openAccount(
        httpClient: server,
        loadProfiles: () async => book,
      );
      final rooms = <String, Map<String, Object?>>{};
      for (final (service, bot, protocol) in [
        ('whatsapp', 'whatsappbot', 'whatsapp'),
        ('signal', 'signalbot', 'signal'),
        ('telegram', 'telegrambot', 'telegram'),
        ('instagram', 'instagrambot', 'instagram'),
        ('discord', 'discordbot', 'discordgo'),
        ('linkedin', 'linkedinbot', 'linkedin'),
      ]) {
        final id = '@$bot:example.test';
        for (final (kind, people) in [
          ('dm', ['1']),
          ('default', ['1', '2']),
        ]) {
          final room = '!$service-$kind:example.test';
          rooms[room] = world.room(
            room,
            others: [
              id,
              for (final one in people) '@${service}_$one:example.test',
            ],
            marks: [markBy(id, names: id, protocol: protocol, type: kind)],
            creator: id,
          );
        }
      }
      final found = await start(rooms);
      expect(found, hasLength(6));
      // What the app could connect and nobody has seen there.
      expect(account.services.now.missing, ['Messenger']);
      for (final one in found) {
        expect(one.doubts, isEmpty, reason: one.name);
        expect(await account.services.show(one), isNull, reason: one.name);
      }
      expect(account.services.now.missing, ['Messenger']);
      for (final one in account.services.now.shown) {
        expect(one.hasAccounts, isTrue, reason: one.name);
        expect(one.canSignIn, isTrue, reason: one.name);
      }
      for (final id in rooms.keys) {
        final isPrivate = id.contains('-dm');
        final chat = await account.looks(
          id,
          (chat) => chat.bridge?.people.length == (isPrivate ? 1 : 2),
        );
        expect(chat.isDirect, isPrivate, reason: id);
      }
      expect(written(), isEmpty);
    });

    test('one with a yes from another device is asked about once, in the same '
        'question', () async {
      server.push({
        'rooms': {
          'join': {
            _dm: world.room(_dm, others: [bot]),
          },
        },
      });
      await account.signInTo(server);
      await services((now) => now.unanswered.isNotEmpty);
      await account.bridges.writeBridges([
        StoredBridge(
          id: 'elsewhere',
          bot: bot,
          service: 'whatsapp',
          confirmedAt: DateTime.utc(2026),
          isForNewChats: true,
          shown: '{"name":"WhatsApp","profile":"mautrix-whatsapp"}',
          stop: '{"isNew":true}',
        ),
      ]);
      await account.services.look();
      final now = await services((now) => !now.isLooking);
      expect((now.found!.single.bot, now.shown.length), (bot, 0));
      expect(now.unanswered, {bot});
      expect(await account.services.show(now.found!.single), isNull);
      final after = account.services.now;
      expect((after.found!.length, after.unanswered.length), (0, 0));
      expect(
        (after.shown.single.id, after.shown.single.stop),
        ('elsewhere', null),
      );
    });

    test('is taken back as easily, and can be answered again', () async {
      final found = await start({_dm: world.room(_dm), _talk: talk()});
      await account.services.show(found.single);
      await account.looks(_dm, (chat) => chat.isDirect);
      final shown = account.services.now.shown.single;
      expect(await account.services.stopShowing(shown.id), isNull);
      final chat = await account.looks(_dm, (chat) => !chat.isDirect);
      expect(chat.bridge, isNull);
      await account.looks(_talk, (_) => true);
      expect(account.services.now.shown, isEmpty);
      expect(account.services.now.unanswered, {bot});
      final again = account.services.now.found!.single;
      expect(await account.services.show(again), isNull);
      await account.looks(_dm, (chat) => chat.isDirect);
    });

    test('a yes counts only for what was shown', () async {
      final found = await start({_dm: world.room(_dm)});
      final seen = found.single;
      // Meanwhile the server says that it is an account like any other.
      server.overrides['/register/available'] = (_) =>
          (400, {'errcode': 'M_USER_IN_USE'});
      await account.services.look();
      expect(account.services.now.found!.single.doubts, {
        ServiceDoubt.ordinaryAccount,
      });
      expect(await account.services.show(seen), ServiceProblem.changed);
      expect(account.services.now.shown, isEmpty);
      // With that in sight it is a choice of its own.
      final now = account.services.now.found!.single;
      expect(await account.services.show(now), isNull);
      expect(account.services.now.shown.single.bot, bot);
      expect(await account.services.show(now), ServiceProblem.changed);
    });

    test('nor for a service of which there are two by now', () async {
      final seen = (await start({_dm: world.room(_dm)})).single;
      expect(seen.isSure, isTrue);
      const second = '@wa:example.test';
      world.push({
        _group: world.room(
          _group,
          others: [second],
          marks: [markBy(second, names: second)],
        ),
      });
      await services((now) => now.unanswered.length == 2);
      await account.services.look();
      expect(account.services.now.found!.every((one) => !one.isSure), isTrue);
      expect(await account.services.show(seen), ServiceProblem.changed);
      expect(account.services.now.shown, isEmpty);
    });

    test('nobody is hidden beside a stranger, whatever was said', () async {
      final found = await start({
        _dm: world.room(_dm, others: [bot, lena, mallory]),
        '!b:example.test': world.room('!b:example.test'),
      });
      await account.services.show(found.single);
      await account.looks('!b:example.test', (chat) => chat.isDirect);
      final chat = account.chat(_dm)!;
      expect(chat.isDirect, isFalse);
      expect(chat.bridge!.hidden, isEmpty);
    });

    test('a bridge that begins later is noticed', () async {
      server.push({
        'rooms': {
          'join': {_dm: world.room(_dm, marks: [])},
        },
      });
      await account.signInTo(server);
      await settle();
      expect(account.services.now.unanswered, isEmpty);
      world.push({_group: world.room(_group)});
      final now = await services((now) => now.unanswered.isNotEmpty);
      expect(now.unanswered, {bot});
      expect(now.found, isNull, reason: 'nobody has asked');
    });

    test('without the profiles there is nothing to ask', () async {
      server.push({
        'rooms': {
          'join': {_dm: world.room(_dm)},
        },
      });
      await account.close();
      account = await storage.openAccount(httpClient: server);
      await account.signInTo(server);
      await services((now) => now.unanswered.isNotEmpty);
      await account.services.look();
      expect(account.services.now.found, isEmpty);
    });
  });

  group('a connection that has made no chat', () {
    const whatsapp = '@whatsappbot:example.test';
    Iterable<String> asked(String path) => [
      for (final call in server.calls)
        if (Uri.decodeComponent(call.path) case final it when it.contains(path))
          it,
    ];

    /// Only [there] have a profile.
    void people(Set<String> there) => server.overrides['/profile/'] = (call) {
      final path = Uri.decodeComponent(call.path);
      return there.any(path.contains)
          ? (200, <String, Object?>{})
          : (404, {'errcode': 'M_NOT_FOUND'});
    };

    test('is found by its name, only when the user wants it', () async {
      people({whatsapp});
      server.overrides['/register/available'] = (_) =>
          (400, {'errcode': 'M_EXCLUSIVE'});
      await account.signInTo(server);
      await account.services.look();
      expect(asked('/profile/@whatsappbot'), isEmpty);
      expect(asked('/register/available'), isEmpty);
      expect(account.services.now.byName, isNull);

      await account.services.search();
      final now = account.services.now;
      expect(now.isSearching, isFalse);
      expect(now.isSearchOpen, isFalse);
      expect(now.found, isEmpty, reason: 'no question comes of it');
      expect(now.unanswered, isEmpty);
      final one = now.byName!.single;
      expect(one.bot, whatsapp);
      expect(one.isReserved, isTrue);
      expect(one.isSure, isFalse);
      expect(now.shown, isEmpty);
      final names = [
        for (final path in asked('/profile/'))
          if (path.contains('bot')) path,
      ];
      expect(names.toSet(), hasLength(names.length), reason: 'once each');
      expect(names.length, lessThan(20));
      expect(asked('/register/available'), hasLength(1));
      expect(written(), isEmpty);

      expect(await account.services.show(one), isNull);
      expect(account.services.now.shown.single.bot, whatsapp);
      expect(account.services.now.byName, isEmpty);
      expect(written(), isEmpty, reason: 'nor after the yes');
    });

    test('a yes counts only for what was shown', () async {
      people({whatsapp});
      await account.signInTo(server);
      await account.services.search();
      final before = account.services.now.byName!.single;
      server.overrides['/register/available'] = (_) =>
          (400, {'errcode': 'M_USER_IN_USE'});
      await account.services.search();
      expect(
        await account.services.show(before),
        ServiceProblem.changed,
        reason: 'by now it is an ordinary account',
      );
      expect(account.services.now.shown, isEmpty);
    });

    test('the yes asks once more whose name it is', () async {
      people({whatsapp});
      void says(String code) =>
          server.overrides['/register/available'] = (_) =>
              (400, {'errcode': code});
      says('M_EXCLUSIVE');
      await account.signInTo(server);
      final services = account.services;
      await services.search();
      final found = services.now.byName!.single;
      final typed = (await services.typed(whatsapp)).found!;
      expect(found.doubts, {ServiceDoubt.noChats});
      // Somebody else has it by now.
      says('M_USER_IN_USE');
      for (final one in [found, typed]) {
        expect(await services.show(one), ServiceProblem.changed);
        expect(services.now.shown, isEmpty);
      }
      // The page says so, and a yes to that counts.
      final now = services.now.byName!.single;
      expect(now.id, found.id);
      expect(now.isTyped, isFalse);
      expect(now.doubts, contains(ServiceDoubt.ordinaryAccount));
      expect(
        services.now.typed!.doubts,
        contains(ServiceDoubt.ordinaryAccount),
      );
      people({});
      expect(await services.show(now), ServiceProblem.changed);
      expect(services.now.byName, isEmpty, reason: 'nobody is there');
      people({whatsapp});
      expect(await services.show(services.now.typed!), isNull);
      expect(written(), isEmpty);
    });

    test('another key since the look refuses one yes, not all', () async {
      people({whatsapp});
      keys[whatsapp] = 'one';
      await account.signInTo(server);
      final services = account.services;
      await services.search();
      keys[whatsapp] = 'two';
      final found = services.now.byName!.single;
      expect(await services.show(found), ServiceProblem.changed);
      expect(services.now.shown, isEmpty);
      expect(await services.show(services.now.byName!.single), isNull);
    });

    test('a typed one is told apart from what was found by its name', () async {
      people({whatsapp});
      await account.signInTo(server);
      await account.services.search();
      final far = await account.services.typed('@whatsappbot:elsewhere.test');
      expect(far.found!.doubts, contains(ServiceDoubt.several));
    });

    test('a search asks nothing for the session after it', () async {
      server.overrides['/profile/'] = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 3000});
      await account.signInTo(server);
      final search = account.services.search();
      while (asked('bot:').isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await account.signOut();
      server.calls.clear();
      // While the pause of the old search still runs.
      await account.signInTo(server);
      await search;
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(asked('bot:'), isEmpty);
      expect(account.services.now.byName, isNull);
    });

    test('a server that does not answer leaves it open', () async {
      server.overrides['/profile/'] = (_) => (500, <String, Object?>{});
      await account.signInTo(server);
      await account.services.search();
      expect(account.services.now.byName, isEmpty);
      expect(account.services.now.isSearchOpen, isTrue);
    });

    test('by an address that was typed', () async {
      await account.close();
      final book = appBook();
      account = await storage.openAccount(
        httpClient: server,
        loadProfiles: () async => book,
      );
      people({whatsapp, '@wa:example.test', '@metabot:example.test'});
      await account.signInTo(server);
      final services = account.services;
      Future<AddressProblem?> problem(String id) async =>
          (await services.typed(id)).problem;
      server.calls.clear();
      for (final id in ['', 'wa', '@wa', '@wa:', '@w\u0430:example.test']) {
        expect(await problem(id), AddressProblem.notAnAddress, reason: id);
      }
      expect(await problem(account.identity!.userId), AddressProblem.own);
      final which = await services.typed('@wa:example.test');
      expect(which.problem, AddressProblem.whichService);
      expect(which.services, containsPair('whatsapp', 'WhatsApp'));
      expect(asked('@wa:'), isEmpty, reason: 'nobody was asked yet');
      final two = await services.typed('@metabot:example.test');
      expect(two.services.keys, {'instagram', 'messenger'});
      expect(
        (await services.typed(
          '@nobody:example.test',
          service: 'signal',
        )).problem,
        AddressProblem.notThere,
      );

      final found = (await services.typed(
        '@wa:example.test',
        service: 'whatsapp',
      )).found!;
      expect(found.isTyped, isTrue);
      expect(found.doubts, contains(ServiceDoubt.noChats));
      expect(found.doubts, contains(ServiceDoubt.unusualName));
      expect(services.now.shown, isEmpty);
      expect(await services.show(found), isNull);
      expect(services.now.shown.single.bot, '@wa:example.test');
      expect(
        (await services.typed('@wa:example.test', service: 'whatsapp')).problem,
        AddressProblem.known,
      );

      final far = (await services.typed(' @whatsappbot:elsewhere.test '))
          .found!;
      expect(far.doubts, contains(ServiceDoubt.otherServer));
      expect(far.isUsual, isFalse);
      expect(await services.show(far), isNull);
      expect(services.now.shown, hasLength(2));
      expect(written(), isEmpty);
    });

    test('nothing of a search reaches the next session', () async {
      people({whatsapp});
      await account.signInTo(server);
      await account.services.search();
      final typed = (await account.services.typed(whatsapp)).found!;
      await account.signOut();
      expect(account.services.now.byName, isNull);
      expect(
        await account.services.show(typed),
        ServiceProblem.changed,
        reason: 'typed by somebody else',
      );
    });
  });

  test('the yes ends the line about people without a device, live', () async {
    final found = await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await account.openTimeline(_dm);
    bool saysIt(TimelineState state) => state.issues.any(
      (one) => one.userId == lena && one.problem == RecipientProblem.noKeys,
    );
    Future<TimelineState> shows({required bool line}) => until(
      timeline.states,
      () => timeline.state,
      (state) => saysIt(state) == line,
      timeout: const Duration(seconds: 5),
    );
    await shows(line: true);
    expect(await account.services.show(found.single), isNull);
    await shows(line: false);
    // Nor is anything believed any more once it is taken back.
    await account.services.stopShowing(account.services.now.shown.single.id);
    await shows(line: true);
    await timeline.close();
  });

  test(
    'who signs out while it is looked can look in the next session',
    () async {
      final asked = Completer<void>();
      final answer = Completer<void>();
      server.push({
        'rooms': {
          'join': {_dm: world.room(_dm)},
        },
      });
      await account.signInTo(server);
      await services((now) => now.unanswered.isNotEmpty);
      server.overrides['/register/available'] = (_) async {
        if (!asked.isCompleted) asked.complete();
        await answer.future;
        return (403, {'errcode': 'M_FORBIDDEN'});
      };
      final first = account.services.look();
      await asked.future;
      await account.signOut();
      server.overrides['/register/available'] = (_) =>
          (403, {'errcode': 'M_FORBIDDEN'});
      server.push({
        'rooms': {
          'join': {_dm: world.room(_dm)},
        },
      });
      await account.signInTo(server);
      await services((now) => now.unanswered.isNotEmpty);
      await account.services.look().timeout(const Duration(seconds: 5));
      expect(account.services.now.found, hasLength(1));
      answer.complete();
      await first;
      expect(account.services.now.found, hasLength(1));
      expect(account.services.now.isLooking, isFalse);
    },
  );

  test('what a chat can do goes and comes with the same yes', () async {
    keys[bot] = 'one';
    final found = await start({
      _dm: world.room(
        _dm,
        isEncrypted: true,
        marks: [
          markBy(bot),
          event(
            'com.beeper.room_features',
            const {'reaction': 2, 'edit': -2},
            sender: bot,
            stateKey: 'example.test/whatsapp',
          ),
        ],
      ),
    });
    final timeline = await account.openTimeline(_dm);
    Future<ChatAbilities> from(AbilitySource source) async => (await until(
      timeline.states,
      () => timeline.state,
      (state) => state.abilities.source == source,
    )).abilities;
    expect((await from(AbilitySource.unsaid)).edit, Support.unknown);
    await account.services.show(found.single);
    expect((await from(AbilitySource.bridge)).edit, Support.refused);
    await account.sdkClient!.updateUserDeviceKeys(additionalUsers: {bot});
    // The bridge is set up anew: until the next yes nothing of it counts.
    keys[bot] = 'two';
    server.pushDevicesChanged(bot);
    await settle();
    final stop = (await services((now) => now.stopped.isNotEmpty)).stopped;
    expect((await from(AbilitySource.unsaid)).edit, Support.unknown);
    expect(await account.services.showAgain(stop.single), isNull);
    expect((await from(AbilitySource.bridge)).edit, Support.refused);
  });

  test('a new identity is one question, and its yes ends all others', () async {
    keys[bot] = 'one';
    final found = await start({
      for (var i = 0; i < 4; i++)
        '!$i:example.test': world.room('!$i:example.test', isEncrypted: true),
      _dm: world.room(_dm, isEncrypted: true),
    });
    await account.services.show(found.single);
    await account.looks(_dm, (chat) => chat.isDirect);
    final client = account.sdkClient!;
    await client.updateUserDeviceKeys(additionalUsers: {bot, lena});
    keys[bot] = 'two';
    server.pushDevicesChanged(bot);
    await settle();
    final now = await services((now) => now.stopped.isNotEmpty);
    final stop = now.stopped.single;
    expect(stop.stop!.hasOtherIdentity, isTrue);
    expect(stop.stop!.hasIdentity, isTrue);
    final chat = await account.looks(_dm, (chat) => !chat.isDirect);
    expect(chat.bridge, isNull, reason: 'the stop shows everybody');
    final timeline = await account.openTimeline('!2:example.test');
    expect(
      timeline.state.issues.map((one) => one.problem),
      contains(RecipientProblem.identityChanged),
    );

    // Not for somebody else, and not for another stop than the one in sight.
    expect(
      await account.services.showAgain(
        ShownService(
          id: stop.id,
          service: stop.service,
          name: stop.name,
          bot: stop.bot,
          stop: ServiceStop(hasOtherIdentity: true),
        ),
      ),
      ServiceProblem.changed,
    );
    expect(await account.services.showAgain(stop), isNull);
    await account.looks(_dm, (chat) => chat.isDirect);
    await until(
      timeline.states,
      () => timeline.state,
      (state) => state.issues.every(
        (one) => one.problem != RecipientProblem.identityChanged,
      ),
      // At once, and not with the next news of the server.
      timeout: const Duration(seconds: 5),
    );
    await timeline.close();
    for (var i = 0; i < 4; i++) {
      final other = await account.openTimeline('!$i:example.test');
      expect(
        other.state.issues.map((one) => one.problem),
        isNot(contains(RecipientProblem.identityChanged)),
      );
      await other.close();
    }
    expect(account.services.now.stopped, isEmpty);
  });

  test('the same question on a workplace device, and nothing else', () async {
    await account.close();
    await open(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {_dm, _talk},
    );
    // It asks for the state of its chats with all members.
    final room = world.room(_dm);
    ((room['state']! as Map)['events']! as List<Map<String, Object?>>).addAll([
      being(bot),
      being(lena),
    ]);
    // Even a chat with the bot that was chosen is not read for accounts.
    final chosen = talk(
      timeline: [
        event('m.room.message', {
          'msgtype': 'm.text',
          'body': 'signed out',
          'fi.mau.bridge_state': {
            'state_event': 'BAD_CREDENTIALS',
            'remote_id': '15550100',
          },
        }, sender: bot),
      ],
    );
    ((chosen['state']! as Map)['events']! as List<Map<String, Object?>>).add(
      being(bot),
    );
    final found = await start({_dm: room, _talk: chosen});
    expect(found.single.isSure, isTrue);
    expect(await account.services.show(found.single), isNull);
    await account.looks(_dm, (chat) => chat.isDirect);
    await until(
      account.chatUpdates.map((_) => account.botChat(_talk)),
      () => account.botChat(_talk),
      (chat) => chat != null,
    );
    server.pushInvite(inviter: bot, chat: '!new:example.test');
    world.happens(_dm, events: [text('Hello', sender: lena)]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(account.services.now.signedOut, isEmpty);
    expect(account.services.now.arriving, 0);
    expect(written().where((c) => !c.startsWith('PUT /sendToDevice')), isEmpty);
    expect(await storage.opened['matrix_work']!.query('bot_logins'), isEmpty);
  });

  group('an invitation', () {
    const fresh = '!fresh:example.test';

    /// The rooms of which the user can become a member, and who is there then.
    late Map<String, Map<String, Object?> Function()> rooms;
    late List<String> joined;

    /// What the server says to a request to join, instead of doing it.
    (int, Object)? Function(String id)? refuses;

    setUp(() {
      rooms = {};
      joined = [];
      refuses = null;
      server.overrides['/join/'] = (call) {
        final id = Uri.decodeComponent(call.path.split('/')[2]);
        if (refuses?.call(id) case final answer?) return answer;
        joined.add(id);
        final room = rooms[id]!();
        // As with a real one, the own entry comes with it.
        (room['timeline']! as Map)['events'] = [
          ...(room['timeline']! as Map)['events']! as List<Object?>,
        ];
        world.push({id: room});
        return (200, {'room_id': id});
      };
    });

    void invite(
      String id, {
      String by = bot,
      List<String> others = const [bot, lena],
      List<Map<String, Object?>>? marks,
      bool isSpace = false,
      List<Map<String, Object?>> timeline = const [],
    }) {
      rooms[id] = () =>
          world.room(id, others: others, marks: marks, timeline: timeline);
      server.pushInvite(
        chat: id,
        inviter: by,
        state: [
          {
            'type': 'm.room.create',
            'sender': by,
            'state_key': '',
            'content': {if (isSpace) 'type': 'm.space'},
          },
          {
            'type': 'm.room.name',
            'sender': by,
            'state_key': '',
            'content': {'name': 'Lena'},
          },
          // Whoever invites can write that with any sender.
          {...markBy(bot)}
            ..remove('event_id')
            ..remove('origin_server_ts'),
        ],
      );
    }

    Future<void> confirmed([Map<String, Map<String, Object?>>? more]) async {
      final found = await start({_dm: world.room(_dm), ...?more});
      await account.services.show(found.single);
      await account.looks(_dm, (chat) => chat.isDirect);
    }

    Invitation? askedAbout(String id) => account.directory.entries.invitations
        .where((one) => one.chatId == id)
        .firstOrNull;

    Future<Invitation> asks(String id) async => (await until<Invitation?>(
      account.directory.entryUpdates.map((_) => askedAbout(id)),
      () => askedAbout(id),
      (one) => one != null,
    ))!;

    test(
      'of the confirmed bot is no question, and the chat is there',
      () async {
        await confirmed();
        final news = <AccountNews>[];
        final entries = <Entries>[];
        account.news.listen(news.add);
        account.directory.entryUpdates.listen(entries.add);
        invite(fresh);
        final chat = await account.looks(fresh, (chat) => chat.isDirect);
        expect(chat.people, ['Lena']);
        await settle();
        expect(joined, [fresh]);
        expect(entries.expand((e) => e.invitations), isEmpty);
        expect(news.expand((n) => n.invitations), isEmpty);
        expect(account.services.now.arriving, 0);
        // Nothing was written there.
        expect(
          server.calls.where(
            (c) =>
                c.method != 'GET' &&
                c.path.contains(Uri.encodeComponent(fresh)) &&
                !c.path.startsWith('/join/'),
          ),
          isEmpty,
        );
      },
    );

    test('of anybody else is one, whatever stands in it', () async {
      await confirmed();
      for (final (i, by) in [
        mallory,
        lena,
        _signal,
        '@whatsappbot:elsewhere.test',
        '@whatsappb0t:example.test',
        '@signal_1:example.test',
      ].indexed) {
        invite('!$i:example.test', by: by);
        expect((await asks('!$i:example.test')).inviter.id, by);
      }
      expect(joined, isEmpty);
    });

    test('into a space is neither joined nor asked about', () async {
      await confirmed();
      invite(fresh, isSpace: true);
      invite('!other:example.test', by: mallory);
      await asks('!other:example.test');
      expect(joined, isEmpty);
      expect(
        account.directory.entries.invitations.map((i) => i.chatId),
        isNot(contains(fresh)),
      );
      // Whoever wants to see everything sees that too.
      account.hidesBots = false;
      await asks(fresh);
    });

    test('that came before the yes is taken with it', () async {
      final found = await start({_dm: world.room(_dm)});
      invite(fresh);
      await asks(fresh);
      expect(joined, isEmpty);
      await account.services.show(found.single);
      await account.looks(fresh, (chat) => chat.isDirect);
      expect(account.directory.entries.invitations, isEmpty);
    });

    test('with a stranger or without the mark: everybody is shown', () async {
      await confirmed();
      invite(fresh, others: [bot, lena, mallory]);
      invite('!plain:example.test', marks: []);
      final chat = await account.looks(fresh, (_) => true);
      final plain = await account.looks('!plain:example.test', (_) => true);
      await settle();
      expect(account.chat(fresh)!.isDirect, isFalse);
      expect(chat.bridge?.hidden ?? const <Person>[], isEmpty);
      expect(plain.bridge, isNull);
      expect(account.chat('!plain:example.test')!.bridge, isNull);
      // One who comes right after it was joined.
      invite('!later:example.test');
      await account.looks('!later:example.test', (chat) => chat.isDirect);
      world.happens('!later:example.test', changes: {mallory: 'join'});
      await account.looks('!later:example.test', (chat) => !chat.isDirect);
    });

    test('is a question again once the bridge stops, at once', () async {
      keys[bot] = 'one';
      await confirmed();
      await account.sdkClient!.updateUserDeviceKeys(additionalUsers: {bot});
      // The server wants to be left alone, so they wait here.
      refuses = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 400});
      for (var i = 0; i < 5; i++) {
        invite('!$i:example.test');
      }
      await services((now) => now.arriving == 5);
      // However often it says so, that is no reason to ask the user.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(server.called('/join/').length, greaterThan(2));
      expect(account.directory.entries.invitations, isEmpty);
      expect(account.services.now.arriving, 5);
      keys[bot] = 'two';
      server.pushDevicesChanged(bot);
      await settle();
      await services((now) => now.stopped.isNotEmpty);
      refuses = null;
      for (var i = 0; i < 5; i++) {
        await asks('!$i:example.test');
      }
      expect(account.services.now.arriving, 0);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(joined, isEmpty);
    });

    test('hundreds are joined at the pace of the server, also after a '
        'restart', () async {
      await confirmed();
      const all = 500;
      var asked = 0;
      // As Synapse does it: some at once, then not for a while.
      refuses = (_) => ++asked % 40 == 0
          ? (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 100})
          : null;
      final entries = <Entries>[];
      account.directory.entryUpdates.listen(entries.add);
      final news = <AccountNews>[];
      account.news.listen(news.add);
      for (var i = 0; i < all; i++) {
        invite('!$i:example.test');
      }
      await services((now) => now.arriving > 20);
      await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.length > 100,
        timeout: const Duration(minutes: 2),
      );
      await account.close();
      final before = joined.length;
      expect(before, lessThan(all));
      await open();
      account.directory.entryUpdates.listen(entries.add);
      await account.reaches(AccountState.online);
      await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.length == all + 1,
        timeout: const Duration(minutes: 3),
      );
      await services((now) => now.arriving == 0);
      expect(joined.toSet(), hasLength(all));
      expect(entries.expand((e) => e.invitations), isEmpty);
      expect(news.expand((n) => n.invitations), isEmpty);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('a hundred old chats stand where their last message was', () async {
      const all = 100;
      final now = DateTime.now();
      Map<String, Object?> at(DateTime time, Map<String, Object?> event) => {
        ...event,
        'origin_server_ts': time.millisecondsSinceEpoch,
      };
      // Half of them are empty. A server that holds the answers back for now.
      final held = Completer<void>();
      var asked = 0;
      server.overrides['/rooms/'] = (call) async {
        if (!call.path.endsWith('/messages')) return world.membersOf(call);
        asked++;
        await held.future;
        if (asked == 20) {
          return (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 50});
        }
        final number = int.tryParse(
          Uri.decodeComponent(call.path.split('/')[2])
              .substring(1)
              .split(':')[0],
        );
        return (
          200,
          {
            'chunk': [
              if (number != null && number.isEven)
                at(
                  now.subtract(Duration(days: 30 + number)),
                  text('m$number', sender: lena),
                ),
            ],
            'start': 'end',
          },
        );
      };
      const talked = '!talked:example.test';
      await confirmed({
        talked: world.room(
          talked,
          others: [mallory],
          marks: [],
          name: 'Talked',
          timeline: [
            at(
              now.subtract(const Duration(days: 20)),
              text('long ago', sender: mallory),
            ),
          ],
        ),
      });
      final tops = <String>{};
      final listening = account.chatUpdates.listen(
        (chats) => tops.add(chats.first.id),
      );
      for (var i = 0; i < all; i++) {
        invite('!$i:example.test');
      }
      await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.length == all + 2,
      );
      // Joined a moment ago by the app, which is no reason to stand on top.
      expect(account.chats.first.id, talked);
      held.complete();
      final chats = await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.every((chat) => !chat.isLastUnknown),
      );
      final wanted = [
        talked,
        for (var i = 0; i < all; i += 2) '!$i:example.test',
      ];
      expect([for (final c in chats.take(wanted.length)) c.id], wanted);
      expect(chats.skip(wanted.length).map((c) => c.lastMessage), {null});
      expect(tops, {talked});
      await listening.cancel();

      final before = asked;
      await account.close();
      await open();
      expect(
        [for (final c in account.chats) c.id],
        [for (final c in chats) c.id],
      );
      await account.reaches(AccountState.online);
      await settle();
      expect(asked, before + 1, reason: 'only for the chat of settle');
    });

    test('waits after a restart without becoming a question', () async {
      await confirmed();
      refuses = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 60000});
      invite(fresh);
      await services((now) => now.arriving == 1);
      await account.close();
      server.isOnline = false;
      await open();
      final entries = [account.directory.entries];
      account.directory.entryUpdates.listen(entries.add);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(entries.expand((e) => e.invitations), isEmpty);
      expect(account.services.now.arriving, 1);
    });

    test('that the server refuses becomes a question', () async {
      await confirmed();
      refuses = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      invite(fresh);
      await asks(fresh);
      expect(server.called('/join/'), hasLength(2));
      await settle();
      expect(server.called('/join/'), hasLength(2), reason: 'not for ever');
      refuses = null;
      await account.directory.accept(fresh);
      await account.looks(fresh, (_) => true);
    });

    test('that the user accepts stands on top, also after a restart', () async {
      const talked = '!talked:example.test';
      await confirmed({
        talked: world.room(
          talked,
          others: [mallory],
          marks: [],
          name: 'Talked',
          timeline: [text('a moment ago', sender: mallory)],
        ),
      });
      server.overrides['/rooms/'] = (call) async =>
          call.path.endsWith('/messages')
          ? (200, {'chunk': <Object?>[], 'start': 'end'})
          : world.membersOf(call);
      refuses = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      invite(fresh);
      await asks(fresh);
      refuses = null;
      await account.directory.accept(fresh);
      await account.looks(fresh, (chat) => chat.bridge != null);
      expect(account.chats.first.id, fresh);
      await until(
        account.chatUpdates,
        () => account.chats,
        (_) => !account.chat(fresh)!.isLastUnknown,
      );
      expect(account.chats.first.id, fresh);
      await account.close();
      await open();
      expect(account.chats.first.id, fresh);
      await account.reaches(AccountState.online);
      await settle();
      expect(account.chats.first.id, isNot(talked));
    });

    test('into a chat that was left counts only if it is new', () async {
      await confirmed();
      invite(fresh);
      await account.looks(fresh, (chat) => chat.isDirect);
      await account.leave(fresh);
      await settle();
      expect(joined, [fresh]);
      expect(account.chat(fresh), isNull);
      invite(fresh);
      await account.looks(fresh, (_) => true);
      expect(joined, [fresh, fresh]);
    });

    test('brings no news with what was written before', () async {
      await confirmed();
      final told = <String>{};
      void listen() => account.news.listen((news) {
        for (final chat in news.chats) {
          if (chat.chat.id != fresh) continue;
          told.addAll([
            for (final message in chat.unread)
              if (chat.arrived.contains(message.id))
                (message.content as TextContent).text,
          ]);
        }
      });
      listen();
      Map<String, Object?> old(String words) => {
        ...text(words, sender: lena),
        'origin_server_ts': DateTime.now()
            .subtract(const Duration(hours: 3))
            .millisecondsSinceEpoch,
      };
      invite(fresh, timeline: [old('from before')]);
      await account.looks(fresh, (chat) => chat.isDirect);
      void says(Map<String, Object?> event) => world.push({
        fresh: {
          'unread_notifications': {'notification_count': 3},
          'timeline': {
            'events': [event],
            'limited': false,
          },
        },
      });
      // The bridge fills in more once the user is there.
      says(old('filled in'));
      await settle();
      expect(told, isEmpty);
      says(text('Hello', sender: lena));
      for (var i = 0; i < 100 && told.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(told, {'Hello'});

      // It can still be at it after a restart.
      await account.close();
      await open();
      told.clear();
      listen();
      says(old('filled in later'));
      await settle();
      expect(told, isEmpty);
      says(text('Hello again', sender: lena));
      for (var i = 0; i < 100 && told.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(told, {'Hello again'});
    });
  });

  group('what the bot says about an account', () {
    Map<String, Object?> state(
      String word, {
      String login = '15550100',
      String? name = '+1 555 0100',
      String sender = bot,
      DateTime? at,
    }) => {
      ...event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'State update for x: $word',
        'fi.mau.bridge_state': {
          'state_event': word,
          'remote_id': login,
          'remote_name': ?name,
        },
      }, sender: sender),
      if (at != null) 'origin_server_ts': at.millisecondsSinceEpoch,
    };

    /// The messages of a chat for whoever asks for older ones.
    void older(Map<String, List<Map<String, Object?>>> chats) {
      server.overrides['/rooms/'] = (call) async {
        if (!call.path.endsWith('/messages')) {
          return world.membersOf(call);
        }
        final id = Uri.decodeComponent(call.path.split('/')[2]);
        return (
          200,
          {
            'chunk': [...?chats[id]?.reversed],
            'start': 'a',
          },
        );
      };
    }

    Future<void> confirmed(Map<String, Map<String, Object?>> rooms) async {
      final found = await start({_dm: world.room(_dm), ...rooms});
      await account.services.show(found.single);
      await account.looks(_dm, (chat) => chat.isDirect);
    }

    Future<SignedOutService> isOut() async =>
        (await services((now) => now.signedOut.isNotEmpty)).signedOut.single;

    test('in the old chat with it: said once, with the way there', () async {
      await confirmed({
        _talk: talk(
          timeline: [
            text('Hello'),
            text('Welcome', sender: bot),
          ],
        ),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      expect(account.services.now.signedOut, isEmpty);
      world.happens(_talk, events: [state('BAD_CREDENTIALS')]);
      final out = await isOut();
      expect((out.service, out.name), ('whatsapp', 'WhatsApp'));
      expect((out.account, out.chatId), ('+1 555 0100', _talk));
      expect(account.botChat(_talk), isNotNull);

      // After a restart without a connection too.
      await account.close();
      server.isOnline = false;
      await open();
      final again = await isOut();
      await account.services.dismiss(again);
      expect(account.services.now.signedOut, isEmpty);
      await account.close();
      server.isOnline = true;
      await open();
      // A bridge says it again whenever it starts.
      world.happens(_talk, events: [state('BAD_CREDENTIALS')]);
      await settle();
      expect(account.services.now.signedOut, isEmpty);
      world.happens(_talk, events: [state('CONNECTED')]);
      world.happens(_talk, events: [state('BAD_CREDENTIALS')]);
      await isOut();
    });

    test('is found when the user says yes, however far back', () async {
      final now = DateTime.now();
      final chats = {
        _talk: [
          state('BAD_CREDENTIALS', at: now.subtract(const Duration(days: 9))),
          for (var i = 0; i < 40; i++) text('chatter $i', sender: bot),
        ],
      };
      await confirmed({
        _talk: talk(timeline: [text('chatter 40', sender: bot)]),
      });
      older(chats);
      // The first look failed as the server did not know the way.
      await account.close();
      await open();
      await settle();
      await isOut();
      expect(
        server.called('/rooms/${Uri.encodeComponent(_talk)}/messages'),
        isNotEmpty,
      );
      // Nothing more is asked as long as nothing is missing.
      Future<Object?> readTo() async =>
          (await storage.opened['matrix_work']!.query('bot_logins'))
              .single['read_to'];
      while (await readTo() == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      server.calls.clear();
      await account.close();
      await open();
      await settle();
      expect(
        server.called('/rooms/${Uri.encodeComponent(_talk)}/messages'),
        isEmpty,
      );
    });

    test('is found in a gap of the sync', () async {
      final chats = {
        _talk: [text('Hello', sender: bot)],
      };
      older(chats);
      await confirmed({_talk: talk(timeline: chats[_talk]!)});
      await settle();
      final last = text('and more', sender: bot);
      chats[_talk]!.addAll([state('BAD_CREDENTIALS'), last]);
      world.happens(_talk, hasGap: true, events: [last]);
      await isOut();
    });

    test('counts only from the bot, and in a chat with it alone', () async {
      await confirmed({
        _talk: talk(),
        // A chat with people, in which the bot says it as well.
        _group: world.room(
          _group,
          others: [bot, lena, mallory],
          marks: [],
          creator: mallory,
        ),
      });
      world
        ..happens(_group, events: [state('BAD_CREDENTIALS')])
        ..happens(
          _dm,
          events: [
            state('BAD_CREDENTIALS', sender: lena),
            state('BAD_CREDENTIALS'),
          ],
        )
        ..happens(_talk, events: [state('BAD_CREDENTIALS', sender: userId)])
        ..happens(_talk, events: [state('TRANSIENT_DISCONNECT')])
        ..happens(_talk, events: [text('BAD_CREDENTIALS', sender: bot)]);
      await settle();
      expect(account.services.now.signedOut, isEmpty);
    });

    test('of a bridge that nobody has confirmed is not looked at', () async {
      await start({
        _dm: world.room(_dm),
        _talk: talk(timeline: [state('BAD_CREDENTIALS')]),
      });
      await settle();
      expect(account.services.now.signedOut, isEmpty);
      expect(account.chat(_talk), isNotNull, reason: 'it is in the list');
    });

    test('ends with a message through that account, not another', () async {
      String chat(String name) => '!$name:example.test';
      final before = DateTime.now().subtract(const Duration(hours: 2));
      await confirmed({
        chat('one'): world.room(
          chat('one'),
          marks: [markBy(bot, account: '15550100')],
          timeline: [
            {
              ...text('Before that', sender: lena),
              'origin_server_ts': before
                  .subtract(const Duration(hours: 1))
                  .millisecondsSinceEpoch,
            },
          ],
        ),
        chat('two'): world.room(
          chat('two'),
          others: [bot, ben],
          marks: [markBy(bot, account: '15550199')],
        ),
        _talk: talk(timeline: [state('BAD_CREDENTIALS', at: before)]),
      });
      await account.looks(chat('one'), (chat) => chat.isDirect);
      final told = await isOut();
      // Said in the chats of that account alone, also once the user knows.
      bool isOutIn(String id) => account.services.now.isOut(
        account.chats.firstWhere((chat) => chat.id == id).bridge!,
      );
      expect(isOutIn(chat('one')), isTrue);
      expect(isOutIn(chat('two')), isFalse);
      expect(isOutIn(_dm), isFalse, reason: 'nobody can tell');
      await account.services.dismiss(told);
      expect(isOutIn(chat('one')), isTrue);
      await account.close();
      await open();
      await services((now) => now.out.isNotEmpty);
      expect(isOutIn(chat('one')), isTrue);
      world.happens(chat('two'), events: [text('Hi', sender: ben)]);
      // One that was on its way when the session ended.
      world.happens(
        chat('one'),
        events: [
          {
            ...text('Late', sender: lena),
            'origin_server_ts': before
                .add(const Duration(seconds: 10))
                .millisecondsSinceEpoch,
          },
        ],
      );
      await settle();
      expect(isOutIn(chat('one')), isTrue);
      world.happens(chat('one'), events: [text('Hi', sender: bot)]);
      await settle();
      expect(isOutIn(chat('one')), isTrue);
      world.happens(chat('one'), events: [text('Hi', sender: lena)]);
      await services((now) => now.out.isEmpty);
    });

    group('typed by the user in another app', () {
      Map<String, Object?> typed(String words, {DateTime? at}) => {
        ...text(words, sender: userId),
        if (at != null) 'origin_server_ts': at.millisecondsSinceEpoch,
      };
      Map<String, Object?> says(String words, {DateTime? at}) => {
        ...text(words, sender: bot),
        if (at != null) 'origin_server_ts': at.millisecondsSinceEpoch,
      };
      final before = DateTime.now().subtract(const Duration(hours: 2));
      const second = '!second:example.test';

      /// Two private chats, each of an account of its own, and a group.
      Map<String, Map<String, Object?>> chats() => {
        for (final (id, who, login) in [
          ('!one:example.test', lena, '15550100'),
          (second, ben, '15550199'),
        ])
          id: world.room(
            id,
            others: [bot, who],
            marks: [markBy(bot, account: login)],
            timeline: [
              {
                ...text('Before that', sender: who),
                'origin_server_ts': before
                    .subtract(const Duration(hours: 1))
                    .millisecondsSinceEpoch,
              },
            ],
          ),
      };
      Set<String> out() => {
        for (final one in account.services.now.out.values) ...one.accounts,
      };
      Future<void> isOutOf(Set<String> logins) => services(
        (_) => out().length == logins.length && out().containsAll(logins),
      );

      setUp(() => older({}));

      test('is noticed, also in parts, and is no news', () async {
        await confirmed({...chats(), _talk: talk()});
        world.happens(_talk, events: [typed('logout')]);
        world.happens(_talk, events: [says('Usage: `!wa logout <login ID>`')]);
        world.happens(_talk, events: [typed('!wa logout 15550100')]);
        await settle();
        expect(out(), isEmpty, reason: 'the bot has not said anything yet');
        world.happens(_talk, events: [says('Logged out')]);
        await isOutOf({'15550100'});
        final now = account.services.now;
        expect(now.signedOut, isEmpty, reason: 'the user has done it');
        expect(now.out.values.single.isAll, isFalse);
        expect(now.out.values.single.since.keys, ['15550100']);

        await account.close();
        server.isOnline = false;
        await open();
        await isOutOf({'15550100'});
      });

      test('is found when it happened while the app was closed', () async {
        await confirmed({...chats(), _talk: talk()});
        await settle();
        await account.close();
        world.happens(
          _talk,
          events: [typed('logout 15550199'), says('Logged out')],
        );
        await open();
        await isOutOf({'15550199'});
      });

      test('is found when an earlier version has read over it', () async {
        await confirmed({
          ...chats(),
          _talk: talk(
            timeline: [
              typed('logout 15550100', at: before),
              says('Logged out', at: before.add(const Duration(seconds: 1))),
              says('chatter'),
            ],
          ),
        });
        await isOutOf({'15550100'});
        await settle();
        final work = storage.opened['matrix_work']!;
        Future<Object?> readTo() async =>
            (await work.query('bot_logins')).single['read_to'];
        while (await readTo() == null) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        // As that version has left it.
        await work.update('bot_logins', {'logins': '{}'});
        await work.execute('ALTER TABLE bot_logins DROP COLUMN reader');
        await work.execute('PRAGMA user_version = 9');
        await account.close();
        await open();
        await isOutOf({'15550100'});
      });

      test('counts only if the bot says so, and only in its chat', () async {
        await confirmed({...chats(), _talk: talk()});
        world
          ..happens(
            _talk,
            events: [
              typed('logout 15550100'),
              says('Login `15550100` not found'),
            ],
          )
          // Of something else, and by nobody who was asked.
          ..happens(_talk, events: [says('Logged out')])
          ..happens(_talk, events: [typed('I logout 15550100')])
          ..happens(_talk, events: [says('Logged out')])
          ..happens(
            _dm,
            events: [
              typed('logout 15550100'),
              text('Logged out', sender: lena),
              says('Logged out'),
            ],
          );
        await settle();
        expect(out(), isEmpty);
      });

      test('ends when somebody signs in there again by typing', () async {
        await confirmed({...chats(), _talk: talk()});
        world.happens(
          _talk,
          events: [typed('logout 15550100'), says('Logged out')],
        );
        await isOutOf({'15550100'});
        world.happens(
          _talk,
          events: [says('Successfully logged in as +1 555 0100')],
        );
        await isOutOf({});
        expect(account.services.now.signedIn.values.single.keys, ['15550100']);
      });

      test('or the list of the bridge tells of it', () async {
        await confirmed({...chats(), _talk: talk()});
        await settle();
        final bridge = (await account.bridgeRegistry()).bridges.single.bridge;
        final logins = account.services.logins!
          ..listed(bridge, {'15550100', '15550199'});
        expect(out(), isEmpty);
        logins.listed(bridge, {'15550199'});
        expect(out(), {'15550100'});
        logins.listed(bridge, {});
        expect(out(), {'15550100', '15550199'});
        expect(account.services.now.out.values.single.isAll, isTrue);
        logins.prove(bridge, '15550100');
        expect(out(), {'15550199'});
      });

      test('an empty list, where no chat names its account', () async {
        await confirmed({_talk: talk()});
        await settle();
        final bridge = (await account.bridgeRegistry()).bridges.single.bridge;
        final chat = account.chats.firstWhere((chat) => chat.id == _dm);
        account.services.logins!.listed(bridge, {});
        expect(account.services.now.isOut(chat.bridge!), isTrue);
        // Another one is there now, so nobody can tell of the old one.
        account.services.logins!.prove(bridge, '15550100');
        expect(account.services.now.isOut(chat.bridge!), isFalse);
      });
    });

    group('without a key', () {
      late FakeDevice device;
      late SharedSession session;

      Map<String, Object?> closed(String word, {DateTime? at}) {
        final said = state(word, at: at);
        return {
          ...said,
          ...session.hide(
            'm.room.message',
            said['content'],
            sender: bot,
            chat: _talk,
          )..remove('origin_server_ts'),
        };
      }

      setUp(() {
        final usual = BotLogins.patience;
        BotLogins.patience = const Duration(milliseconds: 600);
        addTearDown(() => BotLogins.patience = usual);
        device = FakeDevice(bot, 'BOT');
        session = device.newSession();
        older({});
      });

      Future<UnreadableService> isUnreadable() async =>
          (await services((now) => now.unreadable.isNotEmpty))
              .unreadable
              .single;

      test('is remembered, and read once the key is there', () async {
        await confirmed({_talk: talk()});
        world.happens(_talk, events: [closed('BAD_CREDENTIALS')]);
        // Something that can be read comes after it.
        world.happens(_talk, events: [text('chatter', sender: bot)]);
        await settle();
        expect(account.services.now.signedOut, isEmpty);
        expect(account.services.now.unreadable, isEmpty, reason: 'not yet');
        await account.close();
        await open();
        await isUnreadable();
        device.share(session, server, chat: _talk);
        await isOut();
        expect(account.services.now.unreadable, isEmpty);
        await account.close();
        await open();
        await isOut();
        await settle();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        expect(account.services.now.unreadable, isEmpty);
      });

      test('that never comes is said once, for each new message', () async {
        await confirmed({_talk: talk()});
        world.happens(_talk, events: [closed('BAD_CREDENTIALS')]);
        final one = await isUnreadable();
        expect((one.name, one.chatId), ('WhatsApp', _talk));
        await account.services.dismissUnreadable(one);
        expect(account.services.now.unreadable, isEmpty);
        await settle();
        await account.close();
        await open();
        await settle();
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        expect(account.services.now.unreadable, isEmpty);
        world.happens(_talk, events: [closed('CONNECTED')]);
        await isUnreadable();
      });

      test('is no news once somebody has written since', () async {
        final before = DateTime.now().subtract(const Duration(hours: 1));
        await confirmed({
          _talk: talk(timeline: [closed('BAD_CREDENTIALS', at: before)]),
        });
        await isUnreadable();
        world.happens(_dm, events: [text('Hi', sender: lena)]);
        await services((now) => now.unreadable.isEmpty);
      });

      test('two accounts: a message through one says nothing of the other, '
          'and the bot can say it', () async {
        final before = DateTime.now().subtract(const Duration(hours: 1));
        const second = '!second:example.test';
        await confirmed({
          _group: world.room(_group, marks: [markBy(bot, account: '15550100')]),
          second: world.room(
            second,
            others: [bot, ben],
            marks: [markBy(bot, account: '15550199')],
          ),
          _talk: talk(timeline: [closed('BAD_CREDENTIALS', at: before)]),
        });
        await isUnreadable();
        world.happens(_group, events: [text('Hi', sender: lena)]);
        await settle();
        expect(account.services.now.unreadable, hasLength(1));
        world.happens(
          _talk,
          events: [state('CONNECTED', login: '15550199', name: null)],
        );
        await services((now) => now.unreadable.isEmpty);
      });

      test('a command to sign out counts once it can be read', () async {
        await confirmed({_talk: talk()});
        final command = {
          ...session.hide(
            'm.room.message',
            {'msgtype': 'm.text', 'body': 'logout 15550100'},
            sender: bot,
            chat: _talk,
          ),
          'sender': userId,
        };
        // The server can have got both in the same moment.
        final answer = {
          ...text('Logged out', sender: bot),
          'origin_server_ts': command['origin_server_ts'],
        };
        world.happens(_talk, events: [command]);
        world.happens(_talk, events: [answer]);
        await settle();
        expect(account.services.now.out, isEmpty);
        device.share(session, server, chat: _talk);
        final now = await services((now) => now.out.isNotEmpty);
        expect(now.out.values.single.accounts, {'15550100'});
        expect(now.unreadable, isEmpty);
      });

      test('of anybody else is none of this', () async {
        await confirmed({_talk: talk()});
        world.happens(
          _talk,
          events: [
            {...closed('BAD_CREDENTIALS'), 'sender': userId},
          ],
        );
        await settle();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        expect(account.services.now.unreadable, isEmpty);
      });
    });

    test('leaves nothing of a chat that is left while it is read', () async {
      final asked = Completer<void>();
      final answer = Completer<void>();
      await confirmed({
        _talk: talk(timeline: [text('Hello', sender: bot)]),
      });
      await settle();
      server.overrides['/rooms/'] = (call) async {
        if (!call.path.endsWith('/messages')) return world.membersOf(call);
        if (!asked.isCompleted) asked.complete();
        await answer.future;
        return (
          200,
          {
            'chunk': [state('BAD_CREDENTIALS')],
            'start': 'a',
          },
        );
      };
      world.happens(
        _talk,
        hasGap: true,
        events: [text('and more', sender: bot)],
      );
      await asked.future;
      server.overrides.remove('/rooms/');
      await account.leave(_talk);
      answer.complete();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await storage.opened['matrix_work']!.query('bot_logins'), isEmpty);
    });

    test('is not lost while the bridge had stopped', () async {
      older({});
      keys[bot] = 'one';
      await confirmed({
        _talk: talk(timeline: [text('Hello', sender: bot)]),
      });
      await settle();
      await account.sdkClient!.updateUserDeviceKeys(additionalUsers: {bot});
      // Somebody sets it up anew, so the user is signed out as well.
      keys[bot] = 'two';
      server.pushDevicesChanged(bot);
      final stop = (await services((now) => now.stopped.isNotEmpty))
          .stopped
          .single;
      world.happens(_talk, events: [state('BAD_CREDENTIALS')]);
      await settle();
      expect(account.services.now.signedOut, isEmpty);
      expect(await account.services.showAgain(stop), isNull);
      await isOut();
    });

    test('nor while the user had taken the yes back', () async {
      older({});
      await confirmed({
        _talk: talk(timeline: [text('Hello', sender: bot)]),
      });
      await settle();
      await account.services.stopShowing(account.services.now.shown.single.id);
      world.happens(_talk, events: [state('BAD_CREDENTIALS')]);
      await settle();
      final again = account.services.now.found!.single;
      expect(await account.services.show(again), isNull);
      await isOut();
    });

    test('is asked for again where the server had no answer', () async {
      var answers = false;
      await confirmed({
        _talk: talk(timeline: [text('chatter', sender: bot)]),
      });
      await account.close();
      server.overrides['/rooms/'] = (call) async {
        if (!call.path.endsWith('/messages')) return world.membersOf(call);
        if (!answers) return (403, {'errcode': 'M_FORBIDDEN'});
        return (
          200,
          {
            'chunk': [state('BAD_CREDENTIALS')],
            'start': 'a',
          },
        );
      };
      await open();
      await settle();
      expect(account.state, AccountState.online);
      answers = true;
      // Without another start or a break of the line.
      await isOut();
    });

    test('goes with the bridge, and nothing of it stays', () async {
      await confirmed({
        _talk: talk(timeline: [state('BAD_CREDENTIALS')]),
      });
      await isOut();
      final id = account.services.now.shown.single.id;
      await account.services.stopShowing(id);
      expect(account.services.now.signedOut, isEmpty);
      final db = storage.opened['matrix_work']!;
      expect(await db.query('bot_logins'), hasLength(1));
      await account.leave(_talk);
      expect(await db.query('bot_logins'), isEmpty);
    });
  });
}
