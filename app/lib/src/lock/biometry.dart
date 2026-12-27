// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a device recognises its owner by, for the words and the symbol.
enum Biometry {
  face,
  touch,
  optic,

  /// Fingerprint, face or both: the system does not say.
  other,
}

/// Only for words. Whether it can be used is known by the vault.
final biometryProvider = FutureProvider<Biometry>((_) async {
  // A Mac has nothing else.
  if (defaultTargetPlatform == TargetPlatform.macOS) return Biometry.touch;
  if (defaultTargetPlatform != TargetPlatform.iOS) return Biometry.other;
  const channel = MethodChannel('app/biometry');
  try {
    final name = await channel.invokeMethod<String>('kind');
    return Biometry.values.asNameMap()[name] ?? Biometry.other;
  } on PlatformException {
    return Biometry.other;
  } on MissingPluginException {
    return Biometry.other;
  }
});
