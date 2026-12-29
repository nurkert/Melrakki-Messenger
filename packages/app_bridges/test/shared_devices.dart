// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart';

import 'invented_server.dart';

/// What the server keeps for the devices of the user. It can bring back any
/// state from before.
final class Cloud {
  var state = const SharedState();
  final before = <SharedState>[];
}

/// The shares of one device, merged by the same rules as in the app.
final class DeviceShares implements BridgeShares {
  DeviceShares(this.device, this.cloud, this.now);

  @override
  final String device;
  final Cloud cloud;
  final DateTime Function() now;
  final rows = <String, LocalRecord>{};

  // Lives as long as the test.
  // ignore: close_sinks
  final _changes = StreamController<void>.broadcast(sync: true);

  /// Every stop that this device has told, with its key.
  final stops = <(String, SharedStop)>[];

  /// How often something was written.
  var writes = 0;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Map<String, Map<String, Object?>> get values => {
    for (final MapEntry(:key, value: row) in rows.entries)
      key: ?row.record.value,
  };

  @override
  Future<void> write(String key, Map<String, Object?> value) async {
    writes++;
    if (key.startsWith('stop ')) stops.add((key, SharedStop.read(value)!));
    rows[key] =
        rows[key]?.changed(value, device: device, now: now()) ??
        LocalRecord.first(key, value, device: device, now: now());
  }

  @override
  String fingerprint(String text) => 'print-${text.length}-${text.hashCode}';

  /// Meets the server once, as the app does. Whether it had to write.
  bool sync() {
    final (rows: merged, :toWrite) = mergeShared(
      rows.values,
      cloud.state,
      device: device,
      now: now(),
    );
    for (final row in merged) {
      rows[row.record.key] = row;
    }
    if (toWrite != null) {
      final fitting = fitShared(toWrite, cloud.state, now: now());
      if (fitting.isNew) {
        cloud.before.add(cloud.state);
        cloud.state = fitting.state;
        for (final record in fitting.state.records.values) {
          rows[record.key] = rows[record.key]!.arrived(record);
        }
      }
    }
    _changes.add(null);
    return toWrite != null;
  }
}

/// A device of the user with a server that it sees for itself.
final class Device {
  Device(
    String name,
    Cloud cloud,
    this.book, {
    required DateTime Function() now,
  }) : shares = DeviceShares(name, cloud, now),
       _now = now;

  final DeviceShares shares;
  final InventedServer server = InventedServer();
  final records = MemoryRecords();
  ProfileBook book;
  final DateTime Function() _now;
  late BridgeRegistry registry;

  Future<void> open() async => registry = await BridgeRegistry.open(
    server,
    records,
    book,
    now: _now,
    shares: shares,
  );

  /// The program ends and starts again.
  Future<void> restart() async {
    registry.close();
    await settle();
    await open();
  }

  static Future<void> settle() async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<BridgeCandidate> look(String bot, ServiceId service) async =>
      (await BridgeSearch(server, book, registry).typed(bot, service))!;

  Future<ConfirmedBridge> confirm(String bot, [ServiceId? service]) async {
    final one = await look(bot, service ?? whatsapp);
    return registry.confirm(one, accepted: one.warnings);
  }

  KnownBridge? operator [](String bot) =>
      registry.bridges.where((known) => known.bridge.bot == bot).firstOrNull;

  bool holds(String bot) => switch (this[bot]) {
    final known? => registry.holds(known.bridge),
    null => false,
  };
}
