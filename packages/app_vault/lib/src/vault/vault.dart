// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../database/encrypted_database.dart';
import '../database/key_change.dart';
import '../database/whole_files.dart';
import '../keys/attempt_limiter.dart';
import '../keys/device_key_holder.dart';
import '../keys/key_slots.dart';
import '../keys/new_recovery_key.dart';
import '../keys/open_keys.dart';
import '../keys/slot.dart';
import '../keys/slot_store.dart';
import '../lock/auto_lock.dart';
import 'backup_exclusion.dart';
import 'copy_before.dart';
import 'file_system.dart';
import 'newer_vault.dart';
import 'profile_store.dart';
import 'protection.dart';
import 'vault_claim.dart';
import 'vault_session.dart';

/// Too many wrong passphrases. Another try is possible after [wait].
final class TooManyAttempts implements Exception {
  const TooManyAttempts(this.wait);

  final Duration wait;

  @override
  String toString() => 'TooManyAttempts(${wait.inSeconds} s)';
}

/// Which databases are copied before those that are behind take their steps, of
/// all that are there and known. They have to fit together if the copy is put
/// back. What is not among them cannot be opened until the steps are done.
typedef CopiedBefore = Set<String> Function(
  Set<String> behind,
  Set<String> all,
);

/// The vault on this device: creating, opening and erasing it.
///
/// A file beside the directory marks a vault that is being created or erased.
/// While it exists there is no vault, only remains to clean up. Deleting it is
/// the last step of both, so an interruption leaves no half-finished vault.
///
/// A vault may have no protection: its key lies in one of [openKeys], and it
/// opens without a question. [addProtection] and [removeProtection] change
/// that. Both give the vault a new key and build a second folder beside the
/// first one:
///
/// 1. `.next` is filled: slots, and a copy of every database with the new key.
///    Everything in it is opened once. An interruption leaves the old vault,
///    and the next start deletes `.next`.
/// 2. It is renamed to `.ready`. This one step decides.
/// 3. The old folder becomes `.previous` and `.ready` takes its place. Then the
///    old key is deleted, and then `.previous`. The next start goes on where
///    this was interrupted.
///
/// Use one object per directory: it keeps creating, erasing and cleaning up
/// from running into each other. Other processes are kept out from the first
/// use on: every way in throws [VaultInUse] while another one has the vault.
final class Vault {
  Vault({
    required this._sodium,
    required this.directory,
    required SlotStore slots,
    this.deviceKeys,
    this.openKeys,
    this.cost = PassphraseCost.standard,
    this.known = _knowsNone,
    this.copied = onlyBehind,
    this.marks = const {},
    DateTime Function()? now,
  }) : _allSlots = slots,
       _claim = VaultClaim(File('${directory.path}.lock')),
       _limiter = AttemptLimiter(directory, now: now);

  final Directory directory;

  /// Null where the system cannot release a key by strong biometrics. The
  /// passphrase is mandatory there.
  final DeviceKeyHolder? deviceKeys;

  /// Where the key of a vault without protection lies. Null if there may be no
  /// such vault.
  final OpenKeys? openKeys;

  final PassphraseCost cost;

  /// What this version of the app knows of the database with a name, or null if
  /// it does not care who has written it. Every way in throws [VaultIsNewer]
  /// before it opens anything if one of them knows more.
  final KnownSchema? Function(String name) known;
  static KnownSchema? _knowsNone(String name) => null;

  /// See [VaultSession.bringForward].
  final CopiedBefore copied;
  static Set<String> onlyBehind(Set<String> behind, Set<String> all) => behind;

  /// Which of the [copied] databases get the [markOfCopy], so that no version
  /// that knows of no copies uses the vault while there is one. It has to be
  /// one of each family, at which every version looks before it uses the others.
  /// If that of a family is not there, the main database gets it, which at least the
  /// versions notice that look at all numbers first.
  final Set<String> marks;

  final SodiumSumo _sodium;
  final SlotStore _allSlots;
  final VaultClaim _claim;
  final AttemptLimiter _limiter;
  VaultSession? _session;

  /// Called in a change of the protection when the new vault is in its place
  /// and before it opens there.
  @visibleForTesting
  Future<void> Function()? onceInPlace;
  Future<void> _turn = Future.value();

  /// Replaced when the vault is erased and when its protection changes, so that
  /// nothing started before can write a slot or open the vault afterwards.
  late RevocableSlotStore _store = RevocableSlotStore(_allSlots);
  late KeySlots _slots = KeySlots(_sodium, _store);

  /// Takes the slots away from everyone who still holds them, and waits for a
  /// write that is running.
  Future<void> _revokeSlots() {
    final before = _store;
    _store = RevocableSlotStore(_allSlots);
    _slots = KeySlots(_sodium, _store);
    return before.revoke();
  }

  File get _unfinished => File('${directory.path}.unfinished');
  Directory get _next => Directory('${directory.path}.next');
  Directory get _ready => Directory('${directory.path}.ready');
  Directory get _previous => Directory('${directory.path}.previous');

  late final _before = CopyBefore(directory);

  /// Whether an old copy of the vault or its key is still there, because it
  /// could not be deleted. [isCreated] tries again.
  bool get hasRemains => _hasRemains;
  bool _hasRemains = false;

  /// Whether there is a vault to open. Also cleans up after an interrupted
  /// creation or erasure, finishes or takes back an interrupted change of the
  /// protection, and waits for one that is running.
  ///
  /// If it throws there may be a vault, and nothing may be created.
  Future<bool> isCreated() => _inTurn(_isCreated);

  Future<bool> _isCreated() async {
    if (await _unfinished.exists()) {
      try {
        await _erase();
      } on Exception {
        // The mark is still there: tried again next time and by [create].
      }
      return false;
    }
    await _settle();
    return directory.exists();
  }

  /// The ways in that are set up here. Asks for nothing and opens nothing.
  /// Without protection it is [Slot.open] alone.
  Future<Set<Slot>> waysIn() => _inTurn(() async {
    if (!await _isProtected()) return {Slot.open};
    return {
      for (final slot in Slot.values)
        if (slot != Slot.open &&
            (slot != Slot.device || deviceKeys != null) &&
            await _slots.has(slot))
          slot,
    };
  });

  /// Whether the vault here asks for a secret. If in doubt it does.
  Future<bool> isProtected() => _inTurn(_isProtected);

  Future<bool> _isProtected() async {
    final keys = openKeys;
    if (keys == null || !await _hasOnlyOpenSlot(directory)) return true;
    if (await _provesOpen(directory)) return false;
    // Its key is not released: the device is locked, or it is a forgery.
    return await keys.saysProtected() ??
        (await _slots.openSlotPlace() == KeyPlace.file);
  }

  /// Whether this app has made the vault in [folder] one without protection.
  ///
  /// What the files say is not enough: a stranger may have written them. A key
  /// from the key store proves it, because only this app puts one there. A key
  /// in a file proves nothing, so the key store must not say otherwise. One
  /// that has to be there, but does not answer, never leads to weaker storage.
  Future<bool> _provesOpen(Directory folder) async {
    final keys = openKeys;
    if (keys == null || !await _hasOnlyOpenSlot(folder)) return false;
    final slots = KeySlots(_sodium, _allSlots.at(folder));
    final place = await slots.openSlotPlace();
    final holder = keys.holder(place);
    if (holder == null) return false;
    try {
      (await slots.openOpenSlot(holder)).dispose();
    } on SlotNotOpened {
      return false;
    }
    return place == KeyPlace.system ||
        !(await keys.saysProtected() ?? !keys.mayLackSystem);
  }

  static Future<bool> _hasOnlyOpenSlot(Directory folder) async {
    final files = FileSlotStore(folder);
    for (final slot in Slot.values) {
      if ((await files.read(slot) != null) != (slot == Slot.open)) return false;
    }
    return true;
  }

  /// Where the key of the vault lies that has no protection. Null for one that
  /// has.
  Future<KeyPlace?> keyPlace() => _inTurn(
    () async => await _isProtected() ? null : await _slots.openSlotPlace(),
  );

  /// Where the key would lie without protection, to say it before
  /// [createWithoutProtection] and [removeProtection]. Asks the key store,
  /// which on Linux may ask for the password of the keyring.
  ///
  /// Throws [KeyStoreUnavailable] if it held something about this vault and
  /// does not answer now.
  Future<KeyPlace> newKeyPlace() => _inTurn(() => _openKeys.newPlace());

  OpenKeys get _openKeys =>
      openKeys ?? (throw StateError('every vault is protected here'));

  /// The place for a new key. What the person has read about it must not be
  /// better than what is true now.
  Future<KeyPlace> _agreedPlace(KeyPlace shown) async {
    final place = await _openKeys.newPlace();
    if (place.index > shown.index) throw const KeyStoreUnavailable();
    return place;
  }

  /// How many bytes [addProtection] and [removeProtection] copy. As much has to
  /// be free on the disk.
  Future<int> sizeToCopy() => _inTurn(() async {
    var size = 0;
    for (final name in await _databases(directory)) {
      size += await File(p.join(directory.path, name)).length();
    }
    return size;
  });

  /// How long [unlockWithPassphrase] still refuses, also after a restart.
  Future<Duration> passphraseWait() => _limiter.remaining;

  /// For [create] and [VaultSession.replaceRecoveryKey]. Nothing is stored.
  NewRecoveryKey newRecoveryKey() => NewRecoveryKey(_slots.createRecoveryKey());

  /// Creates the vault and leaves it open.
  ///
  /// It needs a [passphrase], a device slot, or both. With [deviceSlot] the
  /// system asks for biometrics. If it cannot store the key or does not
  /// release it, this throws, there is no vault, and a passphrase is needed.
  ///
  /// [fill] stores what the vault must never be without in its main database.
  /// It runs before any key is stored. If it fails or is interrupted, there is
  /// no vault.
  Future<VaultSession> create({
    required ConfirmedRecoveryKey recoveryKey,
    String? passphrase,
    bool deviceSlot = false,
    Future<void> Function(Database main)? fill,
  }) async {
    _requireWay(passphrase, deviceSlot);
    return _inTurn(() async {
      final session = await _create(fill, isProtected: true, (key) async {
        await _slots.writeRecoverySlot(key, recoveryKey.text);
        if (passphrase != null) {
          await _slots.writePassphraseSlot(key, passphrase, cost: cost);
        }
        if (deviceSlot) await _slots.writeDeviceSlot(key, deviceKeys!);
      });
      await openKeys?.mark();
      return session;
    });
  }

  /// Creates a vault that opens without a question, and leaves it open.
  ///
  /// [shown] is what the person was told about the place of the key. If it is
  /// worse now, this throws [KeyStoreUnavailable]. [fill] has to store a
  /// [PersonalProfile]; otherwise this throws [ProtectionRequired]. In both
  /// cases there is no vault.
  Future<VaultSession> createWithoutProtection({
    required KeyPlace shown,
    required Future<void> Function(Database main) fill,
  }) => _inTurn(() async {
    // After what an earlier vault left in the key store.
    if (await _isCreated()) throw StateError('there is a vault already');
    await _erase();
    final place = await _agreedPlace(shown);
    return _create(isProtected: false, (main) async {
      await fill(main);
      await _requirePersonal(main);
    }, (key) => _slots.writeOpenSlot(key, _openKeys.holder(place)!, place));
  });

  void _requireWay(String? passphrase, bool deviceSlot) {
    if (passphrase == null && !deviceSlot) {
      throw ArgumentError('needs a passphrase or a device slot');
    }
    if (passphrase?.isEmpty ?? false) {
      throw ArgumentError('the passphrase is empty');
    }
    if (deviceSlot && deviceKeys == null) {
      throw ArgumentError('no device slot on this system');
    }
  }

  static Future<void> _requirePersonal(Database main) async {
    try {
      if (await ProfileStore.read(main) is PersonalProfile) return;
    } on Exception {
      // It does not say whose device this is.
    }
    throw const ProtectionRequired();
  }

  Future<VaultSession> _create(
    Future<void> Function(Database main)? fill,
    Future<void> Function(SecureKey key) writeSlots, {
    required bool isProtected,
  }) async {
    if (await _isCreated()) throw StateError('there is a vault already');
    // Entries in the system's key store can outlive the files of the app.
    await _erase();
    await _unfinished.create(recursive: true);
    final key = _slots.createVaultKey();
    final session = _open(key, isProtected: isProtected);
    try {
      await directory.create();
      excludeFromBackup(directory);
      // Fails here, before any key is stored, if SQLite cannot encrypt.
      final main = await session.openDatabase(VaultSession.mainDatabase);
      await fill?.call(main);
      // Into the file itself, so that it is not lost with the log beside it.
      final [log] = await main.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (log['busy'] != 0) throw StateError('the log was not written back');
      await writeSlots(key);
      flushFolder(directory);
      flushFolder(directory.parent);
      await _unfinished.delete();
      return session;
    } catch (_) {
      try {
        await _erase();
      } on Exception {
        // The mark is still there: [isCreated] tries again.
      }
      rethrow;
    }
  }

  /// Asks for biometrics. [SlotFailure.unavailable] means cancelled, or that
  /// the enrolled biometrics changed. Then another way in opens the vault, and
  /// [VaultSession.renewDeviceSlot] creates the slot again.
  Future<VaultSession> unlockWithDevice() => _unlock(Slot.device, () {
    final holder = deviceKeys;
    if (holder == null) {
      throw const SlotNotOpened(Slot.device, SlotFailure.missing);
    }
    return _slots.openDeviceSlot(holder);
  });

  /// Throws [TooManyAttempts] after repeated failures.
  Future<VaultSession> unlockWithPassphrase(String passphrase) =>
      _unlock(Slot.passphrase, () => _tryPassphrase(passphrase));

  Future<SecureKey> _tryPassphrase(String passphrase) async {
    final wait = await _limiter.remaining;
    if (wait > Duration.zero) throw TooManyAttempts(wait);
    // Counted before the try, so ending the app in between gains nothing.
    await _limiter.recordFailure();
    return _slots.openPassphraseSlot(passphrase);
  }

  Future<VaultSession> unlockWithRecoveryKey(String recoveryKey) =>
      _unlock(Slot.recovery, () => _slots.openRecoverySlot(recoveryKey));

  /// Opens a vault without protection. Asks nobody.
  ///
  /// [SlotFailure.unavailable] means that the system does not release the key:
  /// the device or the keyring is locked, and trying again may help, or the key
  /// is gone. [SlotFailure.missing] means that the vault is protected.
  Future<VaultSession> openWithoutProtection() async {
    const missing = SlotNotOpened(Slot.open, SlotFailure.missing);
    final session = await _unlock(Slot.open, () async {
      final holder = openKeys?.holder(await _slots.openSlotPlace());
      if (holder == null) throw missing;
      return _slots.openOpenSlot(holder);
    });
    try {
      // Never an empty one in place of one that is gone.
      final main = File(p.join(directory.path, VaultSession.mainDatabase));
      if (!main.existsSync() || main.lengthSync() == 0) {
        throw const DatabaseNotOpened(DatabaseFailure.rejected);
      }
      await _requirePersonal(
        await session.openDatabase(VaultSession.mainDatabase),
      );
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  /// Gives a vault without protection a passphrase, a device slot or both, and
  /// a [recoveryKey]. All databases are encrypted anew with a new key, because
  /// the old one lay open.
  ///
  /// The open session closes, and nothing can be used until this completes with
  /// a new one. [onProgress] says how far it is. The end of the process at any
  /// moment leaves a vault that opens, the old or the new one.
  ///
  /// Throws [ProtectionNotChanged] with the session of the old vault if it
  /// cannot be done or [stop] completes before the last step.
  Future<VaultSession> addProtection({
    required ConfirmedRecoveryKey recoveryKey,
    String? passphrase,
    bool deviceSlot = false,
    void Function(ProtectionProgress progress)? onProgress,
    Future<void>? stop,
  }) async {
    _requireWay(passphrase, deviceSlot);
    return _inTurn(() async {
      final session = _openSession();
      if (session.isProtected) throw StateError('it is protected already');
      return _change(
        session,
        session.copyKey(),
        onProgress: onProgress,
        stop: stop,
        prepare: (key) => _moveOpenKey(key),
        writeSlots: (slots, key) async {
          await slots.writeRecoverySlot(key, recoveryKey.text);
          if (passphrase != null) {
            await slots.writePassphraseSlot(key, passphrase, cost: cost);
          }
          // Opens it once, too.
          if (deviceSlot) await slots.writeDeviceSlot(key, deviceKeys!);
          for (final opened in [
            await slots.openRecoverySlot(recoveryKey.text),
            if (passphrase != null) await slots.openPassphraseSlot(passphrase),
          ]) {
            final isRight = opened == key;
            opened.dispose();
            if (!isRight) throw StateError('a slot holds another key');
          }
        },
      );
    });
  }

  /// Takes the protection away: afterwards the vault opens without a question.
  /// Needs the [passphrase] or the [recoveryKey], also while the vault is open.
  /// [shown] is as for [createWithoutProtection].
  ///
  /// The vault gets a new key here as well. So whoever finds the key that lies
  /// open from now on cannot open a copy of the vault from before.
  ///
  /// Throws like an unlocking if the secret is wrong, and [ProtectionRequired]
  /// on a device of somebody else; the session stays open then. Otherwise it
  /// works like [addProtection], but a [stop] is a lock: it leaves no session.
  Future<VaultSession> removeProtection({
    required KeyPlace shown,
    String? passphrase,
    String? recoveryKey,
    void Function(ProtectionProgress progress)? onProgress,
    Future<void>? stop,
  }) async {
    if ((passphrase == null) == (recoveryKey == null)) {
      throw ArgumentError('needs the passphrase or the recovery key');
    }
    return _inTurn(() async {
      final session = _openSession();
      if (!session.isProtected) throw const NotProtected();
      await _requirePersonal(
        await session.openDatabase(VaultSession.mainDatabase),
      );
      final place = await _agreedPlace(shown);
      final key = passphrase != null
          ? await _tryPassphrase(passphrase)
          : await _slots.openRecoverySlot(recoveryKey!);
      try {
        final own = session.copyKey(); // Throws if it was locked meanwhile.
        final isSame = own == key;
        own.dispose();
        if (!isSame) {
          throw SlotNotOpened(
            passphrase != null ? Slot.passphrase : Slot.recovery,
            SlotFailure.rejected,
          );
        }
        await _resetLimiter();
      } catch (_) {
        key.dispose();
        rethrow;
      }
      return _change(
        session,
        key,
        onProgress: onProgress,
        stop: stop,
        // Opens it once, too.
        writeSlots: (slots, key) =>
            slots.writeOpenSlot(key, _openKeys.holder(place)!, place),
      );
    });
  }

  VaultSession _openSession() {
    final session = _session;
    if (session == null || !session.isOpen) {
      throw StateError('the vault is closed');
    }
    // The new vault would be made of databases that may still be put back.
    if (session.needsForward) throw StateError('the steps are not done');
    return session;
  }

  /// A key in a file proves nothing where there is a key store: as soon as that
  /// one holds a slot for a passphrase, the vault counts as protected. So the
  /// key goes there first, and the end of the process in between does no harm.
  Future<void> _moveOpenKey(SecureKey key) async {
    if (await _slots.openSlotPlace() != KeyPlace.file) return;
    final KeyPlace place;
    try {
      place = await _openKeys.newPlace();
    } on KeyStoreUnavailable {
      return;
    }
    if (place == KeyPlace.file) return;
    await _slots.writeOpenSlot(key, _openKeys.holder(place)!, place);
    // Before the key store holds a passphrase: from then on the slot that names
    // the file would not count.
    flushFolder(directory);
  }

  /// Takes over [oldKey].
  Future<VaultSession> _change(
    VaultSession session,
    SecureKey oldKey, {
    required Future<void> Function(KeySlots slots, SecureKey key) writeSlots,
    Future<void> Function(SecureKey oldKey)? prepare,
    void Function(ProtectionProgress progress)? onProgress,
    Future<void>? stop,
  }) async {
    // A prompt for biometrics can stay open for long. A slot written after it
    // would hold the old key, and a vault without protection that has another
    // slot opens no more.
    final revoked = _revokeSlots();
    final wasProtected = session.isProtected;
    final newKey = _slots.createVaultKey();
    final change = KeyChange(_sodium);
    var isOver = false;
    unawaited(
      stop?.then((_) {
        if (!isOver) change.stop();
      }, onError: (_) {}),
    );
    VaultSession? changed;
    var isInPlace = false;
    try {
      await session.close();
      await session.released.timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw const KeyNotChanged(ProtectionFailure.busy),
      );
      await revoked;
      // It would have the old key.
      await _before.erase();
      await _dropNext();
      await _dropPrevious();
      await prepare?.call(oldKey);
      await _next.create();
      excludeFromBackup(_next);
      await writeSlots(KeySlots(_sodium, _allSlots.at(_next)), newKey);
      final names = await _databases(directory);
      await change.copy(
        from: directory,
        to: _next,
        names: names,
        oldKey: oldKey,
        newKey: newKey,
        onProgress: onProgress,
      );
      for (final name in names) {
        // As the app will do it.
        await EncryptedDatabase.close(
          await EncryptedDatabase.open(p.join(_next.path, name), newKey),
        );
      }
      flushFolder(_next);
      if (change.isStopped) {
        throw const KeyNotChanged(ProtectionFailure.stopped);
      }
      await openKeys?.settle();
      await _next.rename(_ready.path);
      flushFolder(directory.parent);
      try {
        await _putReadyInPlace();
      } on FileSystemException {
        throw const ProtectionNotChanged(ProtectionFailure.unfinished);
      }
      isInPlace = true;
      await onceInPlace?.call();
      changed = _open(newKey.copy(), isProtected: !wasProtected);
      await changed.openDatabase(VaultSession.mainDatabase);
    } on ProtectionNotChanged {
      oldKey.dispose();
      rethrow;
    } catch (error) {
      await changed?.close();
      await changed?.released;
      if (!await _takeBack(isInPlace: isInPlace)) {
        // The next start brings the new vault. Whatever were written into the
        // old one until then would be lost.
        oldKey.dispose();
        throw const ProtectionNotChanged(ProtectionFailure.unfinished);
      }
      final (failure, database) = _reason(error);
      final staysClosed = wasProtected && change.isStopped;
      final before = staysClosed
          ? null
          : _open(oldKey.copy(), isProtected: wasProtected);
      oldKey.dispose();
      throw ProtectionNotChanged(failure, database: database, session: before);
    } finally {
      isOver = true;
      change.dispose();
      newKey.dispose();
    }
    oldKey.dispose();
    await _dropPreviousIfPossible();
    return changed;
  }

  static (ProtectionFailure, String?) _reason(Object error) => switch (error) {
    KeyNotChanged(:final failure, :final database) => (failure, database),
    SlotNotOpened() ||
    KeyStoreUnavailable() => (ProtectionFailure.keyRefused, null),
    FileSystemException() when isDiskFull(error) => (
      ProtectionFailure.diskFull,
      null,
    ),
    _ => (ProtectionFailure.failed, null),
  };

  /// Every file in the folder that is not from the vault itself has to be a
  /// database. One that is not stops the change, because nothing may get lost.
  static Future<List<String>> _databases(Directory folder) async {
    final names = [
      await for (final entry in folder.list()) p.basename(entry.path),
    ]..sort();
    return [
      for (final name in names)
        if (!ofTheSystem.hasMatch(name) &&
            !name.endsWith('.slot') &&
            !name.endsWith('.slot.new') &&
            name != AttemptLimiter.fileName &&
            !_journal.hasMatch(name))
          name,
    ];
  }

  static final _journal = RegExp(r'-(wal|shm|journal)$');

  /// Whether [_ready] has slots and every database of the vault in [before].
  /// It always has after the end of a process. After a loss of power it may
  /// not, on a disk that says too early that it has kept something.
  Future<bool> _isWhole(Directory before) async {
    final files = FileSlotStore(_ready);
    if (await files.read(Slot.recovery) == null &&
        !await _hasOnlyOpenSlot(_ready)) {
      return false;
    }
    for (final name in await _databases(before)) {
      final file = File(p.join(_ready.path, name));
      if (!await file.exists()) return false;
      if (await file.length() == 0 &&
          await File(p.join(before.path, name)).length() > 0) {
        return false;
      }
    }
    return true;
  }

  /// Finishes a change that was decided, and takes back one that was not.
  /// Needs no secret.
  Future<void> _settle() async {
    final before = await directory.exists() ? directory : _previous;
    if (await _ready.exists() &&
        await before.exists() &&
        (!await _isWhole(before) ||
            await _hasOnlyOpenSlot(_ready) && !await _provesOpen(_ready))) {
      // A stranger may have put it there, to have the protection taken away.
      // Or the key store does not answer, or the disk has lost a part. The old
      // vault is whole until the new one is in place, so this only takes the
      // change back.
      if (await _next.exists()) await _next.delete(recursive: true);
      await _ready.rename(_next.path);
    }
    await _putReadyInPlace();
    if (!await directory.exists() && await _previous.exists()) {
      await _previous.rename(directory.path);
    }
    await _dropPreviousIfPossible();
    try {
      await _dropNext();
    } on Exception {
      _hasRemains = true;
    }
  }

  Future<void> _putReadyInPlace() async {
    if (!await _ready.exists()) return;
    if (await directory.exists()) {
      // It would be from an earlier change that has long been finished.
      if (await _previous.exists()) await _previous.delete(recursive: true);
      await patiently(() => directory.rename(_previous.path));
    }
    await patiently(() => _ready.rename(directory.path));
    flushFolder(directory.parent);
  }

  /// After a failure in [_change]. True if the old vault is the one that counts.
  /// [isInPlace] says that the folders have changed places already; without it
  /// a `.previous` is older than the old vault.
  Future<bool> _takeBack({required bool isInPlace}) async {
    try {
      if (isInPlace) {
        await directory.rename(_next.path);
        await _previous.rename(directory.path);
      } else if (await _ready.exists()) {
        await _ready.rename(_next.path);
      }
    } on FileSystemException {
      return false;
    }
    try {
      await _dropNext();
    } on Exception {
      _hasRemains = true;
    }
    return true;
  }

  Future<void> _dropPreviousIfPossible() async {
    _hasRemains = false;
    try {
      await _dropPrevious();
    } on Exception {
      _hasRemains = true;
    }
  }

  /// Deletes the key of the vault before the last change, and then its files.
  Future<void> _dropPrevious() async {
    if (!await _previous.exists()) return;
    final isOpen = await _hasOnlyOpenSlot(directory);
    if (isOpen) {
      if (!await _provesOpen(directory)) throw const KeyStoreUnavailable();
      await _deleteProtection();
      await openKeys?.unmark();
    } else {
      final before = KeySlots(_sodium, _allSlots.at(_previous));
      if (await before.openSlotPlace() == KeyPlace.system) {
        await openKeys?.system?.keepOnly(null);
      }
      await openKeys?.file?.keepOnly(null);
      await openKeys?.mark();
    }
    // Once the folder is gone, nobody would look for the key again.
    await openKeys?.settle();
    await _previous.delete(recursive: true);
  }

  /// Deletes what an unfinished change has prepared: first its keys.
  Future<void> _dropNext() async {
    if (!await _next.exists()) return;
    if (await _hasOnlyOpenSlot(directory)) {
      if (!await _provesOpen(directory)) throw const KeyStoreUnavailable();
      await _deleteProtection();
    } else {
      try {
        await openKeys?.file?.keepOnly(null);
        await openKeys?.system?.keepOnly(null);
      } on Exception {
        if (!(openKeys?.mayLackSystem ?? true)) rethrow;
        // It opens nothing without the folder that goes now.
      }
    }
    await _next.delete(recursive: true);
  }

  /// What the key store holds of a protected vault beside its files.
  Future<void> _deleteProtection() async {
    await _allSlots.delete(Slot.passphrase);
    await deviceKeys?.keepOnly(null);
  }

  /// Destroys the key slots first, then everything else. Tries every step even
  /// if one fails, and throws the first failure at the end.
  Future<void> erase() => _inTurn(_erase);

  Future<void> _erase() async {
    final revoked = _revokeSlots();
    // Asked before the slots are gone.
    var holdsKey = false;
    for (final folder in [directory, _next, _ready, _previous]) {
      try {
        holdsKey |= await FileSlotStore(folder).read(Slot.open) != null;
      } on Exception {
        holdsKey = true; // It may.
      }
    }
    (Object, StackTrace)? failure;
    for (final step in [
      () => _unfinished.create(recursive: true),
      () => revoked,
      for (final slot in Slot.values) () => _slots.remove(slot),
      () async => deviceKeys?.keepOnly(null),
      () async => openKeys?.clear(holds: holdsKey),
      () async => _session?.close(),
      for (final folder in [directory, _next, _ready, _previous])
        () async {
          if (await folder.exists()) await folder.delete(recursive: true);
        },
      // After the session, which may be making the copy.
      _before.erase,
    ]) {
      try {
        await step();
      } on Exception catch (error, trace) {
        failure ??= (error, trace);
      }
    }
    if (failure case (final error, final trace)) {
      Error.throwWithStackTrace(error, trace);
    }
    await _unfinished.delete();
  }

  Future<VaultSession> _unlock(
    Slot slot,
    Future<SecureKey> Function() open,
  ) async {
    final missing = SlotNotOpened(slot, SlotFailure.missing);
    final store = _store;
    if (!await isCreated()) throw missing;
    final protected = await isProtected();
    if (protected == (slot == Slot.open)) throw missing;
    final key = await open();
    if (protected) await _resetLimiter();
    if (_store != store) {
      key.dispose();
      throw missing; // Erased meanwhile.
    }
    final _Found found;
    try {
      found = await _inTurn(() => _lookInto(key));
    } catch (_) {
      key.dispose();
      rethrow;
    }
    if (_store != store) {
      key.dispose();
      throw missing;
    }
    final session = _open(key, isProtected: protected, found: found);
    // A vault from before there was a mark, or one whose keyring was closed.
    // Nobody waits for the key store.
    if (protected && !_triedToMark) {
      _triedToMark = true;
      unawaited(_inTurn(() async => openKeys?.mark()));
    }
    return session;
  }

  bool _triedToMark = false;

  /// All databases first. If each were only looked at when it is opened, the
  /// ones before it would already have taken the steps of this version.
  Future<_Found> _lookInto(SecureKey key) async {
    final known = await _knownFiles();
    if (_before.counts) {
      await _useCopy(key, await lookInto(_sodium, directory, key, known));
    }
    await _before.tidy();
    if (known.isEmpty) return _foundNothing;
    final look = await lookInto(_sodium, directory, key, known);
    if (look.isNewer) throw const VaultIsNewer();
    return (known: known, behind: look.behind, marked: look.marked);
  }

  /// The app ended while the databases took their steps, and they are put back.
  /// Before anything else: the version that is here now may be the one from
  /// before those steps.
  Future<void> _useCopy(SecureKey key, Look look) async {
    final List<String> names;
    try {
      names = _before.names();
    } on FileSystemException {
      throw const CopyNotPutBack();
    }
    final all = {...(await _knownFiles()).keys, ...names};
    final current = [
      for (final name in names)
        // All marks are made together. So one of two that cannot be read had it
        // if the other one has, and a file that this version does not know
        // belongs to what is marked.
        if (look.marked.isNotEmpty &&
            (known(name) == null ||
                _marksFor({
                  name,
                }, all).any({...look.marked, ...look.unread}.contains)))
          name,
    ];
    if (current.isEmpty) {
      // Nobody knows whether it had one.
      if (look.marked.isEmpty && look.unread.any(names.contains)) {
        throw const CopyNotPutBack(isDamaged: true);
      }
      // Somebody has used the vault since, or erased it and begun anew. Putting
      // the copy back would use keys of the encryption twice.
      try {
        await _before.drop();
      } on FileSystemException {
        // The session tries again before it opens anything.
      }
      return;
    }
    try {
      await _before.bringJournalsBack(current);
      if (await areWhole(_sodium, _before.folder, key, current)) {
        return await _before.putBack(current, look.marked);
      }
      await _goWithoutCopy(key, current.toSet());
    } on FileSystemException {
      throw const CopyNotPutBack();
    }
  }

  /// The files that get a mark for [names] of [all], one for each family.
  Set<String> _marksFor(Set<String> names, Set<String> all) => {
    for (final name in names)
      ...switch ({
        name,
        ...copied({name}, all),
      }.intersection(marks)) {
        final found when found.isNotEmpty => found,
        _ => const {VaultSession.mainDatabase},
      },
  };

  Future<Map<String, KnownSchema>> _knownFiles() async {
    final known = <String, KnownSchema>{};
    await for (final entry in directory.list()) {
      final name = p.basename(entry.path);
      if (this.known(name) case final schema?) known[name] = schema;
    }
    return known;
  }

  /// The copy cannot be read. It is not needed if the vault itself is whole:
  /// nothing has connected since it was made, and each database takes its steps
  /// in transactions, so they go on from wherever each of them is.
  Future<void> _goWithoutCopy(SecureKey key, Set<String> names) async {
    final known = await _knownFiles();
    // The copy is left to the version that has made it.
    if ((await lookInto(_sodium, directory, key, known)).isNewer) {
      throw const VaultIsNewer();
    }
    if (!await areWhole(_sodium, directory, key, {
      ...names,
      ...copied(names.intersection(known.keys.toSet()), known.keys.toSet()),
    })) {
      throw const CopyNotPutBack(isDamaged: true);
    }
    await _before.drop();
  }

  Future<void> _resetLimiter() async {
    try {
      await _limiter.reset();
    } on FileSystemException {
      // The secret was right. At worst the next typing error waits longer.
    }
  }

  /// Lets another process use the vault. The end of this one does the same.
  Future<void> release() => _inTurn(() async {
    await _session?.close();
    await _claim.release();
  });

  /// Runs [task] when the tasks before it are done and the vault is claimed.
  Future<T> _inTurn<T>(Future<T> Function() task) {
    final result = _turn.then((_) => _claim.take()).then((_) => task());
    _turn = result.then((_) {}, onError: (_) {});
    return result;
  }

  VaultSession _open(
    SecureKey key, {
    required bool isProtected,
    _Found found = _foundNothing,
  }) {
    if (_session?.isClosed == false) {
      key.dispose();
      throw StateError('the vault is open already');
    }
    final all = found.known.keys.toSet();
    final together = found.behind.isEmpty
        ? const <String>{}
        : {...found.behind, ...copied(found.behind, all)};
    return _session = VaultSession(
      directory: directory,
      key: key,
      slots: _slots,
      deviceKeys: deviceKeys,
      cost: cost,
      isProtected: isProtected,
      forward: Forward(
        sodium: _sodium,
        copy: _before,
        known: found.known,
        behind: found.behind,
        copied: together,
        marks: _marksFor(together, all),
        marked: found.marked,
      ),
    );
  }
}

/// The databases that this version knows something of, and those of them that
/// have to take steps.
typedef _Found = ({
  Map<String, KnownSchema> known,
  Set<String> behind,
  Set<String> marked,
});
const _Found _foundNothing = (known: {}, behind: {}, marked: {});
