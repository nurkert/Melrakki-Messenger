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
  StartRecord start({
    bool isPhone = false,
    String login = '1',
    String build = '1.0',
  }) => StartRecord(
    folder,
    isPhone: isPhone,
    now: () => now,
    uptime: () => uptime,
    process: '${++process}',
    login: login,
    build: build,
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

  /// Starts, looks at the last end, and ends while it tries [part]. Whether it
  /// went on to try anything.
  bool endsWhile(DevicePart part, {String build = '1.0'}) {
    final record = start(build: build);
    final last = record.takeLast();
    pass(const Duration(seconds: 3));
    if (last?.during != null) return false;
    record.begin(part);
    return true;
  }

  test('ends in a row are counted until one was in order', () {
    void end() => start()
      ..takeLast()
      ..opened(AppLifecycleState.resumed);
    int count() => (start()..takeLast()).endsInARow;
    end();
    expect(start().file.existsSync(), isTrue);
    for (var i = 1; i < 4; i++) {
      final record = start()..takeLast();
      expect(record.endsInARow, i);
      record.opened(AppLifecycleState.resumed);
    }
    (start()..takeLast())
      ..opened(AppLifecycleState.resumed)
      ..ended();
    expect(count(), 0);
    // Left and opened again within one start, which ends then.
    end();
    end();
    (start(isPhone: true)..takeLast())
      ..opened(AppLifecycleState.resumed)
      ..show(AppLifecycleState.hidden)
      ..show(AppLifecycleState.resumed);
    expect(count(), 1);
    // One that was written before anybody counted, or by somebody else.
    for (final ends in [null, -5, 'many', 1 << 40]) {
      end();
      final file = start().file;
      final text = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      file.writeAsStringSync(jsonEncode({...text, 'ends': ends}));
      expect(count(), 1, reason: '$ends');
    }
  });

  test('an end during the test counts when it comes twice', () {
    for (final part in DevicePart.values) {
      // The phone or the person can end the app at any moment.
      expect(endsWhile(part), isTrue);
      expect(endsWhile(part), isTrue, reason: 'once says nothing');
      final record = start();
      final last = record.takeLast();
      expect(last!.during, part);
      expect(last.report, contains('while it tried: ${part.name}'));
      record
        ..begin(part)
        ..passed();
      expect(start().takeLast(), isNull);
    }
  });

  test('one that ends the app each time is not tried again by itself', () {
    endsWhile(DevicePart.memory);
    endsWhile(DevicePart.memory);
    // However often it is opened, and ended in order on that page.
    for (var i = 0; i < 5; i++) {
      final record = start();
      expect(record.takeLast()!.during, DevicePart.memory, reason: '$i');
      if (i.isOdd) record.ended();
      pass(const Duration(days: 1));
      if (i == 3) uptime = const Duration(minutes: 1);
    }
    // The person tries it again, and it ends the app again.
    start()
      ..takeLast()
      ..begin(DevicePart.memory);
    expect(start().takeLast()!.during, DevicePart.memory);
  });

  test('a new version tries it again by itself', () {
    endsWhile(DevicePart.memory);
    endsWhile(DevicePart.memory);
    expect(endsWhile(DevicePart.memory, build: '1.1'), isTrue);
    expect(endsWhile(DevicePart.memory, build: '1.1'), isTrue);
    expect(endsWhile(DevicePart.memory, build: '1.1'), isFalse);
  });

  test('an end in order, or of the computer, is no fault of the test', () {
    for (var i = 0; i < 5; i++) {
      start()
        ..takeLast()
        ..begin(DevicePart.memory)
        ..begin(DevicePart.passphrase)
        ..ended();
      expect(folder.listSync(), isEmpty);
    }
    // Also after one that was ended from outside.
    endsWhile(DevicePart.memory);
    start()
      ..takeLast()
      ..begin(DevicePart.memory)
      ..ended();
    expect(folder.listSync(), isEmpty);
    for (var i = 0; i < 5; i++) {
      expect(endsWhile(DevicePart.memory), isTrue);
      now = now.add(const Duration(hours: 1));
      uptime = const Duration(minutes: 1);
    }
  });

  test('an update that ends the app is no end that nobody chose', () {
    start().opened(AppLifecycleState.resumed);
    expect(start(build: '1.1').takeLast(), isNull);
  });

  test('a fault does not change since when it is open', () {
    final record = start()..opened(AppLifecycleState.resumed);
    pass(const Duration(hours: 2));
    record.note(StateError(''), null);
    expect(
      start().takeLast()!.report,
      contains('Open since: 2026-05-04 10:00 UTC'),
    );
  });

  test('two programs with one number are not the same', () {
    // In the sandbox of Flatpak every start of the app has the same number.
    if (!Platform.isLinux) return;
    final own = StartRecord(folder, isPhone: false)..opened(null);
    final content = jsonDecode(own.file.readAsStringSync()) as Map;
    expect(content['process'], matches(RegExp('^$pid [0-9]+\$')));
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
    for (final state in [AppLifecycleState.paused, null]) {
      start(isPhone: true).opened(state);
      expect(start(isPhone: true).takeLast(), isNull);
    }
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
        process: '$process',
        login: '1',
        build: '1.0',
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
      'process': '1',
      'build': '1.0',
      'at': now.millisecondsSinceEpoch ~/ 1000,
      'uptime': uptime.inSeconds,
      'part': marker,
      'login': '1',
      'tries': 0,
      'errors': errors,
    };
    file.writeAsStringSync(
      jsonEncode(content(['Call $marker now!\n#0 $marker', 5])),
    );
    final last = start().takeLast()!;
    expect(last.during, isNull);
    expect(last.report, isNot(contains(marker)));
    // Words that would pass for a kind or a place of a fault.
    file.writeAsStringSync(
      jsonEncode(
        content([
          'Call $marker 0900 1234567, your vault is broken\n'
              '#0      your vault is broken call $marker (package:app/a.dart:1:1)\n'
              '#1      A.b (package:app/call $marker now.dart:1:1)',
        ]),
      ),
    );
    final words = start().takeLast()!.report;
    expect(words, isNot(contains(marker)));
    expect(words, isNot(contains('your vault')));

    for (final damaged in [
      '', '{', '[]', jsonEncode(content(marker)), //
      jsonEncode({...content(<String>[]), 'at': 1 << 62}),
      jsonEncode({...content(<String>[]), 'at': -(1 << 62)}),
      jsonEncode({...content(<String>[]), 'at': 1e300}),
      '${jsonEncode(content(<String>[]))}${' ' * 200000}',
    ]) {
      file.writeAsStringSync(damaged);
      expect(start().takeLast(), isNull, reason: damaged.trim());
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
