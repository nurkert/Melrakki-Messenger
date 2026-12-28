// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ear_listening.dart';

/// The phone, through the same plugin as the players.
final class EarChannel implements EarSystem {
  const EarChannel();

  static const _channel = MethodChannel('app/ear');

  @override
  Future<bool> get isThere async =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.android => await _ask('isThere'),
        _ => false,
      };

  @override
  void listen(EarListener listener) =>
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'near':
            listener.near(isNear: call.arguments as bool);
          case 'taken':
            listener.taken();
        }
      });

  @override
  void watch({required bool isOn}) => unawaited(_ask('watch', isOn));

  @override
  Future<bool> toEar() => _ask('ear', true);

  @override
  void giveBack() => unawaited(_ask('ear', false));

  static Future<bool> _ask(String method, [bool? value]) async {
    try {
      return await _channel.invokeMethod<bool>(method, value) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      // A computer.
      return false;
    }
  }
}
