// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the system allows.
enum BookAccess {
  /// Nobody was asked yet.
  unknown,
  granted,

  /// The user has shared only some entries.
  limited,
  denied,

  /// A rule of the device forbids it, and the user cannot change that here.
  restricted;

  bool get mayRead => this == granted || this == limited;
}

/// One entry as the system has it. Nobody has checked anything in it.
typedef SystemEntry = ({
  String id,
  String name,
  List<String> numbers,
  List<String> addresses,
  String? picture,
});

/// The contacts of the system, read only. `SystemContacts` in Swift answers.
/// Nothing is asked, read or even looked up before somebody wants it.
final class SystemContacts {
  SystemContacts() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _changes.add(null);
    });
  }

  static const _channel = MethodChannel('app/contacts');

  /// Where the app can read them. Elsewhere nothing of it is shown.
  static bool get isHere => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => true,
    _ => false,
  };

  final _changes = StreamController<void>.broadcast();

  /// The system says that some entry is another one now.
  Stream<void> get changes => _changes.stream;

  Future<BookAccess> access() => _access('access');

  /// Lets the system ask the user, which it does only once.
  Future<BookAccess> ask() => _access('ask');

  /// All entries, and the country of the device, such as "DE". Null if they
  /// could not be read.
  Future<({String region, List<SystemEntry> entries})?> read() async {
    final answer = await _call('read');
    if (answer case {
      'region': final String region,
      'entries': final List<Object?> entries,
    }) {
      return (
        region: region,
        entries: [for (final one in entries) ?_read(one)],
      );
    }
    return null;
  }

  static SystemEntry? _read(Object? entry) => switch (entry) {
    {'id': final String id, 'name': final String name} when id.isNotEmpty => (
      id: id,
      name: name,
      numbers: _texts(entry['numbers']),
      addresses: _texts(entry['addresses']),
      picture: switch (entry['picture']) {
        final String mark => mark,
        _ => null,
      },
    ),
    _ => null,
  };

  static List<String> _texts(Object? list) =>
      list is List ? [...list.whereType<String>()] : const [];

  /// The small picture of an entry, as the system has it.
  Future<Uint8List?> picture(String id) async =>
      switch (await _call('picture', id)) {
        final Uint8List bytes => bytes,
        _ => null,
      };

  /// Where the user can allow it after a no.
  Future<void> openSettings() => _call('settings');

  Future<BookAccess> _access(String method) async =>
      BookAccess.values.asNameMap()[await _call(method)] ?? BookAccess.denied;

  /// What goes wrong is not passed on: it could name an entry.
  Future<Object?> _call(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_changes.close());
  }
}

final systemContactsProvider = Provider<SystemContacts>((ref) {
  final contacts = SystemContacts();
  ref.onDispose(contacts.dispose);
  return contacts;
});
