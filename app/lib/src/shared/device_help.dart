// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small things that only the program around the app can ask of the system.
/// `DeviceHelp` in Swift and Kotlin answers. Where there is none, nothing
/// happens.
abstract final class DeviceHelp {
  static const _channel = MethodChannel('app/device_help');

  /// How long a copied secret waits for a password manager.
  static const patience = Duration(minutes: 2);

  /// Whether the system can be told that a copied text is a secret, so that it
  /// is neither shown, nor kept in a history, nor sent to other devices. On
  /// Windows and Linux that is not built yet, so nothing offers to copy one.
  static bool get copiesSecrets => switch (defaultTargetPlatform) {
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.android => true,
    _ => false,
  };

  /// Puts [secret] on the clipboard for [patience]. False if that failed.
  static Future<bool> copySecret(String secret) async {
    if (!copiesSecrets) return false;
    return _ask('copySecret', {'text': secret, 'seconds': patience.inSeconds});
  }

  /// Takes away what [copySecret] has put there, unless somebody has copied
  /// something else since.
  static Future<void> forgetSecret() async {
    if (copiesSecrets) await _ask('forgetSecret');
  }

  /// Keeps the screen on, and a computer from falling asleep by itself.
  static Future<void> stayAwake({required bool on}) => _ask('stayAwake', on);

  static Future<bool> _ask(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
