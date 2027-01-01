// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long nobody has touched the computer, against invented desktops.
@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_vault/app_vault.dart';
import 'package:app_vault/src/lock/linux_idle.dart';
import 'package:app_vault/src/lock/wayland_idle.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _until(bool Function() condition) async {
  for (var i = 0; !condition(); i++) {
    if (i > 1000) fail('waited too long');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// A compositor that knows only what idle needs.
final class _Compositor {
  _Compositor(this._server, this.version) {
    _server.listen((socket) {
      _socket = socket;
      socket.listen(_onData, onDone: () => isLeft = true, onError: (_) {});
    });
  }

  static Future<_Compositor> start(String path, {int? version = 2}) async =>
      _Compositor(
        await ServerSocket.bind(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
        ),
        version,
      );

  final ServerSocket _server;

  /// Of the notifier. Null if there is none.
  final int? version;
  late final Socket _socket;
  final requests = <(int, int, List<int>)>[];
  bool isLeft = false;

  void _onData(Uint8List data) {
    final words = Uint8List.fromList(data).buffer.asUint32List();
    for (var at = 0; at < words.length;) {
      final size = words[at + 1] >> 16;
      final request = words[at + 1] & 0xffff;
      requests.add((words[at], request, words.sublist(at + 2, at + size ~/ 4)));
      at += size ~/ 4;
      if (requests.last case (1, 0, [final callback])) {
        _offer(7, 'wl_compositor', 6);
        _offer(8, 'wl_seat', 9);
        if (version case final version?) {
          _offer(9, 'ext_idle_notifier_v1', version);
        }
        send(callback, 0, [1]);
      }
    }
  }

  void _offer(int name, String interface, int version) {
    final text = utf8.encode('$interface\x00');
    final padded = Uint8List((text.length + 3) ~/ 4 * 4)..setAll(0, text);
    send(2, 0, [name, text.length, ...padded.buffer.asUint32List(), version]);
  }

  /// In two parts, as a socket may hand it over.
  void send(int object, int event, List<int> words) {
    final bytes = Uint32List.fromList([
      object,
      (8 + 4 * words.length) << 16 | event,
      ...words,
    ]).buffer.asUint8List();
    _socket
      ..add(bytes.sublist(0, 5))
      ..add(bytes.sublist(5));
  }

  Future<void> close() async {
    await _server.close();
  }
}

final class _Mutter extends DBusObject {
  _Mutter() : super(DBusObjectPath('/org/gnome/Mutter/IdleMonitor/Core'));

  int idle = 4000;
  int asked = 0;
  bool answers = true;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    asked++;
    if (!answers) return DBusMethodErrorResponse.failed();
    return DBusMethodSuccessResponse([DBusUint64(idle)]);
  }
}

void main() {
  late Directory folder;
  var now = const Duration(hours: 1);
  setUp(() {
    folder = Directory.systemTemp.createTempSync('idle');
    now = const Duration(hours: 1);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  test('a Mac says it, other systems where they can', () {
    final idle = SystemIdle.ofThisSystem();
    addTearDown(() => idle?.close());
    if (Platform.isMacOS) {
      expect(idle!.read(), greaterThanOrEqualTo(Duration.zero));
    }
  });

  test('a system without a screen says nothing', () {
    expect(linuxIdle(const {}), isNull);
  });

  group('a compositor', () {
    late _Compositor compositor;
    Future<WaylandIdle> connect({int? version = 2}) async {
      final path = '${folder.path}/wayland-0';
      compositor = await _Compositor.start(path, version: version);
      addTearDown(compositor.close);
      final idle = WaylandIdle.of({
        'WAYLAND_DISPLAY': 'wayland-0',
        'XDG_RUNTIME_DIR': folder.path,
      });
      addTearDown(idle.close);
      expect(idle.read(), isNull, reason: 'nobody has answered');
      return idle;
    }

    test('tells when somebody goes and comes back', () async {
      final path = '${folder.path}/wayland-1';
      compositor = await _Compositor.start(path);
      addTearDown(compositor.close);
      final idle = WaylandIdle(path, uptime: () => now);
      addTearDown(idle.close);
      await _until(() => idle.read() != null);
      expect(idle.read(), idle.rest, reason: 'less is not told');
      await _until(() => compositor.requests.length == 5);
      final (object, request, words) = compositor.requests.last;
      expect((object, request), (5, 2), reason: 'input alone, not films');
      expect(words, [6, 20000, 4]);

      compositor.send(6, 0, const []);
      await _until(() {
        now += const Duration(seconds: 1);
        return idle.read() != idle.rest;
      });
      final before = idle.read()!;
      now += const Duration(minutes: 2);
      expect(idle.read(), before + const Duration(minutes: 2));
      compositor.send(6, 1, const []);
      await _until(() => idle.read() == idle.rest);
    });

    for (final version in [1, null]) {
      test('that cannot tell of input alone is not asked: $version', () async {
        final idle = await connect(version: version);
        await _until(() => compositor.isLeft);
        expect(idle.read(), isNull);
        expect(compositor.requests, hasLength(2));
      });
    }

    test('that ends or loses its seat says nothing any more', () async {
      final idle = await connect();
      await _until(() => idle.read() != null);
      compositor.send(2, 1, [8]);
      await _until(() => idle.read() == null);
    });

    test('that sends nonsense is not believed', () async {
      final idle = await connect();
      await _until(() => idle.read() != null);
      compositor._socket.add(Uint8List.fromList(List.filled(8, 255)));
      await _until(() => idle.read() == null);
    });

    test('that is not there is no failure', () async {
      final idle = WaylandIdle('${folder.path}/none');
      await pumpEventQueue();
      expect(idle.read(), isNull);
      idle.close();
    });
  });

  group('GNOME', () {
    late DBusServer server;
    late DBusAddress address;
    late _Mutter mutter;
    DBusClient connect() =>
        DBusClient(address, authClient: DBusAuthClient(uid: '0'));
    setUp(() async {
      server = DBusServer();
      address = await server.listenAddress(DBusAddress.unix(dir: folder));
      mutter = _Mutter();
    });
    tearDown(() => server.close());

    Future<void> offer() async {
      final desktop = connect();
      addTearDown(desktop.close);
      await desktop.requestName('org.gnome.Mutter.IdleMonitor');
      await desktop.registerObject(mutter);
    }

    test('is asked again, and without an answer the time runs on', () async {
      await offer();
      final idle = MutterIdle(
        bus: connect(),
        pause: const Duration(milliseconds: 5),
        uptime: () => now,
      );
      addTearDown(idle.close);
      expect(idle.read(), isNull);
      await _until(() => idle.read() != null);
      expect(idle.read(), const Duration(seconds: 4));
      mutter.idle = 1000;
      await _until(() => idle.read() == const Duration(seconds: 1));
      mutter.answers = false;
      final asked = mutter.asked;
      await _until(() => mutter.asked > asked + 1);
      now += const Duration(minutes: 5);
      expect(idle.read(), greaterThanOrEqualTo(const Duration(minutes: 5)));
    });

    test('is not there on other desktops, and is not asked again', () async {
      final bus = connect();
      final idle = MutterIdle(bus: bus, pause: Duration.zero);
      addTearDown(idle.close);
      // Answers come in the order of the questions.
      await bus.ping();
      await offer();
      await pumpEventQueue();
      expect(idle.read(), isNull);
      expect(mutter.asked, 0);
    });
  });

  test('the first one that knows something counts', () {
    final first = _Fixed(null);
    final second = _Fixed(const Duration(seconds: 3));
    final idle = FirstIdle([first, second]);
    expect(idle.read(), const Duration(seconds: 3));
    first.time = const Duration(seconds: 1);
    expect(idle.read(), const Duration(seconds: 1));
    idle.close();
    expect(first.isClosed && second.isClosed, isTrue);
  });
}

final class _Fixed implements SystemIdle {
  _Fixed(this.time);

  Duration? time;
  bool isClosed = false;

  @override
  Duration? read() => time;

  @override
  void close() => isClosed = true;
}
