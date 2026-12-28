// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const _bot = '@whatsappbot:example.test';
const _ghost = '@whatsapp_1:example.test';
const _whatsapp = ServiceId('whatsapp');

/// One service is enough here. `app_bridges` tests the profiles of the app.
final _book = ProfileBook.read({
  'whatsapp.json': jsonEncode({
    'schema': 1,
    'id': 'whatsapp',
    'service': {'id': 'whatsapp', 'name': 'WhatsApp'},
    'identify': {
      'bots': ['whatsappbot'],
      'protocols': ['whatsapp'],
      'ghosts': 'whatsapp_.+',
    },
    'prefix': {'default': '!wa'},
  }),
});

Map<String, Object?> _mark({
  String by = _bot,
  Object? bot = _bot,
  Object? protocol = 'whatsapp',
  String type = 'm.bridge',
  String key = 'example.test/whatsapp',
}) => event(
  type,
  {
    'bridgebot': bot,
    'protocol': {'id': protocol, 'displayname': 'WhatsApp'},
  },
  sender: by,
  stateKey: key,
);

Map<String, Object?> _room(
  List<Map<String, Object?>> state, {
  List<String> heroes = const [_bot, _ghost],
  int? joined,
}) => {
  'summary': {
    'm.joined_member_count': joined ?? heroes.length + 1,
    'm.invited_member_count': 0,
    'm.heroes': heroes,
  },
  'state': {
    'events': [
      event('m.room.create', {}, stateKey: ''),
      member(userId),
      for (final id in heroes) member(id),
      ...state,
    ],
  },
  'timeline': {'events': <Object?>[], 'limited': false, 'prev_batch': 'a'},
};

void main() {
  late Storage storage;
  late FakeServer server;
  late MatrixAccount account;

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Future<void> joins(Map<String, Map<String, Object?>> rooms) async {
    server.push({
      'rooms': {'join': rooms},
    });
    await until(
      account.chatUpdates,
      () => account.chats,
      (chats) => rooms.keys.every((id) => chats.any((c) => c.id == id)),
    );
  }

  /// What the server says about names and people.
  void answers({
    Map<String, (int, Object)> profiles = const {},
    (int, Object)? name,
    Map<String, String> keys = const {},
  }) {
    server.overrides['/profile/'] = (call) =>
        profiles[Uri.decodeComponent(call.path.split('/').last)] ??
        (404, {'errcode': 'M_NOT_FOUND'});
    server.overrides['/register/available'] = (_) => name;
    server.overrides['/keys/query'] = (call) => (
      200,
      {
        'device_keys': {
          for (final user in (call.body['device_keys']! as Map).keys)
            user: <String, Object?>{},
        },
        'master_keys': {
          for (final MapEntry(key: user, value: key) in keys.entries)
            user: {
              'user_id': user,
              'usage': ['master'],
              'keys': {'ed25519:$key': key},
            },
        },
      },
    );
  }

  Future<BridgeRegistry> openRegistry() =>
      BridgeRegistry.open(account.bridges, account.bridges, _book);

  Future<BridgeCandidate> look(BridgeRegistry registry) async =>
      (await BridgeSearch(
        account.bridges,
        _book,
        registry,
      ).typed(_bot, _whatsapp))!;

  group('the marks of rooms', () {
    test('are read for rooms that nobody has opened', () async {
      await joins({
        '!a:example.test': _room([_mark(), _mark(type: 'uk.half-shot.bridge')]),
        '!b:example.test': _room([], heroes: [_bot]),
        '!c:example.test': _room([_mark()], joined: 90),
      });
      await account.close();
      account = await storage.openAccount(httpClient: server);
      final client = account.sdkClient!;
      expect(client.rooms.every((room) => room.partial), isTrue);
      final rooms = await account.bridges.markedRooms();
      expect(rooms.map((room) => room.id), [
        '!a:example.test',
        '!c:example.test',
      ]);
      final first = rooms.first.marks.first;
      expect(rooms.first.marks, hasLength(2));
      expect(
        (first.sender, first.bot, first.protocol),
        (_bot, _bot, 'whatsapp'),
      );
      expect(first.name!.value, 'WhatsApp');
      expect(rooms.first.others, {_bot, _ghost});
      expect(rooms.last.others, isNull, reason: 'only two of 89 are named');
      expect(client.rooms.every((room) => room.partial), isTrue);
      expect(await account.bridges.privateContacts(), {_bot});
    });

    test('of an invitation count neither before nor after joining', () async {
      // Whoever invites can write any sender into these.
      const chat = '!evil:example.test';
      server.pushInvite(
        chat: chat,
        inviter: _bot,
        state: [
          for (final part in [_mark()])
            {...part}
              ..remove('event_id')
              ..remove('origin_server_ts'),
          {
            'type': 'uk.half-shot.bridge',
            'sender': _bot,
            'state_key': 'a',
            'event_id': '\$claimed',
            'content': _mark()['content'],
          },
        ],
      );
      await until(
        account.directory.entryUpdates,
        () => account.directory.entries,
        (entries) => entries.invitations.isNotEmpty,
      );
      expect(await account.bridges.markedRooms(), isEmpty);
      expect(await account.bridges.privateContacts(), isEmpty);
      await joins({
        chat: _room([], heroes: ['@mallory:example.test']),
      });
      expect(await account.bridges.markedRooms(), isEmpty);
    });

    test('are taken apart whatever is in them', () async {
      var deep = <String, Object?>{};
      for (var i = 0; i < 1100; i++) {
        deep = {'a': deep};
      }
      Map<String, Object?> odd(Map<String, Object?> content, String key) =>
          event('m.bridge', content, sender: _ghost, stateKey: key);
      await joins({
        '!a:example.test': _room([
          _mark(),
          odd({}, 'a'),
          odd({'bridgebot': _bot}, 'b'),
          odd({'bridgebot': _bot, 'protocol': 'whatsapp'}, 'c'),
          odd({
            'bridgebot': [_bot],
            'protocol': {'id': 'whatsapp'},
          }, 'd'),
          odd({
            'bridgebot': _bot,
            'protocol': {'id': 7},
          }, 'e'),
          odd({
            'bridgebot': _bot,
            'protocol': {'id': 'x' * 5000},
          }, 'f'),
          odd({
            'bridgebot': _bot,
            'protocol': {
              'id': 'fine',
              'displayname': ['x'],
            },
          }, 'g'),
          odd({
            'bridgebot': _bot,
            'protocol': {'id': 'deep'},
            'more': deep,
          }, "it's|h"),
          // Looks like one by its key alone.
          event('org.example', {
            'bridgebot': _bot,
            'protocol': {'id': 'false'},
          }, stateKey: '|m.bridge|'),
        ]),
      });
      final marks = (await account.bridges.markedRooms()).single.marks;
      expect({for (final mark in marks) mark.protocol}, {'whatsapp', 'fine'});
      expect(marks.firstWhere((mark) => mark.protocol == 'fine').name, isNull);
    });

    test('of one who writes thousands hide nobody', () async {
      await joins({
        '!a:example.test': _room([
          for (var i = 0; i < 3000; i++)
            _mark(by: _ghost, protocol: 'net$i', key: '$i'),
          _mark(),
        ]),
      });
      final marks = (await account.bridges.markedRooms()).single.marks;
      expect(marks, hasLength(11));
      expect(marks.where((mark) => mark.sender == _bot), hasLength(1));
    });
  });

  group('the server says of a bot', () {
    test('whether it is there', () async {
      answers(
        profiles: {
          _bot: (200, {'displayname': 'WhatsApp bridge bot'}),
          '@odd:example.test': (
            200,
            {
              'displayname': ['x'],
            },
          ),
          '@closed:example.test': (403, {'errcode': 'M_FORBIDDEN'}),
          '@busy:example.test': (429, {'errcode': 'M_LIMIT_EXCEEDED'}),
          '@broken:example.test': (200, 'no JSON'),
          // What Synapse says of somebody who does not exist.
          '@gone:example.test': (404, {'errcode': 'M_UNKNOWN'}),
          '@gone:elsewhere.test': (404, {'errcode': 'M_UNKNOWN'}),
          '@strange:example.test': (404, 'nothing here'),
        },
      );
      Future<Existence> of(String user) async =>
          (await account.bridges.profileOf(user)).existence;
      expect((await account.bridges.profileOf(_bot)).name, startsWith('What'));
      expect(await of('@odd:example.test'), Existence.there);
      expect(await of('@nobody:example.test'), Existence.missing);
      expect(await of('@gone:example.test'), Existence.missing);
      expect(await of('@gone:elsewhere.test'), Existence.unknown);
      expect(await of('@nobody:elsewhere.test'), Existence.unknown);
      expect(await of('@closed:example.test'), Existence.unknown);
      expect(await of('@busy:example.test'), Existence.limited);
      expect(await of('nobody'), Existence.unknown);
      // No answer that can be read is none at all, never "missing".
      for (final id in ['@broken:example.test', '@strange:example.test']) {
        expect(
          await of(id).onError<AccountException>((_, _) => Existence.unknown),
          Existence.unknown,
        );
      }
    });

    test('to whom its name belongs', () async {
      for (final (answer, state) in [
        ((400, {'errcode': 'M_EXCLUSIVE'}), NameState.reserved),
        ((400, {'errcode': 'M_USER_IN_USE'}), NameState.ordinary),
        ((200, {'available': true}), NameState.free),
        ((200, <String, Object?>{}), NameState.unknown),
        ((400, {'errcode': 'M_INVALID_USERNAME'}), NameState.unknown),
        ((403, {'errcode': 'M_FORBIDDEN'}), NameState.refused),
        ((429, {'errcode': 'M_LIMIT_EXCEEDED'}), NameState.limited),
        ((404, {'errcode': 'M_UNRECOGNIZED'}), NameState.refused),
      ]) {
        answers(name: answer);
        expect(await account.bridges.nameState('whatsappbot'), state);
      }
      final call = server.called('/register/available').last;
      expect(call.method, 'GET');
      expect(call.url.queryParameters, {'username': 'whatsappbot'});
    });

    test('which identity it has', () async {
      answers(keys: {_bot: 'key'});
      final all = await account.bridges.askIdentities({_bot, _ghost, 'x'});
      expect(all.keys, {_bot, _ghost});
      expect((all[_bot]!.key, all[_bot]!.isChanged), ('key', false));
      expect(all[_ghost]!.key, isNull);
      server.overrides['/keys/query'] = (_) => (200, <String, Object?>{});
      expect(await account.bridges.askIdentities({_bot}), isEmpty);
      expect(await account.bridges.askIdentities({}), isEmpty);
    });
  });

  test('looking for bots writes nothing to anybody', () async {
    answers(
      profiles: {_bot: (200, <String, Object?>{})},
      name: (400, {'errcode': 'M_EXCLUSIVE'}),
      keys: {_bot: 'key'},
    );
    await joins({
      '!a:example.test': _room([_mark()]),
      '!b:example.test': _room([], heroes: [_bot]),
    });
    server.calls.clear();
    final registry = await openRegistry();
    final search = BridgeSearch(account.bridges, _book, registry);
    final found = await search.find().last;
    final one = found.candidates.single;
    expect(one.evidence, Evidence.values.toSet()..remove(Evidence.typedByUser));
    expect((one.use!.chats, one.use!.people), (1, 1));
    expect(found.unanswered, isEmpty);
    await search.typed('@other:example.test', _whatsapp);
    await registry.review();
    expect(
      {
        for (final call in server.calls)
          if (call.method != 'GET') '${call.method} ${call.path}',
        // The device's own keys, which every session sends.
      }..remove('POST /keys/upload'),
      {'POST /keys/query'},
    );
    expect(registry.bridges, isEmpty);
    expect(await storage.dump(), isNot(contains('"evidence"')));
  });

  group('a confirmed bridge', () {
    test('is kept, and goes with the session', () async {
      answers(
        profiles: {_bot: (200, <String, Object?>{})},
        keys: {_bot: 'key'},
      );
      final registry = await openRegistry();
      final bridge = await registry.confirm(await look(registry));
      expect(bridge.id.value, matches(RegExp(r'^[\w-]{22}$')));
      await account.close();
      expect(registry.holds(bridge), isFalse);
      account = await storage.openAccount(httpClient: server);
      final again = await openRegistry();
      expect(again.bridges.single.bridge.id, bridge.id);
      expect(again.holds(again.bridges.single.bridge), isTrue);
      await until(
        account.states,
        () => account.state,
        (state) => state == AccountState.online,
      );
      await account.signOut(loseKeys: true);
      expect(again.bridges, isEmpty);
      expect(await storage.dump(), isNot(contains(bridge.id.value)));
      await account.signInTo(server);
      expect((await openRegistry()).bridges, isEmpty);
    });

    test('stops when its bot names another service', () async {
      answers(profiles: {_bot: (200, <String, Object?>{})});
      final registry = await openRegistry();
      final bridge = await registry.confirm(await look(registry));
      await joins({
        '!a:example.test': _room([
          _mark(),
          _mark(by: '@mallory:example.test', protocol: 'signal', key: 'b'),
        ]),
      });
      await registry.review();
      expect(registry.holds(bridge), isTrue);
      expect(
        registry.madeBy(
          (await account.bridges.markedRooms()).single.marks.firstWhere(
            (mark) => mark.protocol == 'whatsapp',
          ),
        ),
        bridge,
      );
      final stopped = registry.changes.firstWhere(
        (all) => all.single.stop != null,
      );
      server.pushOther('join', '!a:example.test', {
        'timeline': {
          'events': [_mark(protocol: 'signal')],
          'limited': false,
          'prev_batch': 'b',
        },
      });
      expect((await stopped).single.stop!.announced, {'signal'});
      expect(registry.holds(bridge), isFalse);
    });

    test('stops when the identity of its bot changes', () async {
      answers(
        profiles: {_bot: (200, <String, Object?>{})},
        keys: {_bot: 'key'},
      );
      await joins({
        '!a:example.test': _room([encryption()], heroes: [_bot]),
      });
      final client = account.sdkClient! as MatrixClient;
      await client.updateUserDeviceKeys(additionalUsers: {_bot});
      final registry = await openRegistry();
      final bridge = await registry.confirm(await look(registry));
      expect(registry.holds(bridge), isTrue);

      answers(
        profiles: {_bot: (200, <String, Object?>{})},
        keys: {_bot: 'other'},
      );
      final stopped = registry.changes.firstWhere(
        (all) => all.single.stop != null,
      );
      server.pushDevicesChanged(_bot);
      final stop = (await stopped).single.stop!;
      expect(stop.hasOtherIdentity, isTrue);
      expect(client.changedIdentityOf(_bot), 'other');

      final again = await registry.confirmAgain(bridge.id, seen: stop);
      expect(registry.holds(again), isTrue);
      expect(client.changedIdentityOf(_bot), isNull, reason: 'one question');
      await expectLater(
        account.bridges.acceptIdentity(_bot, 'key'),
        failsWith(AccountFailure.identityChanged),
      );
      await expectLater(
        account.bridges.acceptIdentity(userId, 'key'),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('a new identity that only the server has told yet', () async {
      answers(
        profiles: {_bot: (200, <String, Object?>{})},
        keys: {_bot: 'key'},
      );
      await joins({
        '!a:example.test': _room([encryption()], heroes: [_bot]),
      });
      final client = account.sdkClient! as MatrixClient;
      await client.updateUserDeviceKeys(additionalUsers: {_bot});
      answers(
        profiles: {_bot: (200, <String, Object?>{})},
        keys: {_bot: 'other'},
      );
      final registry = await openRegistry();
      final one = await look(registry);
      expect(one.warnings, {CandidateWarning.identityChanged});
      expect(client.changedIdentityOf(_bot), 'other');
      final bridge = await registry.confirm(one, accepted: one.warnings);
      expect(registry.holds(bridge), isTrue);
    });
  });

  test('two accounts do not see the bridges of each other', () async {
    final db = storage.opened['matrix_work']!;
    final store = account.bridges;
    answers(profiles: {_bot: (200, <String, Object?>{})});
    final registry = await openRegistry();
    await registry.confirm(await look(registry));
    expect(await store.readBridges(), hasLength(1));
    await db.rawUpdate("UPDATE bridges SET account_id = '@bob:example.test'");
    expect(await store.readBridges(), isEmpty);
    await store.writeBridges(const [], removed: 'x');
    expect(await db.query('bridges'), hasLength(1));
    // One that cannot be read does not keep the user from confirming again.
    await db.rawUpdate("UPDATE bridges SET account_id = ?, shown = 'broken'", [
      userId,
    ]);
    registry.close();
    final next = await openRegistry();
    expect(next.bridges, isEmpty);
    final again = await next.confirm(await look(next));
    expect((await db.query('bridges')).single['id'], again.id.value);
  });

  test('without a session nothing is known and nothing is asked', () async {
    await account.signOut(loseKeys: true);
    server.calls.clear();
    final registry = await openRegistry().then<BridgeRegistry?>(
      (registry) => registry,
      onError: (_) => null,
    );
    expect(registry, isNull);
    expect(account.bridges.newBridgeId(), isNot(account.bridges.newBridgeId()));
    await expectLater(
      account.bridges.markedRooms(),
      failsWith(AccountFailure.wrongState),
    );
    expect(server.calls, isEmpty);
  });

  test(
    'a workplace device keeps them, and one that is removed is gone',
    () async {
      final other = await Storage.temporary(isPlain: true);
      addTearDown(other.delete);
      final work = await _openPlain(other, server);
      addTearDown(work.close);
      await work.signInTo(server);
      answers(profiles: {_bot: (200, <String, Object?>{})});
      final registry = await BridgeRegistry.open(
        work.bridges,
        work.bridges,
        _book,
      );
      final bridge = await registry.confirm(
        (await BridgeSearch(
          work.bridges,
          _book,
          registry,
        ).typed(_bot, _whatsapp))!,
      );
      bool has(String text) => other.directory.listSync().whereType<File>().any(
        (file) => latin1.decode(file.readAsBytesSync()).contains(text),
      );
      expect(has(bridge.id.value), isTrue);
      await registry.remove(bridge.id);
      expect(has(bridge.id.value), isFalse);
      expect(has(_bot), isFalse);
    },
  );
}

Future<MatrixAccount> _openPlain(Storage storage, FakeServer server) =>
    storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      httpClient: server,
    );
