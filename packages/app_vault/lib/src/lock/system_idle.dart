// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

import 'auto_lock.dart';
import 'linux_idle.dart';

/// How long mouse and keyboard rest in the whole system, for
/// [AutoLock.systemIdle].
abstract interface class SystemIdle {
  /// Never less than the truth by more than a moment, or a vault would stay
  /// open for too long. Null while nobody knows.
  Duration? read();

  void close();

  /// Null where nothing that we know of tells it: everywhere but on macOS and
  /// on some desktops of Linux.
  static SystemIdle? ofThisSystem() => Platform.isMacOS
      ? _MacIdle()
      : Platform.isLinux
      ? linuxIdle(Platform.environment)
      : null;
}

final class _MacIdle implements SystemIdle {
  _MacIdle()
    : _seconds =
          DynamicLibrary.open(
            '/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics',
          ).lookupFunction<
            Double Function(Int32, Uint32),
            double Function(int, int)
          >('CGEventSourceSecondsSinceLastEventType');

  static const _hardware = 1; // kCGEventSourceStateHIDSystemState
  static const _anyInput = 0xFFFFFFFF; // kCGAnyInputEventType

  final double Function(int, int) _seconds;

  @override
  Duration? read() {
    final idle = _seconds(_hardware, _anyInput);
    return idle.isFinite && idle >= 0
        ? Duration(milliseconds: (idle * 1000).round())
        : null;
  }

  @override
  void close() {}
}
