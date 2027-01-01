// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Contacts of a system that does not exist, behind the real channel.
final class FakeContacts {
  FakeContacts() {
    _messenger.setMockMethodCallHandler(_channel, _handle);
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('app/contacts');
  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  static Map<String, Object?> entry(
    String id,
    String name, {
    List<String> numbers = const [],
    List<String> addresses = const [],
    String? picture,
  }) => {
    'id': id,
    'name': name,
    'numbers': numbers,
    'addresses': addresses,
    'picture': ?picture,
  };

  var entries = <Map<String, Object?>>[];
  var region = 'DE';

  /// The small picture of every entry that has one.
  Uint8List? picture;

  /// What the system allows now, and what the user will say when asked.
  var access = 'unknown';
  var answer = 'granted';
  final calls = <String>[];

  Future<Object?> _handle(MethodCall call) async {
    calls.add([call.method, ?call.arguments].join(' '));
    switch (call.method) {
      case 'access':
        return access;
      case 'ask':
        return access = access == 'unknown' ? answer : access;
      case 'read':
        return {'region': region, 'entries': entries};
      case 'picture':
        return picture;
    }
    return null;
  }

  /// Somebody has changed an entry in another app.
  void change() => _messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(const MethodCall('changed')),
    (_) {},
  );
}
