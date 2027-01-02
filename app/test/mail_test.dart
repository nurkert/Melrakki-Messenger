// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mail between the chats: the accounts, the list, a conversation and a new mail.

import 'dart:async';
import 'dart:math' as math;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/home/new_chat_dialog.dart';
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/mail/mail_talk_view.dart';
import 'package:app/src/mail/mail_texts.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/mail/mail_write_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/sample_mail.dart';

const _lea = 'mail:one:1';

DateTime _ago(int minutes) =>
    DateTime.now().subtract(Duration(minutes: minutes));

FakeMailDesk _desk({List<FakeMailItem>? mails, List<FakeMailItem>? older}) =>
    FakeMailDesk(
      talks: [
        FakeMailTalk(
          _lea,
          'lea@example.net',
          name: 'Lea Lindner',
          mails:
              mails ??
              [
                FakeMailItem(
                  'See you on Friday',
                  time: _ago(1),
                  isUnread: true,
                ),
                FakeMailItem('I bring the cheese', time: _ago(5), isOwn: true),
                FakeMailItem('Who brings what?', time: _ago(9)),
              ],
          older: older ?? const [],
        ),
      ],
    );

Future<AppTester> _start(
  WidgetTester tester,
  FakeMailDesk? desk, {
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

Future<void> _open(AppTester app, {String? shows}) async {
  final content = (app.phase as Unlocked).content;
  content.read(openChatProvider.notifier).open(_lea);
  await app.settle();
  if (shows != null) {
    await app.until(
      () =>
          find.textContaining(shows, findRichText: true).evaluate().isNotEmpty,
    );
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

Finder _said(String text) => find.textContaining(text, findRichText: true);

/// Names of others stand between signs that keep their direction to themselves.
String _bare(String text) => text.replaceAll(RegExp('[\u2066-\u2069]'), '');

/// A text with [words] in it, whatever signs stand around the names.
Finder _bareText(String words) => find.byWidgetPredicate(
  (w) => w is Text && _bare(w.data ?? '').contains(words),
);

/// Of the user, so that the mails beside it are shown whole.
FakeMailItem _answered() =>
    FakeMailItem('Thank you', isOwn: true, time: _ago(90));

void main() {
  test('an address to write to is told from everything else', () {
    expect(mailAddressIn(' ben@example.org '), 'ben@example.org');
    for (final no in [
      '',
      'ben',
      '@ben:example.org',
      'ben@example',
      'a b@example.org',
      'ben@example.org, anna@example.org',
      'Ben <ben@example.org>',
      '#hut:example.org',
    ]) {
      expect(mailAddressIn(no), isNull, reason: no);
    }
  });

  test('mails stand between chats by their time', () {
    MailTalk talk(int minutes) => MailTalk(
      id: 'mail:one:$minutes',
      accountId: 'one',
      kind: ConversationKind.person,
      address: 'a@example.org',
      count: 1,
      unread: 0,
      newest: MailItem(
        id: '$minutes',
        laneId: '1',
        subject: '',
        time: DateTime(2026, 1, 1, 12, minutes),
        size: 1,
        isOwn: false,
      ),
    );
    final mixed = mixMail(
      [50, 40, 'unknown', 20],
      [talk(55), talk(45), talk(30), talk(10)],
      (row) => row is int ? DateTime(2026, 1, 1, 12, row) : null,
    );
    expect(
      [
        for (final row in mixed)
          row is MailTalk ? 'mail ${row.newest.id}' : '$row',
      ],
      ['mail 55', '50', 'mail 45', '40', 'unknown', 'mail 30', '20', 'mail 10'],
    );
  });

  group('accounts', () {
    Future<void> openAccounts(AppTester app) async {
      await app.run(AppAction.openAccount);
      await app.settle();
      await tapRow(app);
    }

    Future<AppTester> begin(
      WidgetTester tester,
      FakeMailDesk desk, {
      String address = ownMail,
      Locale locale = const Locale('en'),
    }) async {
      final app = await _start(tester, desk, locale: locale);
      await openAccounts(app);
      final texts = lookupAppLocalizations(locale);
      await tester.enterText(_field(texts.mailField), address);
      await tester.enterText(_field(texts.mailsPassword), 'four words');
      await app.settle();
      return app;
    }

    Future<void> press(AppTester app, String label) async {
      await app.tester.tap(
        find
            .byWidgetPredicate((w) => w is AppButton && _bare(w.label) == label)
            .last,
      );
      await app.settle();
    }

    AppTextField field(WidgetTester tester, String label) => tester.widget(
      find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
    );

    testWidgets('address and password are enough', (tester) async {
      final searching = Completer<void>(), signingIn = Completer<void>();
      final desk = FakeMailDesk(accounts: const [])
        ..searching = searching.future
        ..signingIn = signingIn.future;
      final app = await _start(tester, desk);
      await openAccounts(app);
      await press(app, 'Sign in');
      expect(find.text('This is not a mail address.'), findsOneWidget);
      expect(find.text('Enter the password.'), findsOneWidget);
      expect(desk.said, isEmpty);
      expect(find.byType(AppTextField), findsNWidgets(2));
      await tester.enterText(_field('Email address'), ownMail);
      await tester.enterText(_field('Password'), 'four invented words');
      await tester.tap(find.text('Sign in'));
      await tester.pump();
      // One quiet line says what goes on.
      expect(
        _bareText('Looking for the servers of example.org …'),
        findsOneWidget,
      );
      searching.complete();
      await app.until(
        () =>
            _bareText('Signing in at imap.example.org …').evaluate().isNotEmpty,
      );
      signingIn.complete();
      await app.settle();
      expect(desk.said, [
        'search $ownMail', 'add $ownMail at imap.example.org', //
      ]);
      expect(desk.password, 'four invented words');
      expect(find.text('Your mails are coming …'), findsOneWidget);
    });

    testWidgets('the provider is known, or nearly', (tester) async {
      final desk = FakeMailDesk(accounts: const [])
        ..hint = MailProviderHint(
          needsAppPassword: true,
          help: Uri.https('example.org', '/help'),
        );
      final app = await begin(tester, desk);
      await tester.pump(AppDurations.base);
      await app.settle();
      expect(find.textContaining('a password made for apps'), findsOneWidget);
      await press(app, 'How to make one');
      expect(find.textContaining('example.org/help'), findsWidgets);
      await press(app, 'Copy address');

      Future<void> change(String address, MailProviderHint hint) async {
        desk.hint = hint;
        await tester.enterText(_field('Email address'), address);
        await app.settle();
        await tester.pump(AppDurations.base);
        await app.settle();
      }

      await change(
        'anna@gmial.com',
        const MailProviderHint(didYouMean: 'anna@gmail.com'),
      );
      expect(_bareText('Did you mean anna@gmail.com?'), findsOneWidget);
      desk.hint = const MailProviderHint();
      await press(app, 'Use anna@gmail.com');
      await tester.pump(AppDurations.base);
      await app.settle();
      expect(find.text('anna@gmail.com'), findsOneWidget);
      expect(_bareText('Did you mean'), findsNothing);

      await change(
        'anna@example.com',
        const MailProviderHint(takesPassword: false),
      );
      expect(find.textContaining('no app sign in'), findsOneWidget);
      expect(desk.said, isEmpty);
    });

    for (final locale in [const Locale('en'), const Locale('de')]) {
      final texts = lookupAppLocalizations(locale);

      testWidgets('each failure says what to do, in ${locale.languageCode}', (
        tester,
      ) async {
        final desk = FakeMailDesk(accounts: const []);
        final app = await begin(tester, desk, locale: locale);
        final said = <String>{};
        Future<String> after(
          void Function() prepare, {
          bool hasFields = false,
          String? help,
        }) async {
          desk
            ..found = foundAt()
            ..addFailure = null
            ..findFailure = null;
          prepare();
          await press(app, texts.mailsConnect);
          final notice = tester.widget<AppNotice>(find.byType(AppNotice).last);
          expect(
            [for (final one in notice.actions) (one as AppButton).label],
            [?help, if (hasFields) texts.mailsByHand],
            reason: notice.text,
          );
          said.add(notice.text);
          return notice.text;
        }

        final page = Uri.https('example.org', '/help');
        for (final failure in [
          MailFailure.wrongPassword,
          MailFailure.tooManyAttempts,
          MailFailure.alreadyAdded,
        ]) {
          await after(() => desk.addFailure = failure);
        }
        for (final failure in [
          MailFailure.sendingRefused,
          MailFailure.badCertificate,
          MailFailure.wrongName,
          MailFailure.notEncrypted,
          MailFailure.noConnection,
          MailFailure.serverNotFound,
          MailFailure.refused,
        ]) {
          await after(() => desk.addFailure = failure, hasFields: true);
        }
        for (final (failure, help) in [
          (MailFailure.appPasswordNeeded, texts.mailsAppPasswordOpen),
          (MailFailure.imapOff, texts.mailsSwitchOn),
          (MailFailure.passwordOrImapOff, texts.mailsSwitchOn),
        ]) {
          await after(
            () => desk
              ..found = foundAt(help: page)
              ..addFailure = failure,
            help: help,
          );
        }
        for (final failure in [
          MailFailure.domainNotFound,
          MailFailure.portsBlocked,
          MailFailure.noConnection,
          MailFailure.passwordNotTaken,
        ]) {
          await after(
            () => desk.found = foundAt(
              incomingFailure: MailFailure.unknownSettings,
              outgoingFailure: MailFailure.unknownSettings,
              failure: failure,
            ),
            hasFields: failure != MailFailure.passwordNotTaken,
          );
        }
        // No two are alike, and nobody reads the same twice.
        expect(said, hasLength(17));
        expect(said, contains(texts.mailFailOffline));
        // What was typed is still there.
        expect(find.text(ownMail), findsOneWidget);
      });

      testWidgets('each server says what is wrong at its field, in '
          '${locale.languageCode}', (tester) async {
        final desk = FakeMailDesk(accounts: const [])
          ..found = foundAt(
            incomingFailure: MailFailure.unknownSettings,
            outgoing: 'mail.example.org',
          );
        final app = await begin(tester, desk, locale: locale);
        await press(app, texts.mailsConnect);
        expect(find.text(texts.mailsNotFoundText), findsOneWidget);
        // The best guess is there, and what is good is said to be.
        expect(find.text('imap.example.org'), findsOneWidget);
        expect(
          field(tester, texts.mailsIncoming).error,
          texts.mailsServerMissing,
        );
        expect(field(tester, texts.mailsOutgoing).error, isNull);
        expect(
          field(tester, texts.mailsOutgoing).hint,
          texts.mailsServerFound('465'),
        );
        final said = <String>{};
        for (final (failure, other) in [
          (MailFailure.serverNotFound, null),
          (MailFailure.noConnection, null),
          (MailFailure.wrongName, null),
          (MailFailure.wrongName, 'srv7.example.net'),
          (MailFailure.badCertificate, null),
          (MailFailure.notEncrypted, null),
          (MailFailure.passwordNotTaken, null),
          (MailFailure.refused, null),
        ]) {
          desk.typed = foundAt(
            incoming: 'post${said.length}.example.org',
            incomingFailure: failure,
            otherName: other,
            outgoing: 'mail.example.org',
          );
          await tester.enterText(
            _field(texts.mailsIncoming),
            'post${said.length}.example.org',
          );
          await app.settle();
          expect(field(tester, texts.mailsIncoming).error, isNull);
          await press(app, texts.mailsConnect);
          final error = field(tester, texts.mailsIncoming).error!;
          expect(error, contains('post${said.length}.example.org'));
          if (other != null) expect(error, contains(other));
          said.add(error);
        }
        expect(said, hasLength(8));
        expect(desk.password, isNull);
      });
    }

    testWidgets('a slip of the finger is put right with one press', (
      tester,
    ) async {
      final desk = FakeMailDesk(accounts: const [])
        ..found = foundAt(
          incomingFailure: MailFailure.unknownSettings,
          outgoingFailure: MailFailure.unknownSettings,
        );
      final app = await begin(tester, desk);
      await press(app, 'Sign in');
      await tester.enterText(_field('Server for sending (SMTP)'), ' ');
      await press(app, 'Sign in');
      expect(find.text('Enter the name of the server.'), findsOneWidget);
      desk.typed = foundAt(
        incoming: 'imap.exmaple.org',
        incomingFailure: MailFailure.serverNotFound,
        didYouMean: 'imap.example.org',
      );
      await tester.enterText(
        _field('Server for receiving (IMAP)'),
        'imap.exmaple.org',
      );
      await tester.enterText(
        _field('Server for sending (SMTP)'),
        'smtp.example.org',
      );
      await press(app, 'Sign in');
      expect(_bareText('no server called imap.exmaple.org'), findsOneWidget);
      desk.typed = foundAt();
      await press(app, 'Use imap.example.org');
      await tester.enterText(_field('User name'), 'u1234');
      await press(app, 'Sign in');
      expect(desk.said.sublist(1), [
        'look at imap.exmaple.org, smtp.example.org',
        'look at imap.example.org, smtp.example.org',
        // The user has typed them, and no port.
        'add $ownMail at imap.example.org, '
            'seen imap.example.org smtp.example.org',
      ]);
      expect(desk.accounts.single.settings!.userName, 'u1234');
    });

    testWidgets('a stranger is named before the password goes there', (
      tester,
    ) async {
      final desk = FakeMailDesk(accounts: const [])
        ..found = foundAt(
          incoming: 'imap.example.net',
          outgoing: 'smtp.example.net',
          strangers: const ['imap.example.net', 'smtp.example.net'],
        );
      final app = await begin(tester, desk);
      await press(app, 'Sign in');
      expect(find.text('Is this your provider?'), findsOneWidget);
      expect(
        _bareText('at imap.example.net and smtp.example.net.'),
        findsOneWidget,
      );
      expect(desk.said, ['search $ownMail']);
      await press(app, 'Yes, sign in there');
      expect(
        desk.said.last,
        'add $ownMail at imap.example.net, '
        'seen imap.example.net smtp.example.net',
      );
      expect(desk.password, 'four words');
    });

    testWidgets('the name comes from another account, and can be changed', (
      tester,
    ) async {
      final desk = FakeMailDesk(
        accounts: [
          OwnMailAccount(
            id: 'one',
            address: ownMail,
            name: 'Anna Berg',
            state: MailAccountState.online,
            settings: ownSettings,
          ),
        ],
      );
      final app = await _start(tester, desk);
      await openAccounts(app);
      await tester.tap(find.text('Add mail account').last);
      await app.settle();
      await tester.enterText(_field('Email address'), 'anna@example.net');
      await tester.enterText(_field('Password'), 'four words');
      await press(app, 'Sign in');
      expect(desk.accounts.last.name, 'Anna Berg');
      await tester.tap(_bareText('anna@example.net'));
      await app.settle();
      await tester.tap(find.text('Your name, as others see it'));
      await app.settle();
      await tester.enterText(_field('Your name, as others see it'), 'Anna B.');
      await press(app, 'Save');
      expect(desk.said.last, 'call Anna B.');
      expect(_bareText('Anna B.'), findsOneWidget);
    });

    testWidgets('servers and password change without a new account', (
      tester,
    ) async {
      final desk = FakeMailDesk(
        accounts: [
          OwnMailAccount(
            id: 'one',
            address: ownMail,
            state: MailAccountState.online,
            settings: ownSettings,
          ),
        ],
      );
      final app = await _start(tester, desk);
      await openAccounts(app);
      await tester.tap(find.textContaining(ownMail).last);
      await app.settle();
      expect(_bareText('imap.example.org, smtp.example.org'), findsOneWidget);
      await tester.tap(find.text('Servers'));
      await app.settle();
      expect(find.text('imap.example.org'), findsOneWidget);
      await tester.enterText(
        _field('Server for receiving (IMAP)'),
        'mail.example.org',
      );
      desk.typed = foundAt(incoming: 'mail.example.org');
      await press(app, 'Save');
      expect(
        desk.said.last,
        'move to mail.example.org smtp.example.org as null',
      );
      expect(_bareText('mail.example.org, smtp.example.org'), findsOneWidget);

      await tester.tap(find.text('Change the password'));
      await app.settle();
      desk.addFailure = MailFailure.wrongPassword;
      await tester.enterText(_field('Password'), 'wrong');
      await press(app, 'Sign in');
      expect(find.textContaining('password is wrong'), findsOneWidget);
      desk.addFailure = null;
      await tester.enterText(_field('Password'), 'better');
      await press(app, 'Sign in');
      expect(desk.password, 'better');
      expect(find.text('Change the password'), findsOneWidget);
    });

    testWidgets('has a signature, and none again', (tester) async {
      final desk = FakeMailDesk(
        accounts: [
          OwnMailAccount(
            id: 'one',
            address: ownMail,
            state: MailAccountState.online,
            settings: ownSettings,
          ),
        ],
      );
      final app = await _start(tester, desk);
      await openAccounts(app);
      await tester.tap(find.textContaining(ownMail).last);
      await app.settle();
      for (final (text, shown) in [
        ('Anna Berg\nHarz Huts', 'Anna Berg'),
        ('', 'None'),
      ]) {
        await app.tap(find.text('Signature'));
        await app.settle();
        await tester.enterText(_field('Signature'), text);
        await press(app, 'Save');
        expect(desk.said.last, 'sign $text');
        expect(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is AppRow && w.title == 'Signature',
            ),
            matching: _bareText(shown),
          ),
          findsOneWidget,
        );
      }
    });

    testWidgets('one that stopped asks for the password, and can go', (
      tester,
    ) async {
      final desk = _desk()
        ..unsent = 2
        ..accounts = [
          OwnMailAccount(
            id: 'one',
            address: ownMail,
            state: MailAccountState.stopped,
            problem: MailFailure.wrongPassword,
            settings: ownSettings,
          ),
        ];
      final app = await _start(tester, desk);
      // A text that was begun, and one for a mail to somebody new.
      final store = (app.phase as Unlocked).content.read(localStoreProvider);
      final begun = mailDraftName(desk.talks.first.id);
      store[begun] = 'Dear Lea';
      store[mailDraftName('new')] = 'Dear all';
      await openAccounts(app);
      await tester.tap(find.textContaining(ownMail).last);
      await app.settle();
      await tester.tap(find.text('Enter the password again'));
      await app.settle();
      await tester.enterText(_field('Password'), 'better');
      await tester.tap(find.text('Sign in'));
      await app.settle();
      expect(desk.password, 'better');
      // The dialog behind it says the same of the chats.
      expect(find.text('Connected'), findsWidgets);
      await tester.tap(find.text('Remove account'));
      await app.settle();
      expect(find.textContaining('2 mails have not gone out'), findsOneWidget);
      expect(find.textContaining('have begun to write'), findsOneWidget);
      expect(store[begun], isNotNull);
      expect(desk.said, isEmpty);
      await tester.tap(find.text('Remove account').last);
      await app.settle();
      expect(desk.said, ['remove one']);
      expect(find.byType(MailTile), findsNothing);
      // Nothing leads to it any more, so it does not stay in the vault either.
      expect(store[begun], isNull);
      expect(store[mailDraftName('new')], 'Dear all');
    });

    testWidgets('the last one goes, however long its files take', (
      tester,
    ) async {
      final isDone = Completer<void>();
      final desk = _desk()..removing = () => isDone.future;
      final app = await _start(tester, desk);
      await openAccounts(app);
      await tester.tap(find.textContaining(ownMail).last);
      await app.settle();
      await tester.tap(find.text('Remove account'));
      await app.settle();
      await tester.tap(find.text('Remove account').last);
      await app.settle();
      expect(tester.takeException(), isNull);
      isDone.complete();
      await app.settle();
      expect(find.text('Add mail account'), findsWidgets);
      expect(find.byType(MailAccountsDialog), findsOneWidget);
    });

    testWidgets('without mail nothing of it is there', (tester) async {
      final app = await _start(tester, null);
      await app.run(AppAction.openAccount);
      await app.settle();
      expect(find.byType(AppDialog), findsOneWidget);
      expect(find.text('Add mail account'), findsNothing);
    });
  });

  testWidgets('counts down and reads what was seen, down to the lower edge', (
    tester,
  ) async {
    final desk = FakeMailDesk(
      talks: [
        FakeMailTalk(
          _lea,
          'no-reply@example.net',
          name: 'Lantern',
          mails: [
            for (var i = 0; i < 40; i++)
              FakeMailItem('Order $i', time: _ago(i + 1), isUnread: i < 30),
          ],
        ),
      ],
    );
    final app = await _start(tester, desk, size: phone);
    await _open(app, shows: 'Order 29');
    int unread() => desk.talks.single.unread;
    int left() {
      final label = find.textContaining(RegExp(r'^\d+ new mails?$'));
      return int.parse(tester.widget<Text>(label.first).data!.split(' ').first);
    }

    // Nobody can be answered here, so nothing lies below the button.
    final screen = tester.getRect(find.byType(MailTalkView));
    final button = tester.getRect(
      find.textContaining(RegExp(r'^\d+ new mails?$')).first,
    );
    expect(screen.bottom - button.bottom, lessThan(40));

    final first = left();
    expect(first, lessThan(30));
    await app.until(() => unread() == first);
    await tester.drag(find.byType(AppTimelineView), const Offset(0, -500));
    await app.settle();
    expect(left(), lessThan(first));
    final second = left();
    await app.until(() => unread() == second);

    await tester.tap(find.textContaining(RegExp(r'^\d+ new mails?$')).first);
    await app.settle();
    await app.until(() => unread() == 0);
    final lowest = tester
        .widgetList<MailItemView>(find.byType(MailItemView))
        .map((one) => tester.getRect(find.byWidget(one)).bottom)
        .reduce(math.max);
    expect(screen.bottom - lowest, inInclusiveRange(8, 30));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('the list', () {
    testWidgets('looks for new mail when a finger pulls it far enough', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk, size: phone);
      final list = find.byType(ChatList);
      Future<void> pull(double by) async {
        final finger = await tester.startGesture(tester.getCenter(list));
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(Offset(0, by / 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
      }

      await pull(70);
      await app.settle();
      expect(desk.said, isNot(contains('refresh')));
      desk.looks = Completer();
      await pull(420);
      await app.until(() => desk.said.contains('refresh'));
      await tester.pump();
      // The picture says it, and a screen reader hears it.
      expect(find.bySemanticsLabel('Looking for new mail'), findsOneWidget);
      desk.looks!.complete();
      await app.until(() => find.text('Up to date').evaluate().isNotEmpty);
      await app.until(() => find.text('Up to date').evaluate().isEmpty);
      expect(desk.said.where((one) => one == 'refresh'), hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('says what came of a pull', (tester) async {
      final desk = _desk();
      final app = await _start(tester, desk, size: phone);
      Future<void> pull() async {
        desk.looks = Completer();
        final finger = await tester.startGesture(
          tester.getCenter(find.byType(ChatList)),
        );
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(0, 30));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }

      Future<void> says(String words) async {
        await app.until(() => find.text(words).evaluate().isNotEmpty);
        await app.until(() => find.text(words).evaluate().isEmpty);
      }

      await pull();
      desk.arrive(
        desk.stored.single,
        FakeMailItem('And the bread', time: _ago(0), isUnread: true),
      );
      desk.looks!.complete();
      await says('1 new mail');

      await pull();
      desk.looks!.completeError(const MailException(MailFailure.noConnection));
      await says(
        'The mail server does not answer. Check your connection and try again.',
      );

      // An account that cannot look ends its look all the same.
      final account = desk.accounts.single;
      desk.accounts = [
        OwnMailAccount(
          id: account.id,
          address: account.address,
          name: account.name,
          state: MailAccountState.offline,
        ),
      ];
      await pull();
      desk.looks!.complete();
      await says('No connection. It tries again by itself.');

      // Nobody waits for ever, and it is not called up to date.
      await pull();
      await tester.pump(AppDurations.wait);
      await says('This takes longer. New mail comes by itself.');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('has mail between the chats, and opens it', (tester) async {
      final app = await _start(tester, _desk());
      expect(find.byType(MailTile), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Lea Lindner.*Mail')),
        findsOneWidget,
      );
      expect(find.textContaining('Hut: See you on Friday'), findsOneWidget);
      await tester.tap(find.byType(MailTile));
      await app.until(() => _said('Who brings what?').evaluate().isNotEmpty);
      expect(find.byType(AppMailCard), findsNWidgets(3));
    });

    testWidgets('what goes to the trash can come back', (tester) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await tester.tap(find.byType(MailTile), buttons: kSecondaryButton);
      await app.settle();
      await tester.tap(find.text('Move to trash'));
      await app.settle();
      expect(desk.said, ['trash 3']);
      expect(find.byType(MailTile), findsNothing);
      expect(find.text('3 mails moved to the trash'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await app.settle();
      expect(find.byType(MailTile), findsOneWidget);
      expect(desk.opened, isEmpty);
    });

    testWidgets('is gone through by key with the chats', (tester) async {
      final app = await _start(tester, _desk());
      final content = (app.phase as Unlocked).content;
      final seen = <String?>{};
      for (var i = 0; i < content.read(chatsProvider).length + 1; i++) {
        await app.run(AppAction.nextConversation);
        await app.settle();
        seen.add(content.read(openChatProvider));
      }
      expect(seen, contains(_lea));
      expect(seen, hasLength(content.read(chatsProvider).length + 1));
    });

    testWidgets('finds a conversation by name and address', (tester) async {
      final app = await _start(tester, _desk());
      final field = find.descendant(
        of: find.byType(AppSearchField),
        matching: find.byType(EditableText),
      );
      for (final (typed, isThere) in [
        ('lindner', true),
        ('example.net', true),
        // Those are mails in it.
        ('hut', false),
        ('nobody', false),
      ]) {
        await tester.enterText(field, typed);
        await app.settle();
        expect(
          find.byType(MailTile).hitTestable(),
          isThere ? findsOneWidget : findsNothing,
          reason: typed,
        );
      }
    });

    testWidgets('loads more at its end', (tester) async {
      final desk = _desk()..hasMoreTalks = true;
      await _start(tester, desk);
      expect(desk.said, ['more talks']);
    });
  });

  group('a conversation', () {
    testWidgets('is read once it is seen', (tester) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      expect(desk.talks.single.unread, 1);
      await _open(app, shows: 'See you on Friday');
      expect(desk.talks.single.unread, 0);
      expect(find.text('New mails'), findsOneWidget);
    });

    testWidgets('says where the text goes, and sends it there', (tester) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      expect(_said('Mail to '), findsOneWidget);
      expect(
        tester.widget<AppMailBar>(find.byType(AppMailBar)).to,
        contains('lea@example.net'),
      );
      await tester.enterText(_composer, 'See you there');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(desk.said, contains('answer "Hut" "See you there"'));
      expect(tester.widget<EditableText>(_composer).controller.text, isEmpty);
      expect(find.text('Goes out in a moment'), findsOneWidget);
      await tester.tap(find.text('Take back'));
      await app.settle();
      expect(
        tester.widget<EditableText>(_composer).controller.text,
        'See you there',
      );
      expect(find.byType(AppMailCard), findsNWidgets(3));
    });

    testWidgets('taken back in the same moment the text is there once', (
      tester,
    ) async {
      final isDone = Completer<void>();
      final desk = _desk()..answering = () => isDone.future;
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      await tester.enterText(_composer, 'See you there');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      // It is shown, and the field has not heard yet that it is sent.
      await tester.tap(find.text('Take back'));
      await app.settle();
      isDone.complete();
      await app.settle();
      expect(
        tester.widget<EditableText>(_composer).controller.text,
        'See you there',
      );
      expect(find.byType(AppMailCard), findsNWidgets(3));
    });

    testWidgets('a first answer shows the mails before it whole', (
      tester,
    ) async {
      final desk = _desk(mails: [FakeMailItem('Who comes?', time: _ago(3))]);
      final app = await _start(tester, desk);
      await _open(app, shows: 'Who comes?');
      expect(desk.said, isNot(contains('source')));
      await app.press('Answer');
      await tester.enterText(_composer, 'Me');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.until(() => find.byType(AppMailCard).evaluate().length == 2);
      await app.until(() => desk.said.contains('source'));
      expect(find.textContaining('Load mail'), findsNothing);
    });

    testWidgets('a mail whose time has come and that is still here says so', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      await tester.enterText(_composer, 'See you there');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.text('Goes out in a moment'), findsOneWidget);
      // Nothing tells of it: without a connection nothing happens.
      addTearDown(() => otherClock = null);
      otherClock = () => DateTime.now().add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      await app.settle();
      expect(find.text('Goes out in a moment'), findsNothing);
      expect(find.text('Waits for a connection'), findsOneWidget);
    });

    testWidgets('files go with an answer, and come back with it', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      final content = (app.phase as Unlocked).content;
      final files = [
        ChosenFile.ofBytes('plan.pdf', Uint8List(2000)),
        ChosenFile.ofBytes('huge.bin', Uint8List(MailFileToSend.most)),
      ];
      content
          .read(waitingFilesProvider)
          .put(content.read(userIdProvider)!, _lea, PickedFiles(files));
      await app.settle();
      expect(find.byType(AppFileRow), findsNWidgets(2));
      expect(find.textContaining('are too large'), findsOneWidget);
      await tester.enterText(_composer, 'The plan');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(desk.said.join(), isNot(contains('answer')));
      await tester.tap(find.bySemanticsLabel('Remove huge.bin'));
      await app.settle();
      await tester.tap(_composer);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.until(() => desk.said.join().contains('answer'));
      expect(desk.said, contains('file plan.pdf application/octet-stream'));
      expect(content.read(waitingFilesProvider).value, isNull);
      await tester.tap(find.text('Take back'));
      await app.settle();
      expect(
        content.read(waitingFilesProvider).value!.files.single.name,
        'plan.pdf',
      );
    });

    testWidgets('what arrives does not change where a text goes', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      await tester.enterText(_composer, 'Yes');
      await app.settle();
      final talk = desk.stored.single;
      talk.mails = [
        FakeMailItem(
          'Something else',
          subject: 'Invoice',
          lane: '2',
          time: DateTime.now(),
        ),
        ...talk.mails,
      ];
      desk.tell();
      await app.settle();
      await app.until(() => _said('Something else').evaluate().isNotEmpty);
      expect(tester.widget<AppMailBar>(find.byType(AppMailBar)).subject, 'Hut');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(desk.said, contains('answer "Hut" "Yes"'));
    });

    testWidgets('a text that is not sent stays', (tester) async {
      final desk = _desk()..sendFailure = MailFailure.unexpected;
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      await tester.enterText(_composer, 'Keep me');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.text('That did not work. Try again.'), findsOneWidget);
      expect(tester.widget<EditableText>(_composer).controller.text, 'Keep me');
      await app.lock();
      await app.unlock();
      await app.settle();
      await app.until(() => _composer.evaluate().isNotEmpty);
      expect(tester.widget<EditableText>(_composer).controller.text, 'Keep me');
    });

    testWidgets('a mail to several asks who gets the answer', (tester) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            'Who comes?',
            time: _ago(3),
            others: const [
              MailContact('ben@example.org', 'Ben'),
              MailContact('mira@example.net', 'Mira'),
              MailContact('omar@example.net'),
            ],
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Who comes?');
      expect(find.textContaining('and 1 more'), findsOneWidget);
      // Nobody has answered here yet, so there is no field.
      expect(find.byType(AppMailBar), findsNothing);
      await tester.tap(find.text('Answer'));
      await app.settle();
      await tester.tap(find.text('To all'));
      await app.settle();
      expect(
        tester.widget<AppMailBar>(find.byType(AppMailBar)).to,
        contains('and 3 more'),
      );
      await tester.enterText(_composer, 'Me');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(desk.said, contains('answer "Hut" "Me" to all'));
    });

    testWidgets('what is taken back goes to the same people again', (
      tester,
    ) async {
      final desk = _desk(
        mails: [
          FakeMailItem('Newest', subject: 'Other', lane: '2', time: _ago(1)),
          FakeMailItem(
            'Who comes?',
            time: _ago(3),
            others: const [MailContact('ben@example.org', 'Ben')],
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Who comes?');
      AppMailBar bar() => tester.widget(find.byType(AppMailBar));
      final older = find.byWidgetPredicate(
        (w) => w is AppMailCard && w.label.contains('Hut'),
      );
      // The card itself is as wide as the conversation.
      await tester.tap(
        find.descendant(of: older, matching: _said('Who comes?')).first,
        buttons: kSecondaryButton,
      );
      await app.settle();
      await tester.tap(find.text('Answer this mail'));
      await app.settle();
      expect(bar().subject, 'Hut');
      await tester.tap(find.text('To all'));
      await app.settle();
      await tester.enterText(_composer, 'Me');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.until(() => find.text('Take back').evaluate().isNotEmpty);
      await tester.tap(find.text('Take back'));
      await app.settle();
      expect(bar().subject, 'Hut');
      expect(bar().isToAll, isTrue);
    });

    testWidgets('an answer that goes elsewhere says so', (tester) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            'Write to my colleague',
            time: _ago(3),
            answersTo: const MailContact('other@example.com'),
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Write to my colleague');
      await tester.tap(find.text('Answer'));
      await app.settle();
      final bar = tester.widget<AppMailBar>(find.byType(AppMailBar));
      expect(bar.to, contains('other@example.com'));
      expect(bar.warning, isNotNull);
    });

    testWidgets('a mail is unread again, and stays so', (tester) async {
      final desk = _desk(mails: [FakeMailItem('Later', time: _ago(3))]);
      final app = await _start(tester, desk);
      await _open(app, shows: 'Later');
      expect(desk.talks.single.unread, 0);
      await tester.tap(_said('Later').last, buttons: kSecondaryButton);
      await app.settle();
      await tester.tap(find.text('Mark as unread'));
      await app.settle();
      expect(desk.talks.single.unread, 1);
      // Although it is still in sight.
      desk.tell();
      await app.settle();
      expect(desk.talks.single.unread, 1);
    });

    testWidgets('what comes while the others are marked as read is read too', (
      tester,
    ) async {
      final desk = _desk();
      final isDone = Completer<void>();
      desk.reading = () => isDone.future;
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      final talk = desk.stored.single;
      talk.mails = [
        FakeMailItem('And bring wood', time: DateTime.now(), isUnread: true),
        ...talk.mails,
      ];
      desk.tell();
      await app.settle();
      expect(desk.talks.single.unread, 1);
      isDone.complete();
      await app.settle();
      expect(desk.talks.single.unread, 0);
    });

    testWidgets('what was seen for a moment while others are marked is read', (
      tester,
    ) async {
      final desk = _desk();
      final isDone = Completer<void>();
      desk.reading = () => isDone.future;
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      final talk = desk.stored.single;
      talk.mails = [
        FakeMailItem('And bring wood', time: DateTime.now(), isUnread: true),
        ...talk.mails,
      ];
      desk.tell();
      await app.settle();
      // A finger comes from older ones, and the texts of the mails push the
      // newest one out of sight again.
      final older = desk.idOf(talk.mails.last);
      tester.widget<AppTimelineView>(find.byType(AppTimelineView))
        ..onAtNewest!(false)
        ..onSeen!(older)
        ..onAtNewest!(true)
        ..onAtNewest!(false);
      // What comes only now was never seen.
      talk.mails = [
        FakeMailItem('Who has the key?', time: DateTime.now(), isUnread: true),
        ...talk.mails,
      ];
      final ids = [for (final mail in talk.mails) desk.idOf(mail)];
      expect(ids, hasLength(greaterThan(2)));
      isDone.complete();
      await tester.pump();
      expect(
        [for (final mail in talk.mails.take(2)) mail.isUnread],
        [true, false],
      );
    });

    testWidgets('the open one is unread again from the list, and stays so', (
      tester,
    ) async {
      final desk = _desk(mails: [FakeMailItem('Later', time: _ago(3))]);
      final app = await _start(tester, desk);
      await _open(app, shows: 'Later');
      await tester.tap(find.byType(MailTile), buttons: kSecondaryButton);
      await app.settle();
      await tester.tap(find.text('Mark as unread'));
      await app.settle();
      expect(find.byType(AppMailCard), findsNothing);
      expect(desk.talks.single.unread, 1);
    });

    testWidgets('an address that takes no answers does not ask for one', (
      tester,
    ) async {
      final desk = FakeMailDesk(
        talks: [
          FakeMailTalk(
            _lea,
            'no-reply@example.net',
            mails: [FakeMailItem('Your parcel', time: _ago(3))],
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Your parcel');
      expect(find.byType(AppComposer), findsNothing);
      expect(find.text('Answer'), findsNothing);
      // It can be done all the same.
      await tester.tap(_said('Your parcel').last, buttons: kSecondaryButton);
      await app.settle();
      await tester.tap(find.text('Answer this mail'));
      await app.settle();
      await tester.enterText(_composer, 'Hello?');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(desk.said.join(), contains('"Hello?"'));
    });

    testWidgets('nobody can be answered where the sender is unclear', (
      tester,
    ) async {
      final desk = FakeMailDesk(
        talks: [
          FakeMailTalk(
            _lea,
            '',
            kind: ConversationKind.unclear,
            mails: [
              FakeMailItem(
                'You have won',
                time: _ago(3),
                mark: SenderMark.isFalse,
                reasons: const [VerdictReason.providerDenies],
              ),
            ],
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'You have won');
      expect(find.byType(AppComposer), findsNothing);
      expect(find.text('This sender is false'), findsOneWidget);
      await tester.tap(find.text('Why?'));
      await app.settle();
      expect(
        find.textContaining('does not come from this domain'),
        findsOneWidget,
      );
    });

    testWidgets('an answer shows what it answers, and hides the quote', (
      tester,
    ) async {
      final asked = FakeMailItem('Is the hut free?', time: _ago(30));
      final desk = _desk(
        mails: [
          FakeMailItem(
            'And the key?\n\nOn 12/18/26 11:03 AM, Lea wrote:\n> Long gone',
            time: _ago(3),
          ),
          FakeMailItem(
            'Yes, it is.\n\nOn 12/18/26 11:03 AM, Lea wrote:\n'
            '> Is the hut free?',
            time: _ago(5),
            isOwn: true,
            answers: asked,
          ),
          asked,
        ],
      );
      final app = await _start(tester, desk);
      final introduction = find.descendant(
        of: find.byType(AppMailCard),
        matching: find.textContaining('wrote:'),
      );
      await _open(app, shows: 'And the key?');
      await app.until(
        () =>
            find.byType(AppQuote).evaluate().length == 2 &&
            introduction.evaluate().isEmpty,
      );
      AppQuote quote(String text) => tester
          .widgetList<AppQuote>(find.byType(AppQuote))
          .singleWhere((one) => one.text == text);
      expect(find.byType(AppQuote), findsNWidgets(2));
      // The mail is here, so it says who wrote it, and leads there.
      expect(quote('Is the hut free?').sender, isNotNull);
      expect(quote('Is the hut free?').onAccent, isTrue);
      quote('Is the hut free?').onPressed!();
      await app.settle();
      // This one is not here: nobody knows more than the words.
      expect(quote('Long gone').sender, isNull);
      expect(introduction, findsNothing);
      quote('Long gone').onPressed!();
      await app.settle();
      expect(introduction, findsOneWidget);
    });

    testWidgets('who stands behind a relay is said, and its address', (
      tester,
    ) async {
      const written =
          'no-reply_at_hut-example_org_24abcdefgh1998_1dc45c31@icloud.com';
      final desk = _desk(
        mails: [
          FakeMailItem(
            'Your booking',
            time: _ago(3),
            from: const MailContact(written, 'Hut'),
            mark: SenderMark.notConfirmed,
            reasons: const [VerdictReason.openContent],
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Your booking');
      await tester.tap(find.text('Why?'));
      await app.settle();
      expect(find.textContaining('no-reply@hut-example.org'), findsWidgets);
      expect(find.textContaining('24abcdefgh1998'), findsOneWidget);
      expect(find.textContaining('Hide My Email'), findsOneWidget);
      expect(find.textContaining('does not cover'), findsOneWidget);
    });

    testWidgets('a sender that nobody has checked is checked by a press', (
      tester,
    ) async {
      final desk = _desk(
        mails: [
          FakeMailItem('Hello', time: _ago(3), mark: SenderMark.notChecked),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Hello');
      // No news of this mail, so it stands only in the opened one.
      expect(find.text('Sender not checked'), findsNothing);
      await tester.tap(_said('Hello').last, buttons: kSecondaryButton);
      await app.settle();
      await tester.tap(find.text('Open mail'));
      await app.until(
        () => find.text('Sender not checked').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Why?'));
      await app.settle();
      await tester.tap(find.text('Check now'));
      await app.settle();
      expect(desk.stored.single.mails.single.mark, SenderMark.none);
    });

    testWidgets('a long mail is folded, and a quote with it', (tester) async {
      final long = [
        for (var i = 0; i < 30; i++) 'Line $i of a long story about the snow.',
      ].join('\n\n');
      final desk = _desk(
        mails: [
          FakeMailItem('$long\n\n> What was asked', time: _ago(3)),
          _answered(),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Line 0 of');
      await app.until(() => find.text('Show all').evaluate().isNotEmpty);
      expect(_said('Line 29 of'), findsNothing);
      await tester.ensureVisible(find.text('Show all'));
      await tester.tap(find.text('Show all'));
      await app.settle();
      expect(_said('Line 29 of'), findsOneWidget);
      expect(_said('What was asked'), findsOneWidget);
    });

    testWidgets('where nobody has answered a mail is short, and opens', (
      tester,
    ) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            [for (var i = 0; i < 9; i++) 'Line $i of the news.'].join('\n\n'),
            time: _ago(3),
            files: {'plan.pdf': List.filled(2000, 65)},
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Line 0 of');
      // What is stored is enough for that.
      expect(desk.said, isNot(contains('source')));
      expect(find.text('Show all'), findsNothing);
      expect(find.byType(AppFileRow), findsNothing);
      await tester.tap(_said('Line 0 of').last);
      await app.until(() => find.byType(AppFileRow).evaluate().isNotEmpty);
      expect(_said('Line 8 of'), findsWidgets);
      expect(find.text('plan.pdf'), findsOneWidget);
    });

    testWidgets('nothing of a mail is loaded from the web by itself', (
      tester,
    ) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            'Your hut',
            raw: mailWith(hutMail((en, _) => en)),
            time: _ago(3),
          ),
          _answered(),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'the stove is on');
      expect(find.byType(AppMailPicture), findsNothing);
      expect(find.text('1 picture'), findsOneWidget);
      // White on white: the note stands outside of the mail.
      expect(find.text('Text may be hidden'), findsOneWidget);
      await tester.tap(find.text('Open mail'));
      await app.until(
        () =>
            find.text('What the sender wrote').evaluate().isNotEmpty ||
            find.byType(AppMailView).evaluate().isNotEmpty,
      );
      expect(find.text('Original'), findsOneWidget);
    });

    testWidgets('files stand in the mail and can be saved', (tester) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            'The plan',
            time: _ago(3),
            files: {
              'plan.pdf': List.filled(2000, 65),
              'setup.exe': [0x4D, 0x5A, 0x90],
            },
          ),
          _answered(),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'The plan');
      await app.until(() => find.byType(AppFileRow).evaluate().length == 2);
      expect(find.text('plan.pdf'), findsOneWidget);
      await tester.tap(find.text('setup.exe'));
      await app.until(
        () => find.text('Save all the same').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Cancel'));
      await app.settle();
    });

    testWidgets('what was not sent, and what nobody knows, say what to do', (
      tester,
    ) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            'One',
            time: _ago(1),
            isOwn: true,
            sending: MailSendState.unknown,
          ),
          FakeMailItem(
            'Two',
            time: _ago(2),
            isOwn: true,
            sending: MailSendState.notSent,
            problem: MailFailure.recipientRefused,
          ),
        ],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'Two');
      expect(
        find.textContaining('does not accept this recipient'),
        findsOneWidget,
      );
      await tester.tap(find.text('Why?'));
      await app.settle();
      expect(find.textContaining('it may arrive twice'), findsOneWidget);
      await tester.tap(find.text('Send again').last);
      await app.settle();
      expect(desk.said.last, 'send again, may repeat');
      await tester.tap(find.text('Send again'));
      await app.settle();
      expect(desk.said.last, 'send again');
    });

    testWidgets('a mail that does not load can be tried again', (tester) async {
      final desk = _desk(
        mails: [
          FakeMailItem('Short', time: _ago(1)),
          FakeMailItem('Big', time: _ago(2), size: 12 * 1000 * 1000),
          _answered(),
        ],
      )..sourceFailure = MailFailure.noConnection;
      final app = await _start(tester, desk);
      await _open(app);
      await app.until(() => find.text('Try again').evaluate().isNotEmpty);
      // A large one waits for a press, the two others do not.
      expect(desk.said.where((one) => one == 'source'), hasLength(2));
      desk.sourceFailure = null;
      await tester.tap(find.text('Try again').first);
      await app.until(() => find.text('Try again').evaluate().length == 1);
      await tester.tap(find.text('Try again'));
      await app.until(() => find.text('Try again').evaluate().isEmpty);
      await tester.tap(find.textContaining('Load mail'));
      await app.until(
        () => find.textContaining('Load mail').evaluate().isEmpty,
      );
    });

    testWidgets('older mails come from above', (tester) async {
      final desk = _desk(
        older: [FakeMailItem('From last year', time: _ago(600000))],
      );
      final app = await _start(tester, desk);
      await _open(app, shows: 'From last year');
      expect(find.byType(AppMailCard), findsNWidgets(4));
    });

    testWidgets('one that is gone says so, and everything closes at the lock', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await _open(app, shows: 'See you on Friday');
      expect(desk.opened, hasLength(1));
      await app.lock();
      expect(desk.isClosed, isTrue);
      expect(desk.opened, isEmpty);
      app.mail = FakeMailDesk();
      await app.unlock();
      await app.settle();
      expect(find.text('There are no mails here any more.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await app.settle();
      expect(find.text('There are no mails here any more.'), findsNothing);
    });
  });

  group('a new mail', () {
    testWidgets('begins with an address in the dialog for a new chat', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await app.run(AppAction.newConversation);
      await app.settle();
      await tester.enterText(
        find.descendant(
          of: find.byType(NewChatDialog),
          matching: find.byType(EditableText),
        ),
        'ben@example.org',
      );
      await app.settle();
      await tester.tap(find.textContaining('Write a mail to'));
      await app.settle();
      expect(find.byType(MailWriteDialog), findsOneWidget);
      await tester.enterText(_field('Text'), 'Hello Ben');
      await tester.tap(find.text('Send mail'));
      await app.settle();
      expect(find.textContaining('There is no subject'), findsOneWidget);
      expect(desk.said, isEmpty);
      await tester.enterText(_field('Subject'), 'Cheese');
      await tester.tap(find.text('Send mail'));
      await app.settle();
      expect(desk.said.first, 'write ben@example.org "Cheese" "Hello Ben"');
      expect(find.byType(AppDialog), findsNothing);
      await app.until(() => _said('Hello Ben').evaluate().isNotEmpty);
    });

    testWidgets('takes files, and comes back with them after the chooser', (
      tester,
    ) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      final content = (app.phase as Unlocked).content;
      final waiting = content.read(waitingFilesProvider);
      void choose() => waiting.put(
        content.read(userIdProvider)!,
        'mail:new',
        PickedFiles([ChosenFile.ofBytes('plan.pdf', Uint8List(2000))]),
      );
      choose();
      // As when somebody comes back to the app.
      content.read(openChatProvider.notifier).open(_lea);
      await app.run(AppAction.newConversation);
      await app.settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(find.byType(MailWriteDialog), findsOneWidget);
      expect(find.text('plan.pdf'), findsOneWidget);
      // Closed by hand it stays closed.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(find.byType(MailWriteDialog), findsNothing);
      expect(waiting.value, isNull);

      await app.run(AppAction.newConversation);
      await app.settle();
      await tester.tap(find.widgetWithText(AppRow, 'Write a mail'));
      await app.settle();
      choose();
      await app.settle();
      await tester.enterText(_field('To'), 'ben@example.org');
      await tester.enterText(_field('Subject'), 'Plan');
      await tester.enterText(_field('Text'), 'Here it is');
      await tester.ensureVisible(find.text('Send mail'));
      await tester.tap(find.text('Send mail'));
      await app.until(() => desk.said.join().contains('write'));
      // The conversation behind it reads its mails meanwhile.
      expect(desk.said.where((one) => one != 'source'), [
        'file plan.pdf application/octet-stream',
        contains('write ben'),
      ]);
      expect(waiting.value, isNull);
    });

    testWidgets('that is taken back is there to write on', (tester) async {
      final desk = _desk();
      final app = await _start(tester, desk);
      await app.run(AppAction.newConversation);
      await app.settle();
      await tester.tap(find.widgetWithText(AppRow, 'Write a mail'));
      await app.settle();
      await tester.enterText(_field('To'), 'ben@example.org');
      await tester.enterText(_field('Subject'), 'Cheese');
      await tester.enterText(_field('Text'), 'Not finished');
      await tester.ensureVisible(find.text('Send mail'));
      await tester.tap(find.text('Send mail'));
      await app.until(() => find.text('Take back').evaluate().isNotEmpty);
      await tester.tap(find.text('Take back'));
      await app.settle();
      expect(find.byType(MailWriteDialog), findsOneWidget);
      for (final kept in ['ben@example.org', 'Cheese', 'Not finished']) {
        expect(find.text(kept), findsOneWidget);
      }
      expect(desk.talks, hasLength(1));
    });

    testWidgets('is kept when everything closes', (tester) async {
      final app = await _start(tester, _desk());
      Future<void> begin() async {
        await app.run(AppAction.newConversation);
        await app.settle();
        await tester.tap(find.widgetWithText(AppRow, 'Write a mail'));
        await app.settle();
      }

      await begin();
      await tester.enterText(_field('To'), 'ben@example.org');
      await tester.enterText(_field('Text'), 'One\n\nTwo');
      await app.settle();
      await app.lock();
      app.mail = _desk();
      await app.unlock();
      await app.settle();
      await begin();
      expect(find.text('ben@example.org'), findsOneWidget);
      expect(find.text('One\n\nTwo'), findsOneWidget);
    });

    testWidgets('without an account leads to one', (tester) async {
      final app = await _start(tester, FakeMailDesk(accounts: const []));
      await app.run(AppAction.newConversation);
      await app.settle();
      await tester.enterText(
        find.descendant(
          of: find.byType(NewChatDialog),
          matching: find.byType(EditableText),
        ),
        'ben@example.org',
      );
      await app.settle();
      await tester.tap(find.textContaining('Write a mail to'));
      await app.settle();
      expect(find.byType(MailAccountsDialog), findsOneWidget);
    });
  });

  for (final (size, scale, locale, brightness) in [
    (phone, 1.0, 'en', Brightness.light),
    (const Size(360, 740), 1.3, 'de', Brightness.dark),
    (const Size(360, 740), 2.0, 'de', Brightness.light),
    (desktop, 1.3, 'de', Brightness.dark),
  ]) {
    testWidgets('nothing is cut at ${size.width.round()}, $scale, $locale', (
      tester,
    ) async {
      final desk = _desk(
        mails: [
          FakeMailItem(
            'Your hut',
            raw: mailWith(
              hutMail((en, de) => locale == 'de' ? de : en),
              plain: 'Other words',
            ),
            time: _ago(1),
            isUnread: true,
            mark: SenderMark.notConfirmed,
            reasons: const [VerdictReason.noProof],
            answersTo: const MailContact('somebody.else@mail.example.com'),
            others: const [MailContact('ben@example.org', 'Ben')],
          ),
          FakeMailItem(
            'I bring the cheese and the potatoes.',
            time: _ago(300),
            isOwn: true,
            sending: MailSendState.notSent,
            problem: MailFailure.noConnection,
            files: {'list.pdf': List.filled(2000, 65)},
          ),
        ],
      );
      final app = await _start(
        tester,
        desk,
        size: size,
        textScale: scale,
        brightness: brightness,
        locale: Locale(locale),
      );
      expect(tester.takeException(), isNull);
      final name = 'mail-talk-${size.width.round()}-$scale';
      await app.picture('$name-list');
      await _open(app, shows: locale == 'de' ? 'Ofen' : 'stove');
      expect(tester.takeException(), isNull);
      await app.picture(name);
      final content = (app.phase as Unlocked).content;
      content.read(openChatProvider.notifier).open(null);
      await app.settle();
      desk
        ..accounts = const []
        ..hint = MailProviderHint(
          needsAppPassword: true,
          help: Uri.https('example.org', '/help'),
        )
        ..found = foundAt(
          incoming: 'imap.history.university.example.org',
          incomingFailure: MailFailure.wrongName,
          otherName: 'server17.hosting.example.net',
          didYouMean: 'server17.hosting.example.net',
          outgoingFailure: MailFailure.noConnection,
          strangers: const ['server17.hosting.example.net'],
        )
        ..tell();
      await app.run(AppAction.openAccount);
      await app.settle();
      await tapRow(app);
      final texts = lookupAppLocalizations(Locale(locale));
      await tester.enterText(_field(texts.mailField), ownMail);
      await tester.enterText(_field(texts.mailsPassword), 'four words');
      await tester.pump(AppDurations.base);
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.picture('$name-accounts');
      Future<void> go(String label) async {
        final button = find
            .byWidgetPredicate((w) => w is AppButton && _bare(w.label) == label)
            .last;
        await tester.ensureVisible(button);
        await app.settle();
        await tester.tap(button);
        await app.settle();
        expect(tester.takeException(), isNull);
      }

      await go(texts.mailsConnect);
      await app.picture('$name-servers');
      desk.typed = foundAt(
        strangers: const [
          'server17.hosting.example.net', 'server18.hosting.example.net', //
        ],
      );
      await go(texts.mailsUse('server17.hosting.example.net'));
      await go(texts.mailsConnect);
      await app.picture('$name-stranger');
      desk.addFailure = MailFailure.sendingRefused;
      await go(texts.mailsStrangerYes);
      // What it says can be seen without looking for it.
      final said = tester.getRect(find.text(texts.mailFailSending));
      expect(said.top, greaterThan(0));
      expect(said.top, lessThan(size.height - 100));
      await app.picture('$name-refused');
    });
  }
}

Future<void> tapRow(AppTester app) async {
  final row = find.byType(MailRow);
  await app.tester.ensureVisible(row);
  await app.settle();
  await app.tester.tap(row);
  await app.settle();
}
