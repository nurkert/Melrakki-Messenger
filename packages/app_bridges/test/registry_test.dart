// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

const _instagram = ServiceId('instagram');
const _messenger = ServiceId('messenger');

Matcher _refused(NotConfirmedReason reason) =>
    throwsA(isA<NotConfirmed>().having((e) => e.reason, 'reason', reason));

void main() {
  late InventedServer server;
  late MemoryRecords records;
  var book = ProfileBook.read(bundledProfiles());

  setUp(() {
    server = InventedServer();
    records = MemoryRecords();
    book = ProfileBook.read(bundledProfiles());
  });

  Future<BridgeRegistry> open() => BridgeRegistry.open(
    server,
    records,
    book,
    now: () => DateTime.utc(2026, 12, 27),
  );

  Future<BridgeCandidate> look(
    BridgeRegistry registry,
    String bot, [
    ServiceId service = whatsapp,
  ]) async => (await BridgeSearch(server, book, registry).typed(bot, service))!;

  /// A confirmed bridge with [bot], which has the identity "key".
  Future<(BridgeRegistry, ConfirmedBridge)> confirmed([
    String name = 'whatsappbot',
    ServiceId service = whatsapp,
  ]) async {
    server.add(name, identity: 'key');
    server.seen[here(name)] = 'key';
    final registry = await open();
    final one = await look(registry, here(name), service);
    return (registry, await registry.confirm(one));
  }

  void says(String bot, String protocol, {String? by}) =>
      server.newsOf.add(BridgeNews([mark(bot, protocol, by: by)]));

  group('a confirmed bridge', () {
    test('has an ID of its own and is there after a restart', () async {
      final (registry, bridge) = await confirmed();
      expect(bridge.id.value, 'bridge-0');
      expect(bridge.account, alice);
      expect(bridge.bot, here('whatsappbot'));
      expect(bridge.isElsewhere, isFalse);
      expect(registry.holds(bridge), isTrue);
      final shown = registry.bridges.single.shown;
      expect(shown.evidence, {Evidence.typedByUser, Evidence.usualName});
      expect(shown.serviceName.value, 'WhatsApp');
      expect(shown.profile, 'mautrix-whatsapp');
      registry.close();
      expect(registry.holds(bridge), isFalse);

      final next = await open();
      final again = next.bridges.single;
      expect(again.bridge.id, bridge.id);
      expect(again.bridge.confirmedAt, bridge.confirmedAt);
      expect(again.shown.evidence, shown.evidence);
      expect(again.shown.ghosts, shown.ghosts);
      expect(next.holds(again.bridge), isTrue);
      expect(next.holds(bridge), isFalse, reason: 'from another session');
    });

    test('is not there if it could not be stored', () async {
      server.add('whatsappbot');
      final registry = await open();
      final one = await look(registry, here('whatsappbot'));
      records.fault = const FileSystemException('full');
      await expectLater(registry.confirm(one), throwsA(isA<Exception>()));
      expect(registry.bridges, isEmpty);
      records.fault = null;
      await registry.confirm(one);
      expect(registry.bridges, hasLength(1));
    });

    test('is not made twice, and a new one replaces the old object', () async {
      final (registry, bridge) = await confirmed();
      final one = await look(registry, bridge.bot);
      expect(one.confirmed, bridge.id);
      final again = await registry.confirm(one);
      expect(again.id, bridge.id);
      expect(registry.bridges, hasLength(1));
      expect(registry.holds(again), isTrue);
      expect(registry.holds(bridge), isFalse);
    });

    test('belongs to the account for which it was found', () async {
      server.add('whatsappbot');
      final registry = await open();
      final one = await look(registry, here('whatsappbot'));
      server.account = here('bob');
      await expectLater(
        registry.confirm(one),
        _refused(NotConfirmedReason.changed),
      );
    });

    test('that cannot be read counts as none and stays', () async {
      final (registry, _) = await confirmed();
      registry.close();
      final good = records.rows.values.single;
      StoredBridge row(String id, {String? bot, String? shown, String? stop}) =>
          StoredBridge(
            id: id,
            bot: bot ?? good.bot,
            service: good.service,
            confirmedAt: good.confirmedAt,
            isForNewChats: false,
            shown: shown ?? good.shown,
            stop: stop,
          );
      for (final bad in [
        row('a', bot: 'nobody'),
        row('b', bot: alice),
        row('c', shown: '{'),
        row('d', shown: '[]'),
        row('e', shown: '{}'),
        row('f', stop: 'x'),
      ]) {
        records.rows[bad.id] = bad;
      }
      final next = await open();
      expect(next.bridges.single.bridge.id.value, good.id);
      expect(records.rows, hasLength(7));
    });

    test('goes, and only that', () async {
      final (registry, bridge) = await confirmed();
      server.add('signalbot');
      final other = await registry.confirm(
        await look(registry, here('signalbot'), signal),
      );
      await registry.remove(bridge.id);
      await registry.remove(bridge.id);
      expect(registry.holds(bridge), isFalse);
      expect(registry.holds(other), isTrue);
      expect(registry[bridge.id], isNull);
      expect(records.rows.keys, [other.id.value]);
      // A stop that comes now does not bring it back.
      says(bridge.bot, 'signal');
      await pumpEventQueue();
      expect(records.rows.keys, [other.id.value]);
      await expectLater(
        registry.confirmAgain(bridge.id, seen: const BridgeStop()),
        _refused(NotConfirmedReason.gone),
      );
    });

    test('ends with the session', () async {
      final (registry, bridge) = await confirmed();
      final last = registry.changes.last;
      await server.newsOf.close();
      expect(await last, isEmpty);
      expect(registry.holds(bridge), isFalse);
      expect(registry.of(whatsapp), isEmpty);
      await expectLater(
        registry.useForNewChats(bridge.id),
        _refused(NotConfirmedReason.gone),
      );
      expect(records.rows, hasLength(1));
      registry.close();
    });

    test('does not hold while nobody is signed in', () async {
      final (registry, bridge) = await confirmed();
      server.isSignedIn = false;
      expect(registry.holds(bridge), isFalse);
      says(bridge.bot, 'whatsapp');
      await registry.review();
    });
  });

  group('for new chats', () {
    test('the first one is used until the user says otherwise', () async {
      final registry = await open();
      expect(registry.forNewChats(_instagram), isNull);
      final all = <ConfirmedBridge>[];
      for (final name in ['instagrambot', 'metabot', 'igbot']) {
        server.add(name);
        all.add(
          await registry.confirm(await look(registry, here(name), _instagram)),
        );
        expect(registry.forNewChats(_instagram), all.first);
      }
      expect(registry.of(_instagram), all);
      await registry.useForNewChats(all[1].id);
      expect(registry.forNewChats(_instagram), all[1]);
      expect(registry.bridges.where((one) => one.isForNewChats), hasLength(1));
      await registry.remove(all[1].id);
      expect(registry.forNewChats(_instagram), isNull, reason: 'who knows');
      await registry.remove(all[2].id);
      expect(registry.forNewChats(_instagram), all[0]);
      registry.close();
      expect((await open()).forNewChats(_instagram)!.id, all[0].id);
    });

    test('one that has stopped is not replaced in silence', () async {
      final (registry, bridge) = await confirmed();
      server.add('wa');
      final other = await registry.confirm(await look(registry, here('wa')));
      says(bridge.bot, 'signal');
      expect(registry.forNewChats(whatsapp), isNull);
      expect(registry.of(whatsapp), [other]);
    });
  });

  group('another service', () {
    test('stops the bridge at once and for good', () async {
      final (registry, bridge) = await confirmed();
      final changed = registry.changes.first;
      says(bridge.bot, 'signal');
      expect(registry.holds(bridge), isFalse);
      expect((await changed).single.stop!.announced, {'signal'});
      says(bridge.bot, 'whatsapp');
      expect(registry.holds(bridge), isFalse);
      await pumpEventQueue();
      registry.close();
      final next = await open();
      expect(next.holds(next.bridges.single.bridge), isFalse);
      expect(next.bridges.single.stop, const BridgeStop(announced: {'signal'}));
    });

    test('is agreed to once', () async {
      final (registry, bridge) = await confirmed();
      says(bridge.bot, 'meta');
      final seen = registry.bridges.single.stop!;
      says(bridge.bot, 'signal');
      await expectLater(
        registry.confirmAgain(bridge.id, seen: seen),
        _refused(NotConfirmedReason.changed),
      );
      final again = await registry.confirmAgain(
        bridge.id,
        seen: registry.bridges.single.stop!,
      );
      expect(again.id, bridge.id);
      expect(registry.holds(again), isTrue);
      expect(registry.holds(bridge), isFalse);
      says(bridge.bot, 'signal');
      expect(registry.holds(again), isTrue);
      says(bridge.bot, 'x-net');
      expect(registry.holds(again), isFalse);
    });

    for (final (name, write) in [
      (
        'the choice for new chats',
        (BridgeRegistry registry, BridgeId id) => registry.useForNewChats(id),
      ),
      (
        'a new yes',
        (BridgeRegistry registry, BridgeId id) async => registry.confirm(
          await look(registry, registry[id]!.bridge.bot),
          accepted: CandidateWarning.values.toSet(),
        ),
      ),
      (
        'a yes to another stop',
        (BridgeRegistry registry, BridgeId id) =>
            registry.confirmAgain(id, seen: registry[id]!.stop!),
      ),
    ]) {
      test('that comes while $name is written is not lost', () async {
        final (registry, first) = await confirmed();
        server.add('wa');
        final bridge = await registry.confirm(await look(registry, here('wa')));
        if (name.contains('stop')) says(bridge.bot, 'x-net');
        await pumpEventQueue();
        records.during = () {
          records.during = null;
          registry.introduced(
            registry[bridge.id]!.bridge,
            book.recognise(
              "Hello, I'm a Telegram bridge bot.\n\nUse `help` for help.",
            )!,
          );
        };
        await write(registry, bridge.id);
        expect(records.during, isNull);
        final now = registry[bridge.id]!;
        expect(now.stop!.announced, contains('telegram'));
        expect(registry.holds(now.bridge), isFalse);
        expect(registry.holds(first), isTrue);
        await pumpEventQueue();
        expect(records.rows[bridge.id.value]!.stop, contains('telegram'));
      });
    }

    test('from anybody else stops nothing', () async {
      final (registry, bridge) = await confirmed();
      says(bridge.bot, 'signal', by: here('mallory'));
      says(bridge.bot, 'signal', by: here('whatsapp_1'));
      says(here('mallory'), 'signal');
      expect(registry.holds(bridge), isTrue);
    });

    test('that was named while the app was closed is found', () async {
      final (registry, bridge) = await confirmed();
      server.addRoom([mark(bridge.bot, 'signal')]);
      expect(registry.holds(bridge), isTrue);
      await registry.review();
      expect(registry.holds(bridge), isFalse);
    });

    test('that was named before the last end stops the next start', () async {
      final (registry, bridge) = await confirmed();
      registry.close();
      server.addRoom([mark(bridge.bot, 'signal')]);
      final next = await open();
      expect(next.holds(next.bridges.single.bridge), isFalse);
    });

    test('that was named since the page was shown is not confirmed', () async {
      server.add('whatsappbot');
      final registry = await open();
      final one = await look(registry, here('whatsappbot'));
      server.addRoom([mark(here('whatsappbot'), 'signal')]);
      await expectLater(
        registry.confirm(one),
        _refused(NotConfirmedReason.changed),
      );
      final now = await look(registry, here('whatsappbot'));
      expect(now.warnings, {CandidateWarning.otherService});
      final bridge = await registry.confirm(now, accepted: now.warnings);
      await registry.review();
      expect(registry.holds(bridge), isTrue);
    });

    test('of a stopped bridge is not confirmed with an old page', () async {
      final (registry, bridge) = await confirmed();
      final one = await look(registry, bridge.bot);
      says(bridge.bot, 'signal');
      await expectLater(
        registry.confirm(one),
        _refused(NotConfirmedReason.changed),
      );
    });

    test('is fine for a bot that was confirmed for both', () async {
      final (registry, first) = await confirmed('metabot', _instagram);
      final one = await look(registry, here('metabot'), _messenger);
      expect(one.warnings, {CandidateWarning.otherService});
      final second = await registry.confirm(one, accepted: one.warnings);
      expect(second.id, isNot(first.id));
      says(first.bot, 'instagramgo');
      says(first.bot, 'facebookgo');
      expect([first, second].every(registry.holds), isTrue);
      expect(registry.madeBy(mark(first.bot, 'instagramgo')), first);
      expect(registry.madeBy(mark(first.bot, 'facebookgo')), second);
    });

    test('in the greeting counts as well', () async {
      final (registry, bridge) = await confirmed();
      RecognisedBot greeting(String service) => book.recognise(
        "Hello, I'm a $service bridge bot.\n\nUse `help` for help.",
      )!;
      registry.introduced(bridge, greeting('WhatsApp'));
      expect(registry.holds(bridge), isTrue);
      registry.introduced(bridge, greeting('Telegram'));
      expect(registry.holds(bridge), isFalse);
      expect(registry.bridges.single.stop!.announced, {'telegram'});
      final again = await registry.confirmAgain(
        bridge.id,
        seen: registry.bridges.single.stop!,
      );
      registry.introduced(again, greeting('Something'));
      expect(registry.bridges.single.stop!.announced, {'Something'});
    });

    test('in the greeting of a service without a profile', () async {
      server.addRoom([mark(here('xbot'), 'x-net', name: 'X Net')]);
      final registry = await open();
      final found = await BridgeSearch(server, book, registry).find().last;
      final bridge = await registry.confirm(found.candidates.single);
      registry.introduced(
        bridge,
        book.recognise(
          "Hello, I'm an X Net bridge bot.\n\nUse `help` for help.",
        )!,
      );
      expect(registry.holds(bridge), isTrue);
      expect(registry.profileOf(bridge), isNull);
      expect(registry.isGhost(bridge, here('x_1')), isFalse);
    });

    test('named without end does not grow without end', () async {
      final (registry, bridge) = await confirmed();
      for (var i = 0; i < 1000; i++) {
        says(bridge.bot, 'net$i');
      }
      expect(registry.bridges.single.stop!.announced, hasLength(16));
    });
  });

  group('another identity', () {
    test('stops the bridge, also between two looks', () async {
      final (registry, bridge) = await confirmed();
      server.seen[bridge.bot] = 'other';
      expect(registry.holds(bridge), isFalse);
      server.seen[bridge.bot] = 'key';
      expect(registry.holds(bridge), isFalse, reason: 'the user has to say so');
      expect(registry.bridges.single.stop!.hasOtherIdentity, isTrue);
      await pumpEventQueue();
      expect(records.rows.values.single.stop, isNotNull);
    });

    test('is agreed to, here and for the contact', () async {
      final (registry, bridge) = await confirmed();
      server
        ..known[bridge.bot] = 'key'
        ..identities[bridge.bot] = 'other'
        ..seen[bridge.bot] = 'other';
      server.newsOf.add(const BridgeNews());
      final seen = registry.bridges.single.stop!;
      server.faults['identities'] = InventedServer.fail;
      await expectLater(
        registry.confirmAgain(bridge.id, seen: seen),
        _refused(NotConfirmedReason.noAnswer),
      );
      server.faults.clear();
      server.faults['accept'] = InventedServer.fail;
      await expectLater(
        registry.confirmAgain(bridge.id, seen: seen),
        _refused(NotConfirmedReason.changed),
      );
      server.faults.clear();
      final again = await registry.confirmAgain(bridge.id, seen: seen);
      expect(server.accepted, [(bridge.bot, 'other')]);
      expect(registry.holds(again), isTrue);
    });

    test('that has changed once more is not agreed to unseen', () async {
      final (registry, bridge) = await confirmed();
      server.identities[bridge.bot] = 'second';
      await registry.review();
      final seen = registry.bridges.single.stop!;
      expect(seen.identity, 'second');
      for (final next in ['third', 'key', null]) {
        server.identities[bridge.bot] = next;
        await expectLater(
          registry.confirmAgain(bridge.id, seen: seen),
          _refused(NotConfirmedReason.changed),
        );
        expect(registry.bridges.single.stop!.identity, next);
      }
      final again = await registry.confirmAgain(
        bridge.id,
        seen: registry.bridges.single.stop!,
      );
      expect(registry.holds(again), isTrue);
    });

    test('that nobody has seen is not agreed to', () async {
      final (registry, bridge) = await confirmed();
      says(bridge.bot, 'signal');
      final seen = registry.bridges.single.stop!;
      server.identities[bridge.bot] = 'other';
      await expectLater(
        registry.confirmAgain(bridge.id, seen: seen),
        _refused(NotConfirmedReason.changed),
      );
      expect(registry.bridges.single.stop!.hasOtherIdentity, isTrue);
    });

    test('is said again when the bot is looked for', () async {
      // Nobody else on this device knew the bot, only its record.
      for (final isStopped in [false, true]) {
        server = InventedServer();
        records = MemoryRecords();
        final (registry, bridge) = await confirmed();
        server.identities[bridge.bot] = 'other';
        if (isStopped) await registry.review();
        final one = await look(registry, bridge.bot);
        expect(one.warnings, {CandidateWarning.identityChanged});
        await expectLater(
          registry.confirm(one),
          _refused(NotConfirmedReason.warned),
        );
        // Also for another service that the same bot speaks for.
        final second = await look(registry, bridge.bot, signal);
        expect(second.warnings, contains(CandidateWarning.identityChanged));
        server.seen[bridge.bot] = 'other';
        final again = await registry.confirm(one, accepted: one.warnings);
        expect(again.id, bridge.id);
        expect(registry.holds(again), isTrue);
      }
    });

    test('that came after the page was made is not agreed to', () async {
      final (registry, bridge) = await confirmed();
      final one = await look(registry, bridge.bot);
      server.identities[bridge.bot] = 'other';
      server.seen[bridge.bot] = 'other';
      expect(registry.holds(bridge), isFalse);
      server.faults['identities'] = InventedServer.fail;
      await expectLater(
        registry.confirm(one),
        _refused(NotConfirmedReason.changed),
      );
      server.faults.clear();
      final now = await look(registry, bridge.bot);
      server.faults['identities'] = InventedServer.fail;
      await expectLater(
        registry.confirm(now, accepted: now.warnings),
        _refused(NotConfirmedReason.noAnswer),
      );
      expect(registry.holds(bridge), isFalse);
    });

    test('in the place of none is not agreed to with that', () async {
      server
        ..add('whatsappbot')
        ..identities[here('whatsappbot')] = null
        ..known[here('whatsappbot')] = 'key';
      final registry = await open();
      final one = await look(registry, here('whatsappbot'));
      expect(one.warnings, {CandidateWarning.identityChanged});
      server.identities[here('whatsappbot')] = 'other';
      await expectLater(
        registry.confirm(one, accepted: one.warnings),
        _refused(NotConfirmedReason.changed),
      );
      expect(server.accepted, isEmpty);
    });

    test('is not forgotten by a new yes without an answer', () async {
      final (registry, bridge) = await confirmed();
      server.faults['identities'] = InventedServer.fail;
      final again = await registry.confirm(await look(registry, bridge.bot));
      expect(registry.holds(again), isTrue);
      expect(records.rows.values.single.identity, 'key');
      server.seen[bridge.bot] = 'other';
      expect(registry.holds(again), isFalse);
    });

    test('the first one that comes during a write is kept', () async {
      server.add('whatsappbot');
      final registry = await open();
      final bridge = await registry.confirm(
        await look(registry, here('whatsappbot')),
      );
      await pumpEventQueue();
      server.add('wa');
      final other = await registry.confirm(await look(registry, here('wa')));
      await pumpEventQueue();
      records.during = () {
        records.during = null;
        server.seen[bridge.bot] = 'key';
        expect(registry.holds(bridge), isTrue);
        server.seen.remove(bridge.bot);
      };
      await registry.useForNewChats(other.id);
      await pumpEventQueue();
      expect(records.rows[bridge.id.value]!.identity, 'key');
      server.seen[bridge.bot] = 'other';
      expect(registry.holds(bridge), isFalse);
    });

    test('since the page was shown is not confirmed', () async {
      server.add('whatsappbot', identity: 'key');
      final registry = await open();
      final one = await look(registry, here('whatsappbot'));
      expect(one.identity, 'key');
      server.identities[here('whatsappbot')] = 'other';
      await expectLater(
        registry.confirm(one),
        _refused(NotConfirmedReason.changed),
      );
    });

    test('of a contact that this device knew needs a second yes', () async {
      server
        ..add('whatsappbot', identity: 'other')
        ..known[here('whatsappbot')] = 'key';
      final registry = await open();
      final one = await look(registry, here('whatsappbot'));
      expect(one.warnings, {CandidateWarning.identityChanged});
      await expectLater(
        registry.confirm(one),
        _refused(NotConfirmedReason.warned),
      );
      expect(server.accepted, isEmpty);
      await registry.confirm(one, accepted: one.warnings);
      expect(server.accepted, [(here('whatsappbot'), 'other')]);
    });

    test('the first one that is seen counts from then on', () async {
      server.add('whatsappbot');
      final registry = await open();
      final bridge = await registry.confirm(
        await look(registry, here('whatsappbot')),
      );
      server.seen[bridge.bot] = 'key';
      expect(registry.holds(bridge), isTrue);
      await pumpEventQueue();
      expect(records.rows.values.single.identity, 'key');
      server.seen[bridge.bot] = 'other';
      expect(registry.holds(bridge), isFalse);
    });

    test('unless this device knew another one', () async {
      server.add('whatsappbot');
      final registry = await open();
      final bridge = await registry.confirm(
        await look(registry, here('whatsappbot')),
      );
      server
        ..known[bridge.bot] = 'key'
        ..seen[bridge.bot] = 'other';
      expect(registry.holds(bridge), isFalse);
    });

    test('or none is found by a review', () async {
      final (registry, bridge) = await confirmed();
      await registry.review();
      expect(registry.holds(bridge), isTrue);
      server.identities[bridge.bot] = null;
      await registry.review();
      expect(registry.holds(bridge), isFalse);
    });

    test('is not found by an answer from before a new yes', () async {
      final (registry, bridge) = await confirmed();
      server.identities[bridge.bot] = 'other';
      final late = registry.review();
      server.identities[bridge.bot] = 'key';
      final again = await registry.confirm(await look(registry, bridge.bot));
      await late;
      expect(registry.holds(again), isTrue);
    });
  });

  group('without an answer', () {
    for (final (name, fault) in [
      ('silent', InventedServer.silence),
      ('broken', InventedServer.fail),
      ('broken at once', InventedServer.failAtOnce),
    ]) {
      test('$name: the yes of the user counts, and all of it ends', () {
        fakeAsync((async) {
          server.add('whatsappbot');
          ConfirmedBridge? bridge;
          BridgeRegistry? registry;
          unawaited(() async {
            registry = await open();
            final one = await look(registry!, here('whatsappbot'));
            for (final question in ['rooms', 'identities', 'contacts']) {
              server.faults[question] = fault;
            }
            bridge = await registry!.confirm(one);
            await registry!.review();
          }());
          async.elapse(const Duration(minutes: 2));
          expect(registry!.holds(bridge!), isTrue);
          expect(async.pendingTimers, isEmpty);
        });
      });
    }
  });

  group('who made a room', () {
    test('only the bot or a ghost on its server says so', () async {
      final (registry, bridge) = await confirmed();
      ConfirmedBridge? by(String user, {String? bot, String as = 'whatsapp'}) =>
          registry.madeBy(mark(bot ?? bridge.bot, as, by: user));
      expect(by(bridge.bot), bridge);
      expect(by(here('whatsapp_1')), bridge);
      expect(by(here('mallory')), isNull);
      expect(by('@whatsapp_1:elsewhere.test'), isNull);
      expect(by(bridge.bot, bot: here('mallory')), isNull);
      expect(by(bridge.bot, as: 'signal'), isNull);
      says(bridge.bot, 'signal');
      expect(by(bridge.bot), isNull, reason: 'stopped');
    });

    test('neither the user nor the bot is a ghost', () async {
      server.account = here('whatsapp_me');
      final (registry, bridge) = await confirmed('whatsapp_bot');
      expect(registry.isGhost(bridge, here('whatsapp_me')), isFalse);
      expect(registry.isGhost(bridge, here('whatsapp_bot')), isFalse);
      expect(registry.isGhost(bridge, here('whatsapp_1')), isTrue);
    });
  });

  group('an added profile', () {
    ProfileBook added(String ghosts) => ProfileBook.read(
      bundledProfiles(),
      added: {
        'x.json': jsonEncode({
          'schema': 1,
          'id': 'x',
          'extends': 'mautrix-bridgev2',
          'service': {'id': 'x', 'name': 'X'},
          'identify': {
            'bots': ['xbot'],
            'ghosts': ghosts,
          },
          'prefix': {'default': '!x'},
        }),
      },
    );

    test('that takes others for people stops the bridge', () async {
      const service = ServiceId('x');
      book = added('x_.+');
      final (first, bridge) = await confirmed('xbot', service);
      expect(first.bridges.single.shown.isAdded, isTrue);
      expect(first.isGhost(bridge, here('x_1')), isTrue);
      first.close();

      book = added('.+');
      final second = await open();
      expect(second.bridges.single.stop!.hasOtherProfile, isTrue);
      final again = await second.confirmAgain(
        bridge.id,
        seen: second.bridges.single.stop!,
      );
      expect(second.holds(again), isTrue);
      second.close();

      book = ProfileBook.read(bundledProfiles());
      final third = await open();
      expect(third.bridges.single.stop!.hasOtherProfile, isTrue);
      final without = await third.confirmAgain(
        bridge.id,
        seen: third.bridges.single.stop!,
      );
      expect(third.holds(without), isTrue);
      expect(third.isGhost(without, here('x_1')), isFalse);
    });
  });

  test('an added profile that opens other pages stops the bridge', () async {
    const service = ServiceId('x');
    ProfileBook added(String domain, {bool isSpaced = false}) {
      final json = {
        'schema': 1,
        'id': 'x',
        'extends': 'mautrix-bridgev2',
        'service': {'id': 'x', 'name': 'X'},
        'identify': {
          'bots': ['xbot'],
          'ghosts': 'x_.+',
        },
        'prefix': {'default': '!x'},
        'web': {
          'cookies': {
            'url': 'https://$domain/login',
            'domains': [domain],
            'values': [
              {'name': 'session', 'from': 'cookie', 'key': 'session'},
            ],
          },
        },
      };
      final text = isSpaced
          ? const JsonEncoder.withIndent('  ').convert(json)
          : jsonEncode(json);
      final book = ProfileBook.read(bundledProfiles(), added: {'x.json': text});
      expect(book.problems, isEmpty);
      return book;
    }

    book = added('x.example');
    final (first, bridge) = await confirmed('xbot', service);
    first.close();
    book = added('x.example', isSpaced: true);
    final same = await open();
    expect(same.holds(same.bridges.single.bridge), isTrue);
    same.close();

    book = added('bank.example');
    final second = await open();
    expect(second.holds(second.bridges.single.bridge), isFalse);
    expect(second.bridges.single.stop!.hasOtherProfile, isTrue);
    // The page of a candidate does not say what has changed.
    await expectLater(
      second.confirm(await look(second, bridge.bot, service)),
      _refused(NotConfirmedReason.changed),
    );
    final again = await second.confirmAgain(
      bridge.id,
      seen: second.bridges.single.stop!,
    );
    expect(second.holds(again), isTrue);
  });

  test('other tests get theirs from a registry too', () async {
    final (registry, bridge) = await confirmedForTest(
      bot: '@bot:elsewhere.test',
    );
    expect(registry.holds(bridge), isTrue);
    expect(bridge.isElsewhere, isTrue);
    await registry.review();
    expect(registry.holds(bridge), isTrue);
  });

  test('orders of everything never confirm without a yes', () async {
    for (var seed = 0; seed < 300; seed++) {
      final random = Random(seed);
      server = InventedServer();
      records = MemoryRecords();
      final registry = await open();
      final search = BridgeSearch(server, book, registry);
      final yes = <(String, ServiceId)>{};
      final names = ['whatsappbot', 'metabot', 'mallory'];
      for (var i = 0; i < 40; i++) {
        final name = names[random.nextInt(3)];
        final bot = here(name);
        switch (random.nextInt(9)) {
          case 0:
            server.add(name, identity: 'key${random.nextInt(2)}');
          case 1:
            server.seen[bot] = 'key${random.nextInt(2)}';
          case 2:
            says(
              bot,
              ['whatsapp', 'signal', 'facebookgo'][random.nextInt(3)],
              by: here(names[random.nextInt(3)]),
            );
          case 3:
            unawaited(registry.review());
          case 4:
            records.fault = random.nextBool() ? StateError('full') : null;
          case 5:
            server.faults['identities'] = InventedServer.fail;
          case 6:
            server.faults.clear();
          case 7:
            unawaited(search.find().drain<void>());
          case 8:
            final one = (await search.typed(bot, whatsapp))!;
            final accepts = random.nextBool();
            try {
              final bridge = await registry.confirm(
                one,
                accepted: accepts ? one.warnings : const {},
              );
              expect(accepts || !one.needsSecondYes, isTrue);
              yes.add((bridge.bot, bridge.service));
            } on Object {
              // Not confirmed.
            }
        }
        for (final known in registry.bridges) {
          final bridge = known.bridge;
          expect(yes, contains((bridge.bot, bridge.service)));
          if (registry.holds(bridge)) {
            expect(registry[bridge.id]!.stop, isNull);
          }
        }
      }
      await pumpEventQueue();
      registry.close();
    }
  });
}
