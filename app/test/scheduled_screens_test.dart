// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What stands above the chats when a scheduled message did not go out, in the
// looks of screens_test.dart, which also says how to see the pictures.
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/scheduled/schedule_dialog.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/scheduled/scheduled_note.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks, sampleAccount;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart' show allDone;

void main() {
  setUpAll(loadPictureFont);
  for (final look in looks) {
    _pictures(look);
  }
  for (final look in [
    ...looks,
    // The largest text that a system commonly offers.
    (
      name: 'phone-huge',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.dark,
    ),
  ]) {
    _screens(look);
    _besideLanes(look);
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
    final button = find.widgetWithText(AppButton, 'Show');
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    await app.picture('scheduled-failed-phone-huge');
    // The longest one.
    account.scheduled.all = [
      for (var i = 0; i < 2; i++)
        scheduled(
          account.chats.last.id,
          '$i',
          DateTime.now(),
          state: ScheduleState.gone,
          isTold: true,
        ),
    ];
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.picture('scheduled-gone-phone-huge');
    // Together with the note about the identity.
    account.ownIdentity.status = const IdentityStatus(
      state: IdentityState.confirmed,
      backup: BackupState.missing,
      takesKey: true,
      hasSecrets: true,
    );
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.picture('scheduled-two-phone-huge');
    expect(find.byType(AppNotice), findsOneWidget);
    expect(find.textContaining('messages are gone'), findsOneWidget);
    account.ownIdentity.status = const IdentityStatus(
      state: IdentityState.changed,
    );
    await app.settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AppNotice), findsOneWidget);
    expect(find.textContaining('messages are gone'), findsNothing);
    account.ownIdentity.status = allDone;
    await app.settle();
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

  testWidgets('the dialogs fit mirrored', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.clock = () => _now;
    final account = app.account = sampleAccount();
    account.scheduled
      ..now = (() => _now)
      ..limits = FakeScheduled.usual
      ..all = [
        scheduled('a', 'Happy birthday!', DateTime(2027, 1, 7, 9)),
        scheduled(
          'b',
          'Who takes the big pan?',
          DateTime(2027, 1, 6, 9),
          state: ScheduleState.gone,
        ),
      ];
    await app.start(size: const Size(360, 640), textScale: 1.3);
    await app.unlock();
    // In the text direction of the app, so all of it is seen.
    for (final (name, dialog) in [
      (
        'times',
        ScheduleDialog(
          chatId: 'a',
          to: (_, _) => 'To Ben Brandt',
          onTime: (_) async => null,
        ),
      ),
      ('list', const ScheduledDialog(chatId: 'a')),
    ]) {
      await app.showMirrored(
        UncontrolledProviderScope(
          container: (app.phase as Unlocked).content,
          child: Navigator(
            key: ValueKey(name),
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (context, _, _) => Align(
                child: AppButton(
                  label: 'open',
                  onPressed: () => unawaited(
                    showAppDialog<void>(
                      context,
                      closeLabel: 'close',
                      builder: (_) => dialog,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await app.tap(find.text('open'));
      expect(tester.takeException(), isNull);
      await app.picture('scheduled-$name-phone-mirrored', isCut: true);
      if (name == 'list') {
        await app.tap(find.textContaining('big pan'));
        expect(tester.takeException(), isNull);
        await app.picture('scheduled-page-phone-mirrored', isCut: true);
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('one thing at a time is said, the most important first', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final account = app.account = sampleAccount();
    await app.start();
    await app.unlock();
    final chatId = account.chats.first.id, time = DateTime.now();
    final gone = scheduled(chatId, '1', time, state: ScheduleState.gone);
    final plain = scheduled(chatId, '2', time, isStillPlain: true);
    final failed = scheduled(chatId, '3', time, state: ScheduleState.notSent);
    for (final (messages, said) in [
      ([gone, plain, failed], _failed),
      ([gone, plain], _plain),
      ([gone], _gone),
      ([scheduled(chatId, '4', time)], null),
    ]) {
      account.scheduled.all = messages;
      await app.settle();
      for (final text in [_failed, _plain, _gone]) {
        expect(find.text(text), text == said ? findsOneWidget : findsNothing);
      }
    }
  });
}

const _failed = 'A scheduled message did not go out';
const _plain =
    'A scheduled message waits unencrypted. The chat is encrypted by now';
const _gone = 'A scheduled message is gone. Cancelled on another device?';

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
    fail(1, ScheduleState.gone);
    await app.settle();
    await app.picture('scheduled-gone-${look.name}');
    expect(tester.takeException(), isNull);
  });
}

/// A Wednesday.
final _now = DateTime(2027, 1, 6, 14, 31);

void _screens(Look look) {
  final texts = lookupAppLocalizations(look.locale);
  final isGerman = look.locale.languageCode == 'de';
  String t(String en, String de) => isGerman ? de : en;

  testWidgets(
    'scheduling, ${look.name}',
    variant: TargetPlatformVariant.only(
      look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    ),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      final account = app.account = sampleAccount();
      app.clock = () => _now;
      final later = account.scheduled
        ..now = (() => _now)
        ..limits = FakeScheduled.usual;
      // The region decides with which day the week begins.
      tester.platformDispatcher.localesTestValue = [
        isGerman ? const Locale('de', 'DE') : const Locale('en', 'US'),
      ];
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      var count = 0;
      Future<void> picture(String name, {bool isCut = false}) async {
        expect(tester.takeException(), isNull, reason: name);
        await app.picture(
          'plan-${'${++count}'.padLeft(2, '0')}-$name-${look.name}',
          isCut: isCut,
        );
      }

      Finder button(String label) => find.widgetWithText(AppButton, label);
      Future<void> close() async {
        await app.tap(find.bySemanticsLabel(texts.close).last);
      }

      /// The list builds only the rows in sight.
      Future<void> openRow(String words) async {
        final list = find.descendant(
          of: find.byType(ScheduledDialog),
          matching: find.byType(ListView),
        );
        final row = find.descendant(
          of: list,
          matching: find.textContaining(words),
        );
        for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
          await tester.drag(list, Offset(0, i < 10 ? -120 : 120));
          await app.settle();
        }
        await tester.ensureVisible(row);
        await app.settle();
        await app.tap(row);
      }

      await app.tap(find.text('Ben Brandt'));
      final words = t(
        'Happy birthday! I will call you in the evening, once you are home.',
        'Alles Gute zum Geburtstag! Ich rufe dich abends an, wenn du zu '
            'Hause bist.',
      );
      await tester.enterText(find.byType(EditableText).last, words);
      await app.settle();
      await tester.tap(
        find.bySemanticsLabel(texts.send),
        buttons: kSecondaryButton,
      );
      await app.settle();
      await picture('menu');
      await app.tap(find.text(texts.actionScheduleMessage));
      await picture('times');
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await picture('chosen', isCut: true);
      await app.tap(find.text(texts.scheduleAbout));
      await picture('about');
      await app.tap(find.bySemanticsLabel(texts.back).last);
      await app.tap(find.text(texts.scheduleOther));
      await picture('field', isCut: true);
      await tester.enterText(find.byType(EditableText).last, '7:30');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      await picture('typed', isCut: true);
      await app.tap(find.bySemanticsLabel(texts.back).last);
      await app.tap(
        button(
          texts.scheduleFor(
            '${texts.scheduleTomorrow}, ${t('9:00\u202fAM', '09:00')}',
          ),
        ),
      );
      await picture('toast');
      await app.until(() => find.byType(AppToast).evaluate().isEmpty);
      await picture('strip');

      final tomorrow = DateTime(2027, 1, 7, 9);
      later.all = [
        ...later.all,
        scheduled(
          'b',
          t('Who takes the big pan?', 'Wer nimmt die große Pfanne mit?'),
          DateTime(2027, 1, 11, 9),
          id: 'stale',
          staleRecipients: [
            StaleRecipient(person(mira), StaleReason.joined),
            StaleRecipient(person(ben), StaleReason.newDevice),
          ],
        ),
        scheduled(
          'a',
          t('Is the hut warm by now?', 'Ist die Hütte schon warm?'),
          DateTime(2027, 1, 6, 9),
          id: 'gone',
          state: ScheduleState.gone,
        ),
        scheduled(
          'c',
          t('Thank you for yesterday', 'Danke für gestern'),
          DateTime(2027, 1, 5, 18),
          id: 'unknown',
          state: ScheduleState.notSent,
          problem: const AccountException(AccountFailure.unreachable),
        ),
        scheduled(
          'd',
          '',
          tomorrow.add(const Duration(days: 40)),
          id: 'unread',
          isReadable: false,
          isFromHere: false,
          canChange: false,
        ),
      ];
      await app.settle();
      await picture('trouble');
      await app.tap(find.text(texts.scheduledBarGone(1)).hitTestable().first);
      await picture('list', isCut: true);
      await openRow(t('Thank you for yesterday', 'Danke für gestern'));
      await picture('unknown', isCut: true);
      await app.tap(find.bySemanticsLabel(texts.back).last);
      await openRow(t('Is the hut', 'Ist die Hütte'));
      await picture('gone', isCut: true);
      await app.tap(find.text(texts.scheduledPutAway));
      await picture('away', isCut: true);
      await openRow(t('big pan?', 'Pfanne mit?'));
      await picture('stale', isCut: true);
      await app.tap(find.text(texts.scheduledNewText));
      await picture('words');
      await app.tap(find.bySemanticsLabel(texts.back).last);
      await app.tap(find.text(texts.scheduledNewTime));
      await picture('retime', isCut: true);
      await close();
      await app.tap(find.bySemanticsLabel(texts.back).last);
      await openRow(texts.scheduledUnreadable);
      await app.tap(find.text(texts.scheduledCancel));
      await picture('loss');
      await close();
      later.all = [
        scheduled('a', words, tomorrow, state: ScheduleState.cancelling),
      ];
      await app.until(
        () => find
            .textContaining(texts.scheduledStripCancelling(''))
            .evaluate()
            .isNotEmpty,
      );
      await picture('unsure');
      later.all = const [];
      await app.settle();
    },
  );
}

/// Two threads whose lanes bend into their tabs, with what this puts above them.
void _besideLanes(Look look) {
  final texts = lookupAppLocalizations(look.locale);
  testWidgets(
    'scheduling beside lanes, ${look.name}',
    variant: TargetPlatformVariant.only(
      look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    ),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.clock = () => _now;
      var minutes = 200;
      Message say(String text, {String? thread, String who = mira}) => message(
        text,
        sender: who,
        threadId: thread,
        time: DateTime.now().subtract(Duration(minutes: minutes -= 7)),
      );
      final train = say('Who takes the train?');
      final deposit = say('Deposit for the hut', who: ben);
      final talk = [
        train,
        deposit,
        for (var i = 0; i < 3; i++) ...[
          say('I do', thread: train.id, who: i.isEven ? anna : ben),
          say('Eighty for each', thread: deposit.id),
          say('See you there'),
        ],
      ];
      final account = app.account = FakeAccount(
        chats: [chat('a', name: 'Harz', isDirect: false, last: talk.last)],
      );
      final timeline = account.timelines['a'] = FakeTimeline(
        talk.reversed.toList(),
      );
      timeline.rights = const ChatRights(
        canSend: true,
        canStartThread: true,
        sendsThreads: true,
      );
      final later = account.scheduled
        ..now = (() => _now)
        ..limits = FakeScheduled.usual;
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      await app.tap(find.text('Harz'));
      await tester.enterText(find.byType(EditableText).last, 'Hello');
      await app.settle();
      await tester.tap(
        find.bySemanticsLabel(texts.laneMainSend),
        buttons: kSecondaryButton,
      );
      await app.settle();
      await app.picture('lanes-1-menu-${look.name}');
      await app.tap(find.text(texts.actionScheduleMessage));
      await app.tap(find.text(texts.scheduleTomorrowMorning));
      await app.tap(find.byType(AppButton).last);

      /// Nothing that floats lies on something else that floats.
      void expectApart(String when) {
        expect(tester.takeException(), isNull, reason: when);
        final line = tester.getRect(find.byType(AppNoticeLine));
        final tabs = tester.getRect(find.byType(AppLaneTabs));
        expect(line.bottom, lessThanOrEqualTo(tabs.top + 0.5), reason: when);
        // The lanes bend behind it, and none seems to come out of its side.
        final ground = find
            .descendant(
              of: find.byType(AppNoticeLine),
              matching: find.byType(Container),
            )
            .first;
        expect(
          tester.getSize(ground).width,
          tester.getSize(find.byType(AppComposer)).width,
          reason: when,
        );
        final toast = find.byType(AppToast);
        if (toast.evaluate().isNotEmpty) {
          expect(
            tester.getRect(toast).bottom,
            lessThanOrEqualTo(line.top + 0.5),
            reason: when,
          );
        }
      }

      expectApart('toast');
      await app.picture('lanes-2-toast-${look.name}', isCut: true);
      await app.until(() => find.byType(AppToast).evaluate().isEmpty);
      expectApart('line');
      await app.picture('lanes-3-line-${look.name}', isCut: true);
      later.all = [
        scheduled(
          'a',
          'Hello',
          DateTime(2027, 1, 6, 9),
          state: ScheduleState.notSent,
        ),
      ];
      await app.settle();
      expectApart('warning');
      await app.picture('lanes-4-warning-${look.name}', isCut: true);
    },
  );
}
