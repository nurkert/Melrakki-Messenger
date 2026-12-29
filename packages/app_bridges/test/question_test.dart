// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart' show FoundService, ServiceDoubt;
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

/// Which bridges the one question is about, and which of them are ticked.
void main() {
  late InventedServer server;
  late BridgeRegistry registry;
  final bundled = ProfileBook.read(bundledProfiles());

  Future<BridgeSearch> open([ProfileBook? book]) async {
    registry = await BridgeRegistry.open(
      server,
      MemoryRecords(),
      book ?? bundled,
    );
    return BridgeSearch(server, book ?? bundled, registry);
  }

  Future<List<BridgeCandidate>> ask([ProfileBook? book]) async =>
      BridgeQuestion.among((await (await open(book)).inRooms()).candidates);

  Future<Map<String, FoundService>> found([ProfileBook? book]) async => {
    for (final one in await ask(book)) one.bot: BridgeQuestion.describe(one),
  };

  /// A bridge as it is on most servers: nobody can register there.
  void bridge(
    String bot,
    String service, {
    NameState state = NameState.refused,
    int chats = 1,
    Set<String>? others,
  }) {
    server.states[bot] = state;
    for (var i = 0; i < chats; i++) {
      server.addRoom([mark(here(bot), service)], others: others);
    }
  }

  setUp(() => server = InventedServer());

  test('six bridges with their usual names are all sure', () async {
    const six = {
      'whatsappbot': 'whatsapp',
      'signalbot': 'signal',
      'telegrambot': 'telegram',
      'instagrambot': 'instagram',
      'discordbot': 'discord',
      'linkedinbot': 'linkedin',
    };
    six.forEach(bridge);
    final all = await found();
    expect(all.keys, unorderedEquals(six.keys.map(here)));
    for (final one in all.values) {
      expect(one.doubts, isEmpty, reason: one.name);
      expect(one.isSure, isTrue);
      expect(one.chats, isNull, reason: 'nobody has proven a number');
    }
    // Without a warning nobody has to say yes twice.
    for (final one in await ask()) {
      await registry.confirm(one);
    }
    expect(registry.bridges, hasLength(6));
  });

  test(
    'what was found by its name is never sure, whatever the server says',
    () async {
      server
        ..add('whatsappbot', state: NameState.reserved, identity: 'key')
        ..add('signalbot')
        ..add('telegrambot', state: NameState.ordinary)
        ..contacts.add(here('signalbot'));
      bridge('discordbot', 'discord', state: NameState.unknown);
      server.add('discordbot');
      final all = (await (await open()).find().last).candidates;
      final named = {
        for (final one in BridgeQuestion.byName(all))
          one.bot: BridgeQuestion.describe(one),
      };
      expect(named.keys, {
        here('whatsappbot'),
        here('signalbot'),
        here('telegrambot'),
      });
      expect(named.values.any((one) => one.isSure), isFalse);
      expect(named[here('whatsappbot')]!.doubts, {ServiceDoubt.noChats});
      expect(named[here('whatsappbot')]!.isReserved, isTrue);
      expect(named[here('signalbot')]!.doubts, {
        ServiceDoubt.noChats,
        ServiceDoubt.notChecked,
      });
      expect(named[here('signalbot')]!.isUsual, isTrue);
      expect(named[here('telegrambot')]!.doubts, {
        ServiceDoubt.noChats,
        ServiceDoubt.ordinaryAccount,
      });
      // The one that has made a chat belongs to the other question.
      expect(BridgeQuestion.among(all).single.bot, here('discordbot'));
    },
  );

  test('another server is named as that, and nothing is asked of it', () async {
    server.faults['profile'] = InventedServer.fail;
    final search = await open();
    Future<FoundService> typed(String id) async =>
        BridgeQuestion.describe((await search.typed(id, whatsapp))!);
    final usual = await typed('@whatsappbot:elsewhere.test');
    expect(usual.doubts, {ServiceDoubt.otherServer, ServiceDoubt.noChats});
    expect(usual.isUsual, isFalse, reason: 'not on the own server');
    expect((await typed('@wa:elsewhere.test')).doubts, {
      ServiceDoubt.otherServer,
      ServiceDoubt.noChats,
      ServiceDoubt.unusualName,
    });
    expect(server.asked.any((q) => q.startsWith('name')), isFalse);
  });

  test('the name of a person whom a bridge brings is not that of a bot, and '
      'a server that says nothing about names is named', () async {
    server
      ..add('whatsapp_49', state: NameState.reserved)
      ..add('signalbot', state: NameState.refused);
    final search = await open();
    final person = await search.typed(here('whatsapp_49'), whatsapp);
    expect(BridgeQuestion.describe(person!).doubts, {
      ServiceDoubt.noChats,
      ServiceDoubt.unusualName,
    });
    final silent = await search.typed(
      here('signalbot'),
      const ServiceId('signal'),
    );
    expect(BridgeQuestion.describe(silent!).doubts, {
      ServiceDoubt.noChats,
      ServiceDoubt.notSaid,
    });
  });

  test(
    'a second one beside a bridge that has made no chat is not sure',
    () async {
      server.add('wa', state: NameState.refused);
      final search = await open();
      final first = (await search.typed(here('wa'), whatsapp))!;
      await registry.confirm(first, accepted: first.warnings);
      bridge('whatsappbot', 'whatsapp');
      final second = BridgeQuestion.among((await search.inRooms()).candidates);
      expect(BridgeQuestion.describe(second.single).doubts, {
        ServiceDoubt.several,
      });
    },
  );

  test('it asks only about bots in rooms, and writes to nobody', () async {
    bridge('whatsappbot', 'whatsapp');
    server.add('signalbot');
    expect((await found()).keys, [here('whatsappbot')]);
    expect(server.asked, [
      'rooms',
      'contacts',
      'identities ${here('whatsappbot')}',
      'name whatsappbot',
    ]);
    expect(server.accepted, isEmpty);
  });

  test('a name that the server reserves is enough, whatever it is', () async {
    bridge(
      'my_wa',
      'whatsapp',
      state: NameState.reserved,
      others: {here('my_wa'), here('whatsapp_1')},
      chats: 3,
    );
    server.addRoom(
      [mark(here('my_wa'), 'whatsapp')],
      others: {here('my_wa'), here('whatsapp_1'), here('mallory')},
    );
    final one = (await found()).values.single;
    expect(one.isSure, isTrue);
    expect(one.isReserved, isTrue);
    expect((one.chats, one.isAtLeast), (3, true));
  });

  test('a collection of chats is none, and names the account', () async {
    final bot = here('whatsappbot');
    bridge(
      'whatsappbot',
      'whatsapp',
      state: NameState.reserved,
      others: {bot, here('whatsapp_1')},
    );
    MarkedRoom space(String id, String sender, String name, {String? by}) =>
        MarkedRoom(
          id: id,
          marks: [
            BridgeMark.read(by ?? bot, {
              'bridgebot': bot,
              'protocol': {'id': 'whatsapp'},
              'com.beeper.room_type.v2': 'personal_filtering_space',
              'channel': {'fi.mau.receiver': '15550100'},
            })!,
          ],
          others: {bot},
          spaceName: (sender, name),
        );
    server.rooms.addAll([
      space('!1:x', bot, 'WhatsApp (+1 555 0100)'),
      space('!2:x', bot, 'WhatsApp (+1 555\u202E 0101)'),
      // Not the words of the bot, or not in its form.
      space('!3:x', here('mallory'), 'WhatsApp (Mallory)'),
      space('!4:x', bot, 'WhatsApp (Mallory)', by: here('mallory')),
      space('!5:x', bot, 'WhatsApp'),
      space('!6:x', bot, 'WhatsApp ()'),
    ]);
    final one = (await found()).values.single;
    expect(one.accounts, ['+1 555 0100', '+1 555 0101']);
    expect((one.chats, one.isAtLeast), (1, false));
  });

  group('never in advance:', () {
    Future<Set<ServiceDoubt>> doubts(String bot, [ProfileBook? book]) async =>
        (await found(book))[here(bot)]!.doubts;

    test('a look-alike', () async {
      bridge('whatsapp_bot', 'whatsapp');
      expect(await doubts('whatsapp_bot'), {ServiceDoubt.unusualName});
    });

    test('an ordinary account with the usual name', () async {
      bridge('whatsappbot', 'whatsapp', state: NameState.ordinary);
      expect(await doubts('whatsappbot'), {ServiceDoubt.ordinaryAccount});
    });

    test('a name of which the server says nothing for now', () async {
      for (final state in [
        NameState.unknown,
        NameState.limited,
        NameState.free,
      ]) {
        server = InventedServer();
        bridge('whatsappbot', 'whatsapp', state: state);
        expect(await doubts('whatsappbot'), {
          ServiceDoubt.notChecked,
        }, reason: state.name);
      }
    });

    test('those that come after the server wants no more questions', () async {
      bridge('whatsappbot', 'whatsapp', state: NameState.limited);
      bridge('signalbot', 'signal', state: NameState.limited);
      final all = await found();
      expect(all.values.where((one) => one.isSure), isEmpty);
      expect(server.asked.where((q) => q.startsWith('name')), hasLength(1));
    });

    test('where the server refuses such questions, it does so once', () async {
      bridge('whatsappbot', 'whatsapp');
      bridge('signalbot', 'signal');
      final all = await found();
      expect(all.values.every((one) => one.isSure), isTrue);
      expect(server.asked.where((q) => q.startsWith('name')), hasLength(1));
    });

    test('two bots for one service, both of them', () async {
      bridge('metabot', 'instagram');
      bridge('instagrambot', 'instagram');
      for (final bot in ['metabot', 'instagrambot']) {
        expect(await doubts(bot), {ServiceDoubt.several}, reason: bot);
      }
    });

    test('a second one beside one that is confirmed', () async {
      bridge('instagrambot', 'instagram');
      final search = await open();
      await registry.confirm(
        BridgeQuestion.among((await search.inRooms()).candidates).single,
      );
      bridge('metabot', 'instagram');
      final left = BridgeQuestion.among((await search.inRooms()).candidates);
      expect(left.single.bot, here('metabot'));
      expect(BridgeQuestion.doubtsOf(left.single), {ServiceDoubt.several});
    });

    test('one that speaks for others as well', () async {
      bridge('whatsappbot', 'whatsapp');
      server.addRoom([mark(here('whatsappbot'), 'signal')]);
      final one = (await ask()).firstWhere((one) => one.service == whatsapp);
      expect(BridgeQuestion.doubtsOf(one), contains(ServiceDoubt.otherService));
      expect(BridgeQuestion.describe(one).otherNames, {'signal'});
    });

    test('one with another identity than this device knew', () async {
      bridge('whatsappbot', 'whatsapp');
      server.known[here('whatsappbot')] = 'old';
      server.identities[here('whatsappbot')] = 'new';
      expect(await doubts('whatsappbot'), {ServiceDoubt.otherIdentity});
    });

    test('a service that nothing describes, or only what was added', () async {
      bridge('xbot', 'x-net', state: NameState.reserved);
      expect(await doubts('xbot'), {ServiceDoubt.unknownService});
      server = InventedServer();
      final book = ProfileBook.read(
        bundledProfiles(),
        added: {
          'x.json': jsonEncode({
            'schema': 1,
            'id': 'mine',
            'service': {'id': 'x-net', 'name': 'X Net'},
            'identify': {
              'bots': ['xbot'],
              'ghosts': 'x_.+',
            },
            'prefix': {'default': '!x'},
          }),
        },
      );
      bridge('xbot', 'x-net', state: NameState.reserved);
      final one = (await ask(book)).single;
      expect(one.isAdded, isTrue);
      expect(BridgeQuestion.doubtsOf(one), {ServiceDoubt.unknownService});
    });
  });

  test('others are not asked about at all', () async {
    server
      // Marked by somebody else, on another server, and only a private chat.
      ..addRoom([
        mark(here('whatsappbot'), 'whatsapp', by: here('mallory')),
        mark('@signalbot:elsewhere.test', 'signal'),
      ])
      ..contacts.add(here('telegrambot'));
    expect(await found(), isEmpty);
  });

  test('only bots that speak for themselves are a reason to look', () {
    expect(
      BridgeQuestion.botsIn([
        mark(here('whatsappbot'), 'whatsapp', by: here('mallory')),
        mark('@signalbot:elsewhere.test', 'signal'),
        mark(alice, 'signal'),
        mark(here('telegrambot'), 'telegram'),
      ], alice),
      {here('telegrambot')},
    );
  });

  test('a bridge that has stopped is no question of this kind', () async {
    bridge('whatsappbot', 'whatsapp');
    server.identities[here('whatsappbot')] = 'one';
    final search = await open();
    await registry.confirm(
      BridgeQuestion.among((await search.inRooms()).candidates).single,
    );
    server.seen[here('whatsappbot')] = 'two';
    server.newsOf.add(const BridgeNews());
    expect(registry.bridges.single.stop, isNotNull);
    expect(BridgeQuestion.among((await search.inRooms()).candidates), isEmpty);
  });

  test('silence, faults and no session end in time, with nothing sure', () {
    for (final question in ['rooms', 'contacts', 'name', 'identities']) {
      for (final fault in [
        InventedServer.silence,
        InventedServer.fail,
        InventedServer.failAtOnce,
      ]) {
        fakeAsync((time) {
          server = InventedServer();
          bridge('whatsappbot', 'whatsapp');
          server.faults[question] = fault;
          List<FoundService>? all;
          unawaited(found().then((value) => all = [...value.values]));
          time.elapse(const Duration(minutes: 1));
          expect(all, isNotNull, reason: question);
          expect(time.pendingTimers, isEmpty);
          if (question == 'name') {
            expect(all!.single.doubts, {ServiceDoubt.notChecked});
          }
        });
      }
    }
    fakeAsync((time) {
      server = InventedServer()..isSignedIn = true;
      BridgeSearch? search;
      unawaited(open().then((value) => search = value));
      time.flushMicrotasks();
      server.isSignedIn = false;
      FoundBridges? none;
      unawaited(search!.inRooms().then((value) => none = value));
      time.flushMicrotasks();
      expect(none!.candidates, isEmpty);
      expect(none!.unanswered, BridgeFinder.values.toSet());
    });
  });

  test('no mixture of true and false bridges ticks a wrong one', () async {
    const services = {
      'whatsapp': 'whatsappbot',
      'signal': 'signalbot',
      'telegram': 'telegrambot',
      'discord': 'discordbot',
    };
    // Reading the profiles takes far longer than a round.
    final withAdded = ProfileBook.read(
      bundledProfiles(),
      added: {
        'z.json': jsonEncode({
          'schema': 1,
          'id': 'mine',
          'service': {'id': 'mine', 'name': 'Mine'},
          'identify': {
            'bots': ['minebot'],
          },
          'prefix': {'default': '!x'},
        }),
      },
    );
    final random = Random(7);
    var sure = 0;
    for (var round = 0; round < 1500; round++) {
      server = InventedServer();
      final honest = <String>{};
      final perService = <String, int>{};
      final book = random.nextInt(4) == 0 ? withAdded : bundled;
      for (final MapEntry(key: service, value: usual) in services.entries) {
        for (var i = random.nextInt(3); i > 0; i--) {
          final kind = random.nextInt(9);
          final bot = switch (kind) {
            0 => '@$usual:elsewhere.test',
            1 => here('$usual${i}x'),
            _ => here(usual),
          };
          final name = partsOfUserIdForTest(bot);
          if (server.states.containsKey(name)) continue;
          final state = NameState.values[random.nextInt(6)];
          server.states[name] = state;
          final by = kind == 2 ? here('mallory') : bot;
          server.addRoom([
            for (var n = 0; n <= random.nextInt(2); n++)
              mark(bot, service, by: by),
          ]);
          final speaksForMore = kind == 3;
          if (speaksForMore) server.addRoom([mark(bot, 'x-net')]);
          final isChanged = kind == 4;
          if (isChanged) {
            server.known[bot] = 'old';
            server.identities[bot] = 'new';
          }
          if (by == bot && bot.endsWith(':example.test')) {
            perService[service] = (perService[service] ?? 0) + 1;
          }
          if (by == bot &&
              bot.endsWith(':example.test') &&
              !speaksForMore &&
              !isChanged &&
              (state == NameState.reserved ||
                  bot == here(usual) && state == NameState.refused)) {
            honest.add('$bot $service');
          }
        }
      }
      if (random.nextBool()) {
        server.states['minebot'] = NameState.reserved;
        server.addRoom([mark(here('minebot'), 'mine')]);
      }
      // One refusal speaks for all names, as on a server.
      final isClosed = server.states.containsValue(NameState.refused);
      for (final one in (await found(book)).values) {
        if (!one.isSure) continue;
        sure++;
        expect(
          honest.contains(one.id) ||
              isClosed && one.bot == here(services[one.service] ?? ''),
          isTrue,
          reason: 'round $round: ${one.id}',
        );
        expect(perService[one.service], 1, reason: 'round $round');
        expect(server.known, isNot(contains(one.bot)));
        expect(one.otherNames, isEmpty);
      }
    }
    expect(sure, greaterThan(200), reason: 'the test sees true ones as well');
  });
}

String partsOfUserIdForTest(String id) => id.substring(1, id.indexOf(':'));
