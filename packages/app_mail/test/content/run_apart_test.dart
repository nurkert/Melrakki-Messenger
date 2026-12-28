// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail/src/content/run_apart.dart';
import 'package:app_mail_native/app_mail_native.dart' show NativeRoom;
import 'package:test/test.dart';

const _long = Duration(minutes: 1);

int _length(Uint8List raw) => raw.length;
Object _fails(Uint8List raw) => throw FormatException(utf8.decode(raw));

/// Even a limit of zero is not over before an answer that is there already.
int _never(Uint8List raw) {
  while (true) {
    sleep(const Duration(milliseconds: 1));
  }
}

void main() {
  final raw = utf8.encode('ZEBRA');

  tearDown(() async {
    // Whatever happened, the room is closed once the isolate has ended.
    while (NativeRoom.open > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  });

  test('gives the answer', () async {
    final result = await runApart(raw, _length, _long);
    expect(result, (isInTime: true, answer: 5));
  });

  test('an error is no answer, whatever kind of answer is wanted', () async {
    final result = await runApart<Object>(raw, _fails, _long);
    expect(result, (isInTime: true, answer: null));
  });

  test('too late is no answer', () async {
    final result = await runApart(raw, _never, Duration.zero);
    expect(result, (isInTime: false, answer: null));
  });

  test('an isolate that cannot start leaves no room open', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    await expectLater(
      runApart<Object>(raw, (_) => port, _long),
      throwsA(isA<ArgumentError>()),
    );
    expect(NativeRoom.open, 0);
  });
}
