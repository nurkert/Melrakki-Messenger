// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the next start knows about the last end, and what it must never know.
import 'dart:convert';
import 'dart:io';

import 'package:app/src/start/device_check.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

const marker = 'zebrafinch';

void main() {
  late Directory folder;
  var now = DateTime.utc(2026, 5, 4, 10);
  var uptime = const Duration(hours: 5);
  var process = 100;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('record-');
    now = DateTime.utc(2026, 5, 4, 10);
    uptime = const Duration(hours: 5);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  void pass(Duration time) {
    now = now.add(time);
    uptime += time;
  }

  /// Another process of the app.
  StartRecord start({bool isPhone = false, String login = '1'}) => StartRecord(
    folder,
    isPhone: isPhone,
    now: () => now,
    uptime: () => uptime,
    processId: ++process,
    login: login,
  );

  test('an end in order is not mentioned', () {
    start()
      ..begin(DevicePart.memory)
      ..passed()
      ..opened(AppLifecycleState.resumed)
      ..ended();
    pass(const Duration(hours: 1));
    expect(start().takeLast(), isNull);
    expect(folder.listSync(), isEmpty);
  });

  test('an end while the app is open is mentioned once', () {
    start()
      ..begin(DevicePart.memory)
      ..passed()
      ..opened(AppLifecycleState.resumed);
    pass(const Duration(hours: 1));
    final last = start().takeLast();
    expect(last!.during, isNull);
    expect(last.report, contains('ended while it was open'));
    expect(last.report, contains('Open since: 2026-05-04 10:00 UTC'));
    expect(start().takeLast(), isNull);
  });

  test('an end during the test says which part it was', () {
    for (final part in DevicePart.values) {
      start().begin(part);
      pass(const Duration(seconds: 3));
      final last = start().takeLast();
      expect(last!.during, part);
      expect(last.report, contains('while it tried: ${part.name}'));
    }
  });

  test('on a phone only an end in front counts', () {
    for (final state in AppLifecycleState.values) {
      start(isPhone: true)
        ..opened(AppLifecycleState.resumed)
        ..show(state);
      pass(const Duration(hours: 1));
      expect(
        start(isPhone: true).takeLast() != null,
        state == AppLifecycleState.resumed,
        reason: state.name,
      );
    }
    start(isPhone: true)
      ..opened(AppLifecycleState.resumed)
      ..show(AppLifecycleState.hidden)
      ..show(AppLifecycleState.resumed);
    expect(start(isPhone: true).takeLast(), isNotNull);
    // Opened by the system, but never seen.
    start(isPhone: true).opened(AppLifecycleState.paused);
    expect(start(isPhone: true).takeLast(), isNull);
  });

  test('on a computer a hidden window counts too', () {
    start()
      ..opened(AppLifecycleState.resumed)
      ..show(AppLifecycleState.hidden);
    expect(start().takeLast(), isNotNull);
  });

  test('a computer that was switched off says nothing about the app', () {
    // Soon after, and long after.
    for (final since in [
      const Duration(minutes: 1),
      const Duration(hours: 9),
    ]) {
      start().opened(null);
      now = now.add(const Duration(hours: 10));
      uptime = since;
      expect(start().takeLast(), isNull);
    }
  });

  test('nor does the end of the session of the computer', () {
    start().opened(null);
    expect(start(login: '2').takeLast(), isNull);
  });

  test('the same program is no other start', () {
    final record = start()..opened(null);
    expect(
      StartRecord(
        folder,
        isPhone: false,
        now: () => now,
        uptime: () => uptime,
        processId: process,
        login: '1',
      ).takeLast(),
      isNull,
    );
    record.ended();
  });

  test('a fault leaves its kind and its places, never its text', () {
    final record = start()..opened(null);
    void fail() => throw const FormatException('$marker one', '$marker two');
    try {
      fail();
    } on FormatException catch (error, stack) {
      record.note(error, stack);
    }
    record
      ..note(marker, StackTrace.fromString('$marker\n#0 $marker (file:///x)'))
      ..note(
        StateError(marker),
        StackTrace.fromString(
          '#0      Some.method (package:app/src/some.dart:12:5)\n'
          'Bad state: $marker\n'
          '#1      other (/home/$marker/app.dart:1:1)\n'
          '#2      <asynchronous suspension>\n'
          '#3      run.<anonymous closure> (dart:async/zone.dart:9)',
        ),
      )
      ..note(const AccountException(AccountFailure.startFailed), null);
    expect(record.file.readAsStringSync(), isNot(contains(marker)));
    final report = start().takeLast()!.report;
    expect(report, isNot(contains(marker)));
    expect(report, contains('Fault: FormatException'));
    expect(report, contains('package:'));
    expect(
      report,
      contains(
        'Fault: StateError\n'
        '#0      Some.method (package:app/src/some.dart:12:5)\n'
        '#3      run.<anonymous closure> (dart:async/zone.dart:9)\n',
      ),
    );
    expect(report, contains('Fault: AccountException'));
  });

  test('a storm of faults stays small', () {
    final record = start()..opened(null);
    for (var i = 0; i < 1000; i++) {
      record.note(
        StateError(''),
        StackTrace.fromString(
          [
            for (var line = 0; line < 100; line++)
              '#$line a (package:app/a.dart:$i:1)',
          ].join('\n'),
        ),
      );
    }
    expect(record.file.lengthSync(), lessThan(4000));
    expect(start().takeLast()!.report, contains('a.dart:999:1'));
  });

  test('what somebody else wrote into the file is not shown', () {
    final file = start().file;
    Map<String, Object?> content(Object? errors) => {
      'process': 1,
      'at': now.millisecondsSinceEpoch ~/ 1000,
      'uptime': uptime.inSeconds,
      'part': marker,
      'login': '1',
      'errors': errors,
    };
    file.writeAsStringSync(
      jsonEncode(content(['Call $marker now!\n#0 $marker', 5])),
    );
    final last = start().takeLast()!;
    expect(last.during, isNull);
    expect(last.report, isNot(contains(marker)));
    for (final damaged in ['', '{', '[]', jsonEncode(content(marker))]) {
      file.writeAsStringSync(damaged);
      expect(start().takeLast(), isNull, reason: damaged);
      expect(file.existsSync(), isFalse);
    }
  });

  test('a folder that cannot be written keeps nobody from starting', () {
    final taken = File('${folder.path}/taken')..writeAsStringSync('');
    final record =
        StartRecord(Directory('${taken.path}/below'), uptime: () => uptime)
          ..begin(DevicePart.memory)
          ..passed()
          ..opened(null)
          ..note(StateError(''), null)
          ..ended();
    expect(record.takeLast(), isNull);
  });

  test('every part really works here, and leaves nothing', () async {
    final tried = Directory('${folder.path}/try');
    final time = Stopwatch()..start();
    // Without the encryption of messages, whose library a plain test does not
    // have. The app on a real system tries it, see integration_test.
    for (final part in DevicePart.values) {
      if (part != DevicePart.messages) await tryPart(part, tried);
    }
    printOnFailure('${time.elapsed}');
    expect(folder.listSync(), isEmpty);
    expect({
      for (final part in DevicePart.values) ?part.safety,
    }, SafetyPart.values.toSet());
  });
}
