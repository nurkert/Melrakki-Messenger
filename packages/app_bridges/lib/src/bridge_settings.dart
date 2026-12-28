// SPDX-License-Identifier: AGPL-3.0-or-later

/// What whoever runs a bridge has to know, in the words of the program itself:
/// bridges on mautrix-go, looked up in its version 0.33.0 and tried with the
/// simulated bridge.
abstract final class BridgeSettings {
  /// Belongs into the `config.yaml` of the bridge, which is then started again.
  /// The bridge signs its device by it.
  static const signs = 'encryption:\n  self_sign: true';

  /// The same for a bridge that has no device at all: it does not encrypt.
  static const encrypts =
      'encryption:\n  allow: true\n  default: true\n  self_sign: true';

  /// Lets [user] have the keys of old messages: the bridge gives them only to its
  /// admins ("Key sharing for non-admins is not yet implemented"). Such a person
  /// may do everything at the bridge. Belongs into the same file.
  ///
  /// Null if [user] is no plain ID.
  static String? sharesOldKeys(String user) => !_plainId.hasMatch(user)
      ? null
      : 'bridge:\n  permissions:\n    "$user": admin';

  /// Asks the database of the bridge, SQLite or PostgreSQL, for the key of its
  /// own device. The bridge itself says it nowhere, and the server is the one
  /// that is to be checked.
  ///
  /// The devices of other people are in the same table, and everybody chooses
  /// the ID of their device. Somebody who took that of the bridge and called
  /// themselves its bot would be found with their own key, so nothing is found
  /// if two have the same.
  ///
  /// Null if [bot] is no plain ID: this is pasted beside a shell.
  static String? askFingerprint(String bot) => !_plainId.hasMatch(bot)
      ? null
      : 'SELECT d.device_id, d.signing_key FROM crypto_device d '
            'JOIN crypto_account a ON a.device_id = d.device_id '
            "WHERE d.user_id = '$bot' AND NOT d.deleted "
            'AND NOT EXISTS (SELECT 1 FROM crypto_device o '
            'WHERE o.device_id = d.device_id AND o.user_id <> d.user_id);';

  static final _plainId = RegExp(
    r'^@[A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+(:[0-9]+)?$',
  );
}
