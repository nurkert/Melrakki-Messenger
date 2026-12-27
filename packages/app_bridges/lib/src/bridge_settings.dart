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

  /// Asks the database of the bridge for the key of its own device. The bridge
  /// itself says it nowhere, and the server is the one that is to be checked.
  static String askFingerprint(String bot) =>
      'SELECT device_id, signing_key FROM crypto_device '
      'JOIN crypto_account USING (device_id) '
      "WHERE user_id = '${bot.replaceAll("'", "''")}';";
}
