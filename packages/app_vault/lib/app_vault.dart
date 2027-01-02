// SPDX-License-Identifier: AGPL-3.0-or-later

/// Encrypted storage and keys. The only package that touches cryptography libraries.
library;

export 'src/database/encrypted_database.dart';
export 'src/database/free_space.dart';
export 'src/keys/attempt_limiter.dart';
export 'src/keys/device_key_holder.dart';
export 'src/keys/key_slots.dart';
export 'src/keys/keychain_access.dart';
export 'src/keys/keyring_state.dart';
export 'src/keys/new_recovery_key.dart';
export 'src/keys/open_keys.dart';
export 'src/keys/plugin_key_store.dart';
export 'src/keys/slot.dart';
export 'src/keys/slot_store.dart';
export 'src/keys/system_key_store.dart';
export 'src/lock/auto_lock.dart';
export 'src/lock/sign_in_to_computer.dart';
export 'src/lock/system_idle.dart';
export 'src/lock/system_lock_events.dart';
export 'src/lock/time_since_boot.dart';
export 'src/search/encrypted_search_index.dart';
export 'src/vault/backup_exclusion.dart';
export 'src/vault/copy_before.dart' hide CopyBefore;
export 'src/vault/newer_vault.dart' hide Look, allOpen, lookInto;
export 'src/vault/platform_vault.dart';
export 'src/vault/profile_store.dart';
export 'src/vault/protection.dart';
export 'src/vault/safety_check.dart';
export 'src/vault/vault.dart';
export 'src/vault/vault_claim.dart';
export 'src/vault/vault_session.dart' hide Forward;
