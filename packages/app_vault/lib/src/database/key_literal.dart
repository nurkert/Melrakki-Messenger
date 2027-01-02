// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sodium/sodium_sumo.dart';

/// [key] as SQLCipher takes it. The x'…' form is a raw key without PBKDF2: the
/// vault key is already random. Belongs between two quotation marks.
String keyLiteral(SecureKey key) {
  final hex = key.runUnlockedSync(
    (bytes) =>
        [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
            .join(),
  );
  return "x'$hex'";
}
