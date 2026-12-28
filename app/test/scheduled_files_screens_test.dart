// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Files for later, and the questions before what waits is given up, in the looks
// of screens_test.dart, which also says how to see the pictures.
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/scheduled/schedule_dialog.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/workplace/leave_device.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks, sampleAccount;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in [
    ...looks,
    (
      name: 'phone-huge',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.dark,
    ),
  ]) {
    _screens(look);
  }
}

void _screens(Look look) {
  final isPhone = look.name.startsWith('phone');
  final platform = TargetPlatformVariant.only(
    isPhone ? TargetPlatform.iOS : TargetPlatform.macOS,
  );
  final texts = lookupAppLocalizations(look.locale);
  testWidgets('files for later, ${look.name}', variant: platform, (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final now = DateTime(2027, 1, 6, 14, 31);
    app.clock = () => now;
    final account = app.account = sampleAccount();
    final chat = account.chats.first;
    final later = account.scheduled
      ..limits = FakeScheduled.usual
      ..now = (() => now)
      ..apart = const Duration(seconds: 20);
    await app.start(
      size: look.size,
      textScale: look.scale,
      locale: look.locale,
      brightness: look.brightness,
    );
    await app.unlock();
    await app.tap(find.byType(AppConversationTile).first);
    final content = (app.phase as Unlocked).content;

    // With [isCut] a row can be scrolled out of sight in part.
    Future<void> picture(String name, {bool isCut = false}) async {
      expect(tester.takeException(), isNull, reason: name);
      await app.picture('later-$name-${look.name}', isCut: isCut);
    }

    Future<void> dialog(Widget dialog) async {
      unawaited(
        showAppDialog<void>(
          tester.element(find.byType(AppTimelineView)),
          closeLabel: 'close',
          builder: (_) => dialog,
        ),
      );
      await app.settle();
    }

    Future<void> close() async {
      while (find.byType(AppDialog).evaluate().isNotEmpty) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
    }

    content
        .read(waitingFilesProvider)
        .put(
          content.read(userIdProvider)!,
          chat.id,
          PickedFiles([
            for (var i = 0; i < 6; i++)
              ChosenFile.ofBytes('Plan $i.pdf', Uint8List(140000 + i)),
          ]),
        );
    await app.settle();
    expect(find.byType(SendDialog), findsOneWidget);
    await picture('1-files');
    final sendLater = find.descendant(
      of: find.byType(SendDialog),
      matching: find.byWidgetPredicate(
        (w) =>
            w is AppButton && w.icon is AppIcon && w.label.contains('ater') ||
            w is AppButton && w.label == 'Später senden',
      ),
    );
    expect(tester.getSize(sendLater).height, greaterThanOrEqualTo(36));
    await app.tap(sendLater);
    expect(find.byType(ScheduleDialog), findsOneWidget);
    await app.tap(
      find
          .descendant(
            of: find.byType(AppChoices<DateTime>),
            matching: find.byType(AppPressable),
          )
          .at(1),
    );
    await picture('2-when', isCut: true);
    await close();

    ScheduledMessage waiting(int i, ScheduleState state) => scheduled(
      chat.id,
      '$i',
      now.add(Duration(hours: 20 + i)),
      state: state,
      content: AttachmentContent(
        kind: AttachmentKind.file,
        name: 'Plan $i.pdf',
        caption: 'For the weekend',
        size: 140000,
      ),
      problem: state == ScheduleState.notSent
          ? const AccountException.refused(RefusalReason.tooLong)
          : null,
    );
    later.all = [
      waiting(0, ScheduleState.waitingForServer),
      waiting(1, ScheduleState.scheduled),
      waiting(2, ScheduleState.scheduled),
      waiting(3, ScheduleState.notSent),
    ];
    await app.settle();
    await picture('3-line');
    for (final (i, name) in [(3, '4-too-large'), (0, '5-on-its-way')]) {
      await dialog(ScheduledDialog(chatId: chat.id));
      await app.tap(find.textContaining('Plan $i.pdf').first);
      await picture(name);
      await close();
    }
    // Alone, as the list builds only what is in sight.
    final all = later.all;
    later.all = [waiting(1, ScheduleState.scheduled)];
    await dialog(ScheduledDialog(chatId: chat.id));
    await app.tap(find.textContaining('Plan 1.pdf').first);
    await tester.pump(const Duration(seconds: 1));
    await app.tap(
      find.byWidgetPredicate((w) => w is AppRow && w.icon == AppIcons.close),
    );
    await picture('6-cancel');
    await close();
    // With everything that these questions can have to say.
    later.all = [
      ...all,
      waiting(4, ScheduleState.cancelling),
      waiting(5, ScheduleState.replacing),
    ];
    await tester.enterText(
      find.descendant(
        of: find.byType(AppComposer),
        matching: find.byType(EditableText),
      ),
      'Not sent',
    );
    await app.settle();

    for (final direction in TextDirection.values) {
      final way = direction == TextDirection.rtl ? '-mirrored' : '';
      Future<void> ask(Widget question) =>
          dialog(Directionality(textDirection: direction, child: question));
      await ask(ChatDialog(chatId: chat.id, asksToLeave: true));
      await picture('7-leave$way');
      await close();

      await ask(const AccountDialog());
      await app.tap(
        find
            .descendant(
              of: find.byType(AccountDialog),
              matching: find.byType(AppButton),
            )
            .last,
      );
      // It stands before everything else: with large words the rest is out of
      // sight, and the button can be pressed all the same.
      expect(
        tester.getTopLeft(find.byType(AppChoices<bool>)).dy,
        lessThan(tester.getTopLeft(find.text(texts.signOutText)).dy),
      );
      await picture('8-sign-out$way', isCut: true);
      await close();
      await ask(const LeaveDeviceDialog());
      await picture('9-erase$way', isCut: true);
      await close();
    }
  });
}
