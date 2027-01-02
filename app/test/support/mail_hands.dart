// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/sync/account_line.dart' show SyncTimes;
import 'package:app_mail/src/unsubscribe/one_click.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart' show Database;

import '../../../packages/app_mail/test/support/mail_servers.dart';
import 'app_tester.dart';
import 'fake_account.dart';
import 'other_program.dart';
import 'real_time_desk.dart';

export 'package:app_mail/src/sync/account_line.dart' show SyncTimes;

export '../../../packages/app_mail/test/support/mail_servers.dart'
    show Fault, control, noServers, password, server, someone, stateOf;

export 'app_tester.dart';
export 'other_program.dart';

final class _Files implements MailDatabases {
  _Files(this._session);

  final VaultSession _session;

  @override
  Future<Database> open(String name) => _session.openDatabase(name);

  @override
  int? freeSpace() => _session.freeSpace();

  @override
  Future<SearchIndex> openIndex(String name) => _session.openSearchIndex(name);

  @override
  Future<void> delete(String name) => _session.deleteDatabase(name);
}

/// Widget tests answer every question to the web themselves, also those to the
/// control of the test servers.
final class _RealWeb extends HttpOverrides {}

/// A conversation by mail as the list shows it.
typedef ShownRow = ({
  String name,
  String preview,
  int unread,
  KeptPlace? place,
});

/// A text that is just [text] to whoever reads it, or fits to it from its
/// beginning.
Finder words(Pattern text) => find.byWidgetPredicate((w) {
  if (w is! Text) return false;
  final said = bare(w.data ?? w.textSpan?.toPlainText() ?? '');
  return text is String ? said == text : text.matchAsPrefix(said) != null;
});

/// [text] without the signs that hold a name of somebody else together.
String bare(String text) => text.replaceAll(RegExp('[\u2066-\u2069]'), '');

Finder said(String text) => find.textContaining(text, findRichText: true);

Finder field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
  matching: find.byType(EditableText),
);

/// The whole app with the real mail below it, a real vault and the servers of
/// `tool/with_mail_server.sh`, used as a person does: by pressing what stands on
/// the screen and reading what it says. Never by asking the mail itself.
final class MailHands {
  MailHands._(this.tester, this.me);

  /// An app that is unlocked, and [me] with an empty mailbox. Nothing is known
  /// of it here yet, see [addAccount].
  static Future<MailHands> open(
    WidgetTester tester, {
    Duration undo = const Duration(seconds: 1),
    Size size = desktop,
    List<Chat> chats = const [],
    KeyRecords Function()? keys,
    Future<OneClickEnd> Function(Uri address)? oneClick,
    String at = 'IMAPS',
    SyncTimes times = quickTimes,
  }) async {
    final hands = MailHands._(tester, someone('anna'))
      ..undo = undo
      .._at = at
      .._times = times
      .._size = size
      .._chats = chats
      .._keys = keys
      .._oneClick = oneClick;
    await hands._begin(await AppTester.create(tester, readsMailsApart: true));
    await hands.app.createVault();
    await hands._start();
    return hands;
  }

  final WidgetTester tester;
  final String me;
  late AppTester app;
  final time = RealTime();

  /// How long something waits before the server hears of it. Counts from the
  /// next unlock on.
  Duration undo = Duration.zero;

  /// The server that receives, by its name in server/mail/README.md.
  String _at = 'IMAPS';
  SyncTimes _times = quickTimes;
  Size _size = desktop;
  List<Chat> _chats = const [];
  KeyRecords Function()? _keys;
  Future<OneClickEnd> Function(Uri address)? _oneClick;

  /// Nobody else is ever looked for, such as the servers of a domain. Another
  /// name is one that no name server knows.
  static Future<ConnectionTask<Socket>> _dial(String host, int port) =>
      host == 'localhost'
      ? Socket.startConnect(host, port)
      : throw const SocketException('Failed host lookup');

  Future<void> _begin(AppTester next) async {
    app = next;
    addTearDown(() async {
      if (next.container != null) await lock();
      expect(time.faults, isEmpty, reason: 'nobody has caught it');
    });
    next
      ..newAccount = (() => FakeAccount(chats: _chats))
      ..openMail = (session) => RealTimeDesk.open(
        time,
        () => openDesk(
          _Files(session),
          undo: undo,
          times: _times,
          keys: _keys?.call(),
          oneClick: _oneClick,
          dial: _dial,
        ),
      );
  }

  /// A way to one of the servers that the test can cut, such as `imaps`.
  Future<Line> line(String to) async {
    final line = await real(() => Line.open(to));
    addTearDown(() => real(line.close));
    return line;
  }

  Future<void> _start() async {
    await app.start(size: _size);
    await unlock();
  }

  // Waiting

  /// Something outside of the app, such as a server or the disk.
  Future<T> real<T>(Future<T> Function() work) async {
    late T result;
    Object? problem;
    StackTrace? where;
    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        try {
          result = await work();
        } on Object catch (error, stack) {
          (problem, where) = (error, stack);
        }
      }, _RealWeb()),
    );
    if (problem case final problem?) {
      Error.throwWithStackTrace(problem, where!);
    }
    return result;
  }

  /// Lets a moment pass, the same for the servers and for the screen.
  Future<void> _moment() async {
    final clock = Stopwatch()..start();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(clock.elapsed);
  }

  /// Waits until [isSo], however busy the computer is, and for the animations
  /// that follow. The end is only there for a test with a fault.
  Future<void> comes(String what, FutureOr<bool> Function() isSo) async {
    final clock = Stopwatch()..start();
    while (!await isSo()) {
      if (clock.elapsed > const Duration(seconds: 60)) {
        fail('It never came: $what\n${describe()}');
      }
      await _moment();
    }
    await app.settle();
  }

  Future<void> shows(String text) =>
      comes('"$text"', () => said(text).evaluate().isNotEmpty);

  Future<void> hides(String text) =>
      comes('no "$text"', () => said(text).evaluate().isEmpty);

  /// What stands on the screen, and what nobody has caught.
  String describe() => [
    'on the screen:',
    for (final text in tester.widgetList<RichText>(find.byType(RichText)))
      '  ${text.text.toPlainText()}',
    ...time.faults,
  ].join('\n');

  // The app

  Future<void> unlock() async {
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await comes('the app is open', () => app.phase is Unlocked);
  }

  Future<void> lock() async {
    var isClosed = false;
    unawaited(app.controller!.lock());
    unawaited(app.controller!.closed.whenComplete(() => isClosed = true));
    await comes('every file is closed', () => isClosed);
  }

  /// Ends the program and starts it again with the same files.
  Future<void> restart() async {
    await lock();
    final before = app;
    await tester.pumpWidget(const SizedBox());
    before.container!.dispose();
    before.container = null;
    await _begin(
      await AppTester.create(tester, at: before.root, readsMailsApart: true),
    );
    app.openKeys = before.openKeys;
    await _start();
  }

  Future<void> press(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await app.settle();
  }

  /// Presses what says [text], once it is there: most of what a press brings
  /// comes from the vault.
  Future<void> pressText(Pattern text) async {
    await comes(
      '"$text" to press',
      () => words(text).hitTestable().evaluate().isNotEmpty,
    );
    await press(words(text).hitTestable().last);
  }

  /// One after the other. One that still waits for something stays until then.
  Future<void> closeDialogs() => comes('the dialogs are closed', () async {
    if (find.byType(AppDialog).evaluate().isEmpty) return true;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    return find.byType(AppDialog).evaluate().isEmpty;
  });

  // The account

  Future<void> openAccounts() async {
    await app.run(AppAction.openAccount);
    await press(find.byType(MailRow));
  }

  /// In the dialog for a new account: the address, the password, and the servers
  /// by hand, because nobody knows those of a test.
  Future<void> typeAccount({
    required String word,
    int? incoming,
    int? outgoing,
  }) async {
    await tester.enterText(field('Email address'), me);
    await tester.enterText(field('Password'), word);
    await pressText('Sign in');
    await pressText('Enter the servers');
    await comes(
      'the question for the servers',
      () => field('Server for receiving (IMAP)').evaluate().isNotEmpty,
    );
    await tester.enterText(
      field('Server for receiving (IMAP)'),
      'localhost:${incoming ?? server(_at).port}',
    );
    await tester.enterText(
      field('Server for sending (SMTP)'),
      'localhost:${outgoing ?? server('SMTPS').port}',
    );
    await pressText('Sign in');
  }

  /// The whole way from the list and back to it.
  Future<void> addAccount({int? incoming, int? outgoing}) async {
    await openAccounts();
    await typeAccount(word: password, incoming: incoming, outgoing: outgoing);
    await isConnected();
    await closeDialogs();
  }

  /// In the dialog with the accounts.
  Future<void> isConnected() => comes(
    'the account is connected',
    () => find
        .descendant(
          of: find.byType(MailAccountsDialog),
          matching: find.text('Connected'),
        )
        .evaluate()
        .isNotEmpty,
  );

  // The list

  List<ShownRow> get rows => [
    for (final tile in find.byType(MailTile).evaluate())
      for (final one
          in find
              .descendant(
                of: find.byElementPredicate((e) => e == tile),
                matching: find.byWidgetPredicate(
                  (w) => w is AppConversationTile || w is AppPinnedTile,
                ),
              )
              .evaluate())
        switch (one.widget) {
          AppConversationTile(:final name, :final preview, :final unread) => (
            name: bare(name),
            preview: preview,
            unread: unread,
            place: null,
          ),
          AppPinnedTile(:final name, :final spoken, :final unread) => (
            name: bare(name),
            preview: spoken.join(' '),
            unread: unread,
            place: (tile.widget as MailTile).talk.kept,
          ),
          _ => throw StateError('no tile'),
        },
  ];

  List<String> get names => [for (final row in rows) row.name];

  ShownRow? row(String name) =>
      rows.where((row) => row.name == name).firstOrNull;

  Finder tile(String name) => find.byWidgetPredicate(
    (w) =>
        w is AppConversationTile && bare(w.name) == name ||
        w is AppPinnedTile && bare(w.name) == name,
  );

  Future<void> openTalk(String name) async {
    await comes('the row of $name', () => row(name) != null);
    await press(tile(name));
    await comes('its mails', () => cards.isNotEmpty);
  }

  /// Opens the menu of a row and presses [entry] in it. A menu says what held
  /// when it was opened, so one that came too early is opened again.
  Future<void> inMenu(String name, Pattern entry) async {
    await comes('the row of $name', () => row(name) != null);
    await _inMenuAt(() => tile(name), entry);
  }

  Future<void> _inMenuAt(Finder Function() place, Pattern entry) async {
    await comes('"$entry" in the menu', () async {
      await tester.ensureVisible(place());
      await tester.pump();
      isTouchPlatform
          ? await tester.longPress(place())
          : await tester.tap(place(), buttons: kSecondaryButton);
      await app.settle();
      if (words(entry).hitTestable().evaluate().isNotEmpty) return true;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      return false;
    });
    await press(words(entry).hitTestable().last);
  }

  /// In the dialog that makes one of several: chooses [name] and joins.
  Future<void> joinWith(String name) async {
    Finder row() => find
        .descendant(of: find.byType(AppPersonRow), matching: words(name))
        .hitTestable();
    await comes('$name to choose', () => row().evaluate().isNotEmpty);
    // Whoever has the same name is chosen already.
    final button = RegExp(r'^Join 2 conversations$');
    if (words(button).evaluate().isEmpty) await press(row().first);
    await pressText(button);
    await comes(
      'the dialog is closed',
      () => find.byType(AppDialog).evaluate().isEmpty,
    );
  }

  /// Moves a finger on the row by [way], to the end if that is positive.
  Future<void> swipe(String name, double way) async {
    await comes('the row of $name', () => row(name) != null);
    await tester.timedDrag(
      tile(name),
      Offset(way, 0),
      const Duration(milliseconds: 400),
    );
    await app.settle();
  }

  /// On a phone, where the list is a step back.
  Future<void> goBack() async {
    await press(find.byType(BackCorner));
    await comes('the list', () => rows.isNotEmpty);
  }

  /// Closes the conversation, as a press on the one that is open does on no
  /// computer. So that what follows is not read at once.
  Future<void> leaveTalk() async {
    (app.phase as Unlocked).content.read(openChatProvider.notifier).open(null);
    await app.settle();
  }

  // A conversation

  /// The cards that are built, the newest last.
  List<AppMailCard> get cards => [
    ...tester.widgetList<AppMailCard>(
      find.byType(AppMailCard, skipOffstage: false),
    ),
  ];

  Finder card(String text) =>
      find.ancestor(of: said(text), matching: find.byType(AppMailCard));

  /// The words of mails on their cards, which are as wide as the conversation
  /// itself. Not where an answer repeats them above its own.
  Finder onCards(String text) => find.descendant(
    of: find.byType(AppMailCard),
    matching: find.byElementPredicate(
      (e) => switch (e.widget) {
        RichText(text: final said) =>
          said.toPlainText().contains(text) &&
              e.findAncestorWidgetOfExactType<AppQuote>() == null,
        _ => false,
      },
    ),
  );

  Finder onCard(String text) => onCards(text).first;

  /// The same for the mail that says [text].
  Future<void> inMenuOf(String text, Pattern entry) =>
      _inMenuAt(() => onCard(text), entry);

  Finder get composer => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );

  String get typed => tester.widget<EditableText>(composer).controller.text;

  Future<void> send(String text) async {
    await tester.enterText(composer, text);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
  }

  // The others

  /// What [user] does in another program.
  Future<T> elsewhere<T>(
    Future<T> Function(OtherProgram program) work, {
    String? user,
  }) => real(() async {
    final program = await OtherProgram.open(user ?? me, at: _at);
    try {
      return await work(program);
    } finally {
      program.close();
    }
  });

  /// A mail that comes now, behind everything that is there. Servers count in
  /// whole seconds, so it waits for the next one.
  Future<void> arrives(Uint8List mail) async {
    await nextSecond();
    await elsewhere((program) => program.put(mail));
  }

  Future<void> nextSecond() {
    int second() => DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final before = second();
    return comes('the next second', () => second() > before);
  }

  /// Brings [mails] into the inbox of [me], the first one as the oldest: each of
  /// them has come a minute before the next, and the last a minute ago.
  Future<void> bring(List<Uint8List> mails, {bool isSeen = false}) =>
      elsewhere((program) async {
        for (final (i, mail) in mails.indexed) {
          await program.put(
            mail,
            ago: Duration(minutes: mails.length - i),
            isSeen: isSeen,
          );
        }
      });

  Future<List<String>> subjectsIn(String folder, {String? user}) => elsewhere(
    user: user,
    (program) async => [
      for (final mail in await program.mails(folder)) mail.subject,
    ],
  );

  /// How many mails of the inbox the server itself knows as read.
  Future<int> seenThere() => real(
    () async => [
      for (final flags in await stateOf(me, 'INBOX'))
        if (flags.contains(r'\Seen')) flags,
    ].length,
  );
}

var _letters = 0;

/// An invented mail with the head of a real one.
Uint8List letter({
  required String from,
  String to = 'Anna <anna@example.org>',
  required String subject,
  String body = '',
  String? type,
  Map<String, String> head = const {},
  String? id,
  String? answers,
}) => utf8.encode(
  [
    'From: $from',
    'To: $to',
    'Subject: $subject',
    'Message-ID: <${id ?? newId()}>',
    if (answers != null) ...[
      'In-Reply-To: <$answers>',
      'References: <$answers>',
    ],
    'Date: Tue, 01 Dec 2026 12:00:00 +0000',
    'MIME-Version: 1.0',
    for (final MapEntry(:key, :value) in head.entries) '$key: $value',
    'Content-Type: ${type ?? 'text/plain; charset=utf-8'}',
    '',
    body.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'),
  ].join('\r\n'),
);

String newId() =>
    '${_letters++}.${DateTime.now().microsecondsSinceEpoch}@mail.example';

/// Both versions of a mail and [files], as newsletters and programs send them.
Uint8List letterOfParts({
  required String from,
  required String subject,
  String? plain,
  String? html,
  Map<String, (String type, List<int> bytes)> files = const {},
  Map<String, String> head = const {},
  String? id,
}) {
  String coded(String type, List<int> bytes, [String more = '']) {
    final text = base64.encode(bytes);
    final lines = [
      for (var i = 0; i < text.length; i += 76)
        text.substring(i, i + 76 > text.length ? text.length : i + 76),
    ];
    return 'Content-Type: $type\n${more}Content-Transfer-Encoding: base64\n\n'
        '${lines.join('\n')}\n';
  }

  final words = [
    if (plain != null) coded('text/plain; charset=utf-8', utf8.encode(plain)),
    if (html != null) coded('text/html; charset=utf-8', utf8.encode(html)),
  ].map((part) => '--words\n$part').join();
  return letter(
    from: from,
    subject: subject,
    head: head,
    id: id,
    type: 'multipart/mixed; boundary="all"',
    body: [
      '--all\nContent-Type: multipart/alternative; boundary="words"\n\n'
          '$words--words--\n',
      for (final MapEntry(key: name, value: (type, bytes)) in files.entries)
        '--all\n${coded('$type; name="$name"', bytes, 'Content-Disposition: attachment; filename="$name"\n')}',
      '--all--\n',
    ].join(),
  );
}
