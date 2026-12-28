// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'web_abilities.dart';
import 'web_engine.dart';
import 'web_surface.dart';

/// A service on this computer that a test has made up: a proxy that leads to it,
/// and its certificate, which only this visit takes.
@visibleForTesting
final class InventedService {
  const InventedService({
    required this.port,
    required this.certificate,
    this.keeps = false,
  });

  final int port;

  /// PEM.
  final String certificate;

  /// Whether the profile lies on the disk, against all rules. Shows that a
  /// search for what is left would find it. On Apple systems only.
  final bool keeps;
}

/// The engine of the system: WebKit on Apple systems, WebKitGTK on Linux.
final class SystemWebEngine implements WebEngine {
  SystemWebEngine({@visibleForTesting this.invented});

  final InventedService? invented;

  static const _channel = MethodChannel('app/web');
  static final _visits = <int, SystemWebVisit>{};
  static var _nextId = 0;
  static Future<WebAbilities>? _abilities;

  /// Asks the system once, and again only where an engine is missing that
  /// somebody can install.
  @override
  Future<WebAbilities> look() async {
    final abilities = await (_abilities ??= _look());
    if (abilities.lack == WebLack.noEngine) _abilities = null;
    return abilities;
  }

  static Future<WebAbilities> _look() async {
    final without = WebAbilities.without(defaultTargetPlatform);
    if (without != null) return without;
    _channel.setMethodCallHandler(_onCall);
    try {
      // Ends what an earlier start of the Dart side has left.
      final reads = await _channel.invokeListMethod<String>('look');
      if (reads == null) {
        return defaultTargetPlatform == TargetPlatform.linux
            ? const WebAbilities.none(WebLack.noEngine)
            : const WebAbilities.none(WebLack.systemIsTooOld);
      }
      return WebAbilities({
        for (final reading in WebReading.values)
          if (reads.contains(reading.name)) reading,
      });
    } on MissingPluginException {
      return const WebAbilities.none(WebLack.notBuilt);
    } on PlatformException {
      return const WebAbilities.none(WebLack.notBuilt);
    }
  }

  @override
  Future<WebVisit> open(WebWishes wishes, WebWatcher watcher) async {
    if (!(await look()).showsPages) throw const WebUnavailable();
    final id = ++_nextId;
    final visit = _visits[id] = SystemWebVisit._(id, watcher);
    try {
      visit._userAgent =
          await _channel.invokeMethod<String>('open', {
            'id': id,
            'agent': wishes.userAgent,
            'desktop': wishes.asDesktop,
            'dark': wishes.isDark,
            'script': wishes.scriptAtStart,
            'headers': [for (final name in wishes.headers) name.toLowerCase()],
            'cookies': [
              for (final cookie in wishes.cookies)
                {
                  'name': cookie.name,
                  'value': cookie.value,
                  'domain': cookie.domain,
                  'path': cookie.path,
                  'httpOnly': cookie.isHttpOnly,
                },
            ],
            if (kDebugMode && invented != null) ...{
              'inventedServicePort': invented!.port,
              'inventedServiceCertificate': invented!.certificate,
              'inventedServiceKeeps': invented!.keeps,
            },
          }) ??
          (throw const WebUnavailable());
    } on PlatformException {
      _visits.remove(id);
      throw const WebUnavailable();
    } on WebUnavailable {
      _visits.remove(id);
      rethrow;
    }
    return visit;
  }

  static Future<Object?> _onCall(MethodCall call) async {
    final values = call.arguments as Map<Object?, Object?>;
    // One that was closed meanwhile opens nothing.
    final visit = _visits[values['id']];
    if (visit == null) return false;
    return visit._on(call.method, values);
  }

  /// For tests: forgets what [look] has found.
  @visibleForTesting
  static void forget() {
    _abilities = null;
    _visits.clear();
  }
}

/// A window of the engine of the system.
final class SystemWebVisit implements WebVisit {
  SystemWebVisit._(this.id, this._watcher);

  final int id;
  final WebWatcher _watcher;
  var _userAgent = '';
  Future<void>? _closing;

  @override
  String get userAgent => _userAgent;

  @override
  Widget surface({double radius = 0, Color? around}) => WebSurface(
    key: GlobalObjectKey(this),
    id: id,
    corners: (radius, around?.toARGB32()),
    onPlace: _place,
  );

  @override
  void setDark({required bool isDark}) {
    if (_closing == null) unawaited(_call<void>('dark', {'value': isDark}));
  }

  Future<T?> _call<T>(String method, [Map<String, Object?> more = const {}]) =>
      SystemWebEngine._channel.invokeMethod<T>(method, {'id': id, ...more});

  @override
  void load(String address) {
    if (_closing == null) unawaited(_call<void>('load', {'address': address}));
  }

  @override
  Future<List<PageCookie>> cookies() async {
    if (_closing != null) return const [];
    final list = await _call<List<Object?>>('cookies') ?? const [];
    return [
      for (final cookie in list.whereType<Map<Object?, Object?>>())
        if ((cookie['name'], cookie['value'], cookie['domain'], cookie['path'])
            case (
              final String name,
              final String value,
              final String domain,
              final String path,
            ))
          PageCookie(
            name: name,
            value: value,
            domain: domain.startsWith('.') ? domain.substring(1) : domain,
            path: path,
            isHttpOnly: cookie['httpOnly'] == true,
            isForSubdomains: domain.startsWith('.'),
          ),
    ];
  }

  @override
  Future<Object?> run(String script) async {
    if (_closing != null) return null;
    try {
      final json = await _call<String>('run', {'script': asBody(script)});
      return json == null ? null : jsonDecode(json);
    } on PlatformException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// [script] is one expression, by the rules of the bridges. As the body of a
  /// function that can wait for it, and that returns text only.
  @visibleForTesting
  static String asBody(String script) =>
      'return JSON.stringify(await (\n'
      '${script.trim().replaceFirst(RegExp(r'[;\s]+$'), '')}\n'
      ')) ?? null';

  void _place(Rect? place, WebCorners corners) {
    if (_closing != null) return;
    unawaited(
      _call<void>('place', {
        if (place != null) ...{
          'left': place.left,
          'top': place.top,
          'width': place.width,
          'height': place.height,
          'radius': corners.$1,
          'around': corners.$2,
        },
      }),
    );
  }

  @override
  Future<void> close() => _closing ??= () async {
    SystemWebEngine._visits.remove(id);
    await _call<void>('close');
  }();

  Object? _on(String method, Map<Object?, Object?> values) {
    final address = switch (values['address']) {
      final String address => address,
      _ => '',
    };
    switch (method) {
      case 'ask':
        final isFrame = values['frame'] == true;
        final may = _watcher.mayOpen(address, isFrame: isFrame);
        if (!may) {
          _watcher.onRefused(switch (values['frame']) {
            true => WebRefusal.frame,
            false => WebRefusal.page,
            _ => WebRefusal.pageOrFrame,
          }, address);
        }
        return may;
      case 'window':
        _watcher.onWindow(address);
      case 'download':
        _watcher.onRefused(WebRefusal.download, address);
      case 'file':
        _watcher.onRefused(WebRefusal.file, '');
      case 'address':
        _watcher.onAddress(address);
      case 'loading':
        _watcher.onLoading(isLoading: values['value'] == true);
      case 'loaded':
        _watcher.onLoaded();
      case 'request':
        _watcher.onRequest(address, {
          for (final MapEntry(:key, :value)
              in (values['headers']! as Map<Object?, Object?>).entries)
            '$key'.toLowerCase(): '$value',
        });
      case 'problem':
        _watcher.onProblem(
          WebProblem.values.asNameMap()[values['value']] ??
              WebProblem.unreachable,
        );
      case 'leave':
        _watcher.onLeave();
    }
    return null;
  }
}
