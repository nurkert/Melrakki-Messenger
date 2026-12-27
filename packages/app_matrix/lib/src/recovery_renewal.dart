// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'identity_guard.dart';
import 'identity_setup.dart';
import 'matrix_client.dart';
import 'quiet.dart';

const _wrongState = AccountException(AccountFailure.wrongState);

enum RenewalState {
  /// Only the server can tell.
  open,

  /// The new key alone opens everything.
  done,

  /// The new key opens nothing.
  givenUp,
}

/// What must outlast the end of the program while a new recovery key is on its
/// way to the server. Nothing in it is secret.
final class RenewalNote {
  const RenewalNote({
    required this.id,
    this.old = '',
    this.inUse,
    this.types = const [],
    this.state = RenewalState.open,
  });

  /// Null for what is none.
  static RenewalNote? fromJson(String? json) {
    try {
      return switch (jsonDecode(json ?? 'null')) {
        {
              'id': final String id,
              'old': final String old,
              'types': final List<Object?> types,
              'state': final String state,
            } &&
            final all =>
          RenewalNote(
            id: id,
            old: old,
            inUse: all['inUse'] as String?,
            types: types.cast<String>().toList(),
            state: RenewalState.values.byName(state),
          ),
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }

  /// Of the new recovery key and of the one it replaces.
  final String id;
  final String old;

  /// The key that the account named as the one in use at the beginning.
  final String? inUse;

  /// Everything that [old] opened, in the order in which it is stored.
  final List<String> types;

  /// Once it is not [RenewalState.open], it stays until the user knows it.
  final RenewalState state;

  RenewalNote ended({required bool isDone}) => RenewalNote(
    id: id,
    state: isDone ? RenewalState.done : RenewalState.givenUp,
  );

  String toJson() => jsonEncode({
    'id': id,
    'old': old,
    'inUse': ?inUse,
    'types': types,
    'state': state.name,
  });
}

/// A new recovery key for an identity that stays. Everything cryptographic is
/// done by the SDK.
///
/// The server takes one entry at a time, and the program can end between any two
/// of them. So the order is what protects the account:
///
/// 1. Each secret is stored for the new key beside the old one, the master key
///    last. Until then the old one opens everything, as before.
/// 2. All of it is read back from the server and opened with the new key.
/// 3. The new key becomes the one in use. Now both open everything.
/// 4. The entries for all other keys go. The new one opens everything.
///
/// Step 1 needs both keys, which are never stored. If the program ends there,
/// the new key is given up. The rest needs none, so it goes on by itself, see
/// [settle]. A key is given up only while another one opens everything.
final class RecoveryRenewal implements OpenSetup {
  RecoveryRenewal._(
    this._client,
    this._permit,
    this._old,
    this._new, {
    required this._inUseBefore,
    required this._note,
    required this._onDone,
    required this._onOver,
  });

  static const _master = EventTypes.CrossSigningMasterKey;

  /// What a recovery key has to open, the master key last: only with that does
  /// a key count as one of the identity.
  static const _needed = [
    EventTypes.MegolmBackup,
    EventTypes.CrossSigningUserSigning,
    EventTypes.CrossSigningSelfSigning,
    _master,
  ];

  static const _look = Duration(seconds: 2);

  /// How long two devices that do this at once have to see each other.
  static const _pause = Duration(seconds: 2);

  final MatrixClient _client;
  final IdentityPermit _permit;
  final OpenSSSS _old;
  final OpenSSSS _new;

  /// The key that the account named as the one in use at the beginning.
  final String? _inUseBefore;

  /// Writes the note down, as long as the session is the same.
  final Future<void> Function(RenewalNote note) _note;

  /// Told once the new key alone opens everything, as long as it is open.
  final Future<void> Function(OpenSSSS recovery) _onDone;

  /// Told at the end, whatever came of it.
  final Future<void> Function() _onOver;

  @override
  bool isRunning = false;

  @override
  bool isOver = false;

  /// Names the new key without telling it.
  String get keyId => _new.keyId;

  @override
  String get recoveryKey => _new.recoveryKey ?? (throw _wrongState);

  /// Creates the recovery key. Its public description goes to the server, but
  /// nothing refers to it yet. [old] is the one in use, opened. It is forgotten
  /// at the end.
  static Future<RecoveryRenewal> prepare(
    MatrixClient client,
    OpenSSSS old, {
    required Future<void> Function(RenewalNote note) note,
    required Future<void> Function(OpenSSSS recovery) onDone,
    required Future<void> Function() onOver,
  }) async {
    final permit = IdentityPermit.recovery();
    try {
      // Before anybody writes a new one down.
      try {
        await _secrets(client, old);
      } on AccountException catch (e) {
        throw e.failure == AccountFailure.identityExists
            ? const AccountException(AccountFailure.wrongRecoveryKey)
            : e;
      }
      final inUse = await _inUse(client);
      return RecoveryRenewal._(
        client,
        permit,
        old,
        await permit.run(client.encryption!.ssss.createKey),
        inUseBefore: inUse,
        note: note,
        onDone: onDone,
        onOver: onOver,
      );
    } catch (_) {
      permit.end();
      rethrow;
    }
  }

  @override
  Future<void> finish(String written, {required Approve approve}) =>
      quietly(() async {
        if (isOver || isRunning) throw _wrongState;
        if (!isTypedBack(written, recoveryKey)) {
          throw const AccountException(AccountFailure.wrongRecoveryKey);
        }
        isRunning = true;
        var isDone = false;
        try {
          _permit.isAgreed = true;
          isDone = await _permit.run(_store);
          if (!isDone) {
            // Another device or app has changed the recovery key meanwhile.
            throw const AccountException(AccountFailure.identityExists);
          }
          await _onDone(_new);
        } catch (e) {
          // Nothing is lost, and all of it can be done again.
          if (!isDone &&
              const [
                AccountFailure.unreachable,
                AccountFailure.tooManyAttempts,
              ].contains(failureOf(e))) {
            isRunning = false;
            rethrow;
          }
          await _end();
          rethrow;
        }
        await _end();
      });

  /// Set once the new key opens everything. A next try goes on from there: the
  /// old one may not open all of it any more.
  RenewalNote? _stored;

  Future<bool> _store() async {
    final note = _stored ??= await _addAll();
    if (note == null || !await settle(_client, note)) return false;
    await _note(note.ended(isDone: true));
    return true;
  }

  /// Steps 1 and 2. Null if somebody else has changed the recovery key.
  Future<RenewalNote?> _addAll() async {
    final proven = _client.userDeviceKeys[_client.userID]?.masterKey?.publicKey;
    if (proven == null || await _client.identityOnServer() != proven) {
      throw const AccountException(AccountFailure.identityExists);
    }
    if (await _inUse(_client) != _inUseBefore) return null;
    final secrets = await _secrets(_client, _old);
    final note = RenewalNote(
      id: keyId,
      old: _old.keyId,
      inUse: _inUseBefore,
      types: [...secrets.keys],
    );
    // Before the server has anything of it: from then on it can be finished or
    // given up without the user.
    await _note(note);
    for (final MapEntry(key: type, value: secret) in secrets.entries) {
      await _add(type, secret);
    }
    for (final MapEntry(key: type, value: secret) in secrets.entries) {
      await _fetch(_client, type);
      if (!await _opens(type, secret)) return null;
    }
    return note;
  }

  /// Everything that [old] opens, by its name on the server. Also secrets of
  /// other apps, which nobody could open any more once the old key is gone.
  static Future<Map<String, String>> _secrets(
    MatrixClient client,
    OpenSSSS old,
  ) async {
    final ssss = client.encryption!.ssss;
    final secrets = <String, String>{};
    for (final type in {
      ...ssss.analyzeEncryptedSecrets().keys,
      ..._needed,
    }.difference({..._needed}).followedBy(_needed)) {
      // What the devices share gets a new key at the end, see `MatrixSharing`.
      if (SharedTypes.standard.isOurs(type)) continue;
      final isNeeded = _needed.contains(type);
      final ids = _idsIn(await _fetch(client, type));
      if (!ids.contains(old.keyId)) {
        if (isNeeded) {
          throw const AccountException(AccountFailure.identityExists);
        }
        continue;
      }
      try {
        secrets[type] = await _read(old, type);
      } catch (_) {
        // Damaged, or of a kind that nobody knows here. It stays as it is.
        if (isNeeded) {
          throw const AccountException(AccountFailure.identityMismatch);
        }
      }
    }
    return secrets;
  }

  /// The SDK takes text, but gives back a sign for each of its bytes. What
  /// another app has stored is not always plain ASCII.
  static Future<String> _read(OpenSSSS key, String type) async =>
      utf8.decode((await key.getStored(type)).codeUnits);

  /// Whether the new key opens [secret] in what the server has shown last.
  Future<bool> _opens(String type, String secret) async {
    try {
      return await _read(_new, type) == secret;
    } catch (_) {
      return false;
    }
  }

  Future<void> _add(String type, String secret) async {
    await _fetch(_client, type);
    if (await _opens(type, secret)) return; // from an earlier try
    // It waits for the sync, from which some servers leave this out. So the
    // server is asked too.
    final isStored = _client.encryption!.ssss
        .store(type, secret, _new.keyId, _new.privateKey!, add: true)
        .then((_) => true);
    try {
      while (!await isStored.timeout(_look, onTimeout: () => false)) {
        await _fetch(_client, type);
        if (await _opens(type, secret)) return;
      }
    } on TimeoutException {
      // Nobody knows whether it has arrived.
    }
    await _fetch(_client, type);
    if (!await _opens(type, secret)) {
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// Steps 3 and 4 of a renewal. Needs no key, and can be done again whenever it
  /// was interrupted. Returns false if the new key does not open everything, or
  /// if another one has become the one in use: then it is taken out of what it
  /// is in, and the others stay. Fails with `identityMismatch` if no other one
  /// opens everything either: then nobody may throw a key away.
  ///
  /// Whatever it fails with, it changes nothing that it does not know.
  static Future<bool> settle(MatrixClient client, RenewalNote note) async {
    final permit = IdentityPermit.recovery(recoveryKey: note.id)
      ..isAgreed = true;
    try {
      return await permit.run(() => _settle(client, note));
    } finally {
      permit.end();
    }
  }

  static Future<bool> _settle(MatrixClient client, RenewalNote note) async {
    final inUse = await _inUse(client);
    if (inUse != note.id) {
      if (!await _isStored(client, note, withForeign: true) ||
          await _inUse(client) != note.inUse) {
        return _giveUp(client, note);
      }
      await client.setAccountData(
        client.userID!,
        EventTypes.SecretStorageDefaultKey,
        {'key': note.id},
      );
      // Another device can do the same right now. Only one of the two keys
      // stays the one in use, and both see which.
      await Future<void>.delayed(_pause);
      if (await _inUse(client) != note.id) return _giveUp(client, note);
    }
    for (final type in note.types) {
      // Each time all of it: if one is missing, nothing else may go.
      if (!await _isStored(client, note)) return _giveUp(client, note);
      final content = (await _fetch(client, type)) ?? const {};
      final all = content['encrypted'];
      if (all is! Map<String, Object?> ||
          all.length == 1 ||
          !all.containsKey(note.id)) {
        continue;
      }
      await client.setAccountData(client.userID!, type, {
        ...content,
        'encrypted': {note.id: all[note.id]},
      });
    }
    return await _isStored(client, note) || await _giveUp(client, note);
  }

  /// Whether the new key is in all secrets of the identity and the backup.
  /// [withForeign] also asks for those of other apps that the old one opens. An
  /// app can change or delete its own at any time, so once the new key is the
  /// one in use, they do not count.
  static Future<bool> _isStored(
    MatrixClient client,
    RenewalNote note, {
    bool withForeign = false,
  }) async {
    for (final type in {..._needed, if (withForeign) ...note.types}) {
      final ids = _idsIn(await _fetch(client, type));
      if (!ids.contains(note.id) &&
          (_needed.contains(type) || ids.contains(note.old))) {
        return false;
      }
    }
    return true;
  }

  /// The user is told that the new key opens nothing and that another one
  /// counts. Both have to be true. Returns false.
  static Future<bool> _giveUp(MatrixClient client, RenewalNote note) async {
    final needed = [
      for (final type in _needed) _idsIn(await _fetch(client, type)),
    ];
    final inUse = await _inUse(client);
    final other = [inUse, note.inUse, note.old]
        .where((id) => id != note.id && needed.every((ids) => ids.contains(id)))
        .firstOrNull;
    if (other == null) {
      throw const AccountException(AccountFailure.identityMismatch);
    }
    if (inUse == note.id) {
      // Other apps ask for the one that the account names.
      await client.setAccountData(
        client.userID!,
        EventTypes.SecretStorageDefaultKey,
        {'key': other},
      );
      await _fetch(client, EventTypes.SecretStorageDefaultKey);
    }
    // The master key first: without it the new one does not count.
    for (final type in note.types.reversed) {
      final content = (await _fetch(client, type)) ?? const {};
      final all = content['encrypted'];
      // What only the new one opens stays: it would be lost.
      if (all is! Map<String, Object?> ||
          all.length == 1 ||
          !all.containsKey(note.id)) {
        continue;
      }
      await client.setAccountData(client.userID!, type, {
        ...content,
        'encrypted': {...all}..remove(note.id),
      });
      await _fetch(client, type);
    }
    return false;
  }

  static Future<String?> _inUse(MatrixClient client) async {
    final content = await _fetch(client, EventTypes.SecretStorageDefaultKey);
    return switch (content?['key']) {
      final String id => id,
      _ => null,
    };
  }

  static Set<String> _idsIn(Map<String, Object?>? content) => {
    if (content?['encrypted'] case final Map<String, Object?> all) ...all.keys,
  };

  /// What the server has now, which the SDK then works with too. The sync can
  /// be behind.
  static Future<Map<String, Object?>?> _fetch(
    MatrixClient client,
    String type,
  ) async {
    try {
      final content = await client.getAccountData(client.userID!, type);
      client.accountData[type] = BasicEvent(type: type, content: content);
      return content;
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      client.accountData.remove(type);
      return null;
    }
  }

  /// Nothing here holds the keys from now on. Dart does not say when its memory
  /// is used again.
  Future<void> _end() async {
    if (isOver) return;
    isOver = true;
    isRunning = false;
    _permit.end();
    _old.privateKey = null;
    _new.privateKey = null;
    await _onOver();
  }

  @override
  void cancel() {
    // What is running cannot be taken back.
    if (isOver || isRunning) return;
    unawaited(_end());
  }
}
