// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'shared_devices.dart';
import 'support.dart';

const _bot = '@whatsappbot:example.test';

/// What a server, a wrong clock or too much of everything can do to the bridges
/// that devices share.
void main() {
  final book = ProfileBook.read(bundledProfiles());
  late Cloud cloud;
  late Device a;
  late Device b;
  late DateTime time;
  DateTime now() => time = time.add(const Duration(seconds: 1));

  Device device(String name, {Duration late = Duration.zero}) {
    final one = Device(name, cloud, book, now: () => now().subtract(late));
    one.server
      ..add('whatsappbot', identity: 'key')
      ..seen[_bot] = 'key';
    return one;
  }

  setUp(() async {
    time = DateTime.utc(2026, 12, 27);
    cloud = Cloud();
    a = device('A', late: const Duration(hours: 1));
    b = device('B');
    await a.open();
    await b.open();
  });

  Future<void> syncAll(List<Device> devices) async {
    for (var i = 0; i < 6; i++) {
      for (final one in devices) {
        one.shares.sync();
        await Device.settle();
      }
    }
  }

  /// The bot introduces itself as that of another service. No room says it, so
  /// no other look at the server finds it again.
  void introduce(Device device) => device.registry.introduced(
    device[_bot]!.bridge,
    RecognisedBot(
      profile: book['mautrix-signal']!,
      serviceName: BridgeText('Signal'),
      isGeneral: false,
    ),
  );

  Future<void> again(Device device) => device.registry.confirmAgain(
    device[_bot]!.bridge.id,
    seen: device[_bot]!.stop!,
  );

  test('a new device trusts nothing by an entry alone', () async {
    await b.confirm(_bot);
    b.shares.sync();
    final old = cloud.state;
    await b.registry.remove(b[_bot]!.bridge.id);
    b.shares.sync();
    cloud.state = old;
    final c = device('C');
    await c.open();
    await syncAll([c]);
    await c.registry.review();
    await c.restart();
    await c.registry.review();
    expect(c.holds(_bot), isFalse);
    // The user can say it there, and only then it counts.
    await again(c);
    expect(c.holds(_bot), isTrue);
  });

  test('a stop is not lost to a clock that is late', () async {
    await a.confirm(_bot);
    await b.confirm(_bot);
    await syncAll([a, b]);
    expect((a.holds(_bot), b.holds(_bot)), (true, true));

    // Both stop, and only the user of B says yes again.
    introduce(b);
    await again(b);
    introduce(a);
    expect((a.holds(_bot), b.holds(_bot)), (false, true));
    await syncAll([b, a]);
    expect((a.holds(_bot), b.holds(_bot)), (false, false));
    await again(b);
    await syncAll([a, b]);
    expect((a.holds(_bot), b.holds(_bot)), (true, true));
  });

  test('a stop stands whatever became of its reasons', () async {
    b.server.faults['identities'] = InventedServer.fail;
    await a.confirm(_bot);
    await syncAll([a, b]);
    introduce(a);
    final (:key, :value) = a.shares.values.entries
        .map((entry) => (key: entry.key, value: entry.value))
        .singleWhere((entry) => entry.key.startsWith('stop '));
    await a.shares.write(key, {...value, 'announced': 'damaged'});
    await syncAll([a, b]);
    expect(b[_bot]!.stop!.isTold, isTrue);
    b.server.faults.clear();
    await b.registry.review();
    expect(b[_bot]!.stop?.isTold, isTrue);
  });

  test('every shared bridge can be stopped, whatever the bots say', () async {
    for (var i = 0; i < 60; i++) {
      a.server.add('bot$i', identity: 'k' * 42 + String.fromCharCode(48 + i));
      await a.confirm(here('bot$i'), ServiceId('service$i'));
    }
    await syncAll([a]);
    Set<String> of(String kind) => {
      for (final record in cloud.state.records.values)
        if (record.key.startsWith('$kind ')) record.key.split(' ').last,
    };
    expect(of('yes').length, greaterThan(9));
    a.server.newsOf.add(
      BridgeNews([
        for (var i = 0; i < 60; i++)
          for (var n = 0; n < 16; n++) mark(here('bot$i'), '$n' * 50),
      ]),
    );
    await syncAll([a]);
    expect(of('stop'), containsAll(of('yes')));
    expect(sizeOfShared(cloud.state), lessThanOrEqualTo(maxShared));
  });

  test('two devices that both had a bridge go on without a question', () async {
    for (final one in [a, b]) {
      one.server
        ..identities[_bot] = null
        ..seen.remove(_bot);
      await one.confirm(_bot);
    }
    // As a version stored it that shared nothing.
    for (final one in [a, b]) {
      final row = one.records.rows.values.single;
      final shown = (jsonDecode(row.shown) as Map)
        ..remove('yes')
        ..remove('over');
      one.records.rows[row.id] = StoredBridge(
        id: row.id,
        bot: row.bot,
        service: row.service,
        confirmedAt: row.confirmedAt,
        isForNewChats: row.isForNewChats,
        identity: row.identity,
        shown: jsonEncode(shown),
        stop: row.stop,
      );
      one.server.faults['identities'] = InventedServer.fail;
      await one.restart();
    }
    for (var i = 0; i < 4; i++) {
      for (final one in [a, b]) {
        one.shares.sync();
        await Device.settle();
        expect((a.holds(_bot), b.holds(_bot)), (true, true));
      }
    }
  });

  test('nobody is asked anything while nothing happens', () async {
    await a.confirm(_bot);
    await syncAll([a, b]);
    final asked = (a.server.asked.length, b.server.asked.length);
    final writes = a.shares.writes + b.shares.writes;
    for (var i = 0; i < 20; i++) {
      a.server.newsOf.add(const BridgeNews());
      b.server.newsOf.add(const BridgeNews());
      await syncAll([a, b]);
    }
    expect((a.server.asked.length, b.server.asked.length), asked);
    expect(a.shares.writes + b.shares.writes, writes);
  });
}
