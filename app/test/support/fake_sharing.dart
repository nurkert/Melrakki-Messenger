// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

/// What the devices share, without a server and without another device.
final class FakeSharing implements StateSharing {
  final _statuses = StreamController<SharingStatus>.broadcast();
  final _changes =
      StreamController<({SharedKind kind, String key})>.broadcast();
  final _values = <SharedKind, Map<String, Map<String, Object?>>>{};
  var _status = const SharingStatus(state: SharingState.active);

  /// What opens it with [turnOn].
  String recoveryKey = 'recovery key';
  var hurries = 0;

  /// What the next call fails with.
  AccountFailure? failure;

  void _call() {
    final now = failure;
    failure = null;
    if (now != null) throw AccountException(now);
  }

  @override
  SharingStatus get status => _status;
  set status(SharingStatus next) {
    _status = next;
    _statuses.add(next);
  }

  @override
  Stream<SharingStatus> get statuses => _statuses.stream;

  @override
  Future<void> turnOn({String? recoveryKey}) async {
    _call();
    if (recoveryKey != null && recoveryKey != this.recoveryKey) {
      throw const AccountException(AccountFailure.wrongRecoveryKey);
    }
    status = SharingStatus(
      state: recoveryKey == null
          ? SharingState.waitingForDevice
          : SharingState.active,
    );
  }

  @override
  Future<void> turnOff({required bool everywhere}) async {
    _call();
    status = SharingStatus(
      state: everywhere ? SharingState.offEverywhere : SharingState.off,
    );
  }

  @override
  void hurry() => hurries++;

  @override
  Map<String, Map<String, Object?>> valuesOf(SharedKind kind) => {
    ...?_values[kind],
  };

  @override
  Future<void> setValue(
    SharedKind kind,
    String key,
    Map<String, Object?>? value,
  ) async {
    final all = _values[kind] ??= {};
    value == null ? all.remove(key) : all[key] = {...?all[key], ...value};
  }

  /// Another device has changed something.
  void receive(SharedKind kind, String key, Map<String, Object?>? value) {
    unawaited(setValue(kind, key, value));
    _changes.add((kind: kind, key: key));
  }

  @override
  Stream<({SharedKind kind, String key})> get changes => _changes.stream;
}
