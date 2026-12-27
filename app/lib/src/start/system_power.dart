// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the system saves power. What moves only to look nice stands still
/// then, and until the system has answered.
final class SystemPower extends ValueNotifier<bool> {
  SystemPower() : super(true) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'saving') _take(call.arguments);
    });
    unawaited(_connect());
  }

  /// Without the system, for tests.
  SystemPower.silent({bool isSaving = true}) : super(isSaving);

  static const _channel = MethodChannel('app/power');

  void _take(Object? isSaving) => value = isSaving is! bool || isSaving;

  Future<void> _connect() async {
    try {
      _take(await _channel.invokeMethod<Object?>('saving'));
    } on MissingPluginException {
      // Linux and Windows do not say it here.
      value = false;
    } on PlatformException {
      value = false;
    }
  }
}

/// What the system says about power, kept while the app runs.
final systemPowerProvider = Provider<SystemPower>(
  (_) => throw StateError('the vault is locked'),
);

/// Whether something may move that only looks nice.
final mayWanderProvider = NotifierProvider<MayWander, bool>(MayWander.new);

final class MayWander extends Notifier<bool> {
  @override
  bool build() {
    final power = ref.watch(systemPowerProvider);
    void onChange() => state = !power.value;
    power.addListener(onChange);
    ref.onDispose(() => power.removeListener(onChange));
    return !power.value;
  }
}
