// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What belongs to a mail that somebody writes besides its words: from which
// address it goes out, who gets a copy, and what it passes on.

import 'dart:async';
import 'dart:convert';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_draft.dart';
import 'package:app/src/mail/mail_texts.dart';
import 'package:app/src/mail/mail_write_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_mail/src/sending/formatted.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/sample_mail.dart';

const _lea = 'mail:one:1';
const _shop = OwnMailAddress(
  id: 'shop',
  address: 'shop@example.org',
  name: 'Anna’s shop',
);

DateTime _ago(int minutes) =>
    DateTime.now().subtract(Duration(minutes: minutes));

OwnMailAccount _account({List<OwnMailAddress> aliases = const []}) =>
    OwnMailAccount(
      id: 'one',
      address: ownMail,
      name: 'Anna',
      state: MailAccountState.online,
      settings: ownSettings,
      aliases: aliases,
    );

FakeMailDesk _desk({
  List<OwnMailAddress> aliases = const [_shop],
  List<FakeMailItem>? mails,
}) => FakeMailDesk(
  accounts: [_account(aliases: aliases)],
  talks: [
    FakeMailTalk(
      _lea,
      'lea@example.net',
      name: 'Lea Lindner',
      mails: [
        ...?mails,
        if (mails == null) ...[
          FakeMailItem(
            'Is the lamp still there?',
            time: _ago(1),
            to: const [MailContact('shop@example.org')],
          ),
          FakeMailItem('I have a lamp', time: _ago(5), isOwn: true),
        ] else
          // Where nobody has answered there is no field yet.
          FakeMailItem('Hello', time: DateTime.utc(2026, 12), isOwn: true),
      ],
    ),
  ],
);

/// The ways in which each new screen is looked at.
const _looks = [
  ('phone-light', phone, 1.0, Brightness.light, 'en'),
  ('phone-dark', phone, 1.0, Brightness.dark, 'de'),
  ('small-large', Size(360, 740), 2.0, Brightness.light, 'de'),
  ('computer-light', desktop, 1.0, Brightness.light, 'de'),
  ('computer-dark', desktop, 1.0, Brightness.dark, 'en'),
];

Future<AppTester> _start(
  WidgetTester tester,
  FakeMailDesk desk, {
  (String, Size, double, Brightness, String)? look,
}) async {
  final app = await AppTester.create(tester);
  app.mail = desk;
  await app.createVault();
  await app.start(
    size: look?.$2 ?? desktop,
    textScale: look?.$3 ?? 1,
    brightness: look?.$4 ?? Brightness.light,
    locale: Locale(look?.$5 ?? 'en'),
  );
  await app.unlock();
  await app.settle();
  return app;
}

Future<void> _open(AppTester app) async {
  (app.phase as Unlocked).content.read(openChatProvider.notifier).open(_lea);
  await app.settle();
  await app.until(() => find.byType(AppComposer).evaluate().isNotEmpty);
}

Future<void> _openAccount(AppTester app) async {
  unawaited(openMailAccounts(app.tester.element(find.byType(AppSplit))));
  await app.settle();
  await app.tap(find.byType(AppRow).first);
  await app.settle();
}

Future<void> _write(AppTester app) async {
  await app.run(AppAction.newConversation);
  await app.settle();
  await app.tap(
    find.descendant(of: find.byType(MailWish), matching: find.byType(AppRow)),
  );
  await app.settle();
  expect(find.byType(MailWriteDialog), findsOneWidget);
}

Future<void> _closeAll(AppTester app) async {
  while (find.byType(AppDialog).evaluate().isNotEmpty) {
    await app.run(AppAction.goBack);
    await app.settle();
  }
}

Finder _field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
  matching: find.byType(EditableText),
);

Finder get _composer => find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);

Finder _bare(String words) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '').contains(words),
);

Future<void> _tap(AppTester app, Finder what) async {
  await app.tester.ensureVisible(what);
  await app.settle();
  await app.tester.tap(what);
  await app.settle();
}

void main() {
  setUpAll(loadPictureFont);

  group('own addresses', () {
    testWidgets('are added, changed and removed', (tester) async {
      final desk = _desk(aliases: const []);
      final app = await _start(tester, desk);
      await _openAccount(app);
      await _tap(app, find.text('Your other addresses'));
      await _tap(app, find.text('Add an address'));
      await _tap(app, find.text('Save'));
      expect(find.text('This is not a mail address.'), findsOneWidget);
      await tester.enterText(_field('Email address'), 'shop@example.org');
      // The name is there already.
      expect(
        tester
            .widget<EditableText>(_field('Your name, as others see it'))
            .controller
            .text,
        'Anna',
      );
      await tester.enterText(_field('Signature'), 'The shop');
      await app.settle();
      desk.aliasFailure = MailFailure.alreadyAdded;
      await _tap(app, find.text('Save'));
      expect(find.text('This address is here already.'), findsOneWidget);
      desk.aliasFailure = null;
      await _tap(app, find.text('Save'));
      expect(desk.said.last, 'alias shop@example.org "Anna" "The shop"');

      await _tap(app, _bare('shop@example.org'));
      await tester.enterText(_field('Signature'), '');
      await _tap(app, find.text('Save'));
      expect(desk.accounts.single.aliases.single.signature, '');
      await _tap(app, _bare('shop@example.org'));
      await _tap(app, find.text('Remove address'));
      expect(desk.accounts.single.aliases, isEmpty);
      expect(_bare('shop@example.org'), findsNothing);
    });

    testWidgets('a hidden one is proposed and waits for a press', (
      tester,
    ) async {
      final desk = _desk(aliases: const [])
        ..proposed = ['dusty.kiwi_0x@icloud.com'];
      final app = await _start(tester, desk);
      await _openAccount(app);
      await _tap(app, find.text('Your other addresses'));
      expect(find.text('Perhaps yours too'), findsOneWidget);
      await _tap(app, _bare('dusty.kiwi_0x@icloud.com'));
      // One more press, with everything in sight.
      expect(desk.accounts.single.aliases, isEmpty);
      await _tap(app, find.text('Save'));
      expect(desk.accounts.single.aliases, hasLength(1));
      expect(find.text('Perhaps yours too'), findsNothing);
    });

    testWidgets('an answer goes out from where the mail was sent to', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app);
      await tester.enterText(_composer, 'Yes');
      await app.settle();
      expect(_bare('From shop@example.org'), findsOneWidget);
      await _tap(app, _bare('From shop@example.org'));
      await _tap(app, _bare(ownMail).last);
      expect(_bare('From $ownMail'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Send mail'));
      await app.settle();
      expect(desk.said, contains('answer "Hut" "Yes" from $ownMail'));
      // What is taken back goes out from there again.
      await _tap(app, find.text('Take back'));
      expect(_bare('From $ownMail'), findsOneWidget);
    });

    testWidgets('with one address nothing of it is there', (tester) async {
      final app = await _start(tester, _desk(aliases: const []));
      await _open(app);
      await tester.enterText(_composer, 'Yes');
      await app.settle();
      expect(_bare('From '), findsNothing);
      await _write(app);
      expect(find.text('From'), findsNothing);
    });

    testWidgets('a new mail lets one choose, and remembers it', (tester) async {
      var desk = _desk();
      final app = await _start(tester, desk);
      await _write(app);
      await _tap(app, find.text('From'));
      await _tap(app, _bare('shop@example.org').last);
      await tester.enterText(_field('To'), 'ben@example.org');
      await tester.enterText(_field('Subject'), 'Lamp');
      await tester.enterText(_field('Text'), 'Hello');
      await app.settle();
      await app.lock();
      desk = _desk();
      app.mail = desk;
      await app.unlock();
      await app.settle();
      await _write(app);
      expect(_bare('shop@example.org'), findsOneWidget);
      await _tap(app, find.text('Send mail'));
      expect(
        desk.said,
        contains('write ben@example.org "Lamp" "Hello" from shop@example.org'),
      );
    });

    testWidgets('a server that refuses one is understood', (tester) async {
      final app = await _start(
        tester,
        _desk(
          mails: [
            FakeMailItem(
              'Yes',
              time: _ago(1),
              isOwn: true,
              sending: MailSendState.notSent,
              problem: MailFailure.senderRefused,
            ),
          ],
        ),
      );
      await _open(app);
      expect(
        find.textContaining('does not let you write from this address'),
        findsOneWidget,
      );
      expect(find.text('Take back'), findsOneWidget);
    });
  });

  group('copies', () {
    test('several addresses are read as people write them', () {
      for (final (text, good, bad) in [
        ('', <String>[], <String>[]),
        (' a@example.org ', ['a@example.org'], <String>[]),
        (
          'a@example.org, b@example.org;c@example.org',
          ['a@example.org', 'b@example.org', 'c@example.org'],
          <String>[],
        ),
        (
          'a@example.org b@example.org,',
          ['a@example.org', 'b@example.org'],
          <String>[],
        ),
        (
          'Ben Berg <ben@example.org>, "C" <c@example.org>',
          ['ben@example.org', 'c@example.org'],
          <String>[],
        ),
        ('a@example.org, ben', ['a@example.org'], ['ben']),
        ('Ben Berg ben@example.org', <String>[], ['Ben Berg ben@example.org']),
        ('a@b@c, <>', <String>[], ['a@b@c', '<>']),
      ]) {
        final read = mailAddressesIn(text);
        expect(read.good, good, reason: text);
        expect(read.bad, bad, reason: text);
      }
    });

    testWidgets('a new mail has them after a press, and names a wrong one', (
      tester,
    ) async {
      var desk = _desk(aliases: const []);
      final app = await _start(tester, desk);
      await _write(app);
      expect(find.text('Blind copy (Bcc)'), findsNothing);
      await _tap(app, find.text('Add copies'));
      expect(
        tester.widget<EditableText>(_field('Copy (Cc)')).focusNode.hasFocus,
        isTrue,
      );
      await tester.enterText(_field('To'), 'ben@example.org, cara@example.org');
      await tester.enterText(_field('Copy (Cc)'), 'dora@example.org, dora');
      await tester.enterText(_field('Blind copy (Bcc)'), 'eve@example.org');
      await tester.enterText(_field('Subject'), 'Cheese');
      await tester.enterText(_field('Text'), 'Hello');
      await _tap(app, find.text('Send mail'));
      expect(_bare('“dora” is not a mail address.'), findsOneWidget);
      expect(desk.said, isNot(contains(startsWith('write'))));
      // A phone closes everything meanwhile.
      await app.lock();
      app.mail = desk = _desk(aliases: const []);
      await app.unlock();
      await app.settle();
      await _write(app);
      await tester.enterText(_field('Copy (Cc)'), 'dora@example.org');
      await _tap(app, find.text('Send mail'));
      expect(
        desk.said,
        contains(
          'write ben@example.org cara@example.org "Cheese" "Hello" '
          'cc dora@example.org bcc eve@example.org',
        ),
      );
      await app.until(
        () => _bare('Blind copy to eve@example.org').evaluate().isNotEmpty,
      );
      // Everybody is there again.
      await _tap(app, find.text('Take back'));
      for (final (field, text) in [
        ('To', 'ben@example.org'),
        ('Blind copy (Bcc)', 'eve@example.org'),
      ]) {
        expect(
          tester.widget<EditableText>(_field(field)).controller.text,
          contains(text),
        );
      }
    });

    testWidgets('an answer says who gets one, and keeps it over a lock', (
      tester,
    ) async {
      var desk = _desk(aliases: const []);
      final app = await _start(tester, desk);
      await _open(app);
      await tester.enterText(_composer, 'Yes');
      await app.settle();
      await _tap(app, find.text('Add copies'));
      await tester.enterText(_field('Blind copy (Bcc)'), 'eve@');
      await _tap(app, find.text('Save'));
      expect(find.text('This is not a mail address.'), findsOneWidget);
      await tester.enterText(_field('Blind copy (Bcc)'), 'eve@example.org');
      await _tap(app, find.text('Save'));
      expect(_bare('Blind copy to eve@example.org'), findsOneWidget);
      await app.lock();
      app.mail = desk = _desk(aliases: const []);
      await app.unlock();
      await app.settle();
      await _open(app);
      expect(_bare('Blind copy to eve@example.org'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Send mail'));
      await app.settle();
      expect(desk.said, contains('answer "Hut" "Yes" bcc eve@example.org'));
      // The next one goes to nobody else.
      await tester.enterText(_composer, 'And?');
      await app.settle();
      expect(find.text('Add copies'), findsOneWidget);
      await tester.enterText(_composer, '');
      await app.settle();
      await _tap(app, find.text('Take back'));
      expect(_bare('Blind copy to eve@example.org'), findsOneWidget);
    });
  });

  for (final look in _looks) {
    testWidgets('copies look right, ${look.$1}', (tester) async {
      final isGerman = look.$5 == 'de';
      final app = await _start(tester, _desk(), look: look);
      await _write(app);
      await _tap(app, find.text(isGerman ? 'Kopien hinzufügen' : 'Add copies'));
      await app.picture('new-copies-${look.$1}');
      await _closeAll(app);
      await _open(app);
      await tester.enterText(
        _composer,
        isGerman ? 'Ja, sie ist noch da.' : 'Yes, it is.',
      );
      await app.settle();
      await app.picture('answer-no-copies-${look.$1}');
      await _tap(app, find.text(isGerman ? 'Kopien hinzufügen' : 'Add copies'));
      await tester.enterText(
        _field(isGerman ? 'Kopie (Cc)' : 'Copy (Cc)'),
        'ben@example.org',
      );
      await tester.enterText(
        _field(isGerman ? 'Blindkopie (Bcc)' : 'Blind copy (Bcc)'),
        'eve@example.org',
      );
      await app.settle();
      await app.picture('copies-${look.$1}');
      await _tap(app, find.text(isGerman ? 'Speichern' : 'Save'));
      await app.picture('answer-copies-${look.$1}');
      expect(tester.takeException(), isNull);
    });
  }

  group('passing on', () {
    /// The mail itself stands behind the page, with the same file.
    Finder inPage(String words) => find.descendant(
      of: find.byType(MailWriteDialog),
      matching: find.textContaining(words),
    );

    FakeMailItem plans({
      Map<String, List<int>> files = const {},
      Uint8List? raw,
    }) => FakeMailItem(
      'Friday at nine',
      subject: 'Plans',
      time: DateTime.utc(2026, 12, 24, 9, 5),
      raw: raw,
      files: files,
    );

    String text(WidgetTester tester, String label) =>
        tester.widget<EditableText>(_field(label)).controller.text;

    Future<void> forward(AppTester app, String words) async {
      final tester = app.tester;
      await app.until(
        () => find
            .textContaining(words, findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
      await tester.longPress(
        find.textContaining(words, findRichText: true).last,
      );
      await app.settle();
      await _tap(app, find.text('Forward'));
      await app.until(
        () =>
            find.byType(MailWriteDialog).evaluate().isNotEmpty &&
            find.byType(AppLateSpinner).evaluate().isEmpty,
      );
    }

    testWidgets('takes text and files along, and nobody is chosen', (
      tester,
    ) async {
      final desk = _desk(
        aliases: const [],
        mails: [
          plans(files: {'plan.pdf': utf8.encode('%PDF-1.7 invented')}),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app);
      await forward(app, 'Friday at nine');
      expect(find.text('Forward mail'), findsOneWidget);
      expect(text(tester, 'To'), isEmpty);
      expect(text(tester, 'Subject'), 'Fwd: Plans');
      // The own words stand apart from those of somebody else.
      expect(text(tester, 'Text'), isEmpty);
      expect(
        text(tester, 'Forwarded mail'),
        '---------- Forwarded mail ----------\n'
        'From: Lea Lindner <lea@example.net>\nDate: 2026-12-24 09:05 UTC\n'
        'Subject: Plans\n\nFriday at nine',
      );
      expect(inPage('plan.pdf'), findsOneWidget);
      await _tap(app, find.text('Send mail'));
      expect(find.textContaining('Who should get this mail?'), findsOneWidget);
      expect(desk.said, isNot(contains(startsWith('write'))));
      await tester.enterText(_field('To'), 'ben@example.org');
      await _tap(app, find.text('Send mail'));
      await app.until(() => desk.talks.length == 2);
      expect(desk.said, contains(startsWith('file plan.pdf ')));
      expect(
        desk.said,
        contains(allOf(startsWith('write ben@'), contains(' forwards '))),
      );
      // The mail says so, in its conversation.
      (app.phase as Unlocked).content
          .read(openChatProvider.notifier)
          .open(_lea);
      await app.settle();
      await app.until(() => find.text('Forwarded').evaluate().isNotEmpty);
    });

    testWidgets(
      'what is begun stays with its mail, without what was taken out',
      (tester) async {
        final desk = _desk(
          aliases: const [],
          mails: [
            FakeMailItem('Another one', subject: 'Else', time: _ago(1)),
            plans(
              files: {
                'a.txt': [65],
                'b.txt': [66],
              },
            ),
          ],
        );
        final app = await _start(tester, desk);
        await _open(app);
        await forward(app, 'Friday at nine');
        await tester.enterText(_field('Text'), 'Look at this');
        await _tap(app, find.bySemanticsLabel(RegExp('^Remove.*a.txt')));
        expect(inPage('a.txt'), findsNothing);
        await app.run(AppAction.goBack);
        await app.settle();
        await forward(app, 'Another one');
        expect(text(tester, 'Subject'), 'Fwd: Else');
        await app.run(AppAction.goBack);
        await app.settle();
        await forward(app, 'Friday at nine');
        expect(text(tester, 'Text'), 'Look at this');
        expect(text(tester, 'Forwarded mail'), endsWith('Friday at nine'));
        expect(inPage('b.txt'), findsOneWidget);
        expect(inPage('a.txt'), findsNothing);
        // A new mail is another one.
        await app.run(AppAction.goBack);
        await app.settle();
        await _write(app);
        expect(text(tester, 'Subject'), isEmpty);
      },
    );

    testWidgets('one that an older version has begun is taken apart', (
      tester,
    ) async {
      const line = '---------- Forwarded mail ----------\nFrom: Lea\n\n*x*';
      final app = await _start(tester, _desk(aliases: const []));
      final store = (app.phase as Unlocked).content.read(localStoreProvider);
      for (final (kept, own, passedOn) in [
        ('Look\n\n$line', 'Look', line),
        // Nobody knows who has written what.
        ('Look\n\n*x*', '', 'Look\n\n*x*'),
      ]) {
        store['mail_draft:forward:one:1'] = jsonEncode({'text': kept});
        final typed = NewMailInput(store, forwardSlot('one', '1')).typed;
        expect((typed.text, typed.passedOn), (own, passedOn));
      }
    });

    testWidgets('from another account no mail there is marked', (tester) async {
      final desk = _desk(aliases: const [], mails: [plans()]);
      desk.accounts = [
        ...desk.accounts,
        const OwnMailAccount(
          id: 'two',
          address: 'anna@example.com',
          state: MailAccountState.online,
        ),
      ];
      final app = await _start(tester, desk);
      await _open(app);
      await forward(app, 'Friday at nine');
      await _tap(app, find.text('From'));
      await _tap(app, _bare('anna@example.com').last);
      await _closeAll(app);
      // Also once it was closed in between.
      await forward(app, 'Friday at nine');
      await tester.enterText(_field('To'), 'ben@example.org');
      await _tap(app, find.text('Send mail'));
      await app.until(() => desk.talks.length == 2);
      final said = desk.said.singleWhere((one) => one.startsWith('write'));
      expect(said, isNot(contains('forwards')));
    });

    testWidgets('one that is taken back is there again, as it was', (
      tester,
    ) async {
      final desk = _desk(
        aliases: const [],
        mails: [
          plans(
            files: {
              'plan.txt': [65],
            },
          ),
        ],
      );
      desk.stored.add(
        FakeMailTalk(
          'mail:one:2',
          'ben@example.org',
          mails: [FakeMailItem('Hello', time: _ago(50), isOwn: true)],
        ),
      );
      final app = await _start(tester, desk);
      await _open(app);
      await forward(app, 'Friday at nine');
      await tester.enterText(_field('To'), 'ben@example.org');
      await tester.enterText(_field('Text'), 'Look at this');
      await _tap(app, find.text('Send mail'));
      await app.until(() => find.text('Take back').evaluate().isNotEmpty);
      await _tap(app, find.text('Take back'));
      expect(find.text('Forward mail'), findsOneWidget);
      expect(text(tester, 'To'), 'ben@example.org');
      expect(text(tester, 'Subject'), 'Fwd: Plans');
      expect(text(tester, 'Text'), 'Look at this');
      expect(text(tester, 'Forwarded mail'), endsWith('Friday at nine'));
      expect(inPage('plan.txt'), findsOneWidget);
    });

    testWidgets('one that nobody can open says what to do', (tester) async {
      final desk = _desk(
        aliases: const [],
        mails: [
          plans(
            raw: utf8.encode(
              'From: lea@example.net\r\nSubject: Plans\r\n'
              'MIME-Version: 1.0\r\n'
              'Content-Type: multipart/encrypted; boundary=b; '
              'protocol="application/pgp-encrypted"\r\n\r\n'
              '--b\r\nContent-Type: application/pgp-encrypted\r\n\r\n'
              'Version: 1\r\n--b\r\nContent-Type: application/octet-stream'
              '\r\n\r\nx\r\n--b--\r\n',
            ),
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app);
      await forward(app, 'encrypted');
      expect(find.textContaining('cannot be forwarded'), findsOneWidget);
      expect(find.text('Send mail'), findsNothing);
    });

    testWidgets('files that wait for an answer are still there', (
      tester,
    ) async {
      final app = await _start(
        tester,
        _desk(
          aliases: const [],
          mails: [
            plans(
              files: {
                'plan.txt': [65],
              },
            ),
          ],
        ),
      );
      await _open(app);
      final content = (app.phase as Unlocked).content;
      content
          .read(waitingFilesProvider)
          .put(
            content.read(userIdProvider)!,
            _lea,
            PickedFiles([ChosenFile.ofBytes('mine.txt', Uint8List(2000))]),
          );
      await app.settle();
      await forward(app, 'Friday at nine');
      await app.run(AppAction.goBack);
      await app.settle();
      expect(find.textContaining('mine.txt'), findsOneWidget);
      expect(find.textContaining('plan.txt'), findsOneWidget);
    });
  });

  for (final look in _looks) {
    testWidgets('a mail with a format looks right, ${look.$1}', (tester) async {
      final isGerman = look.$5 == 'de';
      final html = formattedMail(
        isGerman
            ? '**Hütte am Freitag**\n\n- Käse\n- Brot\n\nDer *Schlüssel* liegt '
                  'unter der Matte, sagt Lea:\n> Nicht verlieren!'
            : '**Hut on Friday**\n\n- Cheese\n- Bread\n\nThe *key* is below the '
                  'mat, says Lea:\n> Do not lose it!',
      )!;
      final app = await _start(
        tester,
        _desk(
          aliases: const [],
          mails: [
            FakeMailItem(
              'x',
              raw: mailWith(html),
              subject: isGerman ? 'Hütte' : 'Hut',
              time: _ago(3),
              isOwn: true,
            ),
          ],
        ),
        look: look,
      );
      await _open(app);
      await app.until(
        () => find
            .textContaining(isGerman ? 'Käse' : 'Cheese', findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
      await app.picture('formatted-${look.$1}');
      await _write(app);
      await app.picture('new-${look.$1}');
      expect(tester.takeException(), isNull);
    });
  }

  for (final look in _looks) {
    testWidgets('a mail that is passed on looks right, ${look.$1}', (
      tester,
    ) async {
      final isGerman = look.$5 == 'de';
      final desk = _desk(
        aliases: const [],
        mails: [
          FakeMailItem(
            isGerman ? 'Wir treffen uns um neun.' : 'We meet at nine.',
            subject: isGerman ? 'Hütte' : 'Hut',
            time: _ago(3),
            files: {'plan.pdf': utf8.encode('%PDF-1.7 invented')},
          )..isForwarded = true,
        ],
      );
      final app = await _start(tester, desk, look: look);
      await _open(app);
      final words = find.textContaining(
        isGerman ? 'um neun' : 'at nine',
        findRichText: true,
      );
      await app.until(() => words.evaluate().isNotEmpty);
      await app.picture('forwarded-${look.$1}');
      await tester.longPress(words.last);
      await app.settle();
      await app.picture('forward-menu-${look.$1}');
      await _tap(app, find.text(isGerman ? 'Weiterleiten' : 'Forward'));
      await app.until(
        () =>
            find.textContaining('plan.pdf').evaluate().length > 1 &&
            find.byType(AppLateSpinner).evaluate().isEmpty,
      );
      await app.settle();
      await app.picture('forward-${look.$1}');
      expect(tester.takeException(), isNull);
    });
  }

  for (final look in _looks) {
    testWidgets('own addresses look right, ${look.$1}', (tester) async {
      final desk = _desk()
        ..proposed = ['dusty.kiwi_0x@icloud.com', 'plain-lake.4t@icloud.com'];
      final app = await _start(tester, desk, look: look);
      await _openAccount(app);
      final aliases = find.byWidgetPredicate(
        (w) => w is AppRow && w.text?.contains('shop@') == true,
      );
      await _tap(app, aliases);
      await app.picture('aliases-${look.$1}');
      await _tap(app, _bare('shop@example.org').last);
      await app.picture('alias-${look.$1}');
      expect(tester.takeException(), isNull);
      await _closeAll(app);
      await _open(app);
      await tester.enterText(_composer, 'Yes, it is.');
      await app.settle();
      await app.picture('answer-from-${look.$1}');
      await _write(app);
      await app.picture('new-from-${look.$1}');
      expect(tester.takeException(), isNull);
    });
  }
}
