// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/values.dart';
import 'shared_record.dart';

enum SharingState {
  /// The server has not been asked yet.
  unknown,

  /// The account has no identity, or this device is not confirmed. That comes
  /// first, see `OwnIdentity`.
  notConfirmed,

  /// The user has stopped it on this device.
  off,

  /// The user has stopped it for all devices.
  offEverywhere,

  /// Nobody shares yet, or no other device can give the key. It begins with
  /// [StateSharing.turnOn] and the recovery key.
  needsKey,

  /// Other devices of the user have the key and were asked for it.
  waitingForDevice,
  active,
}

final class SharingStatus {
  const SharingStatus({
    this.state = SharingState.unknown,
    this.lastDone,
    this.full = const {},
    this.newer = const {},
    this.unreadable = const {},
    this.isRecoverable = true,
  });

  final SharingState state;

  /// When this device last had the same as the server.
  final DateTime? lastDone;

  /// Kinds that have no room for more. What does not fit stays here, and other
  /// devices see what was shared of it before.
  final Set<SharedKind> full;

  /// Kinds that a newer version of the app has written. They are not touched
  /// until this one is updated.
  final Set<SharedKind> newer;

  /// Kinds that the server shows damaged, and of which this device knows
  /// nothing that it could write in their place.
  final Set<SharedKind> unreadable;

  /// Whether the recovery key in use opens it on a new device. False after the
  /// recovery key was changed in another app, until [StateSharing.turnOn] is
  /// given the new one.
  final bool isRecoverable;

  @override
  bool operator ==(Object other) =>
      other is SharingStatus &&
      other.state == state &&
      other.lastDone == lastDone &&
      _isSame(other.full, full) &&
      _isSame(other.newer, newer) &&
      _isSame(other.unreadable, unreadable) &&
      other.isRecoverable == isRecoverable;

  static bool _isSame(Set<SharedKind> a, Set<SharedKind> b) =>
      sameItems(_sorted(a), _sorted(b));

  static List<SharedKind> _sorted(Set<SharedKind> kinds) => [
    for (final kind in SharedKind.values)
      if (kinds.contains(kind)) kind,
  ];

  @override
  int get hashCode => Object.hash(
    state,
    lastDone,
    Object.hashAll(_sorted(full)),
    Object.hashAll(_sorted(newer)),
    Object.hashAll(_sorted(unreadable)),
    isRecoverable,
  );
}

/// What the devices of the user share through their server, which cannot read
/// it. Begins by itself where the recovery key is at hand anyway: when the
/// identity is created, and when this device is confirmed with the key.
abstract interface class StateSharing {
  SharingStatus get status;
  Stream<SharingStatus> get statuses;

  /// Begins again after [turnOff], or for the first time. With the
  /// [recoveryKey] it needs no other device. If the recovery key has changed,
  /// it also makes a new sharing key: the old recovery key opens the old one.
  ///
  /// Fails with `wrongRecoveryKey`, and with `wrongState` while this device is
  /// not confirmed, or without a [recoveryKey] where only that helps.
  Future<void> turnOn({String? recoveryKey});

  /// Each device keeps what it has. With [everywhere] the others stop as well
  /// and the server's copy is emptied, which needs a connection.
  Future<void> turnOff({required bool everywhere});

  /// Sends what has changed now and not a moment later, because the user turns
  /// to something else.
  void hurry();

  /// The values of [kind] by their keys, whoever has written them.
  Map<String, Map<String, Object?>> valuesOf(SharedKind kind);

  /// The last version of everything of [kind], also of what was deleted.
  Map<String, SharedRecord> recordsOf(SharedKind kind);

  /// The name of this device in what it writes.
  String get device;

  /// Null deletes it. Fields that [value] does not name stay as they are.
  /// Holds at once and completes when it is stored here.
  ///
  /// With [at] it is an older change that others have not heard of. It does
  /// nothing if there is a version from then or later.
  Future<void> setValue(
    SharedKind kind,
    String key,
    Map<String, Object?>? value, {
    DateTime? at,
  });

  /// What was changed by another device, or by the account itself.
  Stream<({SharedKind kind, String key})> get changes;
}
