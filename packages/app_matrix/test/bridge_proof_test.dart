// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show AlgorithmTypes, EventId, RoomId;
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/bridged_world.dart';
import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _dm = '!dm:example.test';
const _group = '!group:example.test';
const _signalBot = '@signalbot:example.test';
const _signalLena = '@signal_1:example.test';
const _carol = '@carol:example.test';
const _signal = ServiceId('signal');

/// Somebody with devices, of which the identity has signed some.
final class _Owner {
  _Owner(this.id);

  final String id;
  var master = PkSigning();
  var selfSigning = PkSigning();
  final signed = <FakeDevice>{};
  final unsigned = <FakeDevice>{};

  FakeDevice add(String name, {bool isSigned = true}) {
    final device = FakeDevice(id, name);
    (isSigned ? signed : unsigned).add(device);
    return device;
  }
}

/// Who has written what a bridge brings. The rule alone is tested in
/// `app_bridges`; here the keys and devices are real, and the server lies.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;
  late Map<String, _Owner> owners;

  /// The device of the bridge.
  late FakeDevice bridge;

  _Owner owner(String id) => owners[id] ??= _Owner(id);

  Future<void> open() async => account = await storage.openAccount(
    httpClient: server,
    loadProfiles: loadBook,
  );

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    owners = {};
    bridge = owner(bot).add('BRIDGE');
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    // Whatever is sent comes back with the next sync.
    final members = server.overrides['/rooms/']!;
    server.overrides['/rooms/'] = (call) {
      final parts = call.path.split('/');
      if (parts.length < 6 || parts[3] != 'send') return members(call);
      final id = '\$sent-${parts.last}';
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
      final known = [for (final id in asked) ?owners[id]];
      return (
        200,
        {
          'device_keys': {
            for (final id in asked)
              id: {
                for (final d in owners[id]?.signed ?? const <FakeDevice>{})
                  d.id: d.keys(signedBy: owners[id]!.selfSigning),
                for (final d in owners[id]?.unsigned ?? const <FakeDevice>{})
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
          final device = {
            ...?owners[user]?.signed,
            ...?owners[user]?.unsigned,
          }.firstWhere((d) => d.id == id);
          final answer = device.claim()['one_time_keys']! as Map;
          (keys[user] ??= {}).addAll((answer[user] as Map).cast());
        }
      }
      return (200, {'one_time_keys': keys});
    };
    server.overrides['/sendToDevice/m.room.encrypted'] = (_) =>
        (200, <String, Object?>{});
    await open();
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Future<BridgeRegistry> start(
    Map<String, Map<String, Object?>> rooms, {
    bool isConfirmed = true,
  }) async {
    server.push({
      'rooms': {'join': rooms},
    });
    await account.signInTo(server);
    if (isConfirmed) {
      await account.confirm();
      for (final id in rooms.keys) {
        await account.looks(id, (chat) => chat.bridge != null);
      }
    }
    return account.bridgeRegistry();
  }

  Future<ChatTimeline> openChat([String id = _dm]) async {
    final timeline = await account.openTimeline(id);
    // Until everybody's devices are known.
    await timeline.shows((s) => s.bridge?.trust != null);
    return timeline;
  }

  /// A new key of [device] for the account, and what [write] makes of it.
  SharedSession share(FakeDevice device, {String chat = _dm}) =>
      device.shareSession(server, chat: chat);

  Map<String, Object?> say(
    SharedSession session,
    String words, {
    required String by,
    Object? replaces,
    String chat = _dm,
  }) => session.hide(
    'm.room.message',
    {
      'msgtype': 'm.text',
      'body': words,
      if (replaces != null)
        'm.new_content': {'msgtype': 'm.text', 'body': words},
    },
    sender: by,
    relation: replaces == null
        ? null
        : {'rel_type': 'm.replace', 'event_id': replaces},
    chat: chat,
  );

  Message? said(TimelineState state, String words) =>
      state.messages.where((m) => m.content == TextContent(words)).firstOrNull;

  Future<Message> hears(ChatTimeline timeline, String words) async =>
      said(await timeline.shows((s) => said(s, words) != null), words)!;

  /// Waits until [words] have that level.
  Future<Message> reaches(
    ChatTimeline timeline,
    String words,
    Protection level,
  ) async => said(
    await timeline.shows((s) => said(s, words)?.protection == level),
    words,
  )!;

  /// The user sends something from this device.
  Future<Message> send(ChatTimeline timeline, String words) async {
    await timeline.send(words);
    bool isIt(Message m) =>
        m.content == TextContent(words) && m.id.startsWith(r'$sent-');
    await timeline.shows((s) => s.messages.any(isIt));
    final id = timeline.state.messages.firstWhere(isIt).id;
    // The copy of the server takes the place of ours.
    final client = account.sdkClient!;
    final room = client.getRoomById(const RoomId(_dm))!;
    await comes(
      'the copy of the server',
      () async =>
          (await client.database.getEventById(
            EventId(id),
            room,
          ))?.originalSource !=
          null,
    );
    return timeline.state.messages.firstWhere(isIt);
  }

  /// What a chat says to [words] in the search.
  Future<List<String>> found(String words) async {
    await storage.isIndexed(account);
    final page = await account.search.find(SearchQuery(words));
    return [for (final hit in page.hits) hit.text];
  }

  /// The signature of the bridge is gone, or is there.
  void setSigned(FakeDevice device, {required bool isSigned}) {
    final all = owner(device.user);
    (isSigned ? all.unsigned : all.signed).remove(device);
    (isSigned ? all.signed : all.unsigned).add(device);
    server.pushDevicesChanged(device.user);
  }

  test('a person at the service, and the user on their phone', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    final session = share(bridge);
    world.happens(
      _dm,
      events: [
        say(session, 'Hello', by: lena),
        say(session, 'From my phone', by: userId),
      ],
    );
    final hello = await reaches(timeline, 'Hello', Protection.bridged);
    expect(hello.isMine, isFalse);
    expect(hello.isBridgeUnsigned, isFalse);
    final mine = await reaches(timeline, 'From my phone', Protection.bridged);
    expect(mine.isMine, isTrue);
    await account.looks(
      _dm,
      (chat) => chat.lastMessage?.protection == Protection.bridged,
    );

    // What the user writes here is better proven.
    expect((await send(timeline, 'Here')).protection, Protection.confirmed);

    // The same after a restart, at once.
    await account.close();
    await open();
    final again = await account.openTimeline(_dm);
    expect(said(again.state, 'Hello')!.protection, Protection.bridged);
    expect(said(again.state, 'Here')!.protection, Protection.confirmed);
  });

  test('an unconfirmed bot', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)}, isConfirmed: false);
    final timeline = await openChat();
    expect(timeline.state.bridge!.bot.id, bot);
    world.happens(_dm, events: [say(share(bridge), 'Hello', by: lena)]);
    final hello = await hears(timeline, 'Hello');
    expect(hello.protection, Protection.unconfirmed);
    expect(hello.isBridgeUnsigned, isFalse);

    // Once the user has said yes, it counts for what is here already.
    await account.confirm();
    await reaches(timeline, 'Hello', Protection.bridged);
  });

  test('each forgery by itself', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    final other = owner(bot).add('OTHER', isSigned: false);
    final stranger = owner(mallory).add('MALLORY');
    final otherBot = owner(_signalBot).add('SIGNAL');
    world.happens(
      _dm,
      changes: {mallory: 'join', _carol: 'join', _signalBot: 'join'},
    );
    server.pushDevicesChanged(bot);
    await timeline.shows((s) => s.issues.any((i) => i.userId == _carol));
    final good = share(bridge);
    final cases = <String, Map<String, Object?>>{
      'a ghost, by a stranger': say(share(stranger), 'a', by: lena),
      'the user, by a stranger': say(share(stranger), 'b', by: userId),
      'an unsigned device of the bot': say(share(other), 'c', by: lena),
      'another bot': say(share(otherBot), 'd', by: lena),
      'a person of another bridge': say(good, 'e', by: _signalLena),
      'the same name elsewhere': say(good, 'f', by: abroad),
      'a real person': say(good, 'g', by: _carol),
      'a stranger with the key of the bridge': say(good, 'h', by: mallory),
      'without encryption': text('i', sender: lena),
    };
    world.happens(
      _dm,
      events: [
        ...cases.values,
        say(good, 'z', by: lena),
      ],
    );
    await reaches(timeline, 'z', Protection.bridged);
    for (final (i, name) in cases.keys.indexed) {
      final message = said(timeline.state, 'abcdefghi'[i])!;
      expect(
        message.protection,
        name == 'without encryption' ? Protection.none : Protection.unconfirmed,
        reason: name,
      );
      expect(message.isBridgeUnsigned, isFalse, reason: name);
    }
  });

  test('a key that was passed on or comes from the backup', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    final session = bridge.newSession();
    final keys = account.sdkClient!.encryption!.keyManager;
    final chain = ['invented'];
    for (final forwarding in [null, chain]) {
      final one = forwarding == null ? session : bridge.newSession();
      await keys.setInboundGroupSession(
        const RoomId(_dm),
        one.id,
        // As the device of the bridge, which anybody can write there.
        (bridge.keys()['keys']! as Map)['curve25519:BRIDGE']! as String,
        {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'session_key': one.exported,
          'forwarding_curve25519_key_chain': ?forwarding,
        },
        forwarded: true,
      );
      final words = forwarding == null ? 'backup' : 'passed on';
      world.happens(_dm, events: [say(one, words, by: lena)]);
      expect(
        (await hears(timeline, words)).protection,
        Protection.restored,
        reason: words,
      );
    }
  });

  test('a key whose list of forwarders is nonsense', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    final stranger = owner(mallory).add('MALLORY');
    // Whoever shares a key writes what stands beside it.
    for (final (i, chain) in [
      7,
      {'a': 1},
      [1, null],
      ['invented'],
    ].indexed) {
      for (final device in [stranger, bridge]) {
        final session = device.newSession();
        device.share(
          session,
          server,
          chat: _dm,
          extra: {'forwarding_curve25519_key_chain': chain},
        );
        final words = '$i by ${device.id}';
        world.happens(_dm, events: [say(session, words, by: lena)]);
        final heard = await hears(timeline, words);
        expect(heard.protection, Protection.unconfirmed, reason: words);
        expect(heard.isBridgeUnsigned, isFalse, reason: words);
      }
    }
    // Nor does it spoil anything for the messages beside it.
    world.happens(_dm, events: [say(share(bridge), 'Hello', by: lena)]);
    await reaches(timeline, 'Hello', Protection.bridged);
  });

  test('a key that came twice', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    final keys = account.sdkClient!.encryption!.keyManager;
    Future<void> restore(SharedSession session) => keys.setInboundGroupSession(
      const RoomId(_dm),
      session.id,
      (bridge.keys()['keys']! as Map)['curve25519:BRIDGE']! as String,
      {
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
        'session_key': session.exported,
      },
      forwarded: true,
    );
    // Nothing that comes later takes away what the device itself has proven.
    final direct = share(bridge);
    world.happens(_dm, events: [say(direct, 'direct', by: lena)]);
    await reaches(timeline, 'direct', Protection.bridged);
    await restore(direct);
    world.happens(_dm, events: [say(direct, 'still', by: lena)]);
    await reaches(timeline, 'still', Protection.bridged);
    expect(said(timeline.state, 'direct')!.protection, Protection.bridged);

    // Nor does a stranger who passes on the very same key become its maker, or
    // make the key of somebody else that of the bridge.
    final stranger = owner(mallory).add('MALLORY')
      ..share(direct, server, chat: _dm);
    final theirs = stranger.newSession();
    stranger.share(theirs, server, chat: _dm);
    world.happens(
      _dm,
      events: [
        say(theirs, 'forged', by: lena),
        say(direct, 'again', by: lena),
      ],
    );
    await reaches(timeline, 'again', Protection.bridged);
    expect(said(timeline.state, 'forged')!.protection, Protection.unconfirmed);
  });

  test('another device under the ID of the first', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    world.happens(_dm, events: [say(share(bridge), 'before', by: lena)]);
    await reaches(timeline, 'before', Protection.bridged);
    owner(bot).signed.clear();
    final second = owner(bot).add('BRIDGE', isSigned: false);
    server.pushDevicesChanged(bot);
    world.happens(_dm, events: [say(share(second), 'after', by: lena)]);
    final after = await hears(timeline, 'after');
    expect(after.protection, Protection.unconfirmed);
    // Also once the new list of devices is here for certain.
    await account.close();
    await open();
    final again = await account.openTimeline(_dm);
    expect((await hears(again, 'after')).protection, Protection.unconfirmed);
  });

  test('a key for another chat', () async {
    await start({
      _dm: world.room(_dm, isEncrypted: true),
      _group: world.room(
        _group,
        others: [bot, lena, ben],
        name: 'Hiking',
        isEncrypted: true,
      ),
    });
    final timeline = await openChat();
    final session = share(bridge, chat: _group);
    final words = say(session, 'Hello', by: lena, chat: _group);
    world
      ..happens(_dm, events: [words])
      ..happens(
        _group,
        events: [say(session, 'Hi', by: lena, chat: _group)],
      );
    final group = await account.openTimeline(_group);
    await reaches(group, 'Hi', Protection.bridged);
    // The SDK opens it all the same.
    final wrong = await hears(timeline, 'Hello');
    expect(wrong.protection, Protection.unconfirmed);
    expect(wrong.isBridgeUnsigned, isFalse);
  });

  test('random mixtures of all of it', () async {
    final random = Random(20261228);
    T pick<T>(List<T> from) => from[random.nextInt(from.length)];
    const others = [bot, lena, ben, mallory, _carol, _signalBot];
    // Who has made each chat.
    final marks = <String, List<Map<String, Object?>>>{
      '!wa0:example.test': [markBy(bot)],
      '!wa1:example.test': [markBy(lena)],
      '!si0:example.test': [
        markBy(_signalBot, names: _signalBot, protocol: 'signal', key: 's'),
      ],
      '!no0:example.test': const [],
      '!no1:example.test': [markBy(mallory)],
      '!two:example.test': [
        markBy(bot),
        markBy(_signalBot, names: _signalBot, protocol: 'signal', key: 's'),
      ],
    };
    // Where two meet neither speaks for the chat, until one of them is gone.
    String? madeBy(
      String chat, [
      Set<String> confirmed = const {bot, _signalBot},
    ]) => {
      if (chat.startsWith('!wa') || chat.startsWith('!two')) bot,
      if (chat.startsWith('!si') || chat.startsWith('!two')) _signalBot,
    }.intersection(confirmed).singleOrNull;
    final devices = {
      bridge: true,
      owner(bot).add('OTHER', isSigned: false): false,
      owner(_signalBot).add('SIGNAL'): true,
      owner(mallory).add('MALLORY'): true,
      owner(_carol).add('CAROL'): true,
    };
    server.push({
      'rooms': {
        'join': {
          for (final MapEntry(:key, :value) in marks.entries)
            key: world.room(
              key,
              others: others,
              marks: value,
              isEncrypted: true,
            ),
        },
      },
    });
    await account.signInTo(server);
    await account.confirm();
    final registry = await account.bridgeRegistry();
    final signal = await account.confirm(bot: _signalBot, service: _signal);
    for (final id in marks.keys) {
      if (madeBy(id) != null) {
        await account.looks(id, (chat) => chat.bridge != null);
      }
    }

    // Who is said to have written it, and whose device has.
    final wanted = <String, (String, String, FakeDevice)>{};
    final sessions = <(FakeDevice, String), SharedSession>{};
    var number = 0;
    for (final chat in marks.keys) {
      final events = <Map<String, Object?>>[];
      for (var i = 0; i < 25; i++) {
        final device = random.nextBool()
            ? pick([...devices.keys])
            : devices.keys.firstWhere(
                (d) => d.user == (madeBy(chat) ?? bot) && devices[d]!,
              );
        final by = pick([
          lena,
          ben,
          userId,
          _signalLena,
          abroad,
          mallory,
          _carol,
          bot,
        ]);
        final words = 'word${number++}';
        final session = sessions[(device, chat)] ??= share(device, chat: chat);
        wanted[words] = (chat, by, device);
        events.add(say(session, words, by: by, chat: chat));
      }
      world.happens(chat, events: events);
    }

    /// How many have the level of a bridge.
    Future<int> expectAll(Set<String> confirmed) async {
      var count = 0;
      for (final chat in marks.keys) {
        final timeline = await account.openTimeline(chat);
        final bridged = madeBy(chat, confirmed);
        final people = switch (bridged) {
          bot => const {userId, lena, ben},
          _signalBot => const {userId, _signalLena},
          _ => const <String>{},
        };
        for (final MapEntry(key: words, value: (id, by, device))
            in wanted.entries) {
          if (id != chat) continue;
          final level = !devices[device]!
              ? Protection.unconfirmed
              : device.user == by
              ? Protection.confirmed
              : device.user == bridged && people.contains(by)
              ? Protection.bridged
              : Protection.unconfirmed;
          await reaches(timeline, words, level);
          if (level == Protection.bridged) count++;
        }
        await timeline.close();
      }
      return count;
    }

    expect(
      await expectAll({bot, _signalBot}),
      greaterThan(12),
      reason: 'otherwise this shows nothing',
    );
    await registry.remove(signal.id);
    expect(await expectAll({bot}), greaterThan(12));
    world.happens('!wa0:example.test', events: [markBy(bot, protocol: 'x')]);
    await until(
      registry.changes,
      () => registry.bridges,
      (all) => all.single.stop != null,
    );
    expect(await expectAll({}), 0);
  });

  group('the level goes at once', () {
    late BridgeRegistry registry;
    late ChatTimeline timeline;
    late NoticeKeeper keeper;
    late Map<String, Notice> notices;
    late SharedSession session;

    /// What the notice about the chat quotes.
    MessageContent? quoted() => switch (notices[_dm]) {
      ChatNotice(:final message?) => message.content,
      _ => null,
    };

    Future<void> prepare() async {
      registry = await start({_dm: world.room(_dm, isEncrypted: true)});
      notices = {};
      keeper = NoticeKeeper(
        show: (notice, _) => notices[notice.key] = notice,
        withdraw: notices.remove,
      )..level = NoticeLevel.full;
      addTearDown(keeper.close);
      final all = [
        account.chatUpdates.listen((chats) => keeper.chats = chats),
        account.news.listen(keeper.take),
      ];
      addTearDown(() async {
        for (final one in all) {
          await one.cancel();
        }
      });
      timeline = await openChat();
      session = share(bridge);
      // The user has corrected at the service what they wrote here.
      final mine = await send(timeline, 'elderberry');
      world.happens(
        _dm,
        events: [say(session, 'mulberry', by: userId, replaces: mine.id)],
      );
      await hears(timeline, 'mulberry');
      server.push({
        'rooms': {
          'join': {
            _dm: {
              'timeline': {
                'events': [say(session, 'Hello', by: lena)],
              },
              'unread_notifications': {'notification_count': 1},
            },
          },
        },
      });
      await reaches(timeline, 'Hello', Protection.bridged);
      await comes(
        'the notice with the words',
        () => quoted() == const TextContent('Hello'),
      );
      expect(await found('mulberry'), ['mulberry']);
      expect(await found('elderberry'), isEmpty);
    }

    Future<void> expectGone() async {
      await reaches(timeline, 'Hello', Protection.unconfirmed);
      final own = said(timeline.state, 'elderberry')!;
      expect(own.protection, Protection.confirmed);
      expect(own.edit!.hidesNewer, isTrue);
      expect(own.edit!.isBridged, isFalse);
      await account.looks(
        _dm,
        (chat) => chat.lastMessage?.protection == Protection.unconfirmed,
      );
      await comes(
        'the notice without the words',
        () => notices.containsKey(_dm) && quoted() == null,
      );
      expect(await found('elderberry'), ['elderberry']);
      expect(await found('mulberry'), isEmpty);
    }

    test('when the bridge is removed', () async {
      await prepare();
      await registry.remove(registry.bridges.single.bridge.id);
      await expectGone();
    });

    test('when it stops', () async {
      await prepare();
      world.happens(_dm, events: [markBy(bot, protocol: 'telegram')]);
      await expectGone();
      expect(registry.bridges.single.stop, isNotNull);
      // Confirmed again it is back.
      await registry.confirmAgain(
        registry.bridges.single.bridge.id,
        seen: registry.bridges.single.stop!,
      );
      await reaches(timeline, 'Hello', Protection.bridged);
      await hears(timeline, 'mulberry');
      expect(await found('mulberry'), ['mulberry']);
    });

    test('when its device is not signed any more, and back', () async {
      await prepare();
      setSigned(bridge, isSigned: false);
      await expectGone();
      final hello = said(timeline.state, 'Hello')!;
      expect(hello.isBridgeUnsigned, isTrue);
      expect(timeline.state.bridge!.isDeaf, isTrue);

      // Compared by hand it counts, and no longer once that is taken back.
      final device = timeline.state.bridge!.unsigned.single;
      await timeline.trustBridge(device);
      await reaches(timeline, 'Hello', Protection.bridged);
      await comes(
        'the notice with the words',
        () => quoted() == const TextContent('Hello'),
      );
      expect(await found('mulberry'), ['mulberry']);
      await timeline.distrustBridge();
      await expectGone();
    });

    test('when its device is gone', () async {
      await prepare();
      owner(bot).signed.clear();
      server.pushDevicesChanged(bot);
      await expectGone();
      expect(said(timeline.state, 'Hello')!.isBridgeUnsigned, isFalse);
    });

    test('when the identity of the bot is another one', () async {
      await prepare();
      owner(bot)
        ..master = PkSigning()
        ..selfSigning = PkSigning();
      server.pushDevicesChanged(bot);
      await expectGone();
      expect(registry.bridges.single.stop!.hasOtherIdentity, isTrue);
    });

    test('also if it happened while the app was closed', () async {
      await prepare();
      await account.close();
      owner(bot).signed.clear();
      server.pushDevicesChanged(bot);
      await open();
      timeline = await account.openTimeline(_dm);
      await reaches(timeline, 'Hello', Protection.unconfirmed);
      expect(said(timeline.state, 'elderberry'), isNotNull);
      expect(await found('elderberry'), ['elderberry']);
      expect(await found('mulberry'), isEmpty);
    });
  });

  group('changes', () {
    late ChatTimeline timeline;
    late SharedSession session;

    setUp(() async {
      await start({_dm: world.room(_dm, isEncrypted: true)});
      timeline = await openChat();
      session = share(bridge);
    });

    test('by a person at the service', () async {
      final first = say(session, 'one', by: lena);
      world.happens(
        _dm,
        events: [
          first,
          say(session, 'two', by: lena, replaces: first['event_id']),
        ],
      );
      final now = await reaches(timeline, 'two', Protection.bridged);
      expect(now.edit!.hidesNewer, isFalse);
      // That says nothing new: the first words came the same way.
      expect(now.edit!.isBridged, isFalse);
    });

    test('of an own message at the service', () async {
      final mine = await send(timeline, 'one');
      world.happens(
        _dm,
        events: [say(session, 'two', by: userId, replaces: mine.id)],
      );
      final now = await hears(timeline, 'two');
      expect(now.id, mine.id);
      // No better than its newest words, and they never lose the trace.
      expect(now.protection, Protection.bridged);
      expect(now.edit!.isBridged, isTrue);
      expect(now.edit!.hidesNewer, isFalse);
      final versions = timeline.versionsOf(mine.id);
      expect(versions.map((v) => (v.content, v.protection)), [
        (const TextContent('one'), Protection.confirmed),
        (const TextContent('two'), Protection.bridged),
      ]);

      // Changed here again it is as safe as before.
      await timeline.edit(mine.id, 'three');
      final last = await timeline.shows(
        (s) =>
            said(s, 'three') != null &&
            said(s, 'three')!.pending.isEmpty &&
            said(s, 'three')!.edit!.isBridged == false,
      );
      expect(said(last, 'three')!.protection, Protection.confirmed);
      expect(timeline.versionsOf(mine.id), hasLength(3));
    });

    test('dated into the future', () async {
      final mine = await send(timeline, 'one');
      final early = {
        ...say(session, 'two', by: userId, replaces: mine.id),
        'origin_server_ts': DateTime.now()
            .add(const Duration(days: 300))
            .millisecondsSinceEpoch,
      };
      world.happens(
        _dm,
        events: [
          early,
          say(session, 'last', by: lena),
        ],
      );
      await hears(timeline, 'last');
      expect(said(timeline.state, 'one')!.edit!.hidesNewer, isTrue);
      expect(said(timeline.state, 'one')!.protection, Protection.confirmed);
      // What the user changes here stands above it.
      await timeline.edit(mine.id, 'three');
      final now = await timeline.shows(
        (s) => said(s, 'three')?.pending.isEmpty ?? false,
      );
      expect(said(now, 'three')!.protection, Protection.confirmed);
      expect(said(now, 'two'), isNull);
      expect(timeline.versionsOf(mine.id).map((v) => v.content), const [
        TextContent('one'),
        TextContent('three'),
      ]);
      expect(await found('two'), isEmpty);
      expect(await found('three'), ['three']);
    });

    test('dated into the future, of what is not confirmed', () async {
      // What the user has written here before comes from the backup on a new
      // device, and what they wrote at the service came through the bridge.
      final old = FakeDevice(userId, 'OLD').newSession();
      await account.sdkClient!.encryption!.keyManager.setInboundGroupSession(
        const RoomId(_dm),
        old.id,
        'invented',
        {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'session_key': old.exported,
        },
        forwarded: true,
      );
      final restored = say(old, 'restored', by: userId);
      final phone = say(session, 'phone', by: userId);
      final later = DateTime.now()
          .add(const Duration(days: 300))
          .millisecondsSinceEpoch;
      world.happens(
        _dm,
        events: [
          for (final mine in [restored, phone]) ...[
            mine,
            {
              ...say(session, 'x', by: userId, replaces: mine['event_id']),
              'origin_server_ts': later,
            },
          ],
          say(session, 'last', by: lena),
        ],
      );
      await hears(timeline, 'last');
      expect(said(timeline.state, 'x'), isNull);
      for (final (mine, level) in [
        (restored, Protection.restored),
        (phone, Protection.bridged),
      ]) {
        final id = mine['event_id']! as String;
        Message now() => timeline.state.messages.firstWhere((m) => m.id == id);
        expect(now().protection, level);
        expect(now().edit!.hidesNewer, isTrue);
        // What the user changes here stands above it.
        await timeline.edit(id, 'here ${level.name}');
        await timeline.shows(
          (s) => said(s, 'here ${level.name}')?.pending.isEmpty ?? false,
        );
        expect(now().edit!.isBridged, isFalse);
      }
    });

    test('that have to wait a little for their time', () async {
      final mine = await send(timeline, 'one');
      // A minute counts as a clock that is wrong.
      final early = {
        ...say(session, 'two', by: userId, replaces: mine.id),
        'origin_server_ts': DateTime.now()
            .add(const Duration(seconds: 62))
            .millisecondsSinceEpoch,
      };
      world.happens(
        _dm,
        events: [
          early,
          say(session, 'last', by: lena),
        ],
      );
      await hears(timeline, 'last');
      expect(said(timeline.state, 'two'), isNull);
      // Each sync looks again.
      final syncs = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => server.push({}),
      );
      addTearDown(syncs.cancel);
      await comes('the change', () => said(timeline.state, 'two') != null);
      syncs.cancel();
    });

    test('that nobody may make', () async {
      final stranger = owner(mallory).add('MALLORY');
      final other = owner(bot).add('OTHER', isSigned: false);
      world.happens(_dm, changes: {mallory: 'join'});
      server.pushDevicesChanged(bot);
      await timeline.shows((s) => s.bridge != null);
      final mine = await send(timeline, 'mine');
      final theirs = say(session, 'theirs', by: lena);
      world.happens(_dm, events: [theirs]);
      await reaches(timeline, 'theirs', Protection.bridged);
      final (byStranger, byOther) = (share(stranger), share(other));
      world.happens(
        _dm,
        events: [
          for (final by in [byStranger, byOther]) ...[
            say(by, 'x', by: userId, replaces: mine.id),
            say(by, 'x', by: lena, replaces: theirs['event_id']),
          ],
          // Not for somebody else either.
          say(session, 'x', by: lena, replaces: mine.id),
          say(session, 'x', by: userId, replaces: theirs['event_id']),
          edit(mine.id, 'x'),
          edit(theirs['event_id'], 'x', sender: lena),
          say(session, 'last', by: lena),
        ],
      );
      await hears(timeline, 'last');
      expect(said(timeline.state, 'x'), isNull);
      expect(said(timeline.state, 'mine')!.protection, Protection.confirmed);
      expect(said(timeline.state, 'mine')!.edit!.hidesNewer, isTrue);
      expect(said(timeline.state, 'theirs')!.edit!.hidesNewer, isTrue);
    });
  });

  test('a question of the user is not changed by the bridge', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    await timeline.sendNew(
      NewPoll(question: 'Soup?', options: const ['Yes', 'No']),
    );
    bool isPoll(Message m) =>
        m.content is PollContent && m.id.startsWith(r'$sent-');
    final mine = (await timeline.shows((s) => s.messages.any(isPoll))).messages
        .firstWhere(isPoll);
    Map<String, Object?> poll(String question) => {
      'org.matrix.msc3381.poll.start': {
        'kind': 'org.matrix.msc3381.poll.disclosed',
        'max_selections': 1,
        'question': {'org.matrix.msc1767.text': question},
        'answers': [
          for (final id in ['a', 'b'])
            {'id': id, 'org.matrix.msc1767.text': id},
        ],
      },
      'org.matrix.msc1767.text': question,
    };
    final session = share(bridge);
    Map<String, Object?> asks(
      String question, {
      required String by,
      Object? replaces,
    }) => session.hide(
      'org.matrix.msc3381.poll.start',
      {
        ...poll(question),
        if (replaces != null) 'm.new_content': poll(question),
      },
      sender: by,
      relation: replaces == null
          ? null
          : {'rel_type': 'm.replace', 'event_id': replaces},
      chat: _dm,
    );
    final hers = asks('Tea?', by: lena);
    world.happens(
      _dm,
      events: [
        hers,
        asks('Coffee?', by: lena, replaces: hers['event_id']),
        asks('Salad?', by: userId, replaces: mine.id),
        say(session, 'last', by: lena),
      ],
    );
    await hears(timeline, 'last');
    PollContent? shown(Object? id) => switch (timeline.state.messages
        .where((m) => m.id == id)
        .firstOrNull
        ?.content) {
      final PollContent poll => poll,
      _ => null,
    };
    // A person at the service can change theirs, so this is how it is done.
    await timeline.shows((_) => shown(hers['event_id'])?.question == 'Coffee?');
    expect(shown(mine.id)!.question, 'Soup?');
    final now = timeline.state.messages.firstWhere((m) => m.id == mine.id);
    expect(now.protection, Protection.confirmed);
  });

  test('a vote of the user that the bridge has brought', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final timeline = await openChat();
    await timeline.sendNew(
      NewPoll(question: 'Soup?', options: const ['Yes', 'No']),
    );
    Message? poll() => timeline.state.messages
        .where((m) => m.content is PollContent && m.id.startsWith(r'$sent-'))
        .firstOrNull;
    PollContent content() => poll()!.content as PollContent;
    await timeline.shows((_) => poll() != null);
    final options = content().options;
    final session = share(bridge);
    Map<String, Object?> vote(String option, {required String by}) =>
        session.hide(
          'org.matrix.msc3381.poll.response',
          {
            'org.matrix.msc3381.poll.response': {
              'answers': [option],
            },
          },
          sender: by,
          relation: {'rel_type': 'm.reference', 'event_id': poll()!.id},
          chat: _dm,
        );
    world.happens(_dm, events: [vote(options.first.id, by: lena)]);
    await timeline.shows((_) => content().tally?.voterCount == 1);
    // What a person at the service has chosen needs no word.
    expect(content().tally!.unconfirmed, 0);

    world.happens(_dm, events: [vote(options.last.id, by: userId)]);
    await timeline.shows((_) => content().tally?.voterCount == 2);
    expect(content().tally!.ownOptionIds, {options.last.id});
    expect(content().tally!.unconfirmed, 1);
  });

  test('on a workplace device', () async {
    await account.close();
    Future<void> openAtWork() async => account = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {_dm},
      httpClient: server,
      loadProfiles: loadBook,
    );
    await openAtWork();
    final room = world.room(_dm, isEncrypted: true);
    // It asks for the state of its chats with all members.
    ((room['state']! as Map)['events']! as List<Map<String, Object?>>).addAll([
      being(bot),
      being(lena),
    ]);
    await start({_dm: room});
    final timeline = await openChat();
    final session = share(bridge);
    final passedOn = bridge.newSession();
    bridge.send(server, 'm.forwarded_room_key', {
      'algorithm': 'm.megolm.v1.aes-sha2',
      'room_id': _dm,
      'session_id': passedOn.id,
      'session_key': passedOn.exported,
      'sender_key': 'invented',
      'sender_claimed_ed25519_key': 'invented',
      'forwarding_curve25519_key_chain': <String>[],
    });
    final stranger = owner(mallory).add('MALLORY');
    world.happens(
      _dm,
      events: [
        say(share(stranger), 'forged', by: lena),
        say(passedOn, 'passed on', by: lena),
        say(session, 'Hello', by: lena),
      ],
    );
    await reaches(timeline, 'Hello', Protection.bridged);
    expect(said(timeline.state, 'forged')!.protection, Protection.unconfirmed);
    expect(said(timeline.state, 'passed on'), isNull);

    // The same after a restart, at which it shortens its keys.
    await timeline.close();
    await account.close();
    await openAtWork();
    final again = await account.openTimeline(_dm);
    await reaches(again, 'Hello', Protection.bridged);
    final registry = await account.bridgeRegistry();
    await registry.remove(registry.bridges.single.bridge.id);
    await reaches(again, 'Hello', Protection.unconfirmed);
  });

  test('the user at the service stands on their side', () async {
    await start({
      _dm: world.room(_dm, others: [bot, lena, self], isEncrypted: true),
    });
    final timeline = await openChat();
    final session = share(bridge);
    final stranger = owner(mallory).add('MALLORY');
    world.happens(
      _dm,
      events: [
        say(session, 'by me', by: self),
        say(share(stranger), 'forged', by: self),
        say(session, 'by her', by: lena),
      ],
    );
    final before = await reaches(timeline, 'by me', Protection.bridged);
    expect(before.isMine, isFalse);
    expect(before.isAtService, isFalse);

    await account.setOwnAtService(_dm, self, isOwn: true);
    final state = await timeline.shows(
      (s) => said(s, 'by me')?.isAtService ?? false,
    );
    final mine = said(state, 'by me')!;
    expect(mine.isMine, isTrue);
    expect(mine.protection, Protection.bridged);
    expect(state.canReact(mine), isTrue);
    expect(state.canEdit(mine), isFalse);
    expect(state.canDelete(mine), isFalse);
    await expectLater(
      timeline.edit(mine.id, 'x'),
      failsWith(AccountFailure.refused),
    );
    await expectLater(
      timeline.delete(mine.id),
      failsWith(AccountFailure.refused),
    );
    expect(said(state, 'by her')!.isMine, isFalse);
    // Its level is still said.
    expect(said(state, 'forged')!.protection, Protection.unconfirmed);

    // What they did there to a message is their own too.
    world.happens(
      _dm,
      events: [
        reaction(said(state, 'by her')!.id, '👍', sender: self),
        reaction(said(state, 'by her')!.id, '🎉', sender: lena),
      ],
    );
    final reacted = said(
      await timeline.shows(
        (s) => (said(s, 'by her')?.reactions.length ?? 0) == 2,
      ),
      'by her',
    )!.reactions;
    expect(reacted.map((r) => (r.symbol, r.isMine, r.isOwn)), [
      ('👍', false, true),
      ('🎉', false, false),
    ]);

    // It is no news and no number, though the server counts it.
    final key = share(bridge);
    server.push({
      'rooms': {
        'join': {
          _dm: {
            'timeline': {
              'events': [
                say(key, 'again by me', by: self),
                say(key, 'again by her', by: lena),
              ],
            },
            'unread_notifications': {'notification_count': 5},
          },
        },
      },
    });
    await hears(timeline, 'again by her');
    expect(timeline.state.unreadOf[null], 2);
    // Of the five that the server counts three are by the user.
    await account.looks(_dm, (chat) => chat.unread == 2);

    await account.setOwnAtService(_dm, self, isOwn: false);
    await timeline.shows((s) => !said(s, 'by me')!.isMine);
  });
}
