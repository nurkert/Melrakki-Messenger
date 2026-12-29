// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_bot_room.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vodozemac/vodozemac.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const _bot = '@bot:example.test';
const _ghosts = {'@service_1:example.test', '@service_2:example.test'};
const _new = '!new:example.test';

/// The room that becomes a group at a service. The rest of it is tested with a
/// real bridge in `integration/bridge_start_test.dart`.
void main() {
  setUpAll(loadLibrary);

  late FakeServer server;
  late Storage storage;
  late MatrixAccount account;
  late List<Map<String, Object?>> members;
  late bool isSeen;
  final path = '/rooms/${Uri.encodeComponent(_new)}';

  void brings() => server.pushOther('join', _new, {
    'state': {
      'events': [member(userId), encryption()],
    },
  });

  setUp(() async {
    server = FakeServer();
    isSeen = true;
    storage = await Storage.temporary();
    members = [
      member(userId),
      member(_bot),
      for (final ghost in _ghosts) member(ghost, membership: 'invite'),
    ];
    server.overrides['/createRoom'] = (_) {
      if (isSeen) brings();
      return (200, {'room_id': _new});
    };
    server.overrides['$path/members'] = (_) => (200, {'chunk': members});
    server.overrides['$path/state/m.room.power_levels'] = (call) =>
        call.method == 'GET'
        ? (
            200,
            {
              'users': {userId: 100},
              'state_default': 50,
            },
          )
        : (200, {'event_id': r'$levels'});
    account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Future<GroupRoom> make({
    bool holds = true,
    Duration patience = const Duration(milliseconds: 300),
  }) => account.botChats.makeGroupRoom(
    _bot,
    _ghosts,
    name: 'Garden',
    isComplaint: (_) => false,
    holds: () => holds,
    patience: patience,
  );

  Matcher failsWith(FailReason reason) =>
      throwsA(isA<BridgeFailure>().having((e) => e.reason, 'reason', reason));

  test('has the chosen people, and the bot may do its work there', () async {
    final room = await make();
    expect(room.chat, _new);
    final asked = server.called('/createRoom').single.body;
    expect(asked['invite'], [_bot, ..._ghosts]);
    // As a private chat the bridge would make one of it.
    expect(asked['is_direct'], isNot(isTrue));
    expect('${asked['initial_state']}', contains('m.megolm.v1.aes-sha2'));
    final levels = server
        .called('$path/state/m.room.power_levels')
        .lastWhere((call) => call.method == 'PUT')
        .body;
    expect(levels['users'], {userId: 100, _bot: 100});
    // Nobody sees it before the group is there.
    expect(account.chats, isEmpty);
    room.leaveOpen();

    final talk = room.talk as MatrixBotRoom;
    bool isSafe(Set<String> joined, Set<String> invited) =>
        talk.isSafe((joined: joined, invited: invited));
    expect(isSafe({userId, _bot}, _ghosts), isTrue);
    expect(isSafe({userId, _bot, ..._ghosts}, {}), isTrue);
    expect(isSafe({userId, _bot}, {_ghosts.first}), isFalse);
    expect(isSafe({userId, _bot, '@m:example.test'}, _ghosts), isFalse);
    expect(isSafe({userId, _bot}, {..._ghosts, '@m:example.test'}), isFalse);
    expect(isSafe({userId}, {_bot, ..._ghosts}), isFalse);
  });

  for (final (what, reason, change) in [
    (
      'one too many',
      FailReason.chatNotSafe,
      () => members.add(member('@mallory:example.test')),
    ),
    ('one too few', FailReason.unreachable, () => members.removeLast()),
    ('without the bot', FailReason.unreachable, () => members.removeAt(1)),
  ]) {
    test('$what: nothing is sent, and the room is left', () async {
      change();
      await expectLater(make(), failsWith(reason));
      expect(server.called('$path/leave'), hasLength(1));
      expect(server.called('$path/send/'), isEmpty);
    });
  }

  Future<void> isLeft() async {
    for (var i = 0; server.called('$path/leave').isEmpty; i++) {
      expect(i, lessThan(100), reason: 'the room is never left');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('a room that the news bring late is left all the same', () async {
    isSeen = false;
    await expectLater(make(), failsWith(FailReason.unreachable));
    brings();
    await isLeft();
    expect(account.chats, isEmpty);
  });

  test('the program ends before the command: left at the next start', () async {
    await make();
    expect(server.called('$path/leave'), isEmpty);
    await account.close();
    account = await storage.openAccount(httpClient: server);
    server.push({});
    await isLeft();
    expect(account.chats, isEmpty);
  });

  test('once the command has left, the room is never left again', () async {
    final device = FakeDevice(_bot, 'BOT');
    final (main, own) = (PkSigning(), PkSigning());
    server.overrides['/keys/query'] = (call) => (
      200,
      {
        'device_keys': {
          for (final id in (call.body['device_keys']! as Map).keys)
            id as String: {if (id == _bot) 'BOT': device.keys(signedBy: own)},
        },
        'master_keys': {
          _bot: crossSigningKey(_bot, main, ['master']),
        },
        'self_signing_keys': {
          _bot: crossSigningKey(_bot, own, ['self_signing'], signedBy: main),
        },
      },
    );
    server.overrides['/keys/claim'] = (_) => (200, device.claim());
    server.overrides['$path/send/'] = (_) => (200, {'event_id': r'$line'});
    final room = await make();
    room.talk.events.listen((_) {});
    final id = await room.talk.send(
      const Secret('create-group'),
      mustVanish: false,
      mayBeReadable: false,
      isWanted: () => true,
    );
    expect(id, r'$line');
    room.keep();
    server.push({});
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(server.called('$path/leave'), isEmpty);
  });

  test('another new chat at the same moment stays in sight', () async {
    const other = '!other:example.test';
    isSeen = false;
    final making = make(patience: const Duration(seconds: 3))
        .then<void>((_) {}, onError: (_) {});
    for (var i = 0; server.called('/createRoom').isEmpty && i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    server.pushOther('join', other, {
      'summary': {
        'm.joined_member_count': 1,
        'm.invited_member_count': 1,
        'm.heroes': ['@ben:example.test'],
      },
      'state': {
        'events': [
          event('m.room.create', {'room_version': '10'}, stateKey: ''),
          member(userId),
          member('@ben:example.test', membership: 'invite'),
        ],
      },
    });
    await account.chatUpdates
        .firstWhere((all) => all.any((one) => one.id == other))
        .timeout(const Duration(seconds: 2));
    await making;
  });

  test('nobody is invited without the yes of the user', () async {
    await expectLater(make(holds: false), failsWith(FailReason.notConfirmed));
    expect(server.called('/createRoom'), isEmpty);
  });
}
