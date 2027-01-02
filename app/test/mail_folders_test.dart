// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The folders of the mail accounts, spam among them, and the quiet line about a
// mail that may be there by mistake.
import 'dart:async';
import 'dart:convert';

import 'package:app/src/home/link_dialog.dart';
import 'package:app/src/mail/mail_folders_dialog.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_reading.dart';
import 'package:app/src/mail/mail_spam_note.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

DateTime _ago(int minutes) =>
    DateTime.now().subtract(Duration(minutes: minutes));

FakeMailItem _mail(
  String subject, {
  String name = 'Jonas Holm',
  String address = 'jonas@example.net',
  int ago = 5,
  bool isUnread = true,
  String text = 'Hello',
  String? html,
  SenderMark mark = SenderMark.notChecked,
}) => FakeMailItem(
  text,
  subject: subject,
  from: MailContact(address, name),
  time: _ago(ago),
  isUnread: isUnread,
  mark: mark,
  raw: html == null
      ? null
      : utf8.encode(
          'From: $name <$address>\r\nTo: Anna <$ownMail>\r\n'
          'Subject: $subject\r\nMIME-Version: 1.0\r\n'
          'Content-Type: text/html; charset=utf-8\r\n'
          'Content-Transfer-Encoding: base64\r\n\r\n'
          '${base64.encode(utf8.encode(html))}\r\n',
        ),
);

const _lea = 'mail:one:1';

FakeMailDesk _desk(List<FakeMailFolder> folders) => FakeMailDesk(
  talks: [
    FakeMailTalk(
      _lea,
      'lea@example.net',
      name: 'Lea Lindner',
      mails: [
        FakeMailItem('See you', time: _ago(1)),
        FakeMailItem('I come', time: _ago(4), isOwn: true),
      ],
    ),
  ],
  folderList: folders,
);

Future<AppTester> _start(
  WidgetTester tester,
  FakeMailDesk desk, {
  Size size = desktop,
  double textScale = 1,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
}) async {
  final app = await AppTester.create(tester);
  app.mail = desk;
  await app.createVault();
  await app.start(
    size: size,
    textScale: textScale,
    locale: locale,
    brightness: brightness,
  );
  await app.unlock();
  await app.settle();
  return app;
}

Finder _inFolder(String text) => find.descendant(
  of: find.byType(MailFoldersDialog),
  matching: find.textContaining(text, findRichText: true),
);

Future<void> _openMail(AppTester app, String name) async {
  await app.tap(_inFolder(name).first);
  await app.until(() => find.byType(MailReading).evaluate().isNotEmpty);
  await app.settle();
}

void main() {
  testWidgets('a way from the account to a mail in spam, and back again', (
    tester,
  ) async {
    final desk = _desk([
      FakeMailFolder(
        MailFolderKind.spam,
        mails: [
          _mail('The key'),
          _mail('Win', name: 'Prize', ago: 9),
        ],
      ),
      FakeMailFolder(MailFolderKind.own, name: '2026', above: ['Work']),
    ]);
    final app = await _start(tester, desk);
    await app.run(AppAction.openAccount);
    await app.settle();
    await app.tap(find.byType(MailFoldersRow));
    await app.settle();
    expect(desk.said, contains('look for folders'));
    expect(_inFolder('2 unread'), findsOneWidget);
    expect(_inFolder('Work'), findsOneWidget);
    await app.tap(_inFolder('Spam'));
    await app.settle();
    // Nobody is named there without the address.
    expect(_inFolder('jonas@example.net'), findsNWidgets(2));

    await _openMail(app, 'Jonas Holm');
    expect(desk.said, contains('read'));
    await app.tap(find.text('Not spam'));
    await app.settle();
    expect(desk.said, contains('back "The key"'));
    expect(_inFolder('Jonas Holm'), findsNothing);
    expect(_inFolder('1 mail is back'), findsOneWidget);
    await app.tap(_inFolder('Undo'));
    await app.settle();
    expect(_inFolder('Jonas Holm'), findsOneWidget);
  });

  testWidgets('in spam nothing comes from the web, and links say it', (
    tester,
  ) async {
    final desk = _desk([
      FakeMailFolder(
        MailFolderKind.spam,
        mails: [
          _mail(
            'Win',
            html:
                '<p>Hello <a href="https://example.net/x">here</a></p>'
                '<img src="https://example.net/p.png" width="200" height="90" '
                'alt="A kettle">',
          ),
        ],
      ),
    ]);
    final app = await _start(tester, desk);
    await app.run(AppAction.openMailFolders);
    await app.settle();
    await app.tap(_inFolder('Spam'));
    await app.settle();
    await _openMail(app, 'Jonas Holm');
    expect(find.textContaining('No pictures are loaded'), findsOneWidget);
    final view = tester.widget<AppMailView>(find.byType(AppMailView));
    expect(view.pictures.mayAsk, isFalse);
    final picture = [
      for (final piece in view.pieces)
        if (piece.block case final ShownPicture one) one,
    ].single;
    view.pictures.ask([picture]);
    expect(view.pictures.mayOpen(picture), isFalse);
    expect(find.textContaining('1 picture'), findsNothing);
    // Nobody is offered to ask who sent it, or to unsubscribe.
    expect(find.text('Sender not checked'), findsNothing);
    expect(find.text('Unsubscribe'), findsNothing);

    view.onLink(ShownLink(Uri.parse('https://example.net/x')));
    await app.settle();
    expect(find.byType(LinkDialog), findsOneWidget);
    expect(find.textContaining('This mail is in spam'), findsOneWidget);
    // Also where the app could go there by itself.
    Navigator.of(tester.element(find.byType(LinkDialog))).pop();
    await app.settle();
    view.onLink(ShownLink(Uri.parse('https://matrix.to/#/@eve:example.org')));
    await app.settle();
    expect(find.byType(LinkDialog), findsOneWidget);
  });

  testWidgets('a conversation goes to spam, and comes back', (tester) async {
    final desk = _desk(const []);
    final app = await _start(tester, desk);
    await tester.tap(
      find.byWidgetPredicate((w) => w is MailTile && w.talk.id == _lea),
      buttons: 2,
    );
    await app.settle();
    await app.tap(find.text('Spam'));
    await app.settle();
    expect(desk.said.last, 'spam 2');
    expect(find.textContaining('in spam now'), findsOneWidget);
    await app.run(AppAction.undo);
    await app.settle();
    expect(desk.talks, hasLength(1));

    // One mail of it, and never an own one.
    await app.tap(
      find.byWidgetPredicate((w) => w is MailTile && w.talk.id == _lea),
    );
    await app.settle();
    List<String> waysOf(bool isOwn) => [
      for (final view in tester.widgetList<MailItemView>(
        find.byType(MailItemView),
      ))
        if (view.mail.isOwn == isOwn)
          for (final (label, _, _) in view.ways) label,
    ];
    expect(waysOf(false), contains('Spam'));
    expect(waysOf(true), contains('Move to trash'));
    expect(waysOf(true), isNot(contains('Spam')));
  });

  testWidgets('a quiet line names the address, and stays away once closed', (
    tester,
  ) async {
    final lost = _mail('The key');
    final desk = _desk([
      FakeMailFolder(MailFolderKind.spam, mails: [lost]),
    ])..knownSpam.add(lost);
    final app = await _start(tester, desk);
    const says = 'In spam, from jonas@example.net';
    Finder line() => find.descendant(
      of: find.byType(MailSpamNote),
      matching: find.byWidgetPredicate(
        (w) =>
            w is AppNoticeLine &&
            w.text.replaceAll(RegExp('[\u2066-\u2069]'), '') == says,
      ),
    );
    expect(line(), findsOneWidget);
    await app.tap(find.text('Look'));
    await app.until(() => find.byType(MailReading).evaluate().isNotEmpty);
    await app.settle();
    // It was read, so there is nothing more to say.
    expect(line(), findsNothing);
    Navigator.of(tester.element(find.byType(MailFoldersDialog))).pop();
    await app.settle();

    lost.isUnread = true;
    desk.tell();
    await app.settle();
    expect(line(), findsOneWidget);
    await app.tap(
      find.descendant(
        of: find.byType(MailSpamNote),
        matching: find.bySemanticsLabel('Close'),
      ),
    );
    await app.settle();
    desk.tell();
    await app.settle();
    expect(line(), findsNothing);
    // A later one is another matter.
    final next = _mail('Again');
    desk.folderList.single.mails = [next, lost];
    desk.knownSpam.add(next);
    desk.tell();
    await app.settle();
    expect(line(), findsOneWidget);
  });

  testWidgets('says what is missing, and loads on at the end', (tester) async {
    final desk = _desk([
      FakeMailFolder(
        MailFolderKind.archive,
        mails: [
          for (var i = 0; i < 20; i++)
            _mail('Number $i', name: 'N$i', ago: i, isUnread: false),
        ],
        older: [_mail('The oldest', name: 'Oldest', ago: 99)],
      ),
      FakeMailFolder(MailFolderKind.trash),
    ])..reads = Completer();
    final app = await _start(tester, desk);
    await app.run(AppAction.openMailFolders);
    await app.settle();
    await app.tap(_inFolder('Trash'));
    await tester.pump(const Duration(seconds: 1));
    expect(_inFolder('No mails here'), findsNothing);
    desk.reads!.complete();
    await app.settle();
    expect(_inFolder('No mails here'), findsOneWidget);
    await app.run(AppAction.goBack);
    await app.settle();

    desk.readFailure = MailFailure.noConnection;
    await app.tap(_inFolder('Archive'));
    await app.settle();
    // What is here stays, and why there is no more stands above it.
    expect(_inFolder('N0'), findsOneWidget);
    expect(_inFolder('The mail server does not answer'), findsOneWidget);
    desk.readFailure = null;
    await app.tap(_inFolder('Try again'));
    await app.settle();
    await tester.drag(
      find
          .descendant(
            of: find.byType(MailFoldersDialog),
            matching: find.byType(ListView),
          )
          .last,
      const Offset(0, -3000),
    );
    await app.settle();
    expect(_inFolder('Oldest'), findsOneWidget);
  });

  testWidgets('the user says which folder is for spam, if nobody else does', (
    tester,
  ) async {
    final desk = _desk([
      FakeMailFolder(MailFolderKind.trash),
      FakeMailFolder(MailFolderKind.own, name: 'Odds'),
      FakeMailFolder(MailFolderKind.own, name: 'Ends'),
    ]);
    final app = await _start(tester, desk);
    await app.run(AppAction.openMailFolders);
    await app.settle();
    await app.tap(_inFolder('Folder for spam'));
    await app.settle();
    await app.tap(_inFolder('Odds').last);
    await app.settle();
    expect(desk.said.last, 'spam is one:Odds');
    await app.run(AppAction.goBack);
    await app.settle();
    expect(find.text('Spam'), findsOneWidget);
    await app.tap(_inFolder('Folder for spam'));
    await app.settle();
    await app.tap(_inFolder('None').last);
    await app.settle();
    expect(desk.said.last, 'spam is null');
    await app.run(AppAction.goBack);
    await app.settle();
    expect(find.text('Spam'), findsNothing);
    // A server that says it is believed.
    desk.folderList = [
      FakeMailFolder(MailFolderKind.spam),
      FakeMailFolder(MailFolderKind.own, name: 'Odds'),
    ];
    desk.tell();
    await app.settle();
    expect(_inFolder('Folder for spam'), findsNothing);
  });

  testWidgets('two accounts stand apart, with hostile names', (tester) async {
    final desk =
        _desk([
            FakeMailFolder(MailFolderKind.spam),
            FakeMailFolder(
              MailFolderKind.spam,
              accountId: 'two',
              mails: [
                _mail('x', name: 'Bank\u202E\nmoc', address: 'eve@example.com'),
              ],
            ),
            FakeMailFolder(
              MailFolderKind.own,
              accountId: 'two',
              name: 'Spam\u202E${'very ' * 15}long',
            ),
          ])
          ..accounts = const [
            OwnMailAccount(
              id: 'one',
              address: ownMail,
              state: MailAccountState.online,
            ),
            OwnMailAccount(
              id: 'two',
              address: 'work@example.com',
              state: MailAccountState.online,
            ),
          ];
    final app = await _start(
      tester,
      desk,
      size: const Size(360, 720),
      textScale: 2,
      locale: const Locale('de'),
      brightness: Brightness.dark,
    );
    await app.run(AppAction.openMailFolders);
    await app.settle();
    expect(_inFolder(ownMail), findsOneWidget);
    expect(_inFolder('work@example.com'), findsOneWidget);
    await app.tap(_inFolder('1 ungelesen'));
    await app.settle();
    expect(_inFolder('work@example.com'), findsOneWidget);
    expect(_inFolder('eve@example.com'), findsOneWidget);
    expect(_inFolder('\u202E'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
