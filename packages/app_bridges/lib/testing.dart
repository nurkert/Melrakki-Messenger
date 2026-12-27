// SPDX-License-Identifier: AGPL-3.0-or-later

/// For tests of whatever needs a confirmed bridge. There is no way around the
/// registry, so these go through it as well.
library;

import 'dart:async';

import 'app_bridges.dart';

/// Records that live in memory only.
final class MemoryRecords implements BridgeRecords {
  final rows = <String, StoredBridge>{};
  var _made = 0;

  /// Thrown by the next writes, if set.
  Object? fault;

  /// Runs in the middle of every write.
  void Function()? during;

  @override
  String newBridgeId() => 'bridge-${_made++}';

  @override
  Future<List<StoredBridge>> readBridges() async => [...rows.values];

  @override
  Future<void> writeBridges(List<StoredBridge> saved, {String? removed}) async {
    if (fault case final fault?) throw fault;
    await Future<void>.value();
    during?.call();
    for (final row in saved) {
      rows[row.id] = row;
    }
    rows.remove(removed);
  }
}

/// A server where nothing is known of anybody.
base class SilentSources implements BridgeSources {
  SilentSources({this.account = '@alice:example.test'});

  @override
  String account;

  // Closed by the test that ends the session.
  // ignore: close_sinks
  final newsOf = StreamController<BridgeNews>.broadcast(sync: true);

  @override
  Stream<BridgeNews> get news => newsOf.stream;

  @override
  Future<List<MarkedRoom>> markedRooms() async => const [];

  @override
  Future<Set<String>> privateContacts() async => const {};

  @override
  Future<BotProfileAnswer> profileOf(String user) async =>
      const BotProfileAnswer(Existence.unknown);

  @override
  Future<NameState> nameState(String name) async => NameState.unknown;

  @override
  Future<Map<String, BotIdentity>> askIdentities(Set<String> users) async =>
      const {};

  @override
  BotIdentity? identityOf(String user) => null;

  @override
  Future<void> acceptIdentity(String user, String identity) async {}
}

/// A bridge that a user has confirmed, with the registry that made it.
Future<(BridgeRegistry, ConfirmedBridge)> confirmedForTest({
  String account = '@alice:example.test',
  String bot = '@bot:example.test',
  ServiceId service = const ServiceId('example'),
  ProfileBook? book,
  MemoryRecords? records,
}) async {
  final sources = SilentSources(account: account);
  final profiles = book ?? ProfileBook.read(const {});
  final registry = await BridgeRegistry.open(
    sources,
    records ?? MemoryRecords(),
    profiles,
  );
  final candidate = await BridgeSearch(
    sources,
    profiles,
    registry,
  ).typed(bot, service);
  return (
    registry,
    await registry.confirm(candidate!, accepted: candidate.warnings),
  );
}
