// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Cards for orders in a conversation by mail: the suggestion, the card, the
// rules, and the way back from each.

import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/lanes/lane_choice.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/mail/order_place.dart';
import 'package:app/src/mail/order_providers.dart';
import 'package:app/src/mail/order_rules_dialog.dart';
import 'package:app/src/search/chat_finder.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/sample_pictures.dart';
import 'support/story.dart';
import 'support/story_mail.dart';

Future<(AppTester, FakeMailDesk)> _open(
  WidgetTester tester, {
  Size size = desktop,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  bool hasRule = true,
  void Function(FakeMailTalk talk)? change,
}) async {
  final story = (await tester.runAsync(
    () => Story.tell(isGerman: locale.languageCode == 'de'),
  ))!;
  final app = await AppTester.create(tester);
  final talk = storyOrders(story);
  change?.call(talk);
  final desk = FakeMailDesk(talks: [talk], now: () => storyNow);
  layOrders(desk, talk, story, hasRule: hasRule);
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
  (app.phase as Unlocked).content
      .read(openChatProvider.notifier)
      .open(ordersTalk);
  await app.settle();
  return (app, desk);
}

Finder _said(String text) => find.textContaining(text, findRichText: true);

String _clean(String text) => text.replaceAll(RegExp('[\u2066-\u2069]'), '');

/// A text without the signs around the words of somebody else.
Finder _words(String text) => find.byWidgetPredicate(
  (w) =>
      w is Text && _clean(w.data ?? w.textSpan!.toPlainText()).contains(text),
);

/// The card of an order. Those that are out of sight are not built.
Finder _card(String number) => find.ancestor(
  of: _words('Order $number'),
  matching: find.byType(AppOrderCard),
);

/// The line of an older mail. Only its words take a press.
Finder _line(String subject) =>
    find.descendant(of: find.byType(AppOrderLine), matching: _words(subject));

Finder _tab(String address) => find.descendant(
  of: find.byType(AppLaneTabs),
  matching: find.byWidgetPredicate(
    (w) => w is AppPressable && (w.label ?? '').contains('$address@'),
  ),
);

Finder _button(String label) =>
    find.byWidgetPredicate((w) => w is AppButton && w.label == label);

void main() {
  setUpAll(loadPictureFont);

  Future<void> press(AppTester app, WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await app.settle();
  }

  Future<void> menu(AppTester app, WidgetTester tester, Finder what) async {
    await tester.tap(what, buttons: kSecondaryButton);
    await app.settle();
  }

  testWidgets('a suggestion, its preview, a yes, and the way back', (
    tester,
  ) async {
    final (app, desk) = await _open(tester, hasRule: false);
    expect(find.byType(AppOrderCard), findsNothing);
    expect(_words('4 mails from orders.lamps.example.net'), findsOneWidget);
    await press(app, tester, _button('See as cards'));
    expect(find.byType(AppOrderSummary), findsNWidgets(2));
    expect(_words('2 orders in 4 mails'), findsOneWidget);
    // Nothing yet.
    expect(desk.said.where((one) => one.contains('rule')), isEmpty);
    await press(app, tester, _button('Make cards'));
    expect(find.byType(OrderRulesDialog), findsNothing);
    expect(find.byType(AppOrderCard), findsNWidgets(2));
    expect(find.byType(AppOrderLine), findsNWidgets(2));
    // The mail that has nothing to do with it is as it was.
    expect(_words('A light for the stairs'), findsOneWidget);
    await press(app, tester, find.text('Undo'));
    expect(find.byType(AppOrderCard), findsNothing);
    expect(find.byType(AppOrderLine), findsNothing);
    expect(_button('See as cards'), findsOneWidget);
  });

  testWidgets('a suggestion is sent away, and can be had back', (tester) async {
    final (app, _) = await _open(tester, hasRule: false);
    await press(app, tester, _button('Not here'));
    expect(_button('See as cards'), findsNothing);
    await press(app, tester, find.text('Undo'));
    expect(_button('See as cards'), findsOneWidget);
  });

  testWidgets('a card says what it knows, and leads to every mail', (
    tester,
  ) async {
    final (app, _) = await _open(tester);
    final card = _card('4711');
    Finder inCard(Finder what) => find.descendant(of: card, matching: what);
    for (final words in [
      'Order 4711',
      'On its way',
      '2 × Storm lantern, red',
      '84.50',
      '3 mails',
    ]) {
      expect(inCard(_words(words)), findsOneWidget, reason: words);
    }
    expect(inCard(_words('Thank you for order 4711')), findsNothing);
    await press(app, tester, inCard(_words('3 mails')));
    // And from which of them each thing is.
    expect(inCard(_words('From here: status')), findsOneWidget);
    expect(inCard(_words('From here: things, price')), findsOneWidget);
    await press(app, tester, inCard(_words('Thank you for order 4711')));
    await app.until(
      () => _said('We are packing it now.').evaluate().isNotEmpty,
    );
  });

  testWidgets(
    'with one address shown, a card stands at its newest mail there',
    (tester) async {
      final (app, _) = await _open(
        tester,
        change: (talk) {
          // What is on its way is said from another address, twice.
          for (final i in [0, 1]) {
            final mail = talk.mails[i];
            talk.mails[i] = FakeMailItem(
              mail.text,
              subject: mail.subject,
              lane: mail.lane,
              from: const MailContact(
                'parcels@orders.lamps.example.net',
                'Lamps',
              ),
              time: mail.time,
            );
          }
          talk.addresses = [
            'post@orders.lamps.example.net',
            'parcels@orders.lamps.example.net',
          ];
        },
      );
      expect(_line('Your bill for 4711'), findsOneWidget);
      expect(_card('4711'), findsOneWidget);
      final content = (app.phase as Unlocked).content;
      content.read(laneTabsProvider.notifier).set(isOn: true);
      await app.settle();
      await press(app, tester, _tab('post'));
      expect(_line('Your bill for 4711'), findsNothing);
      expect(_card('4711'), findsOneWidget);
      expect(_line('Thank you for order 4711'), findsOneWidget);
      await press(app, tester, _tab('parcels'));
      expect(_card('4711'), findsOneWidget);
      expect(find.byType(AppOrderLine), findsNothing);
    },
  );

  testWidgets('an older mail is a line that opens it', (tester) async {
    final (app, _) = await _open(tester);
    await press(app, tester, _line('Your bill for 4711'));
    await app.until(() => _said('It is attached.').evaluate().isNotEmpty);
  });

  testWidgets('a mail that the search goes to is there itself', (tester) async {
    final (app, _) = await _open(tester);
    (app.phase as Unlocked).content
        .read(chatFinderProvider.notifier)
        .open(ordersTalk);
    await app.settle();
    // One is a card, and the other one a line.
    for (final (word, subject) in [
      ('should', 'Your parcel is on its way'),
      ('attached', 'Your bill for 4711'),
    ]) {
      final itself = find.byWidgetPredicate(
        (w) => w is MailItemView && w.mail.subject == subject,
      );
      expect(itself, findsNothing);
      await tester.enterText(
        find.descendant(
          of: find.byType(AppFindBar),
          matching: find.byType(EditableText),
        ),
        word,
      );
      await app.until(() => itself.evaluate().isNotEmpty);
      expect(tester.widget<MailItemView>(itself).isCurrentHit, isTrue);
    }
    // The one before is a card again.
    expect(_card('4711'), findsOneWidget);
  });

  testWidgets('no picture is loaded before a press, and then once', (
    tester,
  ) async {
    final asked = <Uri>[];
    final file = (await tester.runAsync(
      () => paintedPng(StoryScene.hut, 200, 200),
    ))!;
    final (app, desk) = await _open(tester);
    final talk = desk.talks.single;
    final open = await desk.openTalk(talk.id);
    final cards = await desk.orders.cardsIn(talk.id);
    // From right to left as well.
    await app.showMirrored(
      ProviderScope(
        overrides: [
          loadMailPictureProvider.overrideWithValue((address) async {
            asked.add(address);
            return file;
          }),
        ],
        child: Center(
          child: OrderPlace(
            orders: OrdersHere(cards: cards),
            shown: open.mails,
            mail: open.mails.first,
            isFocused: true,
            isWanted: false,
            label: 'Mail',
            ways: const [],
            onMenu: (_) {},
            onOpen: (_) {},
            child: const SizedBox(),
          ),
        ),
      ),
    );
    expect(asked, isEmpty);
    await tester.tap(find.text('Load from the web'));
    final image = find.descendant(
      of: find.byType(AppOrderCard),
      matching: find.byType(RawImage),
    );
    await app.until(() => image.evaluate().isNotEmpty);
    expect(asked, [Uri.https('img.lamps.example.net', '/lantern.jpg')]);
    expect(find.text('Load from the web'), findsNothing);
    await app.picture('card-mirrored');
    await open.close();
  });

  testWidgets('a mail is put to a card and taken out again', (tester) async {
    final (app, desk) = await _open(
      tester,
      change: (talk) => talk.mails[1].mark = SenderMark.notConfirmed,
    );
    final stranger = _words('A light for the stairs');
    await menu(app, tester, stranger);
    await press(app, tester, _words('Put to order 4711'));
    expect(desk.said.last, startsWith('put '));
    // It is still whole at its place, and the card says what it is.
    expect(_words('A light for the stairs'), findsOneWidget);
    final card = _card('4711');
    await press(
      app,
      tester,
      find.descendant(of: card, matching: _words('4 mails')),
    );
    expect(
      find.descendant(of: card, matching: _words('Sender not confirmed')),
      findsOneWidget,
    );
    await press(app, tester, find.text('Undo'));
    expect(_words('4 mails'), findsNothing);
  });

  testWidgets('a card is taken apart from its menu', (tester) async {
    final (app, _) = await _open(tester);
    await menu(app, tester, _line('Your bill for 4711'));
    await press(app, tester, find.text('Take the card apart'));
    expect(_card('4711'), findsNothing);
    expect(find.byType(AppOrderLine), findsNothing);
    await press(app, tester, find.text('Undo'));
    expect(_card('4711'), findsOneWidget);
  });

  testWidgets('a card that was taken apart is one again from the menu of any '
      'of its mails', (tester) async {
    final (app, _) = await _open(tester);
    await menu(app, tester, _line('Your bill for 4711'));
    await press(app, tester, find.text('Take the card apart'));
    // The word with the way back has gone.
    await tester.pump(const Duration(seconds: 6));
    await app.settle();
    expect(find.text('Undo'), findsNothing);
    await menu(app, tester, _words('Your bill for 4711'));
    await press(app, tester, _words('Make order 4711 a card again'));
    expect(_card('4711'), findsOneWidget);
    expect(_words('Order 4711 is a card again'), findsOneWidget);
    await press(app, tester, find.text('Undo'));
    expect(_card('4711'), findsNothing);
  });

  testWidgets('the page with the rules takes back "Not here"', (tester) async {
    final (app, desk) = await _open(tester, hasRule: false);
    await press(app, tester, _button('Not here'));
    expect(_said('are about orders.'), findsNothing);
    unawaited(openOrderRules(tester.element(find.byType(AppMailCard).first)));
    await app.settle();
    expect(find.text('No cards are proposed'), findsOneWidget);
    await press(
      app,
      tester,
      find.byWidgetPredicate(
        (w) => w is AppRow && w.text == 'Propose cards again',
      ),
    );
    expect(desk.said.last, 'allowed orders.lamps.example.net');
    expect(find.text('No cards are proposed'), findsNothing);
    await press(app, tester, _button('Undo'));
    expect(find.text('No cards are proposed'), findsOneWidget);
  });

  testWidgets('a rule is changed, switched off and removed', (tester) async {
    final (app, desk) = await _open(tester);
    await menu(app, tester, _line('Your bill for 4711'));
    await press(app, tester, find.text('Rule for these cards'));
    Finder field(String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
      matching: find.byType(EditableText),
    );
    await tester.enterText(
      field('Words before the number, in the subject'),
      'kauf, los',
    );
    await tester.enterText(field('Pattern for the subject'), 'los');
    await tester.pump(AppDurations.slow);
    await app.settle();
    expect(_said('This pattern does not work'), findsOneWidget);
    expect(tester.widget<AppButton>(_button('Save')).onPressed, isNull);
    await tester.enterText(field('Pattern for the subject'), r'los (\d+)');
    await tester.pump(AppDurations.slow);
    await app.settle();
    await press(
      app,
      tester,
      find.byWidgetPredicate(
        (w) => w is AppSwitchRow && w.label == 'Make cards',
      ),
    );
    await press(app, tester, _button('Save'));
    expect(
      desk.said.last,
      'rule orders.lamps.example.net data:true words:kauf+los '
      r'pattern:los (\d+) on:false',
    );
    expect(find.byType(AppOrderCard), findsNothing);
    await press(app, tester, find.text('Undo'));
    expect(find.byType(AppOrderCard), findsNWidgets(2));
  });

  testWidgets('the page with all rules has a way back too', (tester) async {
    final (app, desk) = await _open(tester);
    unawaited(openOrderRules(tester.element(find.byType(AppOrderCard).first)));
    await app.settle();
    await press(
      app,
      tester,
      find.byWidgetPredicate(
        (w) => w is AppRow && w.title.contains('orders.lamps'),
      ),
    );
    await press(app, tester, _button('Remove the rule'));
    expect(desk.orders.stored, isEmpty);
    expect(_said('There is no rule yet.'), findsOneWidget);
    await press(app, tester, _button('Undo'));
    expect(desk.orders.stored, hasLength(1));
  });

  testWidgets('what goes wrong is said, and nothing changes', (tester) async {
    final (app, desk) = await _open(tester, hasRule: false);
    await press(app, tester, _button('See as cards'));
    desk.orders.failure = MailFailure.unexpected;
    await press(app, tester, _button('Make cards'));
    expect(find.byType(OrderRulesDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(OrderRulesDialog),
        matching: find.byWidgetPredicate(
          (w) => w is AppNotice && w.tone == AppNoticeTone.warning,
        ),
      ),
      findsOneWidget,
    );
  });

  for (final (size, scale, locale, brightness) in [
    (phone, 1.0, 'de', Brightness.light),
    (phone, 1.0, 'en', Brightness.dark),
    (const Size(360, 740), 2.0, 'de', Brightness.dark),
    (desktop, 1.0, 'en', Brightness.light),
    (desktop, 1.0, 'de', Brightness.dark),
  ]) {
    final name =
        '${size.width.round()}-${brightness.name}${scale == 1 ? '' : '-large'}';
    testWidgets('all of it at $name', (tester) async {
      final (app, desk) = await _open(
        tester,
        size: size,
        textScale: scale,
        locale: Locale(locale),
        brightness: brightness,
        hasRule: false,
      );
      final isGerman = locale == 'de';
      await app.picture('suggestion-$name');
      await press(
        app,
        tester,
        _button(isGerman ? 'Als Karten ansehen' : 'See as cards'),
      );
      await app.picture('preview-$name');
      expect(tester.takeException(), isNull);
      await press(app, tester, _button(isGerman ? 'Ändern' : 'Change'));
      await app.picture('rule-$name');
      expect(tester.takeException(), isNull);
      await press(
        app,
        tester,
        find
            .byWidgetPredicate(
              (w) =>
                  w is AppIconButton &&
                  w.label == (isGerman ? 'Zurück' : 'Back'),
            )
            .last,
      );
      await press(
        app,
        tester,
        _button(isGerman ? 'Karten anlegen' : 'Make cards'),
      );
      await app.picture('cards-$name');
      final mails = _words('3 Mails').evaluate().isEmpty
          ? _words('3 mails')
          : _words('3 Mails');
      await press(app, tester, mails);
      await app.picture('cards-$name-open');
      expect(tester.takeException(), isNull);
      // What the user does not want has its place beside the rules.
      desk.orders.refused = [
        for (final domain in ['lamps.example.com', 'tents.example.net'])
          OrderSuggestion(
            rule: OrderRule(accountId: 'a', domain: domain),
            mailCount: 3,
            newestMailId: '',
          ),
      ];
      unawaited(
        openOrderRules(tester.element(find.byType(AppOrderCard).first)),
      );
      await app.settle();
      await app.picture('rules-$name');
      expect(tester.takeException(), isNull);
    });
  }
}
