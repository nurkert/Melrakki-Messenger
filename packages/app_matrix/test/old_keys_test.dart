// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/old_keys.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/bridged_world.dart';
import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _dm = '!dm:example.test';
const _while = Duration(milliseconds: 600);
const _request = '/sendToDevice/m.room_key_request';

/// A key of the bridge that this device never got.
typedef _Lost = ({
  SharedSession session,
  String key,
  Map<String, Object?> event,
});

/// Whom the app asks for the keys of old messages, and when it stops.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;
  late FakeDevice bridge;
  late List<FakeDevice> unsigned;
  late final masters = {
    for (final id in [userId, bot]) id: PkSigning(),
  };
  late final signings = {
    for (final id in [userId, bot]) id: PkSigning(),
  };

  /// What the bridge does when it is asked for a key.
  late void Function(String session) answer;

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    bridge = FakeDevice(bot, 'BRIDGE');
    unsigned = [];
    answer = (_) {};
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    server.overrides['/keys/query'] = (call) => (
      200,
      {
        'device_keys': {
          for (final id
              in (call.body['device_keys']! as Map).keys.cast<String>())
            id: <String, Object?>{
              if (id == bot && !unsigned.contains(bridge))
                bridge.id: bridge.keys(signedBy: signings[bot]),
              if (id == bot)
                for (final device in unsigned) device.id: device.keys(),
            },
        },
        'master_keys': {
          for (final MapEntry(:key, :value) in masters.entries)
            if ((call.body['device_keys']! as Map).containsKey(key))
              key: crossSigningKey(key, value, ['master']),
        },
        'self_signing_keys': {
          for (final MapEntry(:key, :value) in signings.entries)
            if ((call.body['device_keys']! as Map).containsKey(key))
              key: crossSigningKey(key, value, [
                'self_signing',
              ], signedBy: masters[key]),
        },
      },
    );
    server.overrides[_request] = (call) {
      final (:session, to: _) = _askedIn(call);
      Timer(const Duration(milliseconds: 10), () => answer(session));
      return (200, <String, Object?>{});
    };
    world = BridgedWorld(server);
    account = await storage.openAccount(
      httpClient: server,
      loadProfiles: loadBook,
    );
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  _Lost lost(String words, {String by = lena, FakeDevice? from}) {
    final session = (from ?? bridge).newSession();
    final key = session.exported;
    return (
      session: session,
      key: key,
      event: session.hide(
        'm.room.message',
        {'msgtype': 'm.text', 'body': words},
        sender: by,
        chat: _dm,
      ),
    );
  }

  void give(_Lost one) => bridge.send(server, 'm.forwarded_room_key', {
    'algorithm': 'm.megolm.v1.aes-sha2',
    'room_id': _dm,
    'session_id': one.session.id,
    'session_key': one.key,
    'sender_key': (one.event['content']! as Map)['sender_key'],
    'sender_claimed_ed25519_key':
        (bridge.keys()['keys']! as Map)['ed25519:BRIDGE'],
    'forwarding_curve25519_key_chain': <String>[],
  });

  void refuse(String session, String code, {String by = bot}) => server.push({
    'to_device': {
      'events': [
        {
          'type': 'm.room_key.withheld',
          'sender': by,
          'content': {
            'algorithm': 'm.megolm.v1.aes-sha2',
            'room_id': _dm,
            'session_id': session,
            'code': code,
          },
        },
      ],
    },
  });

  List<String> asked() => [
    for (final call in server.called(_request))
      if (call.body.isNotEmpty) _askedIn(call).session,
  ];

  Future<ChatTimeline> open(
    List<_Lost> old, {
    List<String> others = const [bot, lena],
    bool isConfirmed = true,
    bool isProven = true,
    Duration answerWithin = const Duration(seconds: 20),
  }) async {
    server.push({
      'rooms': {
        'join': {_dm: world.room(_dm, others: others, isEncrypted: true)},
      },
    });
    await account.signInTo(server);
    final client = account.sdkClient! as MatrixClient;
    client.oldKeys = OldKeys(
      client,
      pause: const Duration(milliseconds: 10),
      answerWithin: answerWithin,
    );
    if (isProven) {
      await client.trust.noteOwn(
        OwnNote.proven,
        masters[userId]!.publicKey.toBase64(),
      );
    }
    if (isConfirmed) {
      await account.confirm();
      await account.looks(_dm, (chat) => chat.bridge != null);
    }
    final timeline = await account.openTimeline(_dm);
    await timeline.shows((s) => s.bridge?.trust != null);
    world.happens(_dm, events: [for (final one in old) one.event]);
    await timeline.shows(
      (s) =>
          s.messages.where((m) => m.content is UndecryptableContent).length ==
          old.length,
    );
    return timeline;
  }

  Message? said(TimelineState state, String words) =>
      state.messages.where((m) => m.content == TextContent(words)).firstOrNull;

  test('the bridge gives them, one after the other', () async {
    final old = [lost('One'), lost('Two', by: userId), lost('Three', by: bot)];
    answer = (id) => give(old.firstWhere((one) => one.session.id == id));
    final timeline = await open(old);
    final state = await timeline.shows(
      (s) => ['One', 'Two', 'Three'].every((words) => said(s, words) != null),
    );
    // Passed on: nobody can tell by it who has written them.
    for (final words in ['One', 'Two', 'Three']) {
      expect(said(state, words)!.protection, Protection.restored);
    }
    expect(asked(), unorderedEquals([for (final one in old) one.session.id]));
    for (final call in server.called(_request)) {
      expect(_askedIn(call).to, {
        bot: ['BRIDGE'],
      });
    }
    expect(state.bridge!.refusesOldKeys, isFalse);
  });

  test('a no ends it, and only that of the bot counts', () async {
    final old = [for (var i = 0; i < 5; i++) lost('$i')];
    answer = (id) => refuse(id, 'm.unauthorised', by: mallory);
    final timeline = await open(old);
    await comes('a question', () async => asked().isNotEmpty);
    await staysSo(
      () => (asked().length, timeline.state.bridge!.refusesOldKeys),
      (1, false),
      time: _while,
    );
    refuse(asked().single, 'm.unauthorised');
    await timeline.shows((s) => s.bridge!.refusesOldKeys);
    // Also with every further sync, and when the chat is opened anew.
    await timeline.close();
    final again = await account.openTimeline(_dm);
    world.happens(_dm, events: [lost('6').event]);
    await staysSo(() => asked().length, 1, time: _while);
    expect(again.state.bridge!.refusesOldKeys, isTrue);
  });

  test('a key that the bridge does not have ends nothing', () async {
    final old = [lost('One'), lost('Two')];
    answer = (id) => refuse(id, 'm.unavailable');
    final timeline = await open(old);
    await comes('both', () async => asked().length == 2);
    await staysSo(() => asked().length, 2, time: _while);
    expect(timeline.state.bridge!.refusesOldKeys, isFalse);
  });

  test('a silent bridge gets one question, not hundreds', () async {
    await open([
      for (var i = 0; i < 200; i++) lost('$i'),
    ], answerWithin: const Duration(milliseconds: 100));
    await comes('a question', () async => asked().isNotEmpty);
    world.happens(_dm, events: [lost('more').event]);
    await staysSo(() => asked().length, 1, time: _while);
  });

  test('never more than so many at once and in all', () async {
    answer = (id) => refuse(id, 'm.unavailable');
    await open([for (var i = 0; i < 100; i++) lost('$i')]);
    await comes('the first ones', () async => asked().length >= 20);
    for (var i = 0; i < 6; i++) {
      final before = asked().length;
      world.happens(_dm, events: [lost('more $i').event]);
      await comes(
        'the next ones',
        () async =>
            asked().length > before || asked().length == OldKeys.mostAsked,
      );
    }
    await comes('the last', () async => asked().length == OldKeys.mostAsked);
    world.happens(_dm, events: [lost('last').event]);
    await staysSo(() => asked().length, OldKeys.mostAsked, time: _while);
  });

  test('a chat that is opened meanwhile has its turn afterwards', () async {
    await open([lost('One')]);
    await comes('a question', () => asked().length == 1);
    final client = account.sdkClient! as MatrixClient;
    final room = client.getRoomById(const RoomId(_dm))!;
    final events = await client.database.getEventList(room);
    var turns = 0;
    Future<bool> look({required bool isOpening}) => client.oldKeys.look(
      room,
      events,
      isWanted: () => ++turns > 0,
      isOpening: isOpening,
    );
    await look(isOpening: false);
    expect(turns, 0);
    final opening = look(isOpening: true);
    refuse(asked().single, 'm.unavailable');
    await opening;
    expect(turns, isPositive);
  });

  test('nobody is asked for the words of a stranger', () async {
    final theirs = lost(
      'Theirs',
      by: mallory,
      from: FakeDevice(mallory, 'MALLORY'),
    );
    await open([theirs], others: [bot, lena, mallory]);
    await staysSo(asked, isEmpty, time: _while);
  });

  test(
    'no bot that is unsigned, not confirmed, or before this device is',
    () async {
      unsigned.add(bridge);
      final timeline = await open([lost('One')]);
      await staysSo(asked, isEmpty, time: _while);
      await timeline.close();
    },
  );

  test('no bridge that nobody has confirmed', () async {
    await open([lost('One')], isConfirmed: false);
    await staysSo(asked, isEmpty, time: _while);
  });

  test('not before the user has confirmed this device', () async {
    await open([lost('One')], isProven: false);
    await staysSo(asked, isEmpty, time: _while);
  });

  /// Asks once more, as an opened chat does. Whether anything was asked.
  Future<bool> askAgain({OldKeys? keys}) async {
    final client = account.sdkClient! as MatrixClient;
    final room = client.getRoomById(const RoomId(_dm))!;
    return (keys ?? client.oldKeys).look(
      room,
      await client.database.getEventList(room),
      isWanted: () => true,
      isOpening: true,
    );
  }

  test('a key that comes after the question has ended is not taken', () async {
    final one = lost('One');
    final timeline = await open([
      one,
    ], answerWithin: const Duration(milliseconds: 100));
    await comes('a question', () => asked().length == 1);
    // Waits for the end of the one before, and the bridge now rests.
    await askAgain();
    final registry = await account.bridgeRegistry();
    await registry.remove(registry.bridges.single.bridge.id);
    give(one);
    await staysSo(() => said(timeline.state, 'One'), null, time: _while);
  });

  test('a bridge that is stopped meanwhile gets no further question', () async {
    await open([for (var i = 0; i < 3; i++) lost('$i', by: userId)]);
    await comes('a question', () => asked().length == 1);
    final registry = await account.bridgeRegistry();
    await registry.remove(registry.bridges.single.bridge.id);
    refuse(asked().single, 'm.unavailable');
    await staysSo(() => asked().length, 1, time: _while);
  });

  test('a key straight from the bridge is not given up for one that is '
      'passed on', () async {
    final session = bridge.newSession();
    Map<String, Object?> say(String words) => session.hide(
      'm.room.message',
      {'msgtype': 'm.text', 'body': words},
      sender: lena,
      chat: _dm,
    );
    final whole = session.exported;
    final early = say('Early');
    final late = session.keyFromNow;
    final timeline = await open([]);
    answer = (_) => give((session: session, key: whole, event: early));
    bridge.share(session, server, chat: _dm, extra: {'session_key': late});
    world.happens(_dm, events: [early, say('Late')]);
    final state = await timeline.shows((s) => said(s, 'Late') != null);
    expect(said(state, 'Late')!.protection, Protection.bridged);
    await staysSo(
      () => (asked().length, said(timeline.state, 'Late')!.protection),
      (0, Protection.bridged),
      time: _while,
    );
  });

  test('says that it has asked only if it has', () async {
    answer = (id) => refuse(id, 'm.unavailable');
    await open([lost('One')]);
    await comes('a question', () => asked().length == 1);
    await askAgain();
    expect(await askAgain(), isFalse);
  });

  test('the backup is asked for all of them in turn', () async {
    const type = 'm.megolm_backup.v1';
    var changes = 0;
    server.overrides['/room_keys/version'] = (_) => (
      200,
      {
        'algorithm': 'm.megolm_backup.v1.curve25519-aes-sha2',
        'auth_data': {'public_key': 'invented'},
        'count': 1,
        'etag': '${changes++}',
        'version': '1',
      },
    );
    server.overrides['/room_keys/keys/'] = (_) =>
        (404, {'errcode': 'M_NOT_FOUND', 'error': ''});
    final old = [for (var i = 0; i < 50; i++) lost('$i')];
    await open(old, isConfirmed: false);
    server.push({
      'account_data': {
        'events': [
          {
            'type': type,
            'content': {
              'encrypted': {
                'key': {'ciphertext': 'x', 'iv': 'x', 'mac': 'x'},
              },
            },
          },
        ],
      },
    });
    final client = account.sdkClient! as MatrixClient;
    await comes('the note', () => client.accountData[type] != null);
    await client.database.storeSSSSCache(type, 'key', 'x', 'secret');
    final keys = OldKeys(client, backupAgain: Duration.zero);
    Set<String> looked() => {
      for (final call in server.called('/room_keys/keys/'))
        Uri.decodeComponent(call.path.split('/').last),
    };
    final before = looked().length;
    expect(await askAgain(keys: keys), isTrue);
    expect(looked().length - before, lessThanOrEqualTo(20));
    await askAgain(keys: keys);
    await askAgain(keys: keys);
    expect(looked(), {for (final one in old) one.session.id});
  });

  test('a workplace device asks neither the backup nor the bridge', () async {
    await account.close();
    account = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {_dm},
      httpClient: server,
      loadProfiles: loadBook,
    );
    await open([lost('One')]);
    final client = account.sdkClient! as MatrixClient;
    // Nothing but the kind of the device stands in the way.
    expect(client.isOwnProven, isTrue);
    expect(client.bridged!.madeBy(_dm), isNotNull);
    expect(await askAgain(), isFalse);
    await staysSo(asked, isEmpty, time: _while);
  });

  test('says what was written before this device was there', () async {
    final before = lost('Before');
    before.event['origin_server_ts'] = 1000;
    final after = lost('After');
    after.event['origin_server_ts'] = DateTime.now()
        .add(const Duration(minutes: 1))
        .millisecondsSinceEpoch;
    final timeline = await open([before, after]);
    expect(timeline.state.messages.map((m) => m.content), [
      const UndecryptableContent(),
      const UndecryptableContent(isBeforeDevice: true),
    ]);
  });

  test('the list shows a closed one of the user that did not arrive', () async {
    final session = bridge.newSession();
    await open([]);
    bridge.share(session, server, chat: _dm);
    final mine = lost('Mine', by: userId);
    world.happens(
      _dm,
      events: [
        session.hide(
          'm.room.message',
          {'msgtype': 'm.text', 'body': 'Hello'},
          sender: lena,
          chat: _dm,
        ),
        mine.event,
      ],
    );
    await account.looks(
      _dm,
      (c) => c.lastMessage?.content == const TextContent('Hello'),
    );
    world.happens(
      _dm,
      events: [
        event('com.beeper.message_send_status', {
          'm.relates_to': {
            'rel_type': 'm.reference',
            'event_id': mine.event['event_id'],
          },
          'status': 'FAIL_PERMANENT',
          'reason': 'com.beeper.undecryptable_event',
        }, sender: bot),
      ],
    );
    final chat = await account.looks(
      _dm,
      (c) => c.lastMessage?.id == mine.event['event_id'],
    );
    expect(chat.lastMessage!.report!.answer, ServiceAnswer.refused);
  });

  test('the list shows the last one that can be read', () async {
    final session = bridge.newSession();
    await open([]);
    bridge.share(session, server, chat: _dm);
    world.happens(
      _dm,
      events: [
        session.hide(
          'm.room.message',
          {'msgtype': 'm.text', 'body': 'Hello'},
          sender: lena,
          chat: _dm,
        ),
      ],
    );
    bool shows(Chat chat, MessageContent content) =>
        chat.lastMessage?.content == content;
    await account.looks(_dm, (c) => shows(c, const TextContent('Hello')));
    final time = account.chats.single.lastMessage!.time;

    // What the user has written elsewhere is not news.
    world.happens(_dm, events: [lost('Mine', by: userId).event]);
    await staysSo(
      () => account.chats.single.lastMessage?.content,
      const TextContent('Hello'),
      time: _while,
    );
    expect(account.chats.single.lastMessage!.time, time);

    // Something new that cannot be read is told, and counted.
    world.push({
      _dm: {
        'timeline': {
          'events': [lost('New').event],
        },
        'unread_notifications': {'notification_count': 1},
      },
    });
    final chat = await account.looks(
      _dm,
      (c) => c.lastMessage?.content is UndecryptableContent,
    );
    expect(chat.unread, 1);
  });
}

({String session, Map<String, List<String>> to}) _askedIn(Call call) {
  final messages = call.body['messages']! as Map<String, Object?>;
  final each = [for (final to in messages.values) ...(to! as Map).values];
  return (
    session:
        ((each.first as Map)['body'] as Map?)?['session_id'] as String? ?? '',
    to: {
      for (final MapEntry(:key, :value) in messages.entries)
        key: [...(value! as Map).keys.cast<String>()],
    },
  );
}
