// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';

import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/test_accounts.dart';

const _service = ServiceId('example');

/// A profile for which [name] is the usual name of the bot.
ProfileBook _bookFor(String name) => ProfileBook.read({
  'example.json': jsonEncode({
    'schema': 1,
    'id': 'example',
    'service': {'id': 'example', 'name': 'Example'},
    'identify': {
      'bots': [name, '$name-other'],
      'protocols': ['example'],
      'ghosts': 'example_.+',
    },
    'prefix': {'default': '!ex'},
  }),
});

/// Finding and trusting a bot against a real server without any bridge: there
/// the bot is an account like any other.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  final accounts = TestAccounts();

  Future<void> joins(MatrixAccount account, String room) async {
    await eventually(
      'the invitation',
      () async =>
          account.directory.entries.invitations.any((i) => i.chatId == room)
          ? true
          : null,
    );
    await account.directory.accept(room);
  }

  Future<void> marks(RawUser by, String room, String bot, String protocol) =>
      by.call(
        'PUT',
        '/rooms/${Uri.encodeComponent(room)}/state/m.bridge/$protocol',
        {
          'bridgebot': bot,
          'protocol': {'id': protocol},
        },
      );

  test('nobody hears that they were looked for', () async {
    final bot = await RawUser.signUp('bot');
    final before = await bot.call('GET', '/sync');
    final line = Meddler();
    final account = await accounts.signIn(await register('alice'), line: line);
    await eventually(
      'the own keys',
      () async => line.writes('/keys/upload').isEmpty ? null : true,
    );
    line.passed.clear();
    final book = _bookFor(bot.name);
    final registry = await BridgeRegistry.open(
      account.bridges,
      account.bridges,
      book,
    );
    final search = BridgeSearch(account.bridges, book, registry);
    final found = await search.find().last;
    final one = found.candidates.single;
    expect(one.bot, bot.id);
    expect(one.evidence, {Evidence.usualName});
    expect(one.warnings, {CandidateWarning.ordinaryAccount});
    expect(found.unanswered, isEmpty);
    final typed = await search.typed(bot.id, _service);
    expect(typed!.warnings, {CandidateWarning.ordinaryAccount});
    final nobody = await search.typed('@nobody-at-all:localhost', _service);
    expect(nobody!.warnings, {CandidateWarning.notFound});

    expect(
      {
        for (final request in line.passed)
          if (request.method != 'GET' && !request.path.endsWith('/filter'))
            request.path,
      }..remove('/keys/upload'),
      {'/keys/query'},
    );
    final news = await bot.call('GET', '/sync?since=${before['next_batch']}');
    expect(news['rooms'], isNull);
    expect(news['to_device'], isNull);
    final own = RawUser.of(account.sdkClient!);
    expect((await own.call('GET', '/joined_rooms'))['joined_rooms'], isEmpty);
    expect(registry.bridges, isEmpty);
  });

  test('a bot that names another service is stopped at once', () async {
    final bot = await RawUser.signUp('bot');
    final account = await accounts.signIn(await register('alice'));
    final book = _bookFor(bot.name);
    final room = await bot.createRoom(
      invite: [account.identity!.userId],
      name: 'Example',
    );
    await joins(account, room);
    await marks(bot, room, bot.id, 'example');
    await eventually(
      'the mark',
      () async => (await account.bridges.markedRooms()).isEmpty ? null : true,
    );
    final registry = await BridgeRegistry.open(
      account.bridges,
      account.bridges,
      book,
    );
    final one = (await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).find().last).candidates.single;
    expect(one.evidence, {
      Evidence.markedRoom,
      Evidence.usualName,
      Evidence.existingChat,
    });
    final bridge = await registry.confirm(one, accepted: one.warnings);
    expect(
      registry.madeBy(
        (await account.bridges.markedRooms()).single.marks.single,
      ),
      bridge,
    );

    // Somebody else in the room says so first, which changes nothing.
    final mallory = await RawUser.signUp('mallory');
    await bot.call('POST', '/rooms/${Uri.encodeComponent(room)}/invite', {
      'user_id': mallory.id,
    });
    await mallory.join(room);
    await bot.call(
      'PUT',
      '/rooms/${Uri.encodeComponent(room)}/state/m.room.power_levels/',
      {
        // Whoever made the room is above all of these.
        'users': {mallory.id: 50},
      },
    );
    await marks(mallory, room, bot.id, 'forged');
    await eventually(
      'the forged mark',
      () async => (await account.bridges.markedRooms()).single.marks.length == 2
          ? true
          : null,
    );
    expect(registry.holds(bridge), isTrue);

    await marks(bot, room, bot.id, 'other');
    await eventually(
      'the stop',
      () async => registry.bridges.single.stop == null ? null : true,
    );
    expect(registry.holds(bridge), isFalse);
    expect(registry.bridges.single.stop!.announced, {'other'});
  });

  test('a bot with a new identity is stopped until the user agrees', () async {
    final name = await register('bot');
    final bot = await accounts.signIn(name);
    await bot.createIdentity();
    final botId = bot.identity!.userId;
    final line = Meddler();
    final account = await accounts.signIn(await register('alice'), line: line);
    await account.createIdentity();
    final book = _bookFor(name);
    final registry = await BridgeRegistry.open(
      account.bridges,
      account.bridges,
      book,
    );
    final search = BridgeSearch(account.bridges, book, registry);
    final one = (await search.find().last).candidates.single;
    expect(one.identity, bot.identityKey);
    final bridge = await registry.confirm(one, accepted: one.warnings);

    // Before there is any chat, only the server can tell.
    await bot.createIdentity(replace: true);
    await registry.review();
    expect(registry.holds(bridge), isFalse);
    final again = await registry.confirmAgain(
      bridge.id,
      seen: registry.bridges.single.stop!,
    );
    expect(registry.holds(again), isTrue);

    // With an encrypted one it comes by itself.
    // The server tells of the devices of those who are in it.
    await joins(bot, await account.createChat([botId]));
    await eventually(
      'the devices of the bot',
      () async => account.bridges.identityOf(botId)?.key,
    );
    expect(registry.holds(again), isTrue);
    await bot.createIdentity(replace: true);
    await eventually(
      'the stop',
      () async => registry.bridges.single.stop == null ? null : true,
    );
    final stop = registry.bridges.single.stop!;
    expect(stop, BridgeStop(hasOtherIdentity: true, identity: bot.identityKey));

    // The user says yes, but it changes once more before that arrives.
    line.holdsBefore = (request) async {
      if (request.path != '/keys/query') return;
      line.holdsBefore = null;
      await bot.createIdentity(replace: true);
    };
    await expectLater(
      registry.confirmAgain(bridge.id, seen: stop),
      throwsA(
        isA<NotConfirmed>().having(
          (e) => e.reason,
          'reason',
          NotConfirmedReason.changed,
        ),
      ),
    );
    final last = await registry.confirmAgain(
      bridge.id,
      seen: registry.bridges.single.stop!,
    );
    expect(registry.holds(last), isTrue);
    expect(account.bridges.identityOf(botId)!.key, bot.identityKey);
  });
}
