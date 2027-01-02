// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Files of a mail that are more than a file: another mail, an invitation, and
// what Outlook has packed.
import 'dart:convert';

import 'package:app/src/mail/mail_attached.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_reading.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

/// A mail with [parts] as files, each with its own headers.
List<int> _mail(String subject, String text, [List<String> parts = const []]) =>
    utf8.encode(
      'From: Lea <lea@example.net>\r\nTo: Anna <$ownMail>\r\n'
      'Subject: $subject\r\nDate: Tue, 01 Dec 2026 12:00:00 +0000\r\n'
      'MIME-Version: 1.0\r\n'
      'Content-Type: multipart/mixed; boundary="$subject"\r\n\r\n'
      '--$subject\r\nContent-Type: text/plain\r\n\r\n$text\r\n'
      '${[for (final part in parts) '--$subject\r\n$part\r\n'].join()}'
      '--$subject--\r\n',
    );

String _within(List<int> mail) =>
    'Content-Type: message/rfc822\r\nContent-Disposition: attachment\r\n\r\n'
    '${utf8.decode(mail)}';

Future<AppTester> _open(
  WidgetTester tester,
  List<int> raw, {
  double textScale = 1,
  Size size = desktop,
}) async {
  final app = await AppTester.create(tester);
  app.mail = FakeMailDesk(
    talks: [
      FakeMailTalk(
        'mail:one:1',
        'lea@example.net',
        name: 'Lea',
        mails: [
          FakeMailItem(
            'Look at this',
            raw: utf8.encode(utf8.decode(raw)),
            time: DateTime.now().subtract(const Duration(minutes: 3)),
          ),
          FakeMailItem(
            'Yes',
            time: DateTime.now().subtract(const Duration(minutes: 9)),
            isOwn: true,
          ),
        ],
      ),
    ],
  );
  await app.createVault();
  await app.start(size: size, textScale: textScale);
  await app.unlock();
  await app.settle();
  await app.tap(find.byType(MailTile));
  await app.until(() => find.byType(MailFileRow).evaluate().isNotEmpty);
  await app.settle();
  return app;
}

void main() {
  setUpAll(loadPictureFont);

  testWidgets('a mail in a mail opens, and one in that as well', (
    tester,
  ) async {
    final inner = _mail('Inner', 'The innermost words');
    final middle = _mail('Middle', 'Words between', [_within(inner)]);
    final app = await _open(
      tester,
      _mail('Outer', 'Look at this', [_within(middle)]),
    );
    Future<void> press() async {
      await app.tap(find.byType(MailFileRow).last);
      await app.settle();
    }

    await press();
    await app.until(() => find.byType(MailReading).evaluate().length == 1);
    await app.settle();
    expect(find.text('Middle'), findsOneWidget);
    expect(
      find.textContaining('Nobody has checked who wrote it'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').contains('lea@example.net'),
      ),
      findsWidgets,
    );
    await app.picture('attached');
    await press();
    await app.until(() => find.byType(MailReading).evaluate().length == 2);
    await app.settle();
    expect(find.byType(AttachedMail), findsNWidgets(2));
    expect(find.text('Inner'), findsOneWidget);
    expect(find.textContaining('The innermost words'), findsWidgets);
  });

  for (final (scale, size) in [(1.0, desktop), (2.0, const Size(360, 740))]) {
    testWidgets('an invitation and what Outlook packed are named, at $scale', (
      tester,
    ) async {
      final app = await _open(
        tester,
        _mail('Plan', 'Look at this', [
          'Content-Type: application/ms-tnef; name="winmail.dat"\r\n'
              'Content-Disposition: attachment; filename="winmail.dat"\r\n\r\nx',
          'Content-Type: text/calendar; method=REQUEST\r\n'
              'Content-Disposition: attachment\r\n\r\nBEGIN:VCALENDAR',
        ]),
        textScale: scale,
        size: size,
      );
      AppFileRow row(int i) =>
          tester.widgetList<AppFileRow>(find.byType(AppFileRow)).elementAt(i);
      expect(row(0).name, 'winmail.dat');
      expect(row(0).text, startsWith('Packed by Outlook'));
      expect(row(0).warning, contains('only Outlook can unpack them'));
      expect(row(1).name, 'Invitation');
      await app.picture('files-$scale');
      expect(tester.takeException(), isNull);
    });
  }
}
