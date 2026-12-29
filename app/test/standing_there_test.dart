// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/home/composer_area.dart';
import 'package:app/src/home/composer_bars.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/shared/failure_text.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Blocking somebody at their service, and letting somebody in there.
void main() {
  final en = AppLocalizationsEn();
  final service = foreignName('Invented');
  const contact = '@invented_1:example.test';

  Future<AppTester> open(WidgetTester tester, StandingThere standing) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat(
          'a',
          name: 'Mara',
          contactId: contact,
          bridge: ChatBridge(
            service: 'invented',
            name: 'Invented',
            bot: const Person('@bot:example.test', 'Bot'),
          ),
          last: message('text'),
        ),
      ],
      messages: {
        'a': [message('text')],
      },
    );
    await app.start(size: desktop);
    await app.unlock();
    await app.tap(find.widgetWithText(AppConversationTile, 'Mara'));
    app.account.timelines['a']!.abilities = ChatAbilities(
      source: AbilitySource.bridge,
      service: 'Invented',
      standing: standing,
    );
    await app.settle();
    return app;
  }

  Future<void> openPerson(AppTester app) async {
    await app.run(AppAction.chatDetails);
    await app.tap(
      find.descendant(
        of: find.byType(ChatDialog),
        matching: find.widgetWithText(AppRow, en.contactMore),
      ),
    );
  }

  Iterable<String> toldThere(AppTester app) =>
      app.account.timelines['a']!.calls.where(
        (call) =>
            call.startsWith('blockThere') || call.startsWith('acceptThere'),
      );

  testWidgets('only here comes first and tells the service nothing', (
    tester,
  ) async {
    final app = await open(
      tester,
      const StandingThere(canBlock: true, canUnblock: true),
    );
    await openPerson(app);
    await app.tap(find.widgetWithText(AppRow, en.ignore));
    final here = find.widgetWithText(AppRow, en.onlyHere);
    final there = find.widgetWithText(AppRow, en.blockThere(service));
    expect(tester.getTopLeft(here).dy, lessThan(tester.getTopLeft(there).dy));
    expect(toldThere(app), isEmpty);
    expect(app.account.calls, isNot(contains('ignore $contact')));
    await app.tap(here);
    expect(app.account.calls, contains('ignore $contact'));
    expect(toldThere(app), isEmpty);
  });

  testWidgets('blocking there is a choice of its own, and can be taken back', (
    tester,
  ) async {
    final app = await open(
      tester,
      const StandingThere(canBlock: true, canUnblock: true),
    );
    await openPerson(app);
    await app.tap(find.widgetWithText(AppRow, en.ignore));
    expect(find.text(en.blockThereText(service)), findsOneWidget);
    await app.tap(find.widgetWithText(AppRow, en.blockThere(service)));
    expect(toldThere(app), ['blockThere true']);
    expect(find.text(en.blockThereDone(service)), findsOneWidget);
    await app.tap(find.widgetWithText(AppRow, en.unblockThere(service)));
    expect(toldThere(app), ['blockThere true', 'blockThere false']);
  });

  testWidgets('what cannot be taken back here says so before', (tester) async {
    final app = await open(tester, const StandingThere(canBlock: true));
    await openPerson(app);
    await app.tap(find.widgetWithText(AppRow, en.ignore));
    expect(find.text(en.blockThereFinal(service)), findsOneWidget);
    await app.tap(find.widgetWithText(AppRow, en.blockThere(service)));
    expect(find.text(en.blockedThere(service)), findsOneWidget);
    expect(find.text(en.unblockThere(service)), findsNothing);
  });

  testWidgets('without a word of the bridge nobody claims that it worked', (
    tester,
  ) async {
    final app = await open(
      tester,
      const StandingThere(canBlock: true, canUnblock: true),
    );
    app.account.timelines['a']!.answersThere = false;
    await openPerson(app);
    await app.tap(find.widgetWithText(AppRow, en.ignore));
    await app.tap(find.widgetWithText(AppRow, en.blockThere(service)));
    expect(find.text(en.thereUnknown(service)), findsOneWidget);
    expect(find.text(en.blockThereDone(service)), findsNothing);
    await tester.pump(const Duration(minutes: 2));
    expect(toldThere(app), ['blockThere true']);
  });

  testWidgets('where the bridge offers nothing, ignoring is only here', (
    tester,
  ) async {
    final app = await open(tester, StandingThere.unsaid);
    await openPerson(app);
    await app.tap(find.widgetWithText(AppRow, en.ignore));
    expect(find.text(en.blockThere(service)), findsNothing);
    expect(app.account.calls, contains('ignore $contact'));
  });

  testWidgets('a request says that an answer accepts it', (tester) async {
    final app = await open(
      tester,
      const StandingThere(isRequest: true, canAccept: true),
    );
    expect(find.text(en.requestThereText(service)), findsOneWidget);
    await app.tap(find.widgetWithText(AppButton, en.requestThereAccept));
    expect(toldThere(app), ['acceptThere']);
    expect(find.text(en.requestThereText(service)), findsNothing);
  });

  testWidgets('that stands before all that the field has to say', (
    tester,
  ) async {
    final app = await open(tester, const StandingThere(isRequest: true));
    // Behind another bar nobody would read it before the first word goes out.
    await app.run(AppAction.reply);
    await app.settle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ComposerArea)),
    );
    container.read(openBarsProvider.notifier).close('a');
    await app.settle();
    expect(find.text(en.requestThereText(service)), findsOneWidget);
  });

  testWidgets('without a way to accept there is no button', (tester) async {
    await open(tester, const StandingThere(isRequest: true));
    expect(find.text(en.requestThereText(service)), findsOneWidget);
    expect(find.widgetWithText(AppButton, en.requestThereAccept), findsNothing);
  });
}
