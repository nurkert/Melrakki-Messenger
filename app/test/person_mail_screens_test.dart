// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The conversation with a person who writes messages and mails, in the sizes,
// looks and directions of the app.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

const _small = Size(360, 740);

/// A few days with Lena, as they could have been.
List<FakeMailItem> _mails() {
  final offer = lenaWrote(
    35,
    text:
        'Hi Anna,\n\nthe offer for the hut is attached. They keep it for us '
        'until Friday, two nights with breakfast.\n\nLena',
  );
  return [
    lenaWrote(
      62,
      subject: 'Train tickets',
      text: 'Hi Anna,\n\nboth tickets are here. Seats by the window.\n\nLena',
      isUnread: true,
    ),
    lenaWrote(
      41,
      subject: 'Re: The hut',
      text: 'Looks good, I take it. Shall I book the train?',
      isOwn: true,
      answers: offer,
    ),
    offer,
  ];
}

Future<AppTester> _open(
  WidgetTester tester, {
  Size size = phone,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  bool hasTabs = false,
}) async {
  Message say(String text, int minute, {bool isMine = false}) => message(
    text,
    sender: isMine ? anna : lenaThere,
    time: at(minute),
    delivery: isMine ? Delivery.sent : null,
  );
  final app = await openPerson(
    tester,
    size: size,
    textScale: textScale,
    brightness: brightness,
    locale: locale,
    hasTabs: hasTabs,
    mails: _mails(),
    messages: [
      say('I send you the tickets in a moment', 60),
      say('The snow is supposed to hold until Sunday', 52, isMine: true),
      say('Yes please!', 44),
      say('Did you see the mail?', 38),
      say('Great, I am looking forward to it', 22, isMine: true),
      say('I ask at the hut today', 20),
      say('Shall we go up on the weekend?', 19),
    ],
  );
  await app.openChat('signal');
  // The mails are read outside of the time of a test.
  await app.until(
    () => find
        .textContaining('Hi Anna', findRichText: true)
        .evaluate()
        .isNotEmpty,
  );
  await app.settle();
  return app;
}

void main() {
  setUpAll(loadPictureFont);

  for (final (name, size, scale, brightness, locale) in const [
    ('phone-light', phone, 1.0, Brightness.light, 'en'),
    ('phone-dark', phone, 1.0, Brightness.dark, 'de'),
    ('small-200-light', _small, 2.0, Brightness.light, 'de'),
    ('small-200-dark', _small, 2.0, Brightness.dark, 'en'),
    ('desktop-light', desktop, 1.0, Brightness.light, 'de'),
    ('desktop-dark', desktop, 1.3, Brightness.dark, 'en'),
  ]) {
    testWidgets(
      'nothing is cut: $name',
      (tester) async {
        final app = await _open(
          tester,
          size: size,
          textScale: scale,
          brightness: brightness,
          locale: Locale(locale),
        );
        expect(tester.takeException(), isNull);
        await app.picture('$name-1', isCut: true);
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 420));
        await app.settle();
        expect(tester.takeException(), isNull);
        await app.picture('$name-2', isCut: true);
        expect(
          find.byType(MessageView).evaluate().length +
              find.byType(MailItemView).evaluate().length,
          greaterThan(1),
        );
        // The field for a mail, empty and with a text, and what is said when it
        // goes back to messages.
        app.content.read(mailWayProvider.notifier).choose(lenaTalk);
        await app.settle();
        await app.picture('$name-mail', isCut: true);
        await tester.enterText(
          find.descendant(
            of: find.byType(AppComposer),
            matching: find.byType(EditableText),
          ),
          'Thank you! Shall I bring the cheese and the potatoes for the evening?',
        );
        await app.settle();
        expect(tester.takeException(), isNull);
        // To whom it goes is whole, however large the letters are and also above a
        // keyboard.
        Future<void> seesAddress() async {
          final head = tester.getRect(find.textContaining('example.net').last);
          final all = tester.getRect(find.byType(AppComposer));
          expect(head.top, greaterThanOrEqualTo(all.top));
          expect(head.bottom, lessThan(all.bottom - 40));
          expect(
            find.textContaining('example.net').hitTestable(),
            findsWidgets,
          );
        }

        await seesAddress();
        await app.picture('$name-mail-text', isCut: true);
        if (isTouchPlatform) {
          await app.keyboard();
          expect(tester.takeException(), isNull);
          await seesAddress();
          await app.picture('$name-mail-keys', isCut: true);
          await app.keyboard(0);
        }
        app.content.read(mailWayProvider.notifier).choose(null);
        await app.settle();
        expect(tester.takeException(), isNull);
        await app.picture('$name-back', isCut: true);
        if (AppSplit.isNarrow(tester.element(find.byType(AppTimelineView)))) {
          await app.openChat('ben');
          await app.backToList();
          await app.picture('$name-list', isCut: true);
        }
      },
      variant: TargetPlatformVariant.only(
        size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }

  testWidgets('from right to left everything has changed sides', (
    tester,
  ) async {
    final app = await _open(tester);
    final screen = UncontrolledProviderScope(
      container: app.content,
      child: ActionScope(
        registry: ActionRegistry(),
        keymap: Keymap.defaults,
        child: const ConversationPage(chatId: 'signal'),
      ),
    );
    await app.showMirrored(screen);
    await app.pictures();
    expect(tester.takeException(), isNull);
    final lines = tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!;
    expect(lines.columns, [0, 1]);
    await app.picture('mirrored', isCut: true);
    app.content.read(mailWayProvider.notifier).choose(lenaTalk);
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.picture('mirrored-mail', isCut: true);
  });
}
