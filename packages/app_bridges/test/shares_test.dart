// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'shared_devices.dart';
import 'support.dart';

const _pair = (bot: '@whatsappbot:example.test', service: 'whatsapp');
const _bot = '@whatsappbot:example.test';

void main() {
  final book = ProfileBook.read(bundledProfiles());

  group('what is shared', () {
    const yes = SharedYes(
      at: Stamp(5, 'A'),
      over: {'B': 4},
      name: 'WhatsApp',
      identity: 'key',
      profile: 'mautrix-whatsapp',
      evidence: {Evidence.markedRoom},
      warnings: {CandidateWarning.ordinaryAccount},
      announced: {'other'},
    );

    Map<String, Object?> through(Map<String, Object?> json) =>
        jsonDecode(jsonEncode(json)) as Map<String, Object?>;

    test('comes back as it was', () {
      final back = SharedYes.read(through(yes.toJson()))!;
      expect(back.toJson(), yes.toJson());
      expect(back.over, {'B': 4});
      expect(back.warnings, {CandidateWarning.ordinaryAccount});
      expect(
        SharedYes.read(through(const SharedYes.gone(Stamp(9, 'A')).toJson()))!
            .isGone,
        isTrue,
      );
      final stop = SharedStop.read(
        through(
          const SharedStop(
            at: Stamp(7, 'C'),
            hasOtherIdentity: true,
            identity: 'new',
            announced: {'x'},
          ).toJson(),
        ),
      )!;
      expect(
        (stop.hasOtherIdentity, stop.identity, stop.announced.single),
        (true, 'new', 'x'),
      );
      expect(stop.at, const Stamp(7, 'C'));
    });

    test('names every field, so that none from before stays', () {
      expect(
        const SharedYes.gone(Stamp(9, 'A')).toJson().keys.toSet(),
        yes.toJson().keys.toSet(),
      );
    });

    test('a stop that a yes did not know stands', () {
      expect(yes.isStoppedBy(const Stamp(4, 'B')), isFalse);
      expect(yes.isStoppedBy(const Stamp(1, 'C')), isTrue);
      expect(yes.isStoppedBy(const Stamp(3, 'B')), isFalse);
      expect(
        const SharedYes(at: Stamp(99, 'A')).isStoppedBy(const Stamp(1, '')),
        isTrue,
      );
    });

    test('is read only if it can be, whatever is in it', () {
      final random = Random(1);
      const junk = <Object?>[
        null,
        0,
        -1,
        1.5,
        true,
        '',
        '\u202e',
        <Object?>[],
        <Object?>[1],
        [1, 'A'],
        [0, 'A'],
        [9007199254740991, 'A'],
        ['1', 'A'],
        [5, 'A', 'B'],
        <String, Object?>{},
        {'A': 5},
        {'A': 0},
        {'A': '5'},
      ];
      final long = 'x' * 101;
      Object? any() => random.nextInt(8) == 0
          ? long
          : random.nextInt(8) == 0
          ? [for (var i = 0; i < 17; i++) '$i']
          : junk[random.nextInt(junk.length)];
      var read = 0;
      for (var i = 0; i < 5000; i++) {
        final json = yes.toJson();
        for (var n = random.nextInt(4); n >= 0; n--) {
          json[json.keys.elementAt(random.nextInt(json.length))] = any();
        }
        final stop = {'at': any(), 'other': any(), 'announced': any()};
        final all = SharedBridges.read({
          'yes $_bot whatsapp': through(json),
          'stop A $_bot whatsapp': through(stop),
          'own $_bot whatsapp': {'own': any(), 'not': any()},
          'use whatsapp': {'bot': any()},
        }, account: alice);
        if (all.yes[_pair] case final one? when !one.isGone) {
          read++;
          expect(one.name, isNotEmpty);
          expect(one.at.time, inInclusiveRange(1, 1 << 52));
          expect(one.toJson().toString().length, lessThan(4000));
          // A yes that knew a stop never comes without it.
          expect(
            one.over.isEmpty,
            ((json['over'] ?? const <String, Object?>{}) as Map).isEmpty,
          );
        }
      }
      expect(read, greaterThan(100));
    });

    test('is left out under a name that cannot be a bridge', () {
      final all = SharedBridges.read({
        for (final key in [
          '',
          'yes',
          'yes ',
          'yes  whatsapp',
          'yes $_bot',
          'yes $_bot ',
          'yes $alice whatsapp',
          'yes bot whatsapp',
          'yes @b\u0456t:example.test whatsapp',
          'yes $_bot ${'x' * 101}',
          'no $_bot whatsapp',
        ])
          key: yes.toJson(),
      }, account: alice);
      expect(all.yes, isEmpty);
    });

    test('has no more bridges than anybody can have', () {
      final all = SharedBridges.read({
        for (var i = 0; i < 500; i++) 'yes @b$i:x.test s': yes.toJson(),
      }, account: alice);
      expect(all.yes, hasLength(SharedBridges.mostShared));
    });
  });

  group('two devices', () {
    late Cloud cloud;
    late Device a;
    late Device b;
    var time = DateTime.utc(2026, 12, 27);

    void bothSee(void Function(InventedServer server) change) {
      change(a.server);
      change(b.server);
    }

    setUp(() async {
      time = DateTime.utc(2026, 12, 27);
      cloud = Cloud();
      DateTime now() => time = time.add(const Duration(seconds: 1));
      a = Device('A', cloud, book, now: now);
      b = Device('B', cloud, book, now: now);
      bothSee((server) {
        server.add('whatsappbot', identity: 'key');
        server.seen[_bot] = 'key';
      });
      await a.open();
      await b.open();
    });

    Future<void> syncAll([List<Device>? devices]) async {
      for (var i = 0; i < 6; i++) {
        for (final device in devices ?? [a, b]) {
          device.shares.sync();
          await Device.settle();
        }
      }
    }

    /// The user says yes once on every device where a bridge is only new.
    Future<void> shareAll([List<Device>? devices]) async {
      await syncAll(devices);
      for (final device in devices ?? [a, b]) {
        for (final known in device.registry.bridges) {
          if (known.stop case final stop?
              when stop.isOnlyNew && !stop.isProposal && stop.doubts.isEmpty) {
            await device.registry.confirmAgain(known.bridge.id, seen: stop);
          }
        }
      }
      await syncAll(devices);
    }

    test('a new one offers the services at once, proven by itself', () async {
      final first = await a.confirm(_bot);
      await syncAll();
      expect(b.holds(_bot), isFalse);
      expect(b[_bot]!.stop, const BridgeStop(isNew: true));
      final found = await b.look(_bot, whatsapp);
      expect((found.confirmed, found.otherNames.length), (null, 0));
      await b.registry.confirm(found);
      await syncAll();
      expect(a.holds(_bot), isTrue);
      expect(b.holds(_bot), isTrue);
      final known = b[_bot]!;
      expect(known.shown.serviceName.value, 'WhatsApp');
      expect(known.isForNewChats, isTrue);
      expect(b.server.asked, contains('identities $_bot'));
      expect(b.server.asked, contains('profile $_bot'));
      expect(known.bridge, isNot(same(first)));
      // And nothing more is said about it.
      final writes = a.shares.writes + b.shares.writes;
      await syncAll();
      expect(a.shares.writes + b.shares.writes, writes);
      await b.restart();
      expect(b.holds(_bot), isTrue);
    });

    test('nothing holds until this device has an answer', () async {
      b.server.faults['identities'] = InventedServer.fail;
      await a.confirm(_bot);
      await syncAll();
      expect(b.holds(_bot), isFalse);
      expect(b[_bot]!.stop!.isUnchecked, isTrue);
      await expectLater(
        b.registry.confirmAgain(b[_bot]!.bridge.id, seen: b[_bot]!.stop!),
        throwsA(isA<NotConfirmed>()),
      );
      b.server.faults.clear();
      await b.registry.review();
      expect(b.holds(_bot), isFalse);
      expect(b[_bot]!.stop!.isUnchecked, isFalse);
      await shareAll();
      expect((a.holds(_bot), b.holds(_bot)), (true, true));
    });

    test('another identity is not trusted, and that stays here', () async {
      b.server.identities[_bot] = 'false';
      b.server.seen[_bot] = 'false';
      await a.confirm(_bot);
      await syncAll();
      expect(b.holds(_bot), isFalse);
      expect(b[_bot]!.stop!.hasOtherIdentity, isTrue);
      expect(b[_bot]!.stop!.identity, 'false');
      expect(a.holds(_bot), isTrue);
      await b.restart();
      await b.registry.review();
      expect(b.holds(_bot), isFalse);
    });

    test('a name that nobody agreed to is not trusted', () async {
      b.server.addRoom([mark(_bot, 'signal')]);
      await a.confirm(_bot);
      await syncAll();
      expect(b.holds(_bot), isFalse);
      expect(b[_bot]!.stop!.announced, {'signal'});
    });

    test('a doubt that nobody agreed to is not trusted', () async {
      b.server.states['whatsappbot'] = NameState.ordinary;
      await a.confirm(_bot);
      await syncAll();
      expect(b.holds(_bot), isFalse);
      final stop = b[_bot]!.stop!;
      expect(stop.doubts, {CandidateWarning.ordinaryAccount});
      // Once the user agrees here, it holds on both.
      await b.registry.confirmAgain(b[_bot]!.bridge.id, seen: stop);
      a.server.states['whatsappbot'] = NameState.ordinary;
      await syncAll();
      expect((a.holds(_bot), b.holds(_bot)), (true, true));
    });

    test('a bot on another server is not trusted without that yes', () async {
      const far = '@whatsappbot:evil.test';
      await a.shares.write(
        SharedBridges.keyOfYes((bot: far, service: 'whatsapp')),
        const SharedYes(
          at: Stamp(5, 'A'),
          name: 'WhatsApp',
          identity: 'far',
          profile: 'mautrix-whatsapp',
        ).toJson(),
      );
      b.server
        ..accounts[far] = null
        ..identities[far] = 'far'
        ..seen[far] = 'far';
      a.shares.sync();
      b.shares.sync();
      await Device.settle();
      expect(b.holds(far), isFalse);
      expect(b[far]!.stop!.doubts, {CandidateWarning.otherServer});
    });

    test('nobody gets the name of a known service', () async {
      const other = (bot: '@other:example.test', service: 'other');
      await a.shares.write(
        SharedBridges.keyOfYes(other),
        const SharedYes(at: Stamp(5, 'A'), name: 'Whats\u200bApp').toJson(),
      );
      a.shares.sync();
      b.shares.sync();
      await Device.settle();
      expect(b[other.bot]!.shown.serviceName.value, 'other');
    });

    test('a stop and the yes after it travel', () async {
      await a.confirm(_bot);
      await shareAll();
      a.server.identities[_bot] = a.server.seen[_bot] = 'new';
      a.server.newsOf.add(const BridgeNews());
      expect(a.holds(_bot), isFalse);
      await syncAll();
      expect(b.holds(_bot), isFalse);
      expect(b[_bot]!.stop!.isTold, isTrue);

      b.server.identities[_bot] = b.server.seen[_bot] = 'new';
      b.server.known[_bot] = 'key';
      final again = b[_bot]!;
      await b.registry
          .confirmAgain(again.bridge.id, seen: again.stop!)
          .onError<NotConfirmed>(
            (_, _) =>
                b.registry.confirmAgain(again.bridge.id, seen: b[_bot]!.stop!),
          );
      await syncAll();
      expect((a.holds(_bot), b.holds(_bot)), (true, true));
    });

    test('a stop wins over a later yes that did not know it', () async {
      await a.confirm(_bot);
      await shareAll();
      a.server.newsOf.add(BridgeNews([mark(_bot, 'signal')]));
      expect(a.holds(_bot), isFalse);
      // Later, and offline.
      await b.confirm(_bot);
      expect(b.holds(_bot), isTrue);
      await syncAll([b, a]);
      expect((a.holds(_bot), b.holds(_bot)), (false, false));
      expect(b[_bot]!.stop!.announced, {'signal'});
      await b.registry.confirmAgain(b[_bot]!.bridge.id, seen: b[_bot]!.stop!);
      await syncAll();
      expect((a.holds(_bot), b.holds(_bot)), (true, true));
    });

    test('a removal travels, and nothing brings the bridge back', () async {
      await a.confirm(_bot);
      await shareAll();
      final old = cloud.state;
      await b.registry.remove(b[_bot]!.bridge.id);
      await syncAll();
      expect((a[_bot], b[_bot]), (null, null));
      cloud.state = old;
      await syncAll();
      await a.restart();
      await b.restart();
      expect((a[_bot], b[_bot]), (null, null));
      await a.confirm(_bot);
      await shareAll();
      expect((a.holds(_bot), b.holds(_bot)), (true, true));
    });

    test('a removal that was cut off is finished', () async {
      await a.confirm(_bot);
      a.records.fault = StateError('ended');
      await expectLater(
        a.registry.remove(a[_bot]!.bridge.id),
        throwsA(isA<StateError>()),
      );
      a.records.fault = null;
      await a.restart();
      expect(a[_bot], isNull);
    });

    test('an old entry never makes a stopped bridge trusted', () async {
      await a.confirm(_bot);
      await shareAll();
      a.server.newsOf.add(BridgeNews([mark(_bot, 'signal')]));
      await syncAll();
      for (final old in [...cloud.before]) {
        cloud.state = old;
        await syncAll([b, a]);
        await b.restart();
        await Device.settle();
        expect((a.holds(_bot), b.holds(_bot)), (false, false));
      }
    });

    test('who the user is there, and who not, travels', () async {
      await a.confirm(_bot);
      await shareAll();
      final id = a[_bot]!.bridge.id;
      final (me, other) = (here('whatsapp_1'), here('whatsapp_2'));
      await a.registry.setOwn(id, me, isOwn: true);
      await a.registry.learnOwn(id, {other});
      await a.registry.setOwn(id, other, isOwn: false);
      await syncAll();
      expect(b[_bot]!.own, {me});
      await b.registry.learnOwn(b[_bot]!.bridge.id, {other});
      expect(b[_bot]!.own, {me});
    });

    test('an added profile counts only if it is the same here', () async {
      final text = jsonEncode({
        'schema': 1,
        'id': 'mine',
        'extends': 'mautrix-bridgev2',
        'service': {'id': 'mine', 'name': 'Mine'},
        'identify': {
          'bots': ['minebot'],
          'ghosts': 'mine_.+',
        },
        'prefix': {'default': '!mine'},
      });
      final added = ProfileBook.read(
        bundledProfiles(),
        added: {'mine.json': text},
      );
      if (added.profiles.every((one) => one.id != 'mine')) {
        fail('${added.problems}');
      }
      a.book = added;
      await a.restart();
      bothSee((server) => server.add('minebot', identity: 'm'));
      const mine = ServiceId('mine');
      await a.confirm(here('minebot'), mine);
      await syncAll();
      expect(a.holds(here('minebot')), isTrue);
      expect(b.holds(here('minebot')), isFalse);
      expect(b[here('minebot')]!.stop!.hasOtherProfile, isTrue);
      expect(jsonEncode(cloud.state.toJson()), isNot(contains('mine_')));

      final c = Device('C', cloud, added, now: () => time);
      c.server.add('minebot', identity: 'm');
      await c.open();
      await shareAll([c]);
      expect(c.holds(here('minebot')), isTrue);

      // The same name, and other people.
      final d = Device(
        'D',
        cloud,
        ProfileBook.read(
          bundledProfiles(),
          added: {'mine.json': text.replaceAll('mine_', '')},
        ),
        now: () => time,
      );
      d.server.add('minebot', identity: 'm');
      await d.open();
      await syncAll([d]);
      expect(d[here('minebot')]!.stop!.hasOtherProfile, isTrue);
    });

    test('several bots for one service: one choice for all', () async {
      bothSee((server) => server.add('second', identity: 'two'));
      await a.confirm(_bot);
      await b.confirm(here('second'));
      await shareAll();
      String? chosen(Device device) =>
          device.registry.forNewChats(whatsapp)?.bot;
      expect(chosen(a), isNotNull);
      expect(chosen(a), chosen(b));
      await a.registry.useForNewChats(a[_bot]!.bridge.id);
      await syncAll();
      expect((chosen(a), chosen(b)), (_bot, _bot));
      await b.registry.remove(b[_bot]!.bridge.id);
      await syncAll();
      expect((chosen(a), chosen(b)), (here('second'), here('second')));
    });

    test('full of yeses, a stop still gets there', () async {
      bothSee((server) {
        for (var i = 0; i < 60; i++) {
          server.add('bot$i', identity: 'k$i');
          server.seen[here('bot$i')] = 'k$i';
        }
      });
      for (var i = 0; i < 60; i++) {
        await a.confirm(here('bot$i'), ServiceId('service$i'));
      }
      await syncAll();
      expect(sizeOfShared(cloud.state), lessThan(maxShared));
      expect(b.registry.bridges.length, inInclusiveRange(10, 59));
      a.server.newsOf.add(BridgeNews([mark(here('bot0'), 'evil')]));
      await syncAll();
      expect(b.holds(here('bot0')), isFalse);
      expect(b[here('bot0')]!.stop!.announced, {'evil'});
    });

    test('random orders end equal, and a stop is never lost', () async {
      var held = 0;
      for (var seed = 0; seed < 150; seed++) {
        final random = Random(seed);
        cloud = Cloud();
        DateTime now() => time = time.add(const Duration(seconds: 1));
        // One clock is an hour late.
        a = Device('A', cloud, book, now: now);
        b = Device(
          'B',
          cloud,
          book,
          now: () => now().subtract(const Duration(hours: 1)),
        );
        final bots = [_bot, here('second')];
        bothSee((server) {
          server.add('whatsappbot', identity: 'key');
          server.add('second', identity: 'two');
          server.seen[_bot] = 'key';
          server.seen[here('second')] = 'two';
        });
        await a.open();
        await b.open();

        var names = 0;
        final log = <String>[];
        for (var step = 0; step < 25; step++) {
          final device = random.nextBool() ? a : b;
          final bot = bots[random.nextInt(2)];
          final known = device[bot];
          final who = '${device.shares.device} ${bot.substring(1, 4)}';
          switch (random.nextInt(9)) {
            case 0 || 1 when known == null:
              log.add('$who yes');
              await device.confirm(bot);
            case 2 when known != null && known.stop == null:
              final name = 'name${names++}';
              log.add('$who names $name');
              device.server.newsOf.add(BridgeNews([mark(bot, name)]));
            case 3 when known?.stop != null:
              log.add('$who again');
              try {
                await device.registry.confirmAgain(
                  known!.bridge.id,
                  seen: known.stop!,
                );
              } on NotConfirmed {
                log.add('refused');
              }
            case 4 when known != null:
              log.add('$who removes');
              await device.registry.remove(known.bridge.id);
            case 5 when cloud.before.isNotEmpty:
              log.add('the server goes back');
              cloud.state = cloud.before[random.nextInt(cloud.before.length)];
            case 6:
              log.add('$who restarts');
              await device.restart();
            case 7 || 8:
              log.add('$who syncs');
              device.shares.sync();
          }
          await Device.settle();
        }
        await syncAll();
        await a.registry.review();
        await b.registry.review();
        await shareAll();
        Object state(Device device) => [
          for (final bot in bots)
            if (device[bot] case final known?)
              (
                bot,
                known.shown.announced.toList()..sort(),
                device.holds(bot),
                known.isForNewChats,
              ).toString(),
        ];
        expect(state(a), state(b), reason: 'seed $seed: ${log.join('; ')}');
        final told = SharedBridges.read(a.shares.values, account: alice);
        for (final bot in bots.where(a.holds)) {
          final pair = (bot: bot, service: 'whatsapp');
          held++;
          // Whoever said the yes that counts knew every stop there ever was.
          for (final stop in [...a.shares.stops, ...b.shares.stops]) {
            final key = SharedBridges.keyOfStop(pair, stop.$2.at.device);
            if (stop.$1 != key) continue;
            expect(
              told.yes[pair]!.isStoppedBy(stop.$2.at),
              isFalse,
              reason: 'seed $seed: ${log.join('; ')}',
            );
          }
        }
        final writes = a.shares.writes + b.shares.writes;
        await syncAll();
        expect(
          a.shares.writes + b.shares.writes,
          writes,
          reason: 'seed $seed goes on without end',
        );
        a.registry.close();
        b.registry.close();
      }
      expect(held, greaterThan(50));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
