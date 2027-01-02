// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether the real keyboard of a phone stays where it is while somebody chooses
// another way to a person. In a simulator, without opening its window:
//   id=$(sh tool/new_simulator.sh ways) && cd app &&
//   flutter test integration_test/ways_keyboard_test.dart -d $id
//   xcrun simctl delete $id
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/file_drops.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/fake_account.dart';
import '../test/support/fake_mail.dart';
import '../test/support/fake_system_files.dart';
import '../test/support/person_mail.dart'
    show at, lenaHere, lenaMail, lenaTalk, lenaThere, lenaWrote, throughSignal;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the keyboard never moves when the way changes', (tester) async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final account = FakeAccount(
      chats: [
        chat('matrix', name: 'Lena', people: ['Lena'], contactId: lenaHere),
        chat(
          'signal',
          name: 'Lena',
          people: ['Lena'],
          contactId: lenaThere,
          bridge: throughSignal(),
        ),
      ],
      messages: {
        'matrix': [message('Hello', sender: lenaHere, time: at(1))],
        'signal': [message('Hello there', sender: lenaThere, time: at(2))],
      },
    );
    await account.joins.join([lenaHere, lenaThere, mailContact(lenaMail)]);
    final desk = FakeMailDesk(
      talks: [
        FakeMailTalk(lenaTalk, lenaMail, name: 'Lena', mails: [lenaWrote(3)]),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        accountProvider.overrideWithValue(account),
        mailDeskProvider.overrideWithValue(desk),
        localStoreProvider.overrideWithValue(await LocalStore.open(database)),
        clockProvider.overrideWithValue(DateTime.now),
        deviceProfileProvider.overrideWithValue(const PersonalProfile()),
        waitingFilesProvider.overrideWithValue(WaitingFiles()),
        playerProvider.overrideWithValue(AppPlayer()),
        systemFilesProvider.overrideWithValue(FakeSystemFiles()),
        fileDropsProvider.overrideWithValue(FileDrops.silent()),
      ],
    );
    container.read(openChatProvider.notifier).open('matrix');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: WidgetsApp(
          color: AppColors.light.accent,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, _) => AppTheme(
            child: Builder(
              builder: (context) => ColoredBox(
                color: AppTheme.of(context).colors.window,
                child: Overlay.wrap(
                  child: ActionScope(
                    registry: ActionRegistry(),
                    keymap: Keymap.defaults,
                    child: Consumer(
                      builder: (_, ref, _) => ConversationPage(
                        chatId: ref.watch(openChatProvider)!,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final field = find.descendant(
      of: find.byType(AppComposer),
      matching: find.byType(EditableText),
    );
    double keys() =>
        tester.view.viewInsets.bottom / tester.view.devicePixelRatio;
    Future<void> comes(bool Function() isThere, String what) async {
      final until = DateTime.now().add(const Duration(seconds: 60));
      while (!isThere()) {
        if (DateTime.now().isAfter(until)) fail('$what did not come');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    /// The heights of the keyboard in every frame of the next seconds.
    Future<List<double>> heights() async {
      final found = <double>[];
      final clock = Stopwatch()..start();
      while (clock.elapsedMilliseconds < 2500) {
        SchedulerBinding.instance.scheduleFrame();
        await SchedulerBinding.instance.endOfFrame;
        found.add(keys());
      }
      return found;
    }

    await comes(() => field.evaluate().isNotEmpty, 'the field');
    await tester.tap(field);
    await comes(() => keys() > 100, 'the keyboard');
    var high = keys();
    // It rises for a moment.
    await comes(() {
      final now = keys(), isStill = now == high;
      high = now;
      return isStill;
    }, 'rest');
    await Future<void>.delayed(const Duration(seconds: 1));
    high = keys();
    String words() => tester.widget<EditableText>(field).controller.text;
    final typed = {
      'matrix': 'for Matrix',
      'signal': 'for Signal',
      lenaTalk: 'by mail',
    };
    final written = <String>{};
    for (final way in [
      'signal',
      lenaTalk,
      'matrix',
      lenaTalk,
      'signal',
      'matrix',
    ]) {
      tester
          .state<EditableTextState>(field)
          .userUpdateTextEditingValue(
            TextEditingValue(
              text:
                  typed[container.read(mailWayProvider) ??
                      container.read(openChatProvider)]!,
            ),
            SelectionChangedCause.keyboard,
          );
      written.add(
        container.read(mailWayProvider) ?? container.read(openChatProvider)!,
      );
      final lines = tester
          .widget<AppTimelineView>(find.byType(AppTimelineView))
          .lanes!;
      final index = ['matrix', 'signal', lenaTalk].indexOf(way);
      lines.spoken[index].onPressed();
      final seen = await heights();
      // ignore: avoid_print
      print(
        'WAYS to $way: ${seen.length} frames, keyboard $high, lowest ${seen.reduce((a, b) => a < b ? a : b)}',
      );
      expect(seen.toSet(), {high}, reason: 'to $way');
      expect(
        words(),
        written.contains(way) ? typed[way] : '',
        reason: 'to $way',
      );
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
