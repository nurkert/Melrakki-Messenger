// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The reading view for mails with the words, the links and the pictures of the
// app around it.

import 'package:app_mail/app_mail.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/sample_mail.dart';
import 'support/sample_pictures.dart';

String _english(String en, String _) => en;

void main() {
  for (final (size, scale, locale, brightness) in [
    (phone, 1.0, 'en', Brightness.light),
    (const Size(360, 740), 2.0, 'de', Brightness.dark),
    (desktop, 1.3, 'de', Brightness.light),
  ]) {
    testWidgets('a mail at ${size.width.round()}, $scale, $locale', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      await app.start(
        size: size,
        textScale: scale,
        locale: Locale(locale),
        brightness: brightness,
      );
      await app.unlock();
      await app.settle();
      await showMail(
        tester,
        mailWith(
          hutMail((en, de) => locale == 'de' ? de : en),
          plain: 'Other words',
        ),
      );
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.picture('mail-${size.width.round()}-$locale');
      await tester.tap(
        find.text(locale == 'de' ? 'Versteckter Text?' : 'Hidden text?'),
      );
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.picture('mail-${size.width.round()}-$locale-open');
      // To its end, so that every part was built once.
      for (var i = 0; i < 12; i++) {
        await tester.drag(
          find.byType(CustomScrollView).last,
          const Offset(0, -400),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      await app.picture('mail-${size.width.round()}-$locale-end');
    });
  }

  Future<AppTester> open(WidgetTester tester, {Size size = desktop}) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    await app.start(size: size);
    await app.unlock();
    await app.settle();
    return app;
  }

  testWidgets('nothing is loaded before a press, and then once', (
    tester,
  ) async {
    final app = await open(tester);
    final asked = <Uri>[];
    final file = (await tester.runAsync(
      () => paintedPng(StoryScene.hut, 520, 220),
    ))!;
    await showMail(
      tester,
      mailWith(hutMail(_english)),
      loadPicture: (address) async {
        asked.add(address);
        return file;
      },
    );
    await app.settle();
    expect(asked, isEmpty);
    await tester.tap(find.text('1 picture'));
    await app.settle();
    expect(find.textContaining('internet address'), findsOneWidget);
    await tester.tap(find.text('Load 1 picture'));
    final image = find.descendant(
      of: find.byType(AppMailPicture),
      matching: find.byType(RawImage),
    );
    await app.until(() => image.evaluate().isNotEmpty);
    expect(asked, [Uri.parse('https://img.huts.example.org/hut.jpg')]);
    expect(find.text('Load 1 picture'), findsNothing);
    expect(find.text('1 picture'), findsNothing);
    // Out of sight and back again.
    final list = find.byType(CustomScrollView).last;
    await tester.fling(list, const Offset(0, -3000), 3000);
    await app.settle();
    await tester.fling(list, const Offset(0, 3000), 3000);
    await app.settle();
    expect(asked, hasLength(1));
  });

  testWidgets('a picture that is none says so, and can be tried again', (
    tester,
  ) async {
    final app = await open(tester);
    var asked = 0;
    await showMail(
      tester,
      mailWith('<p>Hi</p><img src="https://img.lantern.example/a.svg">'),
      loadPicture: (_) async {
        asked++;
        return Uint8List.fromList('<svg onload="x"></svg>'.codeUnits);
      },
    );
    await app.settle();
    await tester.tap(find.text('1 picture'));
    await app.settle();
    await tester.tap(find.text('Load 1 picture'));
    await app.until(
      () => find.text('This picture cannot be shown.').evaluate().isNotEmpty,
    );
    expect(asked, 1);
    expect(find.byType(RawImage).hitTestable(), findsNothing);
  });

  testWidgets('a link shows where it leads, and warns', (tester) async {
    final app = await open(tester);
    await showMail(
      tester,
      mailWith(
        '<p><a href="https://evil.example.net/x">www.bank.example.org</a></p>',
      ),
    );
    await app.settle();
    expect(find.text('leads to evil.example.net'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('www.bank'));
    await app.settle();
    expect(app.opened, isEmpty);
    expect(find.textContaining('names another place'), findsOneWidget);
    expect(find.text('https://evil.example.net/x'), findsOneWidget);
    // A key that is still held must not say yes.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(app.opened, isEmpty);
    await tester.tap(find.text('Open'));
    await app.settle();
    expect(app.opened, [Uri.parse('https://evil.example.net/x')]);
  });

  testWidgets('a line for the list of mails alone gets no note', (
    tester,
  ) async {
    final app = await open(tester);
    await showMail(
      tester,
      mailWith('<div style="display:none">Peek</div><p>Hello</p>'),
    );
    await app.settle();
    expect(find.text('Hidden text?'), findsNothing);
    expect(find.text('Original'), findsOneWidget);
  });

  testWidgets('the source is there and leads back', (tester) async {
    final app = await open(tester);
    await showMail(tester, mailWith('<p>Hello</p>'));
    await app.settle();
    expect(find.text('Hidden text?'), findsNothing);
    await tester.tap(find.text('Original'));
    await app.settle();
    // As the sender wrote it, though it came packed.
    expect(find.text('<p>Hello</p>'), findsOneWidget);
    expect(find.textContaining('Subject: Hut'), findsNothing);
    await tester.tap(find.text('As received'));
    await app.settle();
    expect(find.textContaining('Subject: Hut'), findsOneWidget);
    expect(find.text('<p>Hello</p>'), findsNothing);
    await tester.tap(find.text('Back to the mail'));
    await app.settle();
    expect(find.text('Hello', findRichText: true), findsOneWidget);
  });

  group('an encrypted mail', () {
    final raw = Uint8List.fromList(
      'From: ada@example.org\r\nContent-Type: multipart/encrypted; '
              'boundary="b"; protocol="application/pgp-encrypted"\r\n\r\n--b\r\n'
              'Content-Type: application/pgp-encrypted\r\n\r\nVersion: 1\r\n--b\r\n'
              'Content-Type: application/octet-stream\r\n\r\nabc\r\n--b--\r\n'
          .codeUnits,
    );

    testWidgets('is named and can be saved', (tester) async {
      final app = await open(tester);
      await showMail(tester, raw);
      await app.settle();
      expect(find.text('This mail is encrypted'), findsOneWidget);
      expect(find.byType(AppMailView), findsNothing);
      await tester.tap(find.text('Save mail'));
      await app.settle();
      expect(app.files.calls.last, 'save mail.eml');
    });
  });

  testWidgets('what cannot be shown is there as source, with a reason', (
    tester,
  ) async {
    final app = await open(tester);
    var again = 0;
    await showMail(
      tester,
      mailWith('<p>Hi</p>'),
      viewed: const ViewedMail(SourceOnly(SourceReason.tookTooLong), null),
      onAgain: () => again++,
    );
    await app.settle();
    expect(find.textContaining('too long to read'), findsOneWidget);
    expect(find.textContaining('Subject: Hut'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(again, 1);
  });

  testWidgets('a mail that hides everything is shown as source', (
    tester,
  ) async {
    final app = await open(tester);
    await showMail(tester, mailWith('<p hidden>Hi</p>'));
    await app.settle();
    expect(find.textContaining('may be hidden'), findsOneWidget);
    expect(find.byType(AppMailSource), findsOneWidget);
    expect(find.text('<p hidden>Hi</p>'), findsOneWidget);
  });
}
