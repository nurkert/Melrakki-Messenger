// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Unsubscribing from a newsletter: the menu, the one question and the toast.

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/mail/mail_unsubscribe.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

const _talk = 'mail:one:1';
final _page = Uri.https('news.lantern.example', '/leave', {'id': '7'});
final _click = UnsubscribeByClick(_page);
final _onPage = UnsubscribeOnPage(_page);
const _mail = UnsubscribeByMail(
  'leave@lists.lantern.example',
  subject: 'out 7',
);

FakeMailDesk _desk({
  List<UnsubscribeWay> ways = const [],
  UnsubscribeDoubt? doubt,
  DateTime? ended,
  String name = 'Lantern Shop',
}) => FakeMailDesk(
  talks: [
    FakeMailTalk(
      _talk,
      'news@lantern.example',
      name: name,
      mails: [
        for (var i = 1; i < 3; i++)
          FakeMailItem(
            'Ten lanterns $i',
            subject: 'Light',
            time: DateTime.now().subtract(Duration(minutes: i)),
            ways: ways,
            doubt: doubt,
            ended: ended,
          ),
      ],
    ),
  ],
);

Future<AppTester> _start(
  WidgetTester tester,
  FakeMailDesk desk, {
  Size size = desktop,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) async {
  final app = await AppTester.create(tester);
  app.mail = desk;
  await app.createVault();
  await app.start(
    size: size,
    textScale: textScale,
    brightness: brightness,
    locale: locale,
  );
  await app.unlock();
  await app.settle();
  return app;
}

Future<void> _menu(AppTester app, WidgetTester tester) async {
  await tester.tap(find.byType(MailTile), buttons: kSecondaryButton);
  await app.settle();
}

Future<void> _press(AppTester app, WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await app.settle();
}

Future<void> _ask(AppTester app, WidgetTester tester) async {
  await _menu(app, tester);
  await _press(app, tester, 'Unsubscribe');
}

Finder _said(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets('one press asks, one more is all', (tester) async {
    final desk = _desk(ways: [_click, _onPage]);
    final app = await _start(tester, desk);
    await _menu(app, tester);
    // Nobody is asked before the press.
    expect(desk.said, isNot(contains('look')));
    await _press(app, tester, 'Unsubscribe');
    expect(find.text('Unsubscribe from Lantern Shop?'), findsOneWidget);
    expect(_said('One request asks news.lantern.example'), findsOneWidget);
    expect(desk.said, isNot(contains('unsubscribe at news.lantern.example')));
    await _press(app, tester, 'Unsubscribe');
    expect(desk.said, contains('unsubscribe at news.lantern.example'));
    expect(find.byType(UnsubscribeDialog), findsNothing);
    expect(find.text('Unsubscribed from Lantern Shop'), findsOneWidget);

    await _press(app, tester, 'Move all to the trash');
    expect(desk.said, contains('trash 2'));
    expect(find.byType(MailTile), findsNothing);
    await _press(app, tester, 'Undo');
    expect(find.byType(MailTile), findsOneWidget);
    await _menu(app, tester);
    expect(find.text('Unsubscribe'), findsNothing);
    expect(find.textContaining('Unsubscribed on '), findsOneWidget);
  });

  for (final (failure, words) in [
    (MailFailure.refused, 'did not say yes'),
    (MailFailure.noConnection, 'did not answer'),
  ]) {
    testWidgets('a server that $words leads to the page', (tester) async {
      final desk = _desk(ways: [_click, _onPage])..unsubscribeFailure = failure;
      final app = await _start(tester, desk);
      await _ask(app, tester);
      await _press(app, tester, 'Unsubscribe');
      expect(_said(words), findsOneWidget);
      expect(_said('only on its own page'), findsOneWidget);
      expect(find.text('$_page'), findsOneWidget);
      expect(app.opened, isEmpty);
      await _press(app, tester, 'Open');
      expect(app.opened, [_page]);
      // Nobody knows what became of it there.
      expect(desk.stored.single.mails.first.ended, isNull);
    });
  }

  testWidgets('a mail says to whom, and can be taken back', (tester) async {
    final desk = _desk(
      ways: [
        const UnsubscribeByMail(
          'leave@lists.lantern.example',
          subject: 'out 7',
          text: 'I want to go',
        ),
        _onPage,
      ],
    );
    final app = await _start(tester, desk);
    await _ask(app, tester);
    expect(
      _said(
        'A mail from \u2068$ownMail\u2069 asks '
        '\u2068leave@lists.lantern.example\u2069',
      ),
      findsOneWidget,
    );
    expect(_said('I want to go'), findsOneWidget);
    await _press(app, tester, 'Unsubscribe');
    expect(desk.said, contains('unsubscribe by leave@lists.lantern.example'));
    expect(_said('goes out in a moment'), findsOneWidget);
    await _press(app, tester, 'Take back');
    expect(desk.said, contains('taken back'));
    await _menu(app, tester);
    expect(find.text('Unsubscribe'), findsOneWidget);
  });

  testWidgets('a mail that fails says why and stays', (tester) async {
    final desk = _desk(ways: [_mail])
      ..unsubscribeFailure = MailFailure.unexpected;
    final app = await _start(tester, desk);
    await _ask(app, tester);
    await _press(app, tester, 'Unsubscribe');
    expect(find.byType(UnsubscribeDialog), findsOneWidget);
    expect(find.byType(AppNotice), findsOneWidget);
    desk.unsubscribeFailure = null;
    await _press(app, tester, 'Unsubscribe');
    expect(find.byType(UnsubscribeDialog), findsNothing);
  });

  for (final (doubt, words) in [
    (UnsubscribeDoubt.spam, 'spam folder'),
    (UnsubscribeDoubt.falseSender, 'is false'),
    (UnsubscribeDoubt.notConfirmed, 'Nobody can confirm'),
    (UnsubscribeDoubt.notNow, 'right now'),
  ]) {
    testWidgets('strangers hear nothing: $words', (tester) async {
      final desk = _desk(doubt: doubt);
      final app = await _start(tester, desk);
      await _ask(app, tester);
      expect(_said(words), findsOneWidget);
      expect(_said('your address is real'), findsOneWidget);
      expect(find.text('Unsubscribe'), findsNothing);
      await _press(app, tester, 'Close');
      expect(find.byType(UnsubscribeDialog), findsNothing);
      expect(desk.said.where((one) => one.startsWith('unsub')), isEmpty);
    });
  }

  testWidgets('a look that fails can be tried again', (tester) async {
    final desk = _desk(ways: [_click])..lookFailure = MailFailure.noConnection;
    final app = await _start(tester, desk);
    await _ask(app, tester);
    expect(find.byType(AppNotice), findsOneWidget);
    desk.lookFailure = null;
    await _press(app, tester, 'Try again');
    expect(_said('One request asks'), findsOneWidget);
  });

  testWidgets('who is off the list can ask once more', (tester) async {
    final desk = _desk(ways: [_click], ended: DateTime(2026, 12, 3));
    final app = await _start(tester, desk);
    await _menu(app, tester);
    await _press(app, tester, 'Unsubscribed on Dec 3, 2026');
    expect(_said('You unsubscribed on Dec 3, 2026'), findsOneWidget);
    expect(desk.said, isNot(contains('look')));
    await _press(app, tester, 'Unsubscribe again');
    expect(_said('One request asks'), findsOneWidget);
  });

  testWidgets('a mail has it too', (tester) async {
    final desk = _desk(ways: [_click]);
    final app = await _start(tester, desk);
    (app.phase as Unlocked).content.read(openChatProvider.notifier).open(_talk);
    await app.settle();
    await app.until(() => _said('Ten lanterns 2').evaluate().isNotEmpty);
    await tester.tap(_said('Ten lanterns 2').last, buttons: kSecondaryButton);
    await app.settle();
    await _press(app, tester, 'Unsubscribe');
    expect(find.byType(UnsubscribeDialog), findsOneWidget);
    await _press(app, tester, 'Cancel');
    await app.run(AppAction.unsubscribe);
    await app.settle();
    expect(find.byType(UnsubscribeDialog), findsOneWidget);
  });

  testWidgets('without a way there is no entry', (tester) async {
    final plain = await _start(tester, _desk());
    await _menu(plain, tester);
    expect(find.text('Archive'), findsOneWidget);
    expect(find.text('Unsubscribe'), findsNothing);
  });

  for (final (size, scale, locale, brightness) in [
    (const Size(360, 740), 2.0, 'de', Brightness.dark),
    (phone, 1.0, 'en', Brightness.light),
    (desktop, 1.3, 'de', Brightness.light),
  ]) {
    testWidgets('fits at ${size.width.round()}, $scale, $locale', (
      tester,
    ) async {
      final app = await _start(
        tester,
        _desk(
          ways: [_click, _mail, _onPage],
          name: 'The very long name of a shop that sells lanterns and candles',
        )..unsubscribeFailure = MailFailure.refused,
        size: size,
        textScale: scale,
        locale: Locale(locale),
        brightness: brightness,
      );
      (app.phase as Unlocked).content
          .read(openChatProvider.notifier)
          .open(_talk);
      await app.settle();
      await app.run(AppAction.unsubscribe);
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.picture('unsubscribe-${size.width.round()}-$locale');
      final button = find.text(locale == 'de' ? 'Abbestellen' : 'Unsubscribe');
      await tester.ensureVisible(button.last);
      await tester.tap(button.last);
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.picture('unsubscribe-${size.width.round()}-$locale-next');
    });
  }
}
