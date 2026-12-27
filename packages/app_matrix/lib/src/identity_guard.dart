// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'trust_store.dart';

enum _Purpose { identity, backup, sharing, recovery }

/// What the user agreed to. It belongs to the zone the work runs in: the SDK
/// cannot be told to stop, but what goes on after [end] is refused.
final class IdentityPermit {
  /// For a new identity in place of [replaces], which is null for the first.
  IdentityPermit.identity({required this.replaces, required this.mayReplace})
    : _purpose = _Purpose.identity;

  /// For a new backup of an identity that stays.
  IdentityPermit.backup({required this.mayReplace})
    : replaces = null,
      _purpose = _Purpose.backup;

  /// For the sharing key, its description and what it encrypts, and for nothing
  /// else: see [IdentityGuard._checkShared]. No secret of the identity.
  IdentityPermit.sharing()
    : replaces = null,
      mayReplace = false,
      _purpose = _Purpose.sharing;

  /// For a new recovery key of an identity that stays, see
  /// [IdentityGuard._checkRecovery]. [recoveryKey] is the ID of the new one if
  /// it was made already.
  IdentityPermit.recovery({this.recoveryKey})
    : replaces = null,
      mayReplace = false,
      _purpose = _Purpose.recovery;

  final String? replaces;
  final bool mayReplace;
  final _Purpose _purpose;

  /// The ID of the only recovery key that a [IdentityPermit.recovery] is for.
  String? recoveryKey;

  /// Until then only the description of a new recovery key may be stored.
  var isAgreed = false;
  var _isOver = false;

  void end() => _isOver = true;

  Future<T> run<T>(Future<T> Function() work) =>
      runZoned(work, zoneValues: {IdentityPermit: this});

  static IdentityPermit? get _current {
    final permit = Zone.current[IdentityPermit];
    return permit is IdentityPermit ? permit : null;
  }
}

const _wrongState = AccountException(AccountFailure.wrongState);

/// Everything the SDK can use to create or replace an identity, its secrets or
/// the backup ends here. Without an [IdentityPermit] nothing of it happens,
/// whatever the SDK or the server makes of the state of the account.
mixin IdentityGuard on Client {
  TrustStore get trust;

  static const _keyDescription = 'm.secret_storage.key.';

  static bool _isSecret(String type) =>
      type.startsWith('m.cross_signing.') ||
      type.startsWith('m.secret_storage.') ||
      type == EventTypes.MegolmBackup;

  static const _signing = [
    EventTypes.CrossSigningMasterKey,
    EventTypes.CrossSigningSelfSigning,
    EventTypes.CrossSigningUserSigning,
  ];

  Iterable<Set<String>> get _signingKeyIds => _signing.map(
    (type) => encryption!.ssss.keyIdsFromType(type) ?? const <String>{},
  );

  Set<String> get _recoveryKeyIds {
    final ids = _signingKeyIds.reduce((all, ids) => all.intersection(ids));
    final current = userDeviceKeys[userID]?.masterKey?.publicKey;
    // A reset that was cut off leaves the secrets of the identity before.
    return current == null || current != trust.own(OwnNote.pending)
        ? ids
        : ids.difference({...?trust.own(OwnNote.former)?.split(' ')});
  }

  /// The recovery keys that open all secret parts of the identity, the one in
  /// use first.
  List<String> get recoveryKeyIds {
    final ssss = encryption!.ssss;
    final ids = _recoveryKeyIds;
    return [
      for (final id in {
        if (ids.contains(ssss.defaultKeyId)) ssss.defaultKeyId!,
        ...ids,
      })
        if (ssss.isKeyValid(id)) id,
    ];
  }

  /// Whether the secret parts of the identity are stored for a recovery key.
  bool get hasRecovery => _recoveryKeyIds.isNotEmpty;

  bool get hasBackupSecret =>
      encryption!.ssss.keyIdsFromType(EventTypes.MegolmBackup)?.isNotEmpty ??
      false;

  /// Whether what opens the identity also opens the backup. After a reset that
  /// was cut off, the backup is still that of the identity before.
  bool get opensBackup =>
      encryption!.ssss
          .keyIdsFromType(EventTypes.MegolmBackup)
          ?.any(_recoveryKeyIds.contains) ??
      false;

  static IdentityPermit _require({bool agreed = true}) {
    final permit = IdentityPermit._current;
    return permit == null || permit._isOver || agreed && !permit.isAgreed
        ? throw _wrongState
        : permit;
  }

  /// The identity as the server names it now.
  Future<String?> identityOnServer() async {
    final answer = await queryKeys({userID!: []});
    return answer.masterKeys?[userID]?.publicKey;
  }

  /// The version of the backup on the server.
  Future<GetRoomKeysVersionCurrentResponse?> backupOnServer() async {
    try {
      return await getRoomKeysVersionCurrent();
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_NOT_FOUND) return null;
      rethrow;
    }
  }

  /// What the devices share goes out in no other form than encrypted, and for
  /// nobody but `MatrixSharing`, which knows whether anything may be shared.
  void _checkShared(String type, Map<String, Object?> body) {
    final permit = _require(agreed: false);
    if (permit._purpose != _Purpose.sharing ||
        SharedTypes.forServer(homeserver!) == null) {
      throw _wrongState;
    }
    final isAllowed = type.startsWith(_keyDescription)
        // A new one, and never over that of a recovery key.
        ? body['name'] == SharedTypes.standard.keyName &&
              !accountData.containsKey(type)
        : SharedTypes.standard.isOurs(type) &&
              (body.isEmpty || _isSealed(body));
    if (!isAllowed) throw _wrongState;
  }

  /// Secrets move to a new recovery key without a moment in which none opens
  /// them all: the new one is added beside what is there, and only once it
  /// opens everything and is the one in use may the others go. If it does not
  /// get that far, it is taken out again and the others stay.
  void _checkRecovery(
    IdentityPermit permit,
    String type,
    Map<String, Object?> body,
  ) {
    if (type.startsWith(_keyDescription)) {
      // One, and never over another.
      if (permit.recoveryKey != null || accountData.containsKey(type)) {
        throw _wrongState;
      }
      permit.recoveryKey = type.substring(_keyDescription.length);
      return;
    }
    final id = permit.recoveryKey;
    if (id == null) throw _wrongState;
    final opensAll = _recoveryKeyIds.intersection(
      encryption!.ssss.keyIdsFromType(EventTypes.MegolmBackup) ?? const {},
    );
    final isStored = opensAll.contains(id);
    if (type == EventTypes.SecretStorageDefaultKey) {
      final key = body['key'];
      // The new one, or back from it to one that opens everything too.
      final isAllowed =
          body.length == 1 &&
          opensAll.contains(key) &&
          (key == id || encryption!.ssss.defaultKeyId == id);
      if (!isAllowed) throw _wrongState;
      return;
    }
    final now = accountData[type]?.content;
    final (before, after) = (now?['encrypted'], body['encrypted']);
    if (before is! Map || after is! Map) throw _wrongState;
    bool isSame(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
    final keepsTheRest = {
      ...now!.keys,
      ...body.keys,
    }.every((key) => key == 'encrypted' || isSame(now[key], body[key]));
    final keepsOthers = before.keys.every(
      (key) => key == id || isSame(before[key], after[key]),
    );
    final addsNoOther = after.keys.every(
      (key) => key == id || before.containsKey(key),
    );
    final isAllowed =
        keepsTheRest &&
        addsNoOther &&
        (after.containsKey(id)
            ? _isSealed({
                    'encrypted': {id: after[id]},
                  }) &&
                  (keepsOthers ||
                      // All others go, and nothing else changes.
                      isStored &&
                          encryption!.ssss.defaultKeyId == id &&
                          after.length == 1 &&
                          isSame(before[id], after[id]))
            : keepsOthers &&
                  after.isNotEmpty &&
                  opensAll.any((other) => other != id));
    if (!isAllowed) throw _wrongState;
  }

  static bool _isSealed(Map<String, Object?> body) {
    final all = body['encrypted'];
    return body.length == 1 &&
        all is Map &&
        all.isNotEmpty &&
        all.values.every(
          (one) =>
              one is Map &&
              one.length == 3 &&
              const [
                'iv',
                'ciphertext',
                'mac',
              ].every((part) => one[part] is String),
        );
  }

  @override
  Future<void> setAccountData(
    UserId userId,
    String type,
    Map<String, Object?> body,
  ) async {
    final permit = IdentityPermit._current;
    if (permit?._purpose == _Purpose.recovery) {
      _checkRecovery(
        _require(agreed: !type.startsWith(_keyDescription)),
        type,
        body,
      );
    } else if (SharedTypes.standard.isOurs(type) ||
        _isSecret(type) && permit?._purpose == _Purpose.sharing) {
      _checkShared(type, body);
    } else if (_isSecret(type)) {
      final permit = _require(agreed: !type.startsWith(_keyDescription));
      if (permit._purpose != _Purpose.identity &&
          type != EventTypes.MegolmBackup) {
        throw _wrongState;
      }
    }
    await super.setAccountData(userId, type, body);
  }

  @override
  Future<void> uploadCrossSigningKeys({
    AuthenticationData? auth,
    MatrixCrossSigningKey? masterKey,
    MatrixCrossSigningKey? selfSigningKey,
    MatrixCrossSigningKey? userSigningKey,
  }) async {
    final permit = _require();
    final key = masterKey?.publicKey;
    if (permit._purpose != _Purpose.identity || key == null) throw _wrongState;

    /// Another device can have been faster, also while the user was asked.
    Future<void> requireUnchanged() async {
      final current = await identityOnServer();
      if (current != permit.replaces && current != key) {
        throw const AccountException(AccountFailure.identityExists);
      }
    }

    await requireUnchanged();
    await trust.noteOwn(
      OwnNote.former,
      _signingKeyIds.expand((ids) => ids).toSet().join(' '),
    );
    await trust.noteOwn(OwnNote.pending, key);
    _require();
    try {
      await super.uploadCrossSigningKeys(
        auth: auth,
        masterKey: masterKey,
        selfSigningKey: selfSigningKey,
        userSigningKey: userSigningKey,
      );
    } on MatrixException {
      // Servers ask for an approval as soon as there is an identity.
      await requireUnchanged();
      rethrow;
    }
    // Two devices can have been here at the same moment. One of them lost.
    if (await identityOnServer() != key) {
      throw const AccountException(AccountFailure.identityExists);
    }
    await trust.confirm(userID!, key);
  }

  @override
  Future<String> postRoomKeysVersion(
    BackupAlgorithm algorithm,
    Map<String, Object?> authData,
  ) async {
    final permit = _require();
    if (permit._purpose == _Purpose.recovery) throw _wrongState;
    // The secret tells of a backup that the server does not show.
    if (!permit.mayReplace &&
        (hasBackupSecret || await backupOnServer() != null)) {
      throw const AccountException(AccountFailure.identityExists);
    }
    _require();
    return super.postRoomKeysVersion(algorithm, authData);
  }

  @override
  Future<RoomKeysUpdateResponse> putRoomKeys(
    String version,
    RoomKeys body,
  ) async => opensBackup ? super.putRoomKeys(version, body) : throw _wrongState;

  // Nothing here needs these.

  @override
  Future<Map<String, Object?>> putRoomKeysVersion(
    String version,
    BackupAlgorithm algorithm,
    Map<String, Object?> authData,
  ) async => throw _wrongState;

  @override
  Future<void> deleteRoomKeysVersion(String version) async => throw _wrongState;

  @override
  Future<RoomKeysUpdateResponse> deleteRoomKeys(String version) async =>
      throw _wrongState;

  /// The SDK waits in a loop for what a server may never say.
  @override
  Future<void> oneShotSync({Duration? timeout}) async {
    if (IdentityPermit._current?._isOver ?? false) throw _wrongState;
    await super.oneShotSync(timeout: timeout);
  }
}
