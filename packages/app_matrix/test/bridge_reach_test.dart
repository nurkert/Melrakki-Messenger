// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/bridge_reach.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Event, EventId, EventStatusExtension;
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/bridged_world.dart';
import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _dm = '!dm:example.test';
const _other = '!other:example.test';
const _carol = '@carol:example.test';

/// Somebody with devices, of which the identity has signed some.
final class _Owner {
  _Owner(this.id);

  final String id;
  final master = PkSigning();
  final selfSigning = PkSigning();
  final signed = <FakeDevice>[];
  final unsigned = <FakeDevice>[];

  FakeDevice add(String name, {required bool isSigned}) {
    final device = FakeDevice(id, name);
    (isSigned ? signed : unsigned).add(device);
    return device;
  }

  void sign() {
    signed.addAll(unsigned);
    unsigned.clear();
  }
}

/// Whom a message reaches is what the keys say, whatever anybody claims.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;
  late Map<String, _Owner> owners;

  /// Devices for which the server has no key left.
  late Set<String> exhausted;

  /// How many of the next keys are lost on their way.
  late int broken;

  /// Whether what is sent comes back.
  late bool echoes;

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    owners = {};
    exhausted = {};
    broken = 0;
    echoes = true;
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    // Whatever is sent comes back with the next sync.
    final members = server.overrides['/rooms/']!;
    server.overrides['/rooms/'] = (call) {
      final parts = call.path.split('/');
      if (parts.length < 6 || parts[3] != 'send') return members(call);
      final id = '\$sent-${parts.last}';
      if (!echoes) return (200, {'event_id': id});
      Timer(
        const Duration(milliseconds: 20),
        () => world.happens(
          Uri.decodeComponent(parts[2]),
          events: [
            {
              ...event(
                parts[4],
                call.body,
                unsigned: {'transaction_id': parts.last},
              ),
              'event_id': id,
            },
          ],
        ),
      );
      return (200, {'event_id': id});
    };
    server.overrides['/keys/query'] = (call) {
      final asked = (call.body['device_keys']! as Map).keys.cast<String>();
      final known = [
        for (final id in asked)
          if (owners[id] case final one? when one.signed.isNotEmpty) one,
      ];
      return (
        200,
        {
          'device_keys': {
            for (final id in asked)
              id: {
                for (final d in owners[id]?.signed ?? const <FakeDevice>[])
                  d.id: d.keys(signedBy: owners[id]!.selfSigning),
                for (final d in owners[id]?.unsigned ?? const <FakeDevice>[])
                  d.id: d.keys(),
              },
          },
          'master_keys': {
            for (final one in known)
              one.id: crossSigningKey(one.id, one.master, ['master']),
          },
          'self_signing_keys': {
            for (final one in known)
              one.id: crossSigningKey(one.id, one.selfSigning, [
                'self_signing',
              ], signedBy: one.master),
          },
        },
      );
    };
    server.overrides['/keys/claim'] = (call) {
      final keys = <String, Map<String, Object?>>{};
      for (final MapEntry(key: user as String, value: devices)
          in (call.body['one_time_keys']! as Map).entries) {
        for (final id in (devices as Map).keys) {
          if (exhausted.contains(id)) continue;
          final device = [
            ...?owners[user]?.signed,
            ...?owners[user]?.unsigned,
          ].firstWhere((d) => d.id == id);
          final answer = device.claim()['one_time_keys']! as Map;
          (keys[user] ??= {}).addAll((answer[user] as Map).cast());
        }
      }
      return (200, {'one_time_keys': keys});
    };
    server.overrides['/sendToDevice/m.room.encrypted'] = (_) => broken-- > 0
        ? (500, {'errcode': 'M_UNKNOWN'})
        : (200, <String, Object?>{});
    account = await storage.openAccount(
      httpClient: server,
      loadProfiles: loadBook,
    );
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  _Owner owner(String id) => owners[id] ??= _Owner(id);

  Future<ChatTimeline> open(
    Map<String, Map<String, Object?>> rooms, {
    bool isConfirmed = false,
  }) async {
    server.push({
      'rooms': {'join': rooms},
    });
    await account.signInTo(server);
    if (isConfirmed) {
      await account.confirm();
      await account.looks(_dm, (chat) => chat.bridge != null);
    }
    final timeline = await account.openTimeline(_dm);
    // Until everybody's devices are known.
    await timeline.shows(
      (s) =>
          s.unreached != null || s.issues.isNotEmpty || s.bridge?.trust != null,
    );
    return timeline;
  }

  /// Which devices were given a key, by the calls to the server after [from].
  List<(String, String)> given([int from = 0]) => [
    for (final call in server.calls.skip(from))
      if (call.path.startsWith('/sendToDevice/m.room.encrypted'))
        for (final MapEntry(key: user, value: devices)
            in (call.body['messages']! as Map).entries)
          for (final device in (devices as Map).keys) ('$user', '$device'),
  ];

  Message said(ChatTimeline timeline, String words) => timeline.state.messages
      .firstWhere((m) => m.content == TextContent(words));

  /// Sends [words] and waits until the server has given them back.
  Future<Message> say(
    ChatTimeline timeline,
    String words, {
    SendTarget target = SendTarget.main,
  }) async {
    await timeline.send(words, target: target);
    bool isIt(Message m) =>
        m.content == TextContent(words) && m.id.startsWith(r'$sent-');
    await timeline.shows((s) => s.messages.any(isIt));
    if (echoes) {
      // The copy of the server takes the place of ours, which knows less.
      final client = account.sdkClient! as MatrixClient;
      final id = timeline.state.messages.firstWhere(isIt).id;
      Event? stored;
      await comes('the copy of the server', () async {
        for (final room in client.rooms) {
          stored ??= await client.database.getEventById(EventId(id), room);
        }
        if (stored?.status.isSynced ?? false) return true;
        stored = null;
        return false;
      });
      await timeline.shows(
        (s) => s.messages
            .where(isIt)
            .any((m) => m.unreached == client.unreachedOf(stored!)),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return timeline.state.messages.firstWhere(isIt);
  }

  Set<(String, RecipientProblem)> issues(ChatTimeline timeline) => {
    for (final issue in timeline.state.issues) (issue.userId, issue.problem),
  };

  Future<void> signTheBridge(ChatTimeline timeline) async {
    owner(bot).sign();
    server.pushDevicesChanged(bot);
    await timeline.shows((s) => s.bridge?.trust == BridgeTrust.signed);
  }

  test('nobody has a device, and there is no bridge', () async {
    final timeline = await open({
      _dm: world.room(_dm, others: [ben], marks: [], isEncrypted: true),
    });
    expect(timeline.state.unreached, Unreached.everybody);
    expect(timeline.state.bridge, isNull);
    expect(issues(timeline), {(ben, RecipientProblem.noKeys)});
    final message = await say(timeline, 'Hello');
    expect(message.delivery, Delivery.sent);
    expect(message.unreached, Unreached.everybody);
    // Also while there is only our own copy, which says nothing of its key.
    echoes = false;
    expect((await say(timeline, 'Again')).unreached, Unreached.everybody);
    // With the picture that everybody else sees too.
    const face = 'mxc://example.test/ben';
    world.happens(
      _dm,
      events: [
        event(
          'm.room.member',
          {'membership': 'join', 'displayname': 'Ben', 'avatar_url': face},
          sender: ben,
          stateKey: ben,
        ),
      ],
    );
    await timeline.shows((s) => s.issues.single.pictureId == face);
    // It is not said of what others write.
    world.happens(_dm, events: [text('Hi', sender: ben)]);
    final theirs = await timeline.shows(
      (s) => s.messages.any((m) => m.senderId == ben),
    );
    expect(theirs.messages.first.unreached, isNull);
  });

  test('a chat of the user alone, and one without encryption', () async {
    const readable = '!open:example.test';
    final timeline = await open({
      _dm: world.room(_dm, others: [ben], marks: [], isEncrypted: true),
      _other: world.room(_other, others: [], marks: [], isEncrypted: true),
      readable: world.room(readable),
    });
    await timeline.close();
    final alone = await account.openTimeline(_other);
    expect((await say(alone, 'Note')).unreached, isNull);
    expect(alone.state.unreached, isNull);
    final other = await account.openTimeline(readable);
    expect((await say(other, 'Hello')).unreached, isNull);
    expect(other.state.unreached, isNull);
    expect(other.state.bridge?.trust, isNull);
    expect(other.state.issues, isEmpty);
  });

  test('an unsigned bridge that nobody has confirmed', () async {
    owner(bot).add('BRIDGE', isSigned: false);
    final timeline = await open({_dm: world.room(_dm, isEncrypted: true)});
    final TimelineState(:bridge, :unreached) = timeline.state;
    expect(unreached, Unreached.everybody);
    expect(bridge!.service, isNull);
    expect(bridge.bot.id, bot);
    expect(bridge.trust, BridgeTrust.unsigned);
    expect(bridge.unsigned.single.id, 'BRIDGE');
    // Not left out because of a claim.
    expect(issues(timeline), {(lena, RecipientProblem.noKeys)});
    expect((await say(timeline, 'One')).unreached, Unreached.everybody);
    expect(given(), isEmpty);

    // It is signed, and at once all is well for what comes.
    await signTheBridge(timeline);
    expect(timeline.state.unreached, isNull);
    expect((await say(timeline, 'Two')).unreached, isNull);
    expect(given(), [(bot, 'BRIDGE')]);
    // The key opens nothing of what came before it.
    expect(said(timeline, 'One').unreached, Unreached.everybody);
  });

  test('a confirmed bridge: its people are no issue, a stranger is', () async {
    owner(bot).add('BRIDGE', isSigned: false);
    final timeline = await open({
      _dm: world.room(_dm, isEncrypted: true),
    }, isConfirmed: true);
    expect(timeline.state.bridge!.service, 'WhatsApp');
    expect(timeline.state.unreached, Unreached.everybody);
    expect(issues(timeline), isEmpty);

    owner(mallory).add('MALLORY', isSigned: true);
    world.happens(_dm, changes: {mallory: 'join'});
    // Somebody reads it, but nobody at the service.
    await timeline.shows((s) => s.unreached == Unreached.service);
    expect((await say(timeline, 'One')).unreached, Unreached.service);
    expect(given(), [(mallory, 'MALLORY')]);

    // One more from the bridge, and one who only looks like it.
    world.happens(_dm, changes: {ben: 'join', abroad: 'join'});
    await timeline.shows((s) => s.issues.isNotEmpty);
    expect(issues(timeline), {(abroad, RecipientProblem.noKeys)});
  });

  test('no word of the bridge takes the place of what the keys say', () async {
    owner(bot).add('BRIDGE', isSigned: false);
    final timeline = await open({
      _dm: world.room(_dm, isEncrypted: true),
    }, isConfirmed: true);
    final one = await say(timeline, 'One');
    expect(one.unreached, Unreached.everybody);
    world.happens(
      _dm,
      events: [
        event('com.beeper.message_send_status', {
          'm.relates_to': {'rel_type': 'm.reference', 'event_id': one.id},
          'status': 'SUCCESS',
        }, sender: bot),
        event('m.room.message', {
          'msgtype': 'm.text',
          'body': 'After it',
        }, sender: lena),
      ],
    );
    await timeline.shows(
      (s) => s.messages.first.content == const TextContent('After it'),
    );
    expect(said(timeline, 'One').unreached, Unreached.everybody);
    expect(said(timeline, 'One').report, isNull);
  });

  test('a bot without any device', () async {
    final timeline = await open({
      _dm: world.room(_dm, isEncrypted: true),
    }, isConfirmed: true);
    expect(timeline.state.bridge!.trust, BridgeTrust.noDevice);
    expect(timeline.state.unreached, Unreached.everybody);
    expect(issues(timeline), isEmpty);
  });

  test('an old device beside the one that reads', () async {
    owner(bot)
      ..add('NOW', isSigned: true)
      ..add('BEFORE', isSigned: false);
    final timeline = await open({_dm: world.room(_dm, isEncrypted: true)});
    expect(timeline.state.bridge!.isDeaf, isFalse);
    expect(timeline.state.unreached, isNull);
    // Anybody could say that they are a bridge, so it stays named.
    expect(issues(timeline), {
      (bot, RecipientProblem.someDevices),
      (lena, RecipientProblem.noKeys),
    });
    await account.confirm();
    await timeline.shows((s) => s.bridge?.service != null);
    expect(issues(timeline), isEmpty);
  });

  test('who is called a bridge without being confirmed', () async {
    owner(bot).add('BRIDGE', isSigned: false);
    owner(mallory).add('MALLORY', isSigned: false);
    owner(abroad).add('ABROAD', isSigned: false);
    owner(_carol).add('CAROL', isSigned: true);
    final cases = <String, (List<String>, Map<String, Object?>, String?)>{
      'its own word': ([bot, lena], markBy(bot), bot),
      'the word of another': ([bot, mallory, lena], markBy(mallory), null),
      'a member of another server': (
        [abroad, lena],
        markBy(abroad, names: abroad),
        null,
      ),
      'one who has left': ([lena], markBy(bot), null),
      'one among people with devices': (
        [mallory, _carol],
        markBy(mallory, names: mallory),
        null,
      ),
      // That can be faked, and wins nothing.
      'one with somebody who has none': (
        [mallory, _carol, ben],
        markBy(mallory, names: mallory),
        mallory,
      ),
    };
    server.push({
      'rooms': {
        'join': {
          for (final (i, (others, mark, _)) in cases.values.indexed)
            '!c$i:example.test': world.room(
              '!c$i:example.test',
              others: others,
              marks: [mark],
              isEncrypted: true,
            ),
        },
      },
    });
    await account.signInTo(server);
    for (final (i, MapEntry(key: name, value: (_, _, called)))
        in cases.entries.indexed) {
      final timeline = await account.openTimeline('!c$i:example.test');
      final state = await timeline.shows((s) => s.issues.isNotEmpty);
      expect(state.bridge?.bot.id, called, reason: name);
      expect(state.bridge?.service, isNull, reason: name);
      await timeline.close();
    }
  });

  test('what another device of the user has sent', () async {
    final timeline = await open({
      _dm: world.room(_dm, others: [ben], marks: [], isEncrypted: true),
    });
    final other = owner(userId).add('PHONE', isSigned: false);
    final session = other.shareSession(server, chat: _dm);
    world.happens(_dm, events: [session.message('Hi', sender: userId)]);
    final state = await timeline.shows(
      (s) => s.messages.any((m) => m.content == const TextContent('Hi')),
    );
    // Only that device knows whom it gave the key.
    expect(state.messages.first.delivery, Delivery.sent);
    expect(state.messages.first.unreached, isNull);
  });

  test('no claim makes anything look better', () async {
    final random = Random(6);
    const people = [mallory, abroad, _carol, lena, ben, bot];
    // Only Carol can read.
    owner(mallory).add('MALLORY', isSigned: false);
    owner(abroad).add('ABROAD', isSigned: false);
    owner(_carol).add('CAROL', isSigned: true);
    final rooms = <String, Map<String, Object?>>{};
    final here = <String, Set<String>>{};
    for (var i = 0; i < 60; i++) {
      final id = '!r$i:example.test';
      final others = {
        for (final one in people)
          if (random.nextBool()) one,
      };
      if (others.isEmpty) others.add(mallory);
      String any() => people[random.nextInt(people.length)];
      here[id] = others;
      rooms[id] = world.room(
        id,
        others: [...others],
        isEncrypted: true,
        creator: any(),
        marks: [
          for (var n = random.nextInt(4); n > 0; n--)
            switch (any()) {
              final one => markBy(
                one,
                names: random.nextBool() ? one : any(),
                key: 'k$n',
              ),
            },
        ],
      );
    }
    server.push({
      'rooms': {'join': rooms},
    });
    await account.signInTo(server);
    var claims = 0;
    for (final MapEntry(key: id, value: others) in here.entries) {
      final timeline = await account.openTimeline(id);
      final closed = others.difference({_carol});
      // Everybody who cannot read is named, or calls themself a bridge, and
      // then it is said of the bridge that it cannot.
      Set<String> named(TimelineState state) => {
        for (final issue in state.issues) issue.userId,
        if (state.bridge case final bridge? when bridge.isDeaf) bridge.bot.id,
      };
      final state = await timeline.shows((s) => named(s).containsAll(closed));
      expect(named(state), closed, reason: id);
      expect(state.bridge?.service, isNull, reason: id);
      if (state.bridge != null) claims++;
      expect(
        state.unreached == Unreached.everybody,
        !others.contains(_carol),
        reason: id,
      );
      await timeline.close();
    }
    expect(claims, greaterThan(5), reason: 'otherwise this shows nothing');
  });

  group('compared by hand', () {
    late ChatTimeline timeline;

    BridgeDevice shown() => timeline.state.bridge!.unsigned.single;

    setUp(() async {
      owner(bot).add('BRIDGE', isSigned: false);
      timeline = await open({
        _dm: world.room(_dm, isEncrypted: true),
        _other: world.room(_other, others: [bot, ben], isEncrypted: true),
      });
    });

    test('it reads from then on, in every chat', () async {
      await say(timeline, 'One');
      await timeline.trustBridge(shown());
      expect(timeline.state.bridge!.trust, BridgeTrust.compared);
      expect(timeline.state.bridge!.unsigned, isEmpty);
      expect(timeline.state.unreached, isNull);
      expect((await say(timeline, 'Two')).unreached, isNull);
      expect(given(), [(bot, 'BRIDGE')]);
      // One key does for all that follow.
      expect((await say(timeline, 'Three')).unreached, isNull);
      expect(given(), [(bot, 'BRIDGE')]);
      expect(said(timeline, 'One').unreached, Unreached.everybody);
      final before = server.calls.length;
      final other = await account.openTimeline(_other);
      expect((await say(other, 'There')).unreached, isNull);
      expect(given(before), [(bot, 'BRIDGE')]);

      // The first two share a key, and the device got it only for the second.
      await account.close();
      account = await storage.openAccount(
        httpClient: server,
        loadProfiles: loadBook,
      );
      timeline = await account.openTimeline(_dm);
      expect(said(timeline, 'One').unreached, Unreached.everybody);
      expect(said(timeline, 'Two').unreached, isNull);
    });

    test('only what is there now, with this very key', () async {
      for (final wrong in [
        BridgeDevice(shown().id, 'x' * 43),
        BridgeDevice('OTHER', shown().fingerprint),
      ]) {
        await expectLater(
          timeline.trustBridge(wrong),
          failsWith(AccountFailure.refused),
        );
      }
      expect(timeline.state.bridge!.trust, BridgeTrust.unsigned);
      final before = shown();
      owner(bot).unsigned.clear();
      server.pushDevicesChanged(bot);
      await timeline.shows((s) => s.bridge?.trust == BridgeTrust.noDevice);
      await expectLater(
        timeline.trustBridge(before),
        failsWith(AccountFailure.refused),
      );
    });

    test('a new device beside it or instead of it gets nothing', () async {
      await timeline.trustBridge(shown());
      await say(timeline, 'One');
      final compared = owner(bot).unsigned.single;
      owner(bot).add('SECOND', isSigned: false);
      server.pushDevicesChanged(bot);
      await timeline.shows((s) => s.bridge!.unsigned.isNotEmpty);
      expect((await say(timeline, 'Two')).unreached, isNull);
      expect(given().toSet(), {(bot, 'BRIDGE')});
      // The one that was compared is gone. It has the old key, so there has to
      // be a new one, which nobody gets.
      final before = server.calls.length;
      owner(bot).unsigned.remove(compared);
      server.pushDevicesChanged(bot);
      await timeline.shows((s) => s.unreached == Unreached.everybody);
      expect((await say(timeline, 'Three')).unreached, Unreached.everybody);
      expect(given(before), isEmpty);
      final keys = [
        for (final call in server.calls)
          if (call.path.contains('/send/m.room.encrypted/'))
            call.body['session_id'],
      ];
      expect(keys.last, isNot(keys[keys.length - 2]));
    });

    test('not once the bot has another identity', () async {
      await timeline.trustBridge(shown());
      final compared = owner(bot).unsigned.single;
      owner(bot).add('SIGNED', isSigned: true);
      server.pushDevicesChanged(bot);
      await timeline.shows((s) => s.bridge!.trust == BridgeTrust.signed);
      owners[bot] = _Owner(bot)
        ..unsigned.add(compared)
        ..add('FORGED', isSigned: true);
      server.pushDevicesChanged(bot);
      final state = await timeline.shows(
        (s) =>
            s.issues.any((i) => i.problem == RecipientProblem.identityChanged),
      );
      expect(state.bridge!.isDeaf, isTrue);
      await expectLater(
        timeline.send('Hello'),
        failsWith(AccountFailure.identityChanged),
      );
      await expectLater(
        timeline.trustBridge(state.bridge!.unsigned.first),
        failsWith(AccountFailure.refused),
      );
    });

    test('and the user takes it back', () async {
      await timeline.trustBridge(shown());
      expect((await say(timeline, 'One')).unreached, isNull);
      await timeline.distrustBridge();
      expect(timeline.state.bridge!.trust, BridgeTrust.unsigned);
      expect(timeline.state.unreached, Unreached.everybody);
      final before = server.calls.length;
      expect((await say(timeline, 'Two')).unreached, Unreached.everybody);
      expect(given(before), isEmpty);
      final keys = {
        for (final call in server.calls)
          if (call.path.contains('/send/m.room.encrypted/'))
            call.body['session_id'],
      };
      expect(keys, hasLength(2), reason: 'it still has the first one');

      // Also after a restart.
      await account.close();
      account = await storage.openAccount(
        httpClient: server,
        loadProfiles: loadBook,
      );
      timeline = await account.openTimeline(_dm);
      expect(timeline.state.bridge!.trust, BridgeTrust.unsigned);
    });

    test('it does not vouch for others', () async {
      // Even with the same name for the device.
      owner(mallory).add('BRIDGE', isSigned: false);
      await timeline.trustBridge(shown());
      world.happens(_dm, changes: {mallory: 'join'});
      await timeline.shows((s) => s.issues.any((i) => i.userId == mallory));
      await say(timeline, 'Hello');
      expect(given(), [(bot, 'BRIDGE')]);
    });
  });

  test('a workplace device says it too, and compares nothing', () async {
    await account.close();
    account = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {_dm},
      httpClient: server,
      loadProfiles: loadBook,
    );
    owner(bot).add('BRIDGE', isSigned: false);
    final room = world.room(_dm, isEncrypted: true);
    ((room['state']! as Map)['events']! as List<Map<String, Object?>>).addAll([
      being(bot),
      being(lena),
    ]);
    final timeline = await open({_dm: room});
    expect(timeline.state.unreached, Unreached.everybody);
    expect(timeline.state.bridge!.trust, BridgeTrust.unsigned);
    expect(timeline.state.bridge!.unsigned, isEmpty);
    expect((await say(timeline, 'One')).unreached, Unreached.everybody);
  });

  group('a key that did not get there', () {
    test('because the server has none for the device', () async {
      owner(bot).add('BRIDGE', isSigned: true);
      exhausted.add('BRIDGE');
      final timeline = await open({_dm: world.room(_dm, isEncrypted: true)});
      expect(timeline.state.unreached, isNull);
      expect((await say(timeline, 'One')).unreached, Unreached.everybody);
    });

    test('because the line broke is sent anew', () async {
      owner(_carol).add('CAROL', isSigned: true);
      owner(bot).add('BRIDGE', isSigned: false);
      final timeline = await open({
        _dm: world.room(_dm, others: [bot, lena, _carol], isEncrypted: true),
      });
      expect((await say(timeline, 'One')).unreached, Unreached.service);
      // Now the key that is in use goes to one more, and that fails once.
      await signTheBridge(timeline);
      broken = 1;
      final before = server.calls.length;
      expect((await say(timeline, 'Two')).unreached, isNull);
      // The SDK sends the lost one once more by itself, but the message goes
      // out with a new key, which both have got.
      expect(given(before).toSet(), {(bot, 'BRIDGE'), (_carol, 'CAROL')});
    });
  });

  test('a key that is lost after the message has left', () async {
    // Only the first twenty devices get it before.
    final carol = owner(_carol);
    for (var i = 0; i < 45; i++) {
      carol.add('CAROL$i', isSigned: true);
    }
    owner(bot).add('BRIDGE', isSigned: true);
    final everyone = {'BRIDGE', for (var i = 0; i < 45; i++) 'CAROL$i'};
    Set<String>? lost;
    var tries = 0;
    final got = <String>{};
    var isBroken = true;
    final claim = server.overrides['/keys/claim']!;
    server.overrides['/keys/claim'] = (call) {
      final devices = {
        for (final some in (call.body['one_time_keys']! as Map).values)
          ...(some as Map).keys.cast<String>(),
      };
      // The line breaks at the second part, as often as it is tried. The bridge
      // is in the first one. This device writes to itself too.
      if (!isBroken || devices.contains('BRIDGE') || devices.length < 2) {
        return claim(call);
      }
      lost ??= devices;
      if (!devices.containsAll(lost!)) return claim(call);
      tries++;
      return (500, {'errcode': 'M_UNKNOWN'});
    };
    server.overrides['/sendToDevice/m.room.encrypted'] = (call) {
      for (final some in (call.body['messages']! as Map).values) {
        got.addAll((some as Map).keys.cast<String>());
      }
      return (200, <String, Object?>{});
    };
    Future<void> until(bool Function() isDone) async {
      while (!isDone()) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    final timeline = await open({
      _dm: world.room(_dm, others: [bot, lena, _carol], isEncrypted: true),
    });
    await say(timeline, 'One');
    expect(got, allOf(contains('BRIDGE'), hasLength(20)));
    await until(() => lost != null);
    // The third part does not suffer for the second, which is tried again.
    await until(() => got.containsAll(everyone.difference(lost!)));
    expect(got.intersection(lost!), isEmpty);
    expect(tries, 3);
    // Whoever was in the lost part gets the next key.
    isBroken = false;
    got.clear();
    await say(timeline, 'Two');
    await until(() => got.containsAll(everyone));
  });

  test('new words that did not arrive', () async {
    owner(bot).add('BRIDGE', isSigned: true);
    final timeline = await open({_dm: world.room(_dm, isEncrypted: true)});
    final message = await say(timeline, 'One');
    expect(message.unreached, isNull);
    owner(bot)
      ..signed.clear()
      ..add('RESET', isSigned: false);
    server.pushDevicesChanged(bot);
    await timeline.shows((s) => s.unreached == Unreached.everybody);
    await timeline.edit(message.id, 'Two');
    final state = await timeline.shows(
      (s) => s.messages.first.unreached != null,
    );
    expect(state.messages.first.content, const TextContent('Two'));
    expect(state.messages.first.unreached, Unreached.change);
    await signTheBridge(timeline);
    // The first words are there: it would be there twice.
    expect(timeline.state.canSendAgain(timeline.state.messages.first), isFalse);
    await timeline.edit(message.id, 'Three');
    await timeline.shows(
      (s) =>
          s.messages.first.content == const TextContent('Three') &&
          s.messages.first.unreached == null,
    );
  });

  test('the first one of a thread is not sent again', () async {
    owner(ben).add('BEN', isSigned: false);
    final timeline = await open({
      _dm: world.room(_dm, others: [ben], marks: [], isEncrypted: true),
    });
    final first = await say(timeline, 'One');
    await say(timeline, 'Two', target: SendTarget(threadId: first.id));
    owner(ben).sign();
    server.pushDevicesChanged(ben);
    await timeline.shows((s) => s.unreached == null);
    expect(timeline.state.canSendAgain(said(timeline, 'One')), isFalse);
    expect(timeline.state.canSendAgain(said(timeline, 'Two')), isTrue);
  });

  group('sending again', () {
    late ChatTimeline timeline;

    setUp(() async {
      owner(bot).add('BRIDGE', isSigned: false);
      timeline = await open({_dm: world.room(_dm, isEncrypted: true)});
    });

    test('a text, with its last words and what it answers', () async {
      final first = await say(timeline, 'One');
      final second = await say(
        timeline,
        'Two',
        target: SendTarget(replyTo: first.id),
      );
      await timeline.edit(second.id, 'Three');
      final edited = (await timeline.shows(
        (s) => s.messages.first.content == const TextContent('Three'),
      )).messages.first;
      expect(edited.unreached, Unreached.everybody);
      expect(timeline.state.canSendAgain(edited), isFalse);
      await expectLater(
        timeline.sendAgain(edited.id),
        failsWith(AccountFailure.refused),
      );
      await signTheBridge(timeline);
      expect(timeline.state.canSendAgain(edited), isTrue);
      await timeline.sendAgain(edited.id);
      final state = await timeline.shows(
        (s) =>
            s.messages.first.id != edited.id &&
            s.messages.first.id.startsWith(r'$sent-') &&
            s.messages.any(
              (m) => m.id == edited.id && m.content is RedactedContent,
            ),
      );
      expect(state.messages.first.content, const TextContent('Three'));
      expect(state.messages.first.replyTo?.id, first.id);
      expect(state.messages.first.edit, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(timeline.state.messages.first.unreached, isNull);
      // The message and its edit.
      while (server.calls.where((c) => c.path.contains('/redact/')).length <
          2) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

    int sent() => server.calls
        .where((c) => c.path.contains('/send/m.room.encrypted/'))
        .length;

    test('tapped twice, it goes out once', () async {
      final message = await say(timeline, 'One');
      await signTheBridge(timeline);
      final before = sent();
      await Future.wait([
        timeline.sendAgain(message.id),
        timeline.sendAgain(message.id),
      ]);
      await timeline.shows(
        (s) =>
            s.messages.any(
              (m) => m.id != message.id && m.id.startsWith(r'$sent-'),
            ) &&
            s.messages.last.content is RedactedContent,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sent(), before + 1);
    });

    test('one that cannot be deleted is not sent a third time', () async {
      final message = await say(timeline, 'One');
      await signTheBridge(timeline);
      final before = server.overrides['/rooms/']!;
      server.overrides['/rooms/'] = (call) => call.path.contains('/redact/')
          ? (403, {'errcode': 'M_FORBIDDEN'})
          : before(call);
      await timeline.sendAgain(message.id);
      final state = await timeline.shows(
        (s) => s.messages.any(
          (m) =>
              m.id == message.id &&
              m.pending.any((p) => p.delivery == Delivery.failed),
        ),
      );
      final first = state.messages.firstWhere((m) => m.id == message.id);
      expect(first.unreached, Unreached.everybody);
      expect(state.canSendAgain(first), isFalse);
    });

    test('with a key that the bridge gets', () async {
      // The server had no key for its device, so it missed the one in use.
      exhausted.add('BRIDGE');
      await signTheBridge(timeline);
      final message = await say(timeline, 'One');
      expect(message.unreached, Unreached.everybody);
      exhausted.clear();
      await timeline.sendAgain(message.id);
      await timeline.shows(
        (s) => s.messages.any(
          (m) => m.id != message.id && m.id.startsWith(r'$sent-'),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(timeline.state.messages.first.unreached, isNull);
      expect(given(), [(bot, 'BRIDGE')]);
    });

    test('not what somebody has got', () async {
      await signTheBridge(timeline);
      final message = await say(timeline, 'One');
      expect(timeline.state.canSendAgain(message), isFalse);
      await expectLater(
        timeline.sendAgain(message.id),
        failsWith(AccountFailure.refused),
      );
    });
  });

  test('after a restart, also in the list', () async {
    final timeline = await open({
      _dm: world.room(_dm, others: [ben], marks: [], isEncrypted: true),
    });
    await say(timeline, 'One');
    await account.close();
    account = await storage.openAccount(
      httpClient: server,
      loadProfiles: loadBook,
    );
    final last = account.chats.single.lastMessage!;
    expect(last.content, const TextContent('One'));
    expect(last.unreached, Unreached.everybody);
    final again = await account.openTimeline(_dm);
    expect(again.state.messages.first.unreached, Unreached.everybody);
  });
}
