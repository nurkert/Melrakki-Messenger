// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What stands above the chats when a scheduled message did not go out, in the
// looks of screens_test.dart, which also says how to see the pictures.
import 'package:app/src/scheduled/scheduled_note.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks, sampleAccount;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in looks) {
    _pictures(look);
  }

  testWidgets('the note is there only with a reason, and mirrored', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final account = app.account = sampleAccount();
    await app.start(size: const Size(360, 640), textScale: 2);
    await app.unlock();
    expect(find.byType(AppNotice), findsNothing);
    account.scheduled.all = [
      scheduled(
        account.chats.last.id,
        'x',
        DateTime.now(),
        state: ScheduleState.notSent,
        isTold: true,
      ),
    ];
    await app.settle();
    expect(tester.takeException(), isNull);
    final button = find.widgetWithText(AppButton, 'Go to the chat');
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    await app.picture('scheduled-failed-phone-huge');
    await app.showMirrored(
      UncontrolledProviderScope(
        container: (app.phase as Unlocked).content,
        child: const Align(
          alignment: Alignment.topCenter,
          child: ScheduledNote(),
        ),
      ),
    );
    await app.picture('scheduled-failed-phone-mirrored');
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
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
