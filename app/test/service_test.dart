// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/services/services_texts.dart';
import 'package:app/src/web_sign_in/web_sign_in.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_web.dart';

const _bot = Person('@photobot:example.org', 'Photos bridge bot');
const _service = ShownService(
  id: 'one',
  service: 'instagram',
  name: 'Photos',
  bot: '@photobot:example.org',
  canSignIn: true,
);
const _out = SignedOutService(
  id: 'one',
  service: 'instagram',
  name: 'Photos',
  account: 'anna_example',
  login: '17',
  chatId: 'talk',
);

/// How a name is written in the texts.
const _photos = '\u2068Photos\u2069';

Chat _chat(int number, {String? account = '17', bool isDirect = true}) => chat(
  'chat-$number',
  name: 'Person $number',
  people: ['Person $number'],
  isDirect: isDirect,
  contactId: isDirect ? '@instagram_$number:example.org' : null,
  last: message('See you at $number'),
  bridge: ChatBridge(
    id: 'one',
    account: account,
    service: 'instagram',
    name: 'Photos',
    bot: _bot,
    hidden: [_bot],
    people: {'@instagram_$number:example.org'},
  ),
);

FakeAccount _account({
  List<Chat>? chats,
  FakeConnection? connection,
  bool isOut = false,
}) {
  final account = FakeAccount(
    chats: chats ?? [_chat(1)],
    messages: {
      'chat-1': [message('See you')],
    },
  )..services.shown = const [_service];
  account.connections.all['one'] = connection ?? FakeConnection();
  if (isOut) _signOut(account);
  return account;
}

void _signOut(FakeAccount account) => account.services
  ..out = {
    'one': AccountsOut({'17'}, isAll: true),
  }
  ..signedOut = [_out];

void main() {
  setUpAll(loadPictureFont);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  Finder says(String text) => inDialog(find.textContaining(text));
  final window = find.byType(WebSignInPage);

  Future<(AppTester, FakeConnection)> open(
    WidgetTester tester,
    FakeAccount account, {
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account;
    await app.start(size: size);
    await app.unlock();
    await app.settle();
    return (app, account.connections.all['one']!);
  }

  Future<void> say(AppTester app, String label) =>
      app.tap(inDialog(find.widgetWithText(AppButton, label)));

  Future<void> give(AppTester app, Map<String, String> values) async {
    for (final MapEntry(:key, :value) in values.entries) {
      app.web.visit.set(key, value);
    }
    app.web.visit.go('https://www.service.test/home');
    await app.settle();
  }

  WebStep page(int id, {SignInProblem? problem}) =>
      WebStep(id: StepId(id), page: inventedPage(), problem: problem);

  Future<void> begin(AppTester app, FakeConnection connection) async {
    await say(app, 'Sign in again');
    connection.go(page(1));
    await app.settle();
  }

  testApp('from the line above the chats to an account that is back', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [
        login('17', name: 'anna_example', state: LoginState.signInAgain),
      ],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    expect(connection.calls, isEmpty, reason: 'nobody was asked yet');
    await app.press('Sign in again');
    expect(connection.calls, ['open']);
    expect(says('\u2068anna_example\u2069'), findsOneWidget);
    expect(says('Signed out'), findsOneWidget);
    expect(says('does not like unofficial apps'), findsOneWidget);
    expect(says('can read these chats'), findsOneWidget);
    expect(inDialog(find.byType(AppButton)), findsOneWidget);

    await say(app, 'Sign in again');
    expect(connection.calls.last, 'sign in 17');
    expect(says('prepares the sign-in'), findsOneWidget);
    expect(window, findsNothing);
    connection.go(page(1));
    await app.settle();
    expect(window, findsOneWidget);
    await give(app, {'session': 'secret-of-anna'});
    expect(window, findsNothing);
    expect(app.web.visit.isClosed, isTrue);
    expect(connection.given[1], {'session': 'secret-of-anna'});
    expect(find.textContaining('is connected'), findsNothing);
    expect(find.textContaining('secret-of-anna'), findsNothing);

    connection.go(
      SignInDone(
        id: const StepId(3),
        login: login('17', name: 'anna_example'),
      ),
    );
    await app.settle();
    expect(find.text('Photos is connected'), findsOneWidget);
    expect(says('one after the other'), findsOneWidget);
    await say(app, 'Done');
    expect(find.byType(AppDialog), findsNothing);
    expect(connection.calls.last, 'leave');
  });

  testApp('what changes behind the page is there when it closes', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final account = _account(connection: connection, isOut: true);
    final (app, _) = await open(tester, account);
    await app.tap(find.text('Person 1'));
    await app.press('Sign in again');
    await begin(app, connection);
    // Another device was faster.
    account.services
      ..out = const {}
      ..signedOut = const []
      ..arriving = 12;
    account.chats = [_chat(1), _chat(2)];
    await app.settle();
    await give(app, {'session': 'one'});
    expect(window, findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('not connected'), findsNothing);
  });

  testApp('without an account there is one button, and no word of again', (
    tester,
  ) async {
    final (app, connection) = await open(tester, _account());
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(says('No account of yours'), findsOneWidget);
    expect(find.text('Sign in again'), findsNothing);
    await app.tap(find.widgetWithText(AppButton, 'Sign in'));
    expect(connection.calls, ['open', 'sign in']);
  });

  testApp('each service leads to its accounts, and what is missing is named', (
    tester,
  ) async {
    final account = _account();
    account.services
      ..missing = ['Films', 'Letters']
      ..shown = const [
        _service,
        ShownService(
          id: 'two',
          service: 'two',
          name: 'Sounds',
          bot: '@soundbot:example.org',
          canSignIn: true,
          hasAccounts: true,
        ),
        ShownService(
          id: 'three',
          service: 'three',
          name: 'Papers',
          bot: '@paperbot:example.org',
          hasAccounts: true,
        ),
        // Nothing describes it, so there is no page that could only fail.
        ShownService(
          id: 'four',
          service: 'four',
          name: 'Stamps',
          bot: '@stampbot:example.org',
        ),
      ];
    final (app, _) = await open(tester, account);
    await app.run(AppAction.openServices);
    Finder row(String name, String text) => find.ancestor(
      of: inDialog(find.text(text)),
      matching: find.widgetWithText(AppRow, '\u2068$name\u2069'),
    );
    expect(
      row('Photos', 'Your account there, signing in and out'),
      findsOneWidget,
    );
    expect(row('Sounds', 'No chats from there yet. Sign in'), findsOneWidget);
    expect(
      row('Papers', 'Your account there, and signing out'),
      findsOneWidget,
    );
    expect(
      inDialog(find.widgetWithText(AppRow, '\u2068Stamps\u2069')),
      findsNothing,
    );
    expect(
      says('no sign yet of a connection to Films, Letters'),
      findsOneWidget,
    );
  });

  testApp('out of several accounts one is chosen, and none by itself', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [
        login('17', name: 'anna_example', state: LoginState.signInAgain),
        login('18', name: 'work', state: LoginState.signInAgain),
      ],
    );
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(says('Choose the one'), findsOneWidget);
    expect(find.text('Sign in again'), findsNothing);
    await app.tap(says('work'));
    await say(app, 'Sign in again');
    expect(connection.calls.last, 'sign in 18');
  });

  testApp('a service that waits in its own app says so', (tester) async {
    final connection = FakeConnection(
      logins: [
        BridgeLogin(
          id: const LoginId('17'),
          name: BridgeText('anna_example'),
          state: LoginState.signInAgain,
          help: LoginHelp.openApp,
        ),
      ],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    expect(says('Signing in again here does not help'), findsOneWidget);
    expect(
      tester
          .widget<AppButton>(
            inDialog(find.widgetWithText(AppButton, 'Sign in again')),
          )
          .kind,
      AppButtonKind.secondary,
    );
  });

  testApp('a sign-out that fails is said, and one that is gone is over', (
    tester,
  ) async {
    final connection = FakeConnection(logins: [login('17'), login('18')])
      ..signOutProblem = FailReason.noAnswer
      ..signsOut = false;
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    await app.tap(says('17'));
    await say(app, 'Sign out');
    await say(app, 'Sign out');
    expect(says('did not answer in time'), findsOneWidget);
    expect(
      connection.calls.where((c) => c.startsWith('sign out')),
      hasLength(1),
    );
    // The same answer is missing, but the list says it.
    connection.signsOut = true;
    await say(app, 'Sign out');
    expect(says('17\u2069 is signed out.'), findsOneWidget);
    expect(find.text('Sign out of Photos?'), findsNothing);
  });

  testApp('from a chat it is about the account of that chat', (tester) async {
    final connection = FakeConnection(
      logins: [
        login('16', name: 'work', state: LoginState.signInAgain),
        login('17', name: 'anna_example', state: LoginState.signInAgain),
      ],
    );
    final account = _account(connection: connection, isOut: true);
    final (app, _) = await open(tester, account);
    await app.tap(find.text('Person 1').first);
    await app.tap(
      find.descendant(
        of: find.widgetWithText(AppNoticeLine, '$_photos is not connected'),
        matching: find.byType(Text),
      ),
    );
    await say(app, 'Sign in again');
    expect(connection.calls.last, 'sign in 17');
  });

  testApp('what the account of a chat was is not another one', (tester) async {
    final connection = FakeConnection(
      logins: [login('16', name: 'work', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    // The one of this card is gone. Nobody signs in to the other by mistake.
    await say(app, 'Sign in');
    expect(connection.calls.last, 'sign in');
  });

  testApp('the question about an account goes with it', (tester) async {
    final connection = FakeConnection(logins: [login('17'), login('18')]);
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    await app.tap(says('17'));
    await say(app, 'Sign out');
    void list(List<BridgeLogin> logins) => connection.set(
      ConnectionNow(phase: ConnectionPhase.open, logins: logins),
    );
    list([login('18')]);
    await app.settle();
    expect(find.text('Sign out of Photos?'), findsNothing);
    list([login('17'), login('18')]);
    await app.settle();
    expect(find.text('Sign out of Photos?'), findsNothing);
  });

  testApp('whoever is told to sign in again can do so there', (tester) async {
    final connection = FakeConnection(
      logins: [
        BridgeLogin(
          id: const LoginId('17'),
          name: BridgeText('anna_example'),
          state: LoginState.interrupted,
          help: LoginHelp.signIn,
        ),
      ],
    );
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    await app.tap(says('anna_example'));
    await say(app, 'Sign in again');
    expect(connection.calls.last, 'sign in 17');
  });

  testApp('where only experts find a way, it is not denied', (tester) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    )..ways = [_allWays.last];
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(says('offers no way to sign in'), findsNothing);
    await app.tap(says('17'));
    await say(app, 'Sign in again');
    expect(find.text('For experts'), findsOneWidget);
    await app.tap(says('With a token'));
    expect(connection.calls.last, 'sign in 17');
  });

  testApp('an account says why one cannot sign in to it here', (tester) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    )..ways = const [];
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    await app.tap(says('17'));
    expect(says('offers no way to sign in'), findsOneWidget);
  });

  testApp('a new code that did not get away is said', (tester) async {
    final connection = FakeConnection();
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    connection
      ..go(
        AskStep(
          id: const StepId(1),
          fields: [
            SignInField(
              id: 'entry',
              kind: FieldKind.code,
              label: _FieldName.code,
            ),
          ],
          wishes: const {StepWish.sendAgain: WishWay.bridge},
        ),
      )
      ..isBroken = true;
    await app.settle();
    await app.tap(inDialog(find.byType(AppButton)).first);
    expect(connection.wished, [StepWish.sendAgain]);
    expect(says('The line to your server broke'), findsOneWidget);
    await app.tap(inDialog(find.byType(AppButton)).first);
    expect(says('The line to your server broke'), findsNothing);
  });

  testApp('no way at all, and a code that nobody could scan, are said', (
    tester,
  ) async {
    final connection = FakeConnection()..ways = const [];
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(says('offers no way to sign in'), findsOneWidget);
    expect(inDialog(find.byType(AppButton)), findsNothing);
    for (final (id, content) in [(1, ''), (2, 'secret' * 400)]) {
      connection.go(
        ShowStep(
          id: StepId(id),
          kind: ShowKind.qr,
          data: Secret(content),
          revision: 1,
        ),
      );
      await app.settle();
      expect(says('empty or too long'), findsOneWidget);
      expect(find.byType(AppScanCode), findsNothing);
      expect(says('secret'), findsNothing);
    }
    await say(app, 'Cancel');
    expect(connection.calls.last, 'cancel');
  });

  testApp('what an earlier sign-in has left is said at once', (tester) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    )..go(null, leftovers: const Leftovers(refused: 1));
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    expect(says('does not let the app delete'), findsOneWidget);
    expect(says('Signed out'), findsOneWidget);
  });

  testApp('cancelled in the window, it is cancelled at the bridge', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    )..cancels = CancelResult.mayRunOutLater;
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await begin(app, connection);
    await app.tap(
      find.descendant(of: window, matching: find.bySemanticsLabel('Cancel')),
    );
    expect(window, findsNothing);
    expect(app.web.visit.isClosed, isTrue);
    expect(connection.calls.last, 'cancel');
    expect(says('Nothing was connected'), findsOneWidget);
    expect(says('runs out by itself'), findsOneWidget);
    expect(connection.given, isEmpty);
    // And once more from there.
    await begin(app, connection);
    expect(app.web.visits, hasLength(2));
    await give(app, {'session': 'second'});
    expect(connection.given.values.single, {'session': 'second'});
  });

  testApp('the window goes when the bridge does not wait any more', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await begin(app, connection);
    connection.go(
      const SignInFailed(id: StepId(2), reason: FailReason.expired),
    );
    await app.settle();
    expect(window, findsNothing);
    expect(app.web.visit.isClosed, isTrue);
    expect(connection.calls, isNot(contains('cancel')));
    expect(says('It took too long'), findsOneWidget);
    await say(app, 'Try again');
    expect(connection.calls.last, 'sign in 17');
  });

  testApp('closing and coming back finds the step, a lock ends the page', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await begin(app, connection);
    await give(app, {'session': 'one'});
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.byType(AppDialog), findsNothing);
    connection.go(
      AskStep(
        id: const StepId(4),
        fields: [
          SignInField(
            id: 'entry',
            kind: FieldKind.code,
            label: _FieldName.code,
          ),
        ],
      ),
    );
    await app.settle();
    expect(find.byType(AppDialog), findsNothing, reason: 'never by itself');
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(find.text('Enter the code'), findsOneWidget);
    // Back at the page, the user opens it again.
    connection.go(page(5));
    await app.settle();
    expect(window, findsNothing);
    await say(app, 'Open the page');
    expect(window, findsOneWidget);
    final visit = app.web.visit;
    await app.lock();
    expect(visit.isClosed, isTrue);
    expect(window, findsNothing);
  });

  testApp('a second factor: a slip, a refusal and the right code', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await begin(app, connection);
    await give(app, {'session': 'one'});
    AskStep ask(int id, {SignInProblem? problem}) => AskStep(
      id: StepId(id),
      problem: problem,
      fields: [
        SignInField(id: 'entry', kind: FieldKind.code, label: _FieldName.code),
      ],
    );
    connection
      ..go(ask(4))
      ..refusal = EntryProblem.isOwnKey;
    await app.settle();
    final field = inDialog(find.byType(EditableText));
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await tester.enterText(field, '98765');
    await say(app, 'Continue');
    expect(says('looks like a recovery key'), findsOneWidget);
    expect(connection.given, hasLength(1));
    await say(app, 'Continue');
    expect(connection.given[4], {'entry': '98765'});
    connection.go(ask(6, problem: const SignInProblem(FailReason.wrongInput)));
    await app.settle();
    expect(says('was not accepted'), findsOneWidget);
    expect(
      tester.widget<EditableText>(field).controller.text,
      isEmpty,
      reason: 'another question',
    );
    await tester.enterText(field, '12345');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.settle();
    expect(connection.given[6], {'entry': '12345'});
  });

  testApp('a line that breaks is said, and nothing is kept', (tester) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await begin(app, connection);
    connection.isBroken = true;
    await give(app, {'session': 'one'});
    expect(window, findsNothing);
    expect(says('line to your server broke'), findsOneWidget);
    expect(connection.given, isEmpty);
    await say(app, 'Open the page');
    expect(app.web.visits, hasLength(2));
    await give(app, {'session': 'two'});
    expect(connection.given[1], {'session': 'two'});
  });

  testApp('a choice, and a password that nobody can read', (tester) async {
    final connection = FakeConnection(logins: [login('17')]);
    final (app, _) = await open(tester, _account(connection: connection));
    connection.now = const ConnectionNow(phase: ConnectionPhase.open);
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    connection.go(
      AskStep(
        id: const StepId(1),
        fields: [
          SignInField(
            id: 'way',
            kind: FieldKind.choice,
            label: BridgeText('Method'),
            options: [
              FieldOption('sms', BridgeText('By SMS')),
              FieldOption('app', BridgeText('With an app')),
            ],
          ),
        ],
      ),
    );
    await app.settle();
    expect(find.text('Choose how to go on'), findsOneWidget);
    await app.tap(says('With an app'));
    await say(app, 'Continue');
    expect(connection.given[1], {'way': 'app'});
    connection.go(
      AskStep(
        id: const StepId(3),
        fields: [
          SignInField(
            id: 'entry',
            kind: FieldKind.password,
            label: _FieldName.password,
          ),
        ],
      ),
    );
    await app.settle();
    expect(
      tester
          .widget<EditableText>(inDialog(find.byType(EditableText)))
          .obscureText,
      isTrue,
    );
    await say(app, 'Cancel');
    expect(connection.calls.last, 'cancel');
  });

  testApp('one from elsewhere is ended only with a yes', (tester) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await say(app, 'Sign in again');
    connection.go(const SignInFailed(id: StepId(1), reason: FailReason.busy));
    await app.settle();
    expect(says('still open'), findsOneWidget);
    // Enter does not end it.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(connection.calls, isNot(contains(contains('end the other'))));
    await say(app, 'Sign in again');
    connection.go(const SignInFailed(id: StepId(2), reason: FailReason.busy));
    await app.settle();
    await say(app, 'End that and sign in here');
    expect(connection.calls.last, 'sign in 17 and end the other');
  });

  testApp('another account than the one that was meant is said', (
    tester,
  ) async {
    final connection = FakeConnection(
      logins: [
        login('17', name: 'anna_example', state: LoginState.signInAgain),
      ],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    expect(says('takes the place of this one'), findsOneWidget);
    await begin(app, connection);
    await give(app, {'session': 'one'});
    connection.go(
      SignInDone(
        id: const StepId(3),
        login: login('18', name: 'work'),
      ),
      leftovers: const Leftovers(refused: 1),
    );
    await app.settle();
    expect(
      says('another account than \u2068anna_example\u2069'),
      findsOneWidget,
    );
    expect(says('does not let the app delete'), findsOneWidget);
  });

  testApp('the key of the bot is compared before anything is entered', (
    tester,
  ) async {
    final connection = FakeConnection()
      ..problem = ContactProblem.botNotChecked
      ..devices = const [
        BotDevice(
          id: 'BOTDEVICE',
          fingerprint: 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG',
          isSigned: false,
          mayRead: false,
        ),
      ];
    final (app, _) = await open(tester, _account(connection: connection));
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(says('Nobody has confirmed the key'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Sign in'), findsNothing);
    await say(app, 'Compare the key by hand');
    expect(says('BOTDEVICE'), findsOneWidget);
    connection.isThere = false;
    await say(app, 'They are the same');
    expect(says('has changed'), findsOneWidget);
    await say(app, 'Cancel');
    connection.isThere = true;
    await say(app, 'Compare the key by hand');
    await say(app, 'They are the same');
    expect(connection.calls, contains('check BOTDEVICE'));
    expect(find.widgetWithText(AppButton, 'Sign in'), findsOneWidget);
  });

  testApp('where no page can be shown, it says where', (tester) async {
    final connection = FakeConnection();
    final account = _account(connection: connection);
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = account
      ..web.abilities = const WebAbilities.none(WebLack.engineIsTooOpen);
    await app.start();
    await app.unlock();
    await app.settle();
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
    expect(says('cannot be shown safely here'), findsOneWidget);
    expect(says('on a Mac, an iPhone'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Sign in'), findsNothing);
  });

  for (final (what, source, where) in [
    ('a header of a request', WebSource.header, 'on a computer with Linux'),
    ('something stored', WebSource.storage, 'on any other device yet either'),
  ]) {
    testApp('a page that has to give $what: said before anything opens', (
      tester,
    ) async {
      final connection = FakeConnection(
        page: inventedPage(
          values: [
            WebValue(
              id: 'session',
              places: [WebPlace(source: source, key: 'session')],
            ),
          ],
        ),
      );
      final account = _account(connection: connection);
      final app = await AppTester.create(tester);
      await app.createVault();
      app
        ..account = account
        // As on an iPhone and a Mac.
        ..web.abilities = WebAbilities.onApple;
      await app.start();
      await app.unlock();
      await app.settle();
      await app.run(AppAction.openServices);
      await app.tap(inDialog(find.widgetWithText(AppRow, _photos)));
      expect(says('cannot be read on this device'), findsOneWidget);
      expect(says(where), findsOneWidget);
      expect(find.widgetWithText(AppButton, 'Sign in'), findsNothing);
      expect(connection.calls, ['open']);
      expect(app.web.visits, isEmpty);
    });
  }

  testApp('a part of the page from elsewhere is named', (tester) async {
    final connection = FakeConnection(
      logins: [login('17', state: LoginState.signInAgain)],
    );
    final (app, _) = await open(
      tester,
      _account(connection: connection, isOut: true),
    );
    await app.press('Sign in again');
    await begin(app, connection);
    app.web.visit
      ..go('https://www.service.test/check')
      ..go('https://www.captcha.test/frame', isFrame: true);
    await app.settle();
    final line = find.textContaining('www.captcha.test was not opened. If');
    expect(line, findsOneWidget);
    await app.tap(line);
    expect(find.textContaining('something from www.captcha'), findsOneWidget);
    expect(
      find.textContaining('finish the check in the app of'),
      findsOneWidget,
    );
    // So that no page lies about what it was.
    app.web.visit.go('https://www.other.test/');
    await app.settle();
    expect(find.textContaining('to open www.other.test'), findsOneWidget);
  });

  test('a page for a computer is asked for on a computer alone', () async {
    for (final (platform, isDesktop) in [
      (TargetPlatform.macOS, true),
      (TargetPlatform.iOS, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final engine = FakeWebEngine();
      final signIn = WebSignIn(page: inventedPage(), engine: engine);
      await signIn.start();
      expect(engine.visit.wishes.asDesktop, isDesktop, reason: '$platform');
      signIn.dispose();
    }
    debugDefaultTargetPlatformOverride = null;
  });

  group('not connected is said', () {
    final row = find.textContaining('Not connected');

    testApp('in the rows and in the chat, and goes at once', (tester) async {
      final account = _account(
        chats: [
          _chat(1),
          _chat(2, account: '18'),
          _chat(3, account: null),
        ],
      );
      final (app, connection) = await open(tester, account);
      expect(row, findsNothing);
      account.services.out = {
        'one': AccountsOut({'17'}, isAll: false),
      };
      await app.settle();
      // Neither the chat of the other account nor one that nobody can tell.
      expect(row, findsOneWidget);
      await app.tap(find.text('Person 1'));
      final line = find.widgetWithText(
        AppNoticeLine,
        '$_photos is not connected',
      );
      expect(line, findsOneWidget);
      expect(
        tester.widget<AppTitlePill>(find.byType(AppTitlePill)).subtitle,
        '$_photos is not connected',
      );
      await app.tap(find.descendant(of: line, matching: find.byType(Text)));
      expect(connection.calls, ['open']);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      account.services.out = const {};
      await app.settle();
      expect(row, findsNothing);
      expect(line, findsNothing);
    });

    testApp('of a service only if no account there works', (tester) async {
      final account = _account();
      final (app, _) = await open(tester, account);
      await app.run(AppAction.openServices);
      for (final isAll in [false, true]) {
        account.services.out = {
          'one': AccountsOut({'18'}, isAll: isAll),
        };
        await app.settle();
        expect(inDialog(row), isAll ? findsOneWidget : findsNothing);
      }
    });

    testApp('never for a service that has stopped', (tester) async {
      final account = _account()
        ..services.out = {
          'one': AccountsOut({'17'}, isAll: true),
        };
      final (app, _) = await open(tester, account);
      account.services.shown = [
        ShownService(
          id: 'one',
          service: 'instagram',
          name: 'Photos',
          bot: _bot.id,
          canSignIn: true,
          stop: ServiceStop(hasOtherIdentity: true),
        ),
      ];
      await app.tap(find.text('Person 1'));
      expect(find.byType(AppTitlePill), findsOneWidget);
      expect(find.textContaining('is not connected'), findsNothing);
    });
  });

  test('every way to end has a sentence of its own in both languages', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final texts = lookupAppLocalizations(locale);
      final fails = [
        for (final reason in FailReason.values)
          texts.failReason(reason, 'Photos'),
      ];
      final contacts = [
        for (final problem in ContactProblem.values)
          texts.contactProblem(problem),
      ];
      final entries = [
        for (final problem in EntryProblem.values) texts.entryProblem(problem),
      ];
      final states = [
        for (final state in LoginState.values) texts.loginState(state),
      ];
      final wishes = [
        for (final wish in StepWish.values)
          for (final way in WishWay.values) texts.stepWish(wish, way),
      ];
      final helps = [
        for (final help in LoginHelp.values)
          if (help != LoginHelp.nothing) texts.loginHelp(help, 'Photos')!,
      ];
      expect(texts.loginHelp(LoginHelp.nothing, 'Photos'), isNull);
      for (final all in [contacts, entries, wishes, helps]) {
        expect(all.toSet(), hasLength(all.length));
      }
      // Three of them say the same as the contact does.
      expect(fails.toSet(), hasLength(fails.length));
      for (final text in [
        ...[...fails, ...contacts, ...entries, ...states],
        ...[...wishes, ...helps, texts.serviceCheckDone('Photos')],
      ]) {
        expect(text.trim(), isNotEmpty);
        expect(text, isNot(contains('{')));
      }
      expect(texts.serviceRisk(RiskLevel.raised, 'Photos'), isNotNull);
      expect(texts.serviceRisk(RiskLevel.high, 'Photos'), isNotNull);
    }
  });

  for (final look in [
    ...looks,
    (
      name: 'phone-double',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.dark,
    ),
  ]) {
    testWidgets(
      'pictures, ${look.name}',
      (tester) async {
        final connection = FakeConnection(
          logins: [
            login('17', name: 'anna_example', state: LoginState.signInAgain),
          ],
        );
        final account = _account(
          chats: [for (var i = 1; i <= 20; i++) _chat(i, isDirect: i % 4 != 0)],
          connection: connection,
          isOut: true,
        );
        final app = await AppTester.create(tester);
        await app.createVault();
        app
          ..account = account
          ..suspendsInBackground = look.size != desktop;
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        await app.settle();
        final texts = lookupAppLocalizations(look.locale);
        Future<void> shot(String name) =>
            app.picture('service $name ${look.name}', isCut: true);
        await shot('list');
        await app.run(AppAction.openServices);
        await shot('services');
        await app.tap(inDialog(find.widgetWithText(AppRow, _photos)).first);
        await shot('accounts');
        await say(app, texts.serviceSignInAgain);
        await shot('waits');
        await app.tester.pump(const Duration(seconds: 4));
        await shot('waits long');
        connection.go(page(1));
        await app.settle();
        await shot('page');
        await give(app, {'session': 'one'});
        connection.go(
          AskStep(
            id: const StepId(4),
            problem: const SignInProblem(FailReason.wrongInput),
            instructions: BridgeText('Enter the code from your app'),
            fields: [
              SignInField(
                id: 'entry',
                kind: FieldKind.code,
                label: _FieldName.code,
              ),
            ],
          ),
        );
        await app.settle();
        await shot('code');
        connection.go(
          SignInFailed(
            id: const StepId(5),
            reason: FailReason.bridgeError,
            text: _FieldName.words,
          ),
        );
        await app.settle();
        await shot('failed');
        connection.go(
          SignInDone(
            id: const StepId(6),
            login: login('17', name: 'anna_example'),
          ),
        );
        await app.settle();
        await shot('done');
        connection
          ..logins = [login('17', name: 'anna_example')]
          ..ways = _allWays
          ..page = null
          ..leave();
        await connection.open();
        await app.settle();
        await shot('several ways');
        await say(app, texts.serviceOtherWay);
        await shot('ways');
        await app.tap(says(texts.serviceWayToken));
        AskStep phone(int id, StepWish? wish) => AskStep(
          id: StepId(id),
          fields: [
            SignInField(
              id: 'entry',
              kind: FieldKind.phone,
              label: _FieldName.code,
            ),
          ],
          wishes: {?wish: WishWay.anew},
        );
        connection.go(phone(7, null));
        await app.settle();
        await tester.enterText(
          inDialog(find.byType(EditableText)),
          '+1 (555) 010-0100',
        );
        await app.settle();
        await shot('number');
        await tester.enterText(inDialog(find.byType(EditableText)), '0170 1');
        await app.settle();
        final whole = Scrollable.of(
          tester.element(inDialog(find.text(texts.next))),
        ).position;
        whole.jumpTo(whole.maxScrollExtent);
        await app.settle();
        await say(app, texts.next);
        await shot('number bad');
        // With large text the button is far below what is wrong.
        final slip = tester.getRect(says(texts.servicePhoneBad));
        expect(slip.top, greaterThan(0));
        expect(slip.top, lessThan(look.size.height * 0.8));
        connection.go(
          AskStep(
            id: const StepId(8),
            instructions: BridgeText('Enter the code from your messages'),
            fields: [
              SignInField(
                id: 'entry',
                kind: FieldKind.code,
                label: _FieldName.code,
              ),
            ],
            wishes: const {
              StepWish.back: WishWay.anew,
              StepWish.sendAgain: WishWay.anew,
            },
          ),
        );
        await app.settle();
        await shot('code with wishes');
        await say(app, texts.serviceNewCode);
        await shot('anew');
        connection.go(
          ShowStep(
            id: const StepId(9),
            kind: ShowKind.code,
            data: const Secret('ABCD-EFGH'),
            revision: 1,
            instructions: BridgeText('Input the pairing code in the app'),
            expiresAt: DateTime.now().add(const Duration(minutes: 10)),
            wishes: const {StepWish.back: WishWay.anew},
          ),
        );
        await app.settle();
        await shot('pairing');
        connection.go(
          const SignInFailed(
            id: StepId(10),
            reason: FailReason.needsOtherMethod,
          ),
        );
        await app.settle();
        await shot('failed other way');
        connection.leave();
        await connection.open();
        await app.settle();
        await app.tap(says('anna_example'));
        await shot('account');
        await say(app, texts.serviceSignOut);
        await shot('sign out');
        connection.ways = _allWays.take(1).toList();
        await say(app, texts.serviceSignOut);
        await shot('signed out');
        await say(app, texts.serviceSignIn);
        if (look.size != desktop) {
          await shot('other screen');
          await say(app, texts.serviceScreenShow);
        }
        connection.go(
          ShowStep(
            id: const StepId(11),
            kind: ShowKind.qr,
            data: Secret('example://link?${'uuid=invented&key=Zm9v' * 7}'),
            revision: 1,
            instructions: BridgeText('Scan the code with the app'),
          ),
        );
        await app.settle();
        await shot('scan');
        connection.go(null);
        await app.settle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await app.tap(find.text('Person 1').first);
        await shot('chat');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }

  // Where the same once more does harm, or cannot end in another way.
  const isFinal = {
    ...{FailReason.captcha, FailReason.busy, FailReason.tooManyAccounts},
    ...{FailReason.alreadySignedIn, FailReason.notSignedIn},
    ...{FailReason.notAllowed, FailReason.notFound},
    ...{FailReason.limitedByService, FailReason.needsOtherMethod},
    ...{FailReason.notSupported, FailReason.deviceNotTrusted},
    ...{FailReason.noAnswer, FailReason.chatNotSafe},
    ...{FailReason.otherBridge, FailReason.notConfirmed},
    // Said on the page of the accounts, which has the button to begin.
    FailReason.cancelled,
  };
  for (final reason in FailReason.values) {
    testApp('after ${reason.name} the page says it and leads on', (
      tester,
    ) async {
      final connection = FakeConnection(
        logins: [login('17', state: LoginState.signInAgain)],
      );
      final (app, _) = await open(
        tester,
        _account(connection: connection, isOut: true),
      );
      await app.press('Sign in again');
      await say(app, 'Sign in again');
      connection.go(
        SignInFailed(
          id: const StepId(1),
          reason: reason,
          text: _FieldName.words,
        ),
      );
      await app.settle();
      final texts = lookupAppLocalizations(const Locale('en'));
      expect(says(texts.failReason(reason, _photos)), findsOneWidget);
      expect(find.textContaining('is connected'), findsNothing);
      expect(
        inDialog(find.widgetWithText(AppButton, 'Try again')),
        isFinal.contains(reason) ? findsNothing : findsOneWidget,
      );
      expect(
        says('Checkpoint'),
        saysMore(reason) ? findsOneWidget : findsNothing,
      );
    });
  }
}

const _allWays = [
  SignInMethod(id: 'scan', kind: SignInKind.qr, isRecommended: true),
  SignInMethod(id: 'phone', kind: SignInKind.phone),
  SignInMethod(id: 'login', kind: SignInKind.password),
  SignInMethod(id: 'bot', kind: SignInKind.token, isForExperts: true),
];

/// Words of a bridge that a test can use as constants.
abstract final class _FieldName {
  static final code = BridgeText('Code');
  static final password = BridgeText('Password');
  static final words = BridgeText('Checkpoint required');
}
