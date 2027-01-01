// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Contacts of a system that does not exist, behind the channels of the real
/// package. The language of the device is that of the United States.
final class FakeContacts {
  FakeContacts() {
    final binding = TestWidgetsFlutterBinding.instance;
    final messenger = binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(_channel, _handle)
      ..setMockStreamHandler(
        _changes,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    binding.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(_channel, null)
        ..setMockStreamHandler(_changes, null);
      binding.platformDispatcher.clearLocaleTestValue();
    });
  }

  static const _channel = MethodChannel('flutter_contacts');
  static const _changes = EventChannel('flutter_contacts/simple_listener');

  static Map<String, Object?> entry(
    String id,
    String name, {
    List<String> numbers = const [],
    List<String> addresses = const [],
    bool hasPicture = false,
  }) => {
    'id': id,
    'displayName': name,
    'phones': [
      for (final number in numbers)
        {
          'number': number,
          'label': {'label': 'mobile'},
        },
    ],
    'emails': [
      for (final address in addresses)
        {
          'address': address,
          'label': {'label': 'home'},
        },
    ],
    'hasPicture': hasPicture,
  };

  var entries = <Map<String, Object?>>[];

  /// The small picture of every entry that has one.
  Uint8List? picture;

  /// What the system allows now, and what the user will say when asked, in the
  /// words of the package.
  var access = 'notDetermined';
  var answer = 'granted';

  /// The system takes until then to read all.
  Future<void>? holds;

  /// Whether a no for good looks later as if nobody was asked.
  var forgetsNo = false;
  final calls = <String>[];

  /// Which fields were asked for, and which rights.
  final asked = <String>{};
  final rights = <String>{};

  Future<Object?> _handle(MethodCall call) async {
    final about = (call.arguments as Map?) ?? const {};
    if (about['type'] case final String right) rights.add(right);
    final fields = ((about['properties'] as List?) ?? const []).cast<String>();
    asked.addAll(fields);
    switch (call.method) {
      case 'permissions.check':
        calls.add('access');
        return access;
      case 'permissions.request':
        calls.add('ask');
        if (access != 'notDetermined') return access;
        if (!forgetsNo) access = answer;
        return answer;
      case 'permissions.openSettings':
        calls.add('settings');
      case 'crud.getAll' when about['filter'] != null:
        final ids = ((about['filter']! as Map)['id']! as List).cast<String>();
        calls.add('pictures ${ids.join(' ')}');
        return [
          for (final entry in entries)
            if (ids.contains(entry['id']))
              {
                'id': entry['id'],
                if (entry['hasPicture'] == true && picture != null)
                  'photo': {'thumbnail': base64Encode(picture!)},
              },
        ];
      case 'crud.getAll':
        calls.add('read');
        await holds;
        return entries;
      default:
        calls.add(call.method);
    }
    return null;
  }

  /// Somebody has changed an entry in another app.
  void change() => unawaited(_tell());

  /// Whether the app has got the word of the last [change].
  var heard = false;

  Future<void> _tell() async {
    heard = false;
    await TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          _changes.name,
          const StandardMethodCodec().encodeSuccessEnvelope(null),
          (_) {},
        );
    heard = true;
  }
}
