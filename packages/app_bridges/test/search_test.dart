// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

void main() {
  late InventedServer server;
  late MemoryRecords records;
  final bundled = ProfileBook.read(bundledProfiles());

  setUp(() {
    server = InventedServer();
    records = MemoryRecords();
  });

  Future<(BridgeSearch, BridgeRegistry)> open([ProfileBook? book]) async {
    final registry = await BridgeRegistry.open(
      server,
      records,
      book ?? bundled,
    );
    return (BridgeSearch(server, book ?? bundled, registry), registry);
  }

  Future<FoundBridges> find([ProfileBook? book]) async {
    final (search, _) = await open(book);
    return search.find().last;
  }

  group('what is found', () {
    test('a usual name, before anybody has written to it', () async {
      server.add('whatsappbot', called: 'WhatsApp bridge bot');
      final found = await find();
      final one = found.candidates.single;
      expect(one.bot, here('whatsappbot'));
      expect(one.service, whatsapp);
      expect(one.serviceName.value, 'WhatsApp');
      expect(one.displayName!.value, 'WhatsApp bridge bot');
      expect(one.evidence, {Evidence.usualName});
      expect(one.warnings, isEmpty);
      expect(one.isUsual, isTrue);
      expect(one.isStrong, isFalse);
      expect(one.isKnownService, isTrue);
      expect(one.isAdded, isFalse);
      expect(one.use, isNull, reason: 'not proven');
      expect(found.isComplete, isTrue);
      expect(found.of(whatsapp), [one]);
      expect(found.unanswered, {BridgeFinder.reservedNames});
    });

    test('every usual name of the profiles is asked for once', () async {
      await find();
      final asked = server.asked.where((q) => q.startsWith('profile')).toList();
      expect(asked.toSet(), hasLength(asked.length));
      expect(asked, contains('profile ${here('igbot')}'));
      expect(asked, contains('profile ${here('discordbot')}'));
      expect(asked.length, lessThan(20));
      expect(asked.every((q) => q.endsWith(':example.test')), isTrue);
      expect(
        server.asked.where((q) => q.startsWith('name')),
        isEmpty,
        reason: 'the server said that there is nobody',
      );
    });

    test('a reserved name, and its chats only then', () async {
      server
        ..add('whatsappbot', state: NameState.reserved)
        ..addRoom(
          [mark(here('whatsappbot'), 'whatsapp')],
          others: {here('whatsappbot'), here('whatsapp_1')},
        )
        ..addRoom(
          [mark(here('whatsappbot'), 'whatsapp')],
          others: {here('whatsappbot'), here('whatsapp_1'), here('whatsapp_2')},
        );
      final one = (await find()).candidates.single;
      expect(one.evidence, {
        Evidence.reservedName,
        Evidence.usualName,
        Evidence.markedRoom,
      });
      expect(one.isStrong, isTrue);
      expect((one.use!.chats, one.use!.people), (2, 1));
      expect(one.use!.isAtLeast, isFalse);
    });

    test('a name that is reserved where profiles are not shown', () async {
      server.faults['profile'] = InventedServer.fail;
      server.states['signalbot'] = NameState.reserved;
      final found = await find();
      expect(found.candidates.single.service, signal);
      expect(found.candidates.single.evidence, {Evidence.reservedName});
      expect(found.unanswered, {
        BridgeFinder.usualNames,
        BridgeFinder.reservedNames,
      });
    });

    test('who is there also by who could take the name', () async {
      server.faults['profile'] = InventedServer.fail;
      for (final name in bundled.profiles.expand((one) => one.signs.bots)) {
        server.states[name] = NameState.free;
      }
      server.states['signalbot'] = NameState.ordinary;
      final found = await find();
      final one = found.candidates.single;
      expect(one.bot, here('signalbot'));
      expect(one.warnings, {CandidateWarning.ordinaryAccount});
      expect(found.unanswered, isEmpty);
    });

    test('a bot with another name by its rooms', () async {
      server
        ..addRoom([mark(here('wa'), 'whatsapp')])
        ..contacts.add(here('wa'));
      final one = (await find()).candidates.single;
      expect(one.evidence, {Evidence.markedRoom, Evidence.existingChat});
      expect(one.service, whatsapp);
      expect(one.isUsual, isFalse, reason: 'its ID has to be shown');
    });

    test('a usual name that one is alone with, whatever its profile', () async {
      server.faults['profile'] = InventedServer.fail;
      server.contacts.addAll([here('signalbot'), here('bob')]);
      final one = (await find()).candidates.single;
      expect(one.bot, here('signalbot'));
      expect(one.evidence, {Evidence.usualName, Evidence.existingChat});
    });

    test('a service that no profile knows', () async {
      server.addRoom([mark(here('xbot'), 'x-net', name: 'X Net')]);
      final one = (await find()).candidates.single;
      expect(one.service, const ServiceId('x-net'));
      expect(one.serviceName.value, 'X Net');
      expect(one.isKnownService, isFalse);
      expect(one.profile, isNull);
    });

    test('two bots for one service, and none is chosen', () async {
      server
        ..add('instagrambot')
        ..add('metabot', state: NameState.reserved);
      final (search, registry) = await open();
      final found = await search.find().last;
      const instagram = ServiceId('instagram');
      expect(found.of(instagram).map((one) => one.bot), [
        here('metabot'),
        here('instagrambot'),
      ]);
      for (final one in found.of(instagram)) {
        expect(one.warnings, {CandidateWarning.severalForService});
        expect(one.needsSecondYes, isFalse);
      }
      // The same bot can be that of another service.
      expect(found.of(const ServiceId('messenger')).single.warnings, isEmpty);
      expect(registry.bridges, isEmpty);
    });

    test('a name of two services, and its rooms say which', () async {
      server
        ..add('metabot', state: NameState.reserved)
        ..addRoom([mark(here('metabot'), 'instagramgo')]);
      final one = (await find()).candidates.single;
      expect(one.service, const ServiceId('instagram'));
      // It can be both, if it says so itself.
      server.addRoom([mark(here('metabot'), 'facebookgo')]);
      expect((await find()).candidates.map((one) => one.service.value), {
        'instagram',
        'messenger',
      });
    });

    test('what others say about its rooms does not count for that', () async {
      server
        ..add('metabot', state: NameState.reserved)
        ..addRoom([mark(here('metabot'), 'instagramgo', by: here('mallory'))]);
      expect((await find()).candidates.map((one) => one.service.value), {
        'instagram',
        'messenger',
      });
    });

    test('a confirmed one comes first and says so', () async {
      server
        ..add('instagrambot', state: NameState.reserved)
        ..add('metabot')
        ..addRoom([mark(here('metabot'), 'instagramgo')]);
      final (search, registry) = await open();
      const instagram = ServiceId('instagram');
      final first = (await search.find().last)
          .of(instagram)
          .firstWhere((one) => one.bot == here('metabot'));
      final bridge = await registry.confirm(first);
      final again = (await search.find().last).of(instagram).first;
      expect(again.confirmed, bridge.id);
      expect(again.use!.chats, 1, reason: 'its own rooms count now');
    });
  });

  group('an attack:', () {
    test('a look-alike or a copied display name is not suggested', () async {
      server
        ..add('whatsapp_bot', called: 'WhatsApp bridge bot')
        ..add('whatsappb0t', called: 'WhatsApp bridge bot')
        ..add('bob', called: 'WhatsApp bridge bot')
        ..contacts.addAll([here('whatsapp_bot'), here('bob')]);
      expect((await find()).candidates, isEmpty);
    });

    test('an ordinary account with a usual name needs a second yes', () async {
      server
        ..add(
          'whatsappbot',
          called: 'WhatsApp bridge bot',
          state: NameState.ordinary,
        )
        ..addRoom(
          [mark(here('whatsappbot'), 'whatsapp')],
          others: {here('whatsappbot'), here('whatsapp_1')},
        );
      final (search, registry) = await open();
      final one = (await search.find().last).candidates.single;
      expect(one.warnings, {CandidateWarning.ordinaryAccount});
      expect(one.use, isNull, reason: 'it could have made these rooms itself');
      await expectLater(registry.confirm(one), throwsA(isA<NotConfirmed>()));
      expect(registry.bridges, isEmpty);
    });

    test('a member names the real bot in a mark', () async {
      server
        ..addRoom([
          mark(here('whatsappbot'), 'whatsapp', by: here('mallory')),
          mark(here('wa'), 'signal', by: here('mallory')),
        ])
        ..add('whatsappbot', state: NameState.reserved);
      final one = (await find()).candidates.single;
      expect(one.bot, here('whatsappbot'));
      expect(one.evidence, isNot(contains(Evidence.markedRoom)));
      expect(one.use!.chats, 0);
    });

    test('an account names itself, with false people around it', () async {
      server
        ..accounts[here('mallory')] = 'WhatsApp'
        ..addRoom(
          [mark(here('mallory'), 'whatsapp')],
          others: {here('mallory'), here('whatsapp_1')},
        );
      final one = (await find()).candidates.single;
      expect(one.bot, here('mallory'));
      expect(one.isStrong, isFalse);
      expect(one.isUsual, isFalse);
      expect(one.use, isNull);
    });

    test(
      'a stranger in a room of the real bot adds nothing to its use',
      () async {
        server
          ..add('whatsappbot', state: NameState.reserved)
          ..addRoom(
            [mark(here('whatsappbot'), 'whatsapp')],
            others: {here('whatsappbot'), here('whatsapp_1'), here('mallory')},
          )
          ..addRoom(
            [mark(here('whatsappbot'), 'whatsapp')],
            others: {here('whatsappbot'), '@whatsapp_1:elsewhere.test'},
          )
          ..addRoom([mark(here('whatsappbot'), 'whatsapp')]);
        final use = (await find()).candidates.single.use!;
        expect((use.chats, use.people, use.isAtLeast), (0, 0, true));
      },
    );

    test('a bot on another server is not suggested', () async {
      server
        ..addRoom([mark('@whatsappbot:elsewhere.test', 'whatsapp')])
        ..contacts.add('@whatsappbot:elsewhere.test');
      expect((await find()).candidates, isEmpty);
    });

    test('a bot of one service calls itself another', () async {
      server
        ..add('whatsappbot')
        ..addRoom([mark(here('whatsappbot'), 'signal')]);
      final (search, registry) = await open();
      final found = await search.find().last;
      final one = found.of(whatsapp).single;
      expect(one.warnings, {CandidateWarning.otherService});
      expect(one.otherNames, {'signal'});
      await expectLater(registry.confirm(one), throwsA(isA<NotConfirmed>()));
    });

    test('a strange service takes the name of a known one', () async {
      server.addRoom([mark(here('xbot'), 'x-net', name: 'whatsApp')]);
      expect((await find()).candidates.single.serviceName.value, 'x-net');
    });

    test('a strange service differs from a known one by a trifle', () async {
      for (final name in ['whatsApp', 'whats-app', 'whats\u200Capp']) {
        server.addRoom([mark(here('xbot'), name, name: 'X')]);
      }
      expect((await find()).candidates, isEmpty);
      for (final name in ['Whats App', 'WhatsApp\u200C', 'WhatsApp\u3164']) {
        server.rooms.clear();
        server.addRoom([mark(here('xbot'), 'x-net', name: name)]);
        final one = (await find()).candidates.single;
        expect(one.serviceName.value, 'x-net', reason: name);
      }
    });

    test('a name turns the text around it', () async {
      server
        ..add('signalbot', called: '\u202Etob\u202C egdirb \u200B${'a' * 500}')
        ..addRoom([mark(here('xbot'), 'x', name: '\u202Eevil')]);
      final found = await find();
      final name = found.of(signal).single.displayName!.value;
      expect(name, startsWith('tob egdirb'));
      expect(name.length, lessThanOrEqualTo(80));
      expect(found.of(const ServiceId('x')).single.serviceName.value, 'evil');
    });

    test('rooms full of marks leave the usual names in place', () async {
      server.add('whatsappbot');
      for (var i = 0; i < 500; i++) {
        server.addRoom([
          for (var j = 0; j < 20; j++) mark(here('mallory$i'), 'net$j'),
        ]);
      }
      final found = await find();
      expect(found.candidates, hasLength(BridgeSearch.mostCandidates));
      expect(found.candidates.first.bot, here('whatsappbot'));
    });

    test('an added profile is seen as such and never replaces', () async {
      const net = ServiceId('a-net');
      String profile(String id, String service, List<String> bots) =>
          jsonEncode({
            'schema': 1,
            'id': id,
            'extends': 'mautrix-bridgev2',
            'service': {'id': service, 'name': 'Net'},
            'identify': {'bots': bots, 'ghosts': '.+'},
            'prefix': {'default': '!x'},
          });
      final book = ProfileBook.read(
        bundledProfiles(),
        added: {
          'a.json': profile('a', net.value, ['whatsappbot', 'evilbot']),
          'b.json': profile('b', 'other', [
            for (var i = 0; i < 100; i++) 'name$i',
          ]),
        },
      );
      expect(book.problems, isEmpty);
      server
        ..add('whatsappbot')
        ..add('evilbot', state: NameState.reserved)
        ..addRoom(
          [mark(here('evilbot'), net.value)],
          others: {here('evilbot'), here('bob')},
        );
      final found = await find(book);
      final own = found.of(whatsapp).firstWhere((o) => !o.isAdded);
      final added = found.of(net).firstWhere((o) => o.isAdded);
      expect(own.bot, here('whatsappbot'));
      expect(added.bot, here('evilbot'));
      expect(added.isUsual, isFalse);
      expect(added.use, isNull, reason: 'its pattern takes everybody');
      expect(
        server.asked.where((q) => q.startsWith('profile')).length,
        lessThanOrEqualTo(40),
      );
    });
  });

  group('a typed ID', () {
    test('that is none, or the own one, is nothing', () async {
      final (search, _) = await open();
      for (final id in [
        '',
        'whatsappbot',
        '@whatsappbot',
        '@:example.test',
        '@a:',
        '@a:b c',
        '@wh\u0430tsappbot:example.test', // a letter of another script
        '@what\u200Bsappbot:example.test',
        '@bot:example.test/../x',
        '@${'a' * 300}:example.test',
        alice,
      ]) {
        expect(await search.typed(id, whatsapp), isNull, reason: id);
      }
      expect(server.asked, isEmpty);
    });

    test('is asked for, with what is known of it', () async {
      server
        ..add('wa', called: 'Bot', state: NameState.reserved, identity: 'key')
        ..contacts.add(here('wa'));
      final (search, _) = await open();
      final one = (await search.typed(' ${here('wa')} ', whatsapp))!;
      expect(one.evidence, {
        Evidence.typedByUser,
        Evidence.reservedName,
        Evidence.existingChat,
      });
      expect(one.warnings, isEmpty);
      expect(one.identity, 'key');
      expect(one.isUsual, isFalse);
    });

    test('on another server needs a second yes', () async {
      final (search, registry) = await open();
      server.faults['profile'] = InventedServer.fail;
      final one = (await search.typed('@bot:elsewhere.test:8448', whatsapp))!;
      expect(one.warnings, {CandidateWarning.otherServer});
      expect(server.asked.any((q) => q.startsWith('name')), isFalse);
      await expectLater(registry.confirm(one), throwsA(isA<NotConfirmed>()));
      final bridge = await registry.confirm(one, accepted: one.warnings);
      expect(bridge.isElsewhere, isTrue);
    });

    test('that nobody has, or that an ordinary account has', () async {
      final (search, _) = await open();
      final nobody = (await search.typed(here('nobody'), whatsapp))!;
      expect(nobody.warnings, {CandidateWarning.notFound});
      server.add('bob', state: NameState.ordinary);
      final bob = (await search.typed(here('bob'), whatsapp))!;
      expect(bob.warnings, {CandidateWarning.ordinaryAccount});
      server.faults['profile'] = InventedServer.fail;
      final unsure = (await search.typed(here('nobody'), whatsapp))!;
      expect(unsure.warnings, isEmpty, reason: 'unknown is not missing');
    });

    test('for a service that no profile knows', () async {
      server.add('x');
      final (search, _) = await open();
      final one = (await search.typed(here('x'), const ServiceId('x-net')))!;
      expect(one.isKnownService, isFalse);
      expect(one.serviceName.value, 'x-net');
    });
  });

  group('without an answer', () {
    const questions = ['rooms', 'contacts', 'profile', 'name', 'identities'];

    test('one way does not stop the others, and all of them end', () {
      for (final question in questions) {
        for (final fault in [
          InventedServer.silence,
          InventedServer.fail,
          InventedServer.failAtOnce,
        ]) {
          fakeAsync((async) {
            server = InventedServer()
              ..add('whatsappbot', state: NameState.reserved)
              ..contacts.add(here('whatsappbot'))
              ..addRoom([mark(here('whatsappbot'), 'whatsapp')]);
            server.faults[question] = fault;
            FoundBridges? last;
            var isDone = false;
            unawaited(
              open().then((opened) {
                opened.$1.find().listen(
                  (found) => last = found,
                  onDone: () => isDone = true,
                );
              }),
            );
            async.elapse(BridgeSearch.longest);
            expect(isDone, isTrue, reason: question);
            expect(last!.isComplete, isTrue);
            expect(last!.unanswered, isNotEmpty);
            expect(last!.candidates.single.bot, here('whatsappbot'));
            expect(async.pendingTimers, isEmpty);
          });
        }
      }
    });

    test('from anybody, nothing is found and nothing is confirmed', () {
      fakeAsync((async) {
        for (final question in questions) {
          server.faults[question] = InventedServer.silence;
        }
        FoundBridges? last;
        BridgeCandidate? typed;
        BridgeRegistry? registry;
        unawaited(
          open().then((opened) async {
            registry = opened.$2;
            opened.$1.find().listen((found) => last = found);
            typed = await opened.$1.typed(here('bot'), whatsapp);
          }),
        );
        async.elapse(BridgeSearch.longest);
        expect(last!.candidates, isEmpty);
        expect(
          last!.unanswered,
          containsAll([BridgeFinder.rooms, BridgeFinder.usualNames]),
        );
        expect(typed!.evidence, {Evidence.typedByUser});
        expect(registry!.bridges, isEmpty);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('nobody is signed in', () async {
      final (search, _) = await open();
      server.isSignedIn = false;
      final found = await search.find().toList();
      expect(found.single.isComplete, isTrue);
      expect(found.single.unanswered, BridgeFinder.values.toSet());
      expect(await search.typed(here('bot'), whatsapp), isNull);
    });
  });

  group('the limits of the server', () {
    test('names are asked for one after the other, found ones first', () {
      fakeAsync((async) {
        server
          ..pause = const Duration(seconds: 1)
          ..add('signalbot');
        server.faults['identities'] = InventedServer.fail;
        for (final name in ['whatsappbot', 'telegrambot']) {
          server.states[name] = NameState.reserved;
        }
        final isOpen = {here('whatsappbot'), here('telegrambot')};
        final slow = _Picky(server, isOpen);
        FoundBridges? last;
        unawaited(
          BridgeRegistry.open(slow, records, bundled).then((registry) {
            BridgeSearch(
              slow,
              bundled,
              registry,
            ).find().listen((found) => last = found);
          }),
        );
        async.elapse(BridgeSearch.longest);
        expect(server.mostAtOnce, 1);
        final names = server.asked.where((q) => q.startsWith('name')).toList();
        expect(names, hasLength(3));
        expect(names.first, 'name signalbot');
        expect(last!.candidates, hasLength(3));
      });
    });

    test('a server that refuses is not asked again', () async {
      server
        ..add('signalbot', state: NameState.refused)
        ..add('whatsappbot', state: NameState.refused);
      final found = await find();
      expect(server.asked.where((q) => q.startsWith('name')), hasLength(1));
      expect(found.candidates, hasLength(2));
      expect(found.candidates.every((one) => one.warnings.isEmpty), isTrue);
    });

    test('nor for profiles once it has enough', () async {
      final slow = _Picky(server, const {}, isLimited: true);
      final registry = await BridgeRegistry.open(slow, records, bundled);
      final found = await BridgeSearch(slow, bundled, registry).find().last;
      expect(slow.profiles, lessThanOrEqualTo(4));
      expect(found.unanswered, contains(BridgeFinder.usualNames));
    });

    test('it waits as long as the server asks for, and then goes on', () {
      fakeAsync((async) {
        server.add('telegrambot');
        const wait = Duration(seconds: 3);
        final slow = _Picky(server, const {}, limits: 4, wait: wait);
        FoundBridges? last;
        unawaited(
          BridgeRegistry.open(slow, records, bundled).then((registry) {
            BridgeSearch(
              slow,
              bundled,
              registry,
            ).find().listen((found) => last = found);
          }),
        );
        async.elapse(const Duration(milliseconds: 2900));
        expect(slow.profiles, 4, reason: 'nothing is asked in the pause');
        async.elapse(const Duration(seconds: 1));
        expect(last!.isComplete, isTrue);
        expect(last!.candidates.single.bot, here('telegrambot'));
        expect(last!.unanswered, isNot(contains(BridgeFinder.usualNames)));
      });
    });

    test('a server that always wants a pause, or a long one, is left', () {
      for (final wait in const [Duration(seconds: 1), Duration(minutes: 5)]) {
        fakeAsync((async) {
          final slow = _Picky(server, const {}, isLimited: true, wait: wait);
          FoundBridges? last;
          unawaited(
            BridgeRegistry.open(slow, MemoryRecords(), bundled).then((all) {
              BridgeSearch(
                slow,
                bundled,
                all,
              ).find().listen((found) => last = found);
            }),
          );
          async.elapse(BridgeSearch.longest);
          expect(last!.isComplete, isTrue);
          expect(last!.unanswered, contains(BridgeFinder.usualNames));
          expect(slow.profiles, lessThanOrEqualTo(12), reason: '$wait');
          expect(
            server.asked.where((q) => q.startsWith('name')),
            isEmpty,
            reason: 'nor in another way',
          );
        });
      }
    });

    test('nothing more is asked once nobody listens', () async {
      final (search, _) = await open();
      final heard = search.find().listen((_) {});
      await heard.cancel();
      final before = server.asked.length;
      await pumpEventQueue();
      expect(server.asked.length, before);
    });
  });

  test('nothing is written to anybody before the choice', () async {
    server
      ..add('whatsappbot', state: NameState.reserved, identity: 'key')
      ..add('signalbot')
      ..contacts.add(here('signalbot'));
    final (search, registry) = await open();
    await search.find().last;
    await search.typed(here('other'), whatsapp);
    // The interface has no way to write, so these are all it was asked.
    expect(
      {for (final question in server.asked) question.split(' ').first},
      {'rooms', 'contacts', 'profile', 'name', 'identities'},
    );
    expect(server.accepted, isEmpty);
    expect(records.rows, isEmpty);
    expect(registry.bridges, isEmpty);
  });

  test('no mark makes an exception, whatever is in it', () {
    final random = Random(1);
    Object? any([int depth = 0]) => switch (random.nextInt(depth > 3 ? 6 : 9)) {
      0 => null,
      1 => random.nextInt(9),
      2 => random.nextBool(),
      3 => '@bot:example.test',
      4 => String.fromCharCodes([
        for (var i = 0; i < random.nextInt(200); i++) random.nextInt(0xFFFF),
      ]),
      5 => 1.5,
      6 => [any(depth + 1)],
      _ => {
        for (final key in ['bridgebot', 'protocol', 'id', 'displayname'])
          if (random.nextBool()) key: any(depth + 1),
      },
    };
    var read = 0;
    for (var i = 0; i < 20000; i++) {
      final content = {
        'bridgebot': any(3),
        'protocol': random.nextInt(9) == 0
            ? any(3)
            : {'id': any(3), 'displayname': any(3)},
      };
      final mark = BridgeMark.read('@a:example.test', content);
      if (mark == null) continue;
      read++;
      expect(mark.protocol.length, lessThanOrEqualTo(BridgeMark.maxProtocol));
      expect(isVisibleLine(mark.protocol), isTrue);
    }
    expect(read, greaterThan(200));
  });
}

/// The server says nothing about the profiles in [_open], or that it has had
/// enough.
final class _Picky implements BridgeSources {
  _Picky(
    this._server,
    this._open, {
    this.isLimited = false,
    this.limits = 0,
    this.wait,
  });

  final InventedServer _server;
  final Set<String> _open;
  final bool isLimited;

  /// How many questions are refused before all is well.
  final int limits;
  final Duration? wait;
  var profiles = 0;

  @override
  Future<BotProfileAnswer> profileOf(String user) async {
    profiles++;
    if (isLimited || profiles <= limits) {
      return BotProfileAnswer(Existence.limited, wait: wait);
    }
    return _open.contains(user)
        ? const BotProfileAnswer(Existence.unknown)
        : _server.profileOf(user);
  }

  @override
  String get account => _server.account;
  @override
  Stream<BridgeNews> get news => _server.news;
  @override
  Future<List<MarkedRoom>> markedRooms() => _server.markedRooms();
  @override
  Future<Set<String>> privateContacts() => _server.privateContacts();
  @override
  Future<NameState> nameState(String name) => _server.nameState(name);
  @override
  Future<Map<String, BotIdentity>> askIdentities(Set<String> users) =>
      _server.askIdentities(users);
  @override
  BotIdentity? identityOf(String user) => _server.identityOf(user);
  @override
  Future<void> acceptIdentity(String user, String identity) =>
      _server.acceptIdentity(user, identity);
}
