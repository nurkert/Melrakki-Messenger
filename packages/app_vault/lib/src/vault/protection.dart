// SPDX-License-Identifier: AGPL-3.0-or-later
import 'vault_session.dart';

/// This device always needs a passphrase, because somebody else manages it, or
/// because the vault does not say whose it is.
final class ProtectionRequired implements Exception {
  const ProtectionRequired();

  @override
  String toString() => 'ProtectionRequired';
}

/// Why the protection stayed as it was.
enum ProtectionFailure {
  /// Asked for with `stop`, for example because the computer locks.
  stopped,

  /// The second copy of the databases does not fit.
  diskFull,

  /// A database has damaged pages. [ProtectionNotChanged.database] names it.
  damaged,

  /// The biometrics or the key store of the system refused.
  keyRefused,

  /// A statement of the app did not end, so its database is still in use.
  busy,

  /// The system did not let the folders change places. The next
  /// `Vault.isCreated` finishes it or takes it back; it has to come before
  /// anything is written. There is no open session.
  unfinished,
  failed,
}

/// The protection was neither added nor removed. Nothing is lost.
final class ProtectionNotChanged implements Exception {
  const ProtectionNotChanged(this.failure, {this.database, this.session});

  final ProtectionFailure failure;

  /// The file that is damaged.
  final String? database;

  /// The vault, open again as it was before. The session from before is closed.
  /// Null if it stays closed: after [ProtectionFailure.unfinished], and if the
  /// removal was stopped, because that is a lock.
  final VaultSession? session;

  @override
  String toString() => 'ProtectionNotChanged(${failure.name})';
}

/// How far the databases are, in bytes. Each counts three times: it is checked,
/// it is copied, and the copy is checked.
typedef ProtectionProgress = ({int done, int total});
