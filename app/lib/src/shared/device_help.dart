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

  /// Whether the system can be told that a copied text is a secret. iPhones and
  /// Macs do not send it to other devices then. Programs that keep a history of
  /// the clipboard are asked to leave it out on Macs and on Android; not all of
  /// them do. On Windows and Linux that is not built yet, so nothing offers to
  /// copy one.
  static bool get copiesSecrets => switch (defaultTargetPlatform) {
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.android => true,
    _ => false,
  };

  /// Whether a copied secret is gone after [patience] wherever the app is by
  /// then. Android says what is on the clipboard only to the app in front, so
  /// there it goes when somebody comes back.
  static bool get takesSecretsAway =>
      defaultTargetPlatform != TargetPlatform.android;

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

  /// The picture on the clipboard as it was copied, so that one that moves still
  /// does, or null if there is none. Empty if the system does not give it, such
  /// as when the user says no: iOS may ask. So only after somebody has pasted.
  ///
  /// With [moving] only a kind that can move, which nobody copies as the image of
  /// a text. iPhones and Macs only; elsewhere it is always null.
  static Future<Uint8List?> copiedPicture({required bool moving}) async {
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      return null;
    }
    try {
      return await _channel.invokeMethod<Uint8List>('copiedPicture', [
        // Whoever offers one that moves often adds a still one.
        'com.compuserve.gif',
        'org.webmproject.webp',
        if (!moving) ...['public.png', 'public.jpeg'],
      ]);
    } on PlatformException {
      return Uint8List(0);
    } on MissingPluginException {
      return null;
    }
  }

  /// Keeps the screen on, and a computer from falling asleep by itself.
  static Future<void> stayAwake({required bool on}) => _ask('stayAwake', on);

  /// Keeps macOS from slowing down the app while nobody sees its window: it
  /// would hear of messages late. The Mac still falls asleep by itself.
  static Future<void> stayAttentive({required bool on}) async {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await _ask('stayAttentive', on);
    }
  }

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
