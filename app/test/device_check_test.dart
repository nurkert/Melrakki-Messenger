// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Nobody types anything on a device where it would be for nothing.
import 'dart:async';
import 'dart:io';

import 'package:app/src/brand.g.dart';
import 'package:app/src/lock/lock_screen.dart';
import 'package:app/src/setup/setup_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/device_check.dart';
import 'package:app/src/start/last_end.dart';
import 'package:app/src/start/quiet.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app/src/start/start_screens.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

const marker = 'zebrafinch';

void main() {
  tearDown(() => onFault = null);

  testWidgets('all parts are tried before the first page', (tester) async {
    final app = await AppTester.create(tester);
    final tried = <DevicePart>[];
    app.tryPart = (part) async {
      tried.add(part);
      expect(find.byType(SetupScreen), findsNothing);
      // Noted before, or the next start would not know.
      expect(
        File('${app.root.path}/running').readAsStringSync(),
        contains('"part":"${part.name}"'),
      );
    };
    await app.start();
    expect(tried, DevicePart.values);
    expect(find.byType(SetupScreen), findsOneWidget);
    expect(find.byType(LastEndWay), findsOneWidget);
    expect(find.textContaining('unexpectedly'), findsNothing);
    expect(app.vaultFolder.existsSync(), isFalse);
  });

  for (final part in DevicePart.values.where((part) => part.isNeeded)) {
    testWidgets('without ${part.name} nothing is asked for', (tester) async {
      final app = await AppTester.create(tester);
      var works = false;
      app.tryPart = (tried) async {
        if (tried == part && !works) throw StateError(marker);
      };
      await app.start(size: phone);
      expect(find.byType(UnsafeScreen), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Get started'), findsNothing);
      expect(find.textContaining('cannot protect anything'), findsOneWidget);
      final report = tester.widget<AppDetails>(find.byType(AppDetails)).text;
      expect(report, contains('does not work here: ${part.name}'));
      expect(report, isNot(contains(marker)));
      expect(File('${app.root.path}/running').existsSync(), isFalse);

      works = true;
      await app.press('Try again');
      await app.until(() => app.phase is FirstStart);
    });
  }

  testWidgets('without the library for mails the chats still open', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    app.tryPart = (part) async {
      if (part == DevicePart.mails) throw StateError(marker);
    };
    await app.start();
    expect(app.phase, isA<FirstStart>());
    // Nobody is asked, but it is not lost either.
    final kept = File('${app.root.path}/running').readAsStringSync();
    expect(kept, contains('StateError'));
    expect(kept, isNot(contains(marker)));
  });

  testWidgets('a phone that holds the app still during the test is not taken '
      'for a fault', (tester) async {
    final app = await AppTester.create(tester);
    final answer = Completer<void>();
    final tried = <DevicePart>[];
    app.tryPart = (part) {
      tried.add(part);
      return part == DevicePart.memory ? answer.future : Future.value();
    };
    await app.start(waits: false);
    await app.until(() => tried.isNotEmpty);
    // The first time is over at once when it goes on.
    await tester.pump(const Duration(seconds: 11));
    expect(app.phase, isA<Starting>());
    answer.complete();
    await app.until(() => app.phase is FirstStart);
    expect(tried, DevicePart.values);
  });

  testWidgets('a part that never answers keeps nobody waiting', (tester) async {
    final app = await AppTester.create(tester);
    var tries = 0;
    app.tryPart = (_) {
      tries++;
      return Completer<void>().future;
    };
    await app.start(waits: false);
    await app.until(() => tries == 1);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    await app.until(() => app.phase is Unsafe);
  });

  testWidgets('where nothing at all can be written it says so', (tester) async {
    final app = await AppTester.create(tester);
    app.tryPart = (part) async {
      if (part == DevicePart.database) throw const SafetyNotTried();
    };
    final taken = File('${app.root.path}/taken')..createSync();
    app.startRecord = () => StartRecord(Directory('${taken.path}/below'));
    app.vaultError = const FileSystemException('no room');
    await app.start();
    expect(find.textContaining('probably full'), findsOneWidget);
    // One that is there opens, although the mark cannot be written.
    app.vaultError = null;
    await tester.pumpWidget(const SizedBox());
    await app.createVault();
    await app.start();
    expect(find.byType(LockScreen), findsOneWidget);
  });

  testWidgets('a vault stays closed where the parts do not work', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.tryPart = (_) async => throw StateError('');
    await app.start();
    expect(app.phase, isA<Unsafe>());
    expect(find.byType(LockScreen), findsNothing);
    expect(app.vaultFolder.existsSync(), isTrue);
  });

  testWidgets('a full disk stops the first start, but not the way to what is '
      'there', (tester) async {
    final app = await AppTester.create(tester);
    app.tryPart = (part) async {
      if (part == DevicePart.database) throw const SafetyNotTried();
    };
    await app.start();
    expect(find.textContaining('probably full'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await app.createVault();
    await app.start();
    expect(find.byType(LockScreen), findsOneWidget);
  });

  testWidgets('one end during the test is not told, the second in a row is, '
      'and then nothing is tried by itself', (tester) async {
    final app = await AppTester.create(tester);
    StartRecord(app.root, process: '1').begin(DevicePart.memory);
    await app.start(size: phone);
    expect(app.phase, isA<FirstStart>());
    expect(find.textContaining('unexpectedly'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    for (final process in ['2', '3']) {
      StartRecord(app.root, process: process)
        ..takeLast()
        ..begin(DevicePart.memory);
    }
    final tried = <DevicePart>[];
    app.tryPart = (part) async => tried.add(part);
    await app.start(size: phone);
    expect(find.byType(UnsafeScreen), findsOneWidget);
    expect(tried, isEmpty);
    expect(
      tester.widget<AppDetails>(find.byType(AppDetails)).text,
      contains('while it tried: memory'),
    );
    // After an update the person tries again.
    await app.press('Try again');
    await app.until(() => app.phase is FirstStart);
    expect(tried, DevicePart.values);
  });

  testWidgets('an unexpected end is said once, and can be read, copied and '
      'deleted', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    StartRecord(app.root, process: '1')
      ..opened(null)
      ..note(StateError(marker), StackTrace.current);
    await app.start(size: phone);
    const says = '${Brand.shortName} ended unexpectedly last time';
    final way = find.text(says);
    expect(way, findsOneWidget);
    await app.press(says);
    final report = tester.widget<AppDetails>(find.byType(AppDetails)).text;
    expect(report, contains('Fault: StateError'));
    expect(report, isNot(contains(marker)));

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await app.press('Copy the details');
    expect(copied, report);
    await app.press('Delete');
    expect(way, findsNothing);
    // The mark of this start, and nothing of the last one.
    expect(
      File('${app.root.path}/running').readAsStringSync(),
      isNot(contains('StateError')),
    );
  });

  testWidgets('a fault that nobody catches is kept for the next start without '
      'its text', (tester) async {
    final app = await AppTester.create(tester);
    await app.start();
    onFault!(StateError(marker), StackTrace.current);
    final kept = File('${app.root.path}/running').readAsStringSync();
    expect(kept, contains('StateError'));
    expect(kept, isNot(contains(marker)));
    // At once, whatever closing takes.
    unawaited(app.controller!.end());
    expect(File('${app.root.path}/running').existsSync(), isFalse);
  });
}
