// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ffi';

import 'package:dbus/dbus.dart';

import 'system_idle.dart';
import 'time_since_boot.dart';
import 'wayland_idle.dart';

/// What tells on this desktop how long nobody has touched the computer:
///
/// - the X server, if the session runs on it. Beside Wayland there is often one
///   too, but it knows only what happens in its own windows;
/// - the compositor through `ext-idle-notify-v1`: KDE, Sway, Hyprland, niri;
/// - GNOME, which does not know that protocol, through Mutter.
///
/// `org.freedesktop.ScreenSaver` is not asked: on some desktops it always says
/// that somebody is there, and then the vault would never lock.
SystemIdle? linuxIdle(Map<String, String> environment) {
  final wayland = environment['WAYLAND_DISPLAY'] ?? '';
  if (wayland.isEmpty) {
    return (environment['DISPLAY'] ?? '').isEmpty ? null : X11Idle.open();
  }
  return FirstIdle([WaylandIdle.of(environment), MutterIdle()]);
}

/// The first one that knows something.
final class FirstIdle implements SystemIdle {
  FirstIdle(this._all);

  final List<SystemIdle> _all;

  @override
  Duration? read() {
    for (final idle in _all) {
      if (idle.read() case final time?) return time;
    }
    return null;
  }

  @override
  void close() {
    for (final idle in _all) {
      idle.close();
    }
  }
}

/// Asks GNOME again and again, because D-Bus has no answer at once. Between two
/// answers it assumes that nobody has touched anything, and the same if none
/// comes any more. So at worst the vault locks too early.
final class MutterIdle implements SystemIdle {
  MutterIdle({
    DBusClient? bus,
    this.pause = const Duration(seconds: 20),
    this._uptime = timeSinceBoot,
  }) : _bus = bus ?? DBusClient.session() {
    unawaited(_ask());
  }

  static const _name = 'org.gnome.Mutter.IdleMonitor';

  final DBusClient _bus;
  final Duration pause;
  final Duration Function() _uptime;
  late final _monitor = DBusRemoteObject(
    _bus,
    name: _name,
    path: DBusObjectPath('/org/gnome/Mutter/IdleMonitor/Core'),
  );
  Timer? _timer;
  bool _isClosed = false;

  /// When somebody has touched the computer last, by [_uptime].
  Duration? _touched;

  Future<void> _ask() async {
    try {
      final asked = _uptime();
      final answer = await _monitor.callMethod(
        _name,
        'GetIdletime',
        const [],
        replySignature: DBusSignature('t'),
      );
      // The time before the question, so that the way of it only makes the
      // rest look longer.
      _touched =
          asked - Duration(milliseconds: answer.values.single.asUint64());
    } on Object {
      // Another desktop. Only one that has answered before is asked again.
      if (_touched == null) return;
    }
    if (!_isClosed) _timer = Timer(pause, () => unawaited(_ask()));
  }

  @override
  Duration? read() => switch (_touched) {
    final touched? => _uptime() - touched,
    null => null,
  };

  @override
  void close() {
    _isClosed = true;
    _timer?.cancel();
    unawaited(_bus.close());
  }
}

final class _ScreenSaverInfo extends Struct {
  @UnsignedLong()
  external int window;
  @Int()
  external int state;
  @Int()
  external int kind;
  @UnsignedLong()
  external int since;

  /// In milliseconds.
  @UnsignedLong()
  external int idle;
  @UnsignedLong()
  external int events;
}

typedef _Display = Pointer<Void>;

/// Asks the X server through its own library for screen savers. Without that
/// library nothing is known.
final class X11Idle implements SystemIdle {
  X11Idle._(this._x, this._saver, this._display)
    : _root = _x
          .lookupFunction<
            UnsignedLong Function(_Display),
            int Function(_Display)
          >('XDefaultRootWindow')(_display),
      _info = _saver
          .lookupFunction<
            Pointer<_ScreenSaverInfo> Function(),
            Pointer<_ScreenSaverInfo> Function()
          >('XScreenSaverAllocInfo')();

  static X11Idle? open() {
    try {
      final x = DynamicLibrary.open('libX11.so.6');
      final saver = DynamicLibrary.open('libXss.so.1');
      final display = x
          .lookupFunction<
            _Display Function(Pointer<Void>),
            _Display Function(Pointer<Void>)
          >('XOpenDisplay')(nullptr);
      if (display == nullptr) return null;
      return X11Idle._(x, saver, display);
    } on ArgumentError {
      return null;
    }
  }

  final DynamicLibrary _x, _saver;
  final _Display _display;
  final int _root;
  final Pointer<_ScreenSaverInfo> _info;
  bool _isClosed = false;

  late final _query = _saver
      .lookupFunction<
        Int Function(_Display, UnsignedLong, Pointer<_ScreenSaverInfo>),
        int Function(_Display, int, Pointer<_ScreenSaverInfo>)
      >('XScreenSaverQueryInfo');

  @override
  Duration? read() {
    if (_isClosed || _info == nullptr) return null;
    // Zero if the server lacks the extension.
    if (_query(_display, _root, _info) == 0) return null;
    return Duration(milliseconds: _info.ref.idle);
  }

  @override
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    if (_info != nullptr) {
      _x.lookupFunction<
        Int Function(Pointer<_ScreenSaverInfo>),
        int Function(Pointer<_ScreenSaverInfo>)
      >('XFree')(_info);
    }
    _x.lookupFunction<Int Function(_Display), int Function(_Display)>(
      'XCloseDisplay',
    )(_display);
  }
}
