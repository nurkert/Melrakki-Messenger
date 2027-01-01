// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'system_idle.dart';
import 'time_since_boot.dart';

/// Lets the compositor say when nobody has touched mouse and keyboard for
/// [rest], and when somebody is back: `ext-idle-notify-v1`.
///
/// Only from version 2 on, which tells of the input alone. The first one also
/// counts a film as somebody who is there, and the vault would stay open beside
/// it for hours.
///
/// This speaks the few messages it needs over a connection of its own. What
/// comes is from the compositor, which sees every key anyway; the first thing
/// that does not fit ends it, and then nothing is known.
final class WaylandIdle implements SystemIdle {
  WaylandIdle(
    String path, {
    this.rest = const Duration(seconds: 20),
    this._uptime = timeSinceBoot,
  }) {
    unawaited(_connect(path));
  }

  factory WaylandIdle.of(Map<String, String> environment) {
    final name = environment['WAYLAND_DISPLAY'] ?? '';
    final folder = environment['XDG_RUNTIME_DIR'] ?? '';
    return WaylandIdle(name.startsWith('/') ? name : '$folder/$name');
  }

  final Duration rest;
  final Duration Function() _uptime;
  Socket? _socket;
  var _data = Uint8List(0);
  bool _isClosed = false;

  /// What the compositor offers, by its interface.
  final _offers = <String, ({int name, int version})>{};

  // The names of our objects. The first is always the display.
  static const _display = 1;
  static const _registry = 2;
  static const _offersEnd = 3;
  static const _seat = 4;
  static const _notifier = 5;
  static const _notification = 6;

  static const _notifierName = 'ext_idle_notifier_v1';
  static const _seatName = 'wl_seat';

  bool _isListening = false;

  /// Since when nobody is there, by [_uptime].
  Duration? _idleSince;

  @override
  Duration? read() {
    if (!_isListening) return null;
    final since = _idleSince;
    // Anything up to this long is not told.
    return since == null ? rest : _uptime() - since;
  }

  Future<void> _connect(String path) async {
    try {
      final socket = _socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      if (_isClosed) return socket.destroy();
      unawaited(socket.done.then((_) {}, onError: (_) {}));
      socket.listen(
        _onData,
        onError: (_) => close(),
        onDone: close,
        cancelOnError: true,
      );
      _send(_display, 1, [_registry]); // get_registry
      _send(_display, 0, [_offersEnd]); // sync
    } on IOException {
      close();
    }
  }

  void _send(int object, int request, List<int> words) {
    final size = 8 + 4 * words.length;
    _socket?.add(
      Uint32List.fromList([object, size << 16 | request, ...words]).buffer
          .asUint8List(),
    );
  }

  void _onData(Uint8List more) {
    final data = Uint8List.fromList([..._data, ...more]);
    final view = ByteData.sublistView(data);
    var at = 0;
    while (data.length - at >= 8) {
      final head = view.getUint32(at + 4, Endian.host);
      final size = head >> 16;
      if (size < 8 || size % 4 != 0) return close();
      if (data.length - at < size) break;
      try {
        _onEvent(
          view.getUint32(at, Endian.host),
          head & 0xffff,
          ByteData.sublistView(data, at + 8, at + size),
        );
      } on Object {
        return close();
      }
      if (_isClosed) return;
      at += size;
    }
    _data = Uint8List.sublistView(data, at);
  }

  void _onEvent(int object, int event, ByteData body) {
    int word(int at) => body.getUint32(at, Endian.host);
    switch ((object, event)) {
      case (_display, 0): // error
        close();
      case (_registry, 0): // global
        final length = word(4);
        final text = Uint8List.sublistView(body, 8, 8 + length - 1);
        final interface = utf8.decode(text);
        if (interface != _notifierName && interface != _seatName) return;
        final version = word(8 + (length + 3) ~/ 4 * 4);
        _offers.putIfAbsent(interface, () => (name: word(0), version: version));
      case (_registry, 1): // global_remove
        if (_offers.values.any((offer) => offer.name == word(0))) close();
      case (_offersEnd, 0):
        _listen();
      case (_notification, 0): // idled
        _idleSince = _uptime() - rest;
      case (_notification, 1): // resumed
        _idleSince = null;
    }
  }

  void _listen() {
    final seat = _offers[_seatName];
    final notifier = _offers[_notifierName];
    if (seat == null || notifier == null || notifier.version < 2) {
      return close();
    }
    _bind(seat.name, _seatName, 1, _seat);
    _bind(notifier.name, _notifierName, 2, _notifier);
    // get_input_idle_notification
    _send(_notifier, 2, [_notification, rest.inMilliseconds, _seat]);
    _isListening = true;
  }

  void _bind(int name, String interface, int version, int object) {
    final text = utf8.encode('$interface\x00');
    final padded = Uint8List((text.length + 3) ~/ 4 * 4)..setAll(0, text);
    _send(_registry, 0, [
      name,
      text.length,
      ...padded.buffer.asUint32List(),
      version,
      object,
    ]);
  }

  @override
  void close() {
    _isClosed = true;
    _isListening = false;
    _socket?.destroy();
  }
}
