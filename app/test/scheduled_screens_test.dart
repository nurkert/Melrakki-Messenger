// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What stands above the chats when a scheduled message did not go out, in the
// looks of screens_test.dart, which also says how to see the pictures.
import 'package:app/src/scheduled/scheduled_note.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks, sampleAccount;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in looks) {
    _pictures(look);
  }

  testWidgets('the line is read and pressed by keys and a screen reader', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final app = await AppTester.create(tester);
    await app.createVault();
    final account = app.account = sampleAccount();
    await app.start();
    await app.unlock();
    expect(find.byType(AppNoticeLine), findsNothing);
    account.scheduled.all = [
      scheduled(
        account.chats.last.id,
        'x',
        DateTime.now(),
        state: ScheduleState.notSent,
      ),
    ];
    await app.settle();
    final line = find.bySemanticsLabel('A scheduled message did not go out');
    expect(line, findsOneWidget);
    final data = tester.getSemantics(line).getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(
      tester.getSize(find.byType(ScheduledNote)).height,
      greaterThanOrEqualTo(28),
    );
    handle.dispose();
  });
}

void _pictures(Look look) {
  final platform = TargetPlatformVariant.only(
    look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );

  testWidgets('scheduled, ${look.name}', variant: platform, (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final account = app.account = sampleAccount();
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    void fail(int count, ScheduleState state) => account.scheduled.all = [
      for (var i = 0; i < count; i++)
        scheduled(
          account.chats.first.id,
          '$i',
          DateTime.now(),
          state: state,
          isTold: true,
        ),
    ];
    fail(1, ScheduleState.notSent);
    await app.settle();
    await app.picture('scheduled-failed-${look.name}');
    fail(12, ScheduleState.missed);
    await app.settle();
    await app.picture('scheduled-many-${look.name}');
    fail(1, ScheduleState.sentEarly);
    await app.settle();
    await app.picture('scheduled-early-${look.name}');
    expect(tester.takeException(), isNull);
  });
}
