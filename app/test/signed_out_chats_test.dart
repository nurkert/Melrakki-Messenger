// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_tile.dart';
import 'package:app/src/home/home_screen.dart';
import 'package:app/src/services/signed_out_chats.dart';
import 'package:app_bridges/app_bridges.dart' show LoginState;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _bot = Person('@photobot:example.org', 'Photos bridge bot');
const _service = ShownService(
  id: 'one',
  service: 'instagram',
  name: 'Photos',
  bot: '@photobot:example.org',
  canSignIn: true,
  hasAccounts: true,
);
final _before = DateTime.now().subtract(const Duration(hours: 2));
final _out = _before.add(const Duration(hours: 1));

Message _old(int number) => message(
  'See you at $number',
  sender: '@instagram_$number:example.org',
  time: _before,
);

Chat _chat(int number, {String? account = '17', Message? last}) => chat(
  'chat-$number',
  people: ['Person $number'],
  contactId: '@instagram_$number:example.org',
  last: last ?? _old(number),
  unread: 2,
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

AccountsOut _gone(Set<String> logins, {bool isAll = true}) => AccountsOut(
  logins,
  isAll: isAll,
  since: {for (final login in logins) login: _out},
);

/// Two chats of one account, one of another, one that nobody can tell, and one
/// without a service.
List<Chat> _chats() => [
  _chat(1),
  _chat(2),
  _chat(3, account: '18'),
  _chat(4, account: null),
  chat('plain', people: ['Ben'], last: message('Hello')),
];

void main() {
  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  final hide = find.widgetWithText(AppButton, 'Hide');

  late FakeAccount account;
  late FakeConnection connection;

  void make(List<Chat> chats, Map<String, AccountsOut> out) {
    account = FakeAccount(
      chats: chats,
      messages: {
        for (var i = 1; i < 5; i++) 'chat-$i': [message('See you')],
      },
    );
    account.services
      ..shown = const [_service]
      ..out = out;
    connection = account.connections.all['one'] = FakeConnection(
      logins: [
        login('17', name: 'anna_example'),
        login('18', name: 'work'),
      ],
    );
  }

  Future<AppTester> open(
    WidgetTester tester, {
    Map<String, AccountsOut> out = const {},
  }) async {
    make(_chats(), out);
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account;
    await app.start(size: desktop);
    await app.unlock();
    await app.settle();
    return app;
  }

  /// Locks and opens again. Then nobody has said anything yet.
  Future<void> again(AppTester app) async {
    await app.lock();
    make(account.chats, const {});
    app.account = account;
    await app.unlock();
    await app.settle();
  }

  ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(HomeScreen)),
    listen: false,
  );

  Set<String> listed(WidgetTester tester) => {
    for (final tile in tester.widgetList<ChatTile>(find.byType(ChatTile)))
      if (!tile.isAway) tile.chat.id,
  };

  testApp('one card offers it, and only the chats of that account go', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.textContaining('signed out of'), findsNothing);
    account.services.out = {
      'one': _gone({'17'}, isAll: false),
    };
    await app.settle();
    expect(
      find.text('You are signed out of \u2068Photos\u2069'),
      findsOneWidget,
    );
    expect(find.textContaining('nothing is deleted'), findsOneWidget);
    await app.tap(hide);
    expect(listed(tester), {'chat-3', 'chat-4', 'plain'});
    expect(hide, findsNothing);
    expect(
      [
        for (final chat in container(tester).read(reachableChatsProvider))
          chat.id,
      ],
      ['chat-3', 'chat-4', 'plain'],
      reason: 'nothing is sent on into them',
    );
    expect(account.calls.where((call) => call.contains('leave')), isEmpty);

    // The search still finds them, and one that is open stands in the list.
    container(tester).read(chatSearchProvider.notifier).search('Person 1');
    await app.settle();
    expect(listed(tester), contains('chat-1'));
    container(tester).read(openChatProvider.notifier).open('chat-1');
    await app.settle();
    expect(listed(tester), {'chat-1', 'chat-3', 'chat-4', 'plain'});
    container(tester).read(openChatProvider.notifier).open('plain');
    await app.settle();
    expect(listed(tester), {'chat-3', 'chat-4', 'plain'});

    await again(app);
    expect(listed(tester), {'chat-3', 'chat-4', 'plain'});
    // Nor does an old word count that comes before the newer one.
    account.services.signedIn = {
      'one': {'17': _before},
    };
    await app.settle();
    expect(listed(tester), hasLength(3));
    // The other account was always there.
    account.services.signedIn = {
      'one': {'18': DateTime.now()},
    };
    await app.settle();
    expect(listed(tester), hasLength(3));
    account.services.signedIn = {
      'one': {'17': DateTime.now()},
    };
    await app.settle();
    expect(listed(tester), hasLength(5));
  });

  testApp('later is an answer, until the account was there in between', (
    tester,
  ) async {
    final out = {
      'one': _gone({'17', '18'}),
    };
    final app = await open(tester, out: out);
    expect(find.textContaining('4 chats from there'), findsOneWidget);
    await app.press('Later');
    expect(find.textContaining('signed out of'), findsNothing);
    expect(listed(tester), hasLength(5));
    account.services
      ..out = const {}
      ..signedIn = {
        'one': {'17': DateTime.now(), '18': DateTime.now()},
      };
    await app.settle();
    account.services
      ..signedIn = const {}
      ..out = out;
    await app.settle();
    expect(find.textContaining('4 chats from there'), findsOneWidget);
  });

  testApp('a message brings its chat back, and only that', (tester) async {
    final app = await open(
      tester,
      out: {
        'one': _gone({'17', '18'}),
      },
    );
    await app.press('Hide');
    expect(listed(tester), {'plain'});
    // The same again, and a time at the service that lies before.
    account.chats = [
      for (final chat in account.chats)
        chat.id == 'chat-2' ? _chat(2, last: _old(2)) : chat,
    ];
    await app.settle();
    expect(listed(tester), {'chat-2', 'plain'});
    await again(app);
    expect(listed(tester), {'chat-2', 'plain'});
    // Any account could be the one of the chat that says none.
    account.services.signedIn = {
      'one': {'18': DateTime.now()},
    };
    await app.settle();
    expect(listed(tester), {'chat-2', 'chat-3', 'chat-4', 'plain'});
  });

  testApp('a service that is taken away leaves no chat behind', (tester) async {
    final app = await open(
      tester,
      out: {
        'one': _gone({'17', '18'}),
      },
    );
    await app.press('Hide');
    expect(listed(tester), {'plain'});
    account.services.shown = const [];
    await app.settle();
    expect(listed(tester), hasLength(5));
  });

  testApp('the page of the service hides them and shows them again', (
    tester,
  ) async {
    final app = await open(
      tester,
      out: {
        'one': _gone({'17'}, isAll: false),
      },
    );
    await app.press('Later');
    await app.run(AppAction.openServices);
    await app.tap(
      inDialog(find.widgetWithText(AppRow, '\u2068Photos\u2069')).first,
    );
    await app.picture('signed out hide');
    await app.tap(inDialog(find.text('Hide 2 chats')));
    await app.picture('signed out show');
    expect(listed(tester), {'chat-3', 'chat-4', 'plain'});
    await app.tap(inDialog(find.text('Show 2 hidden chats again')));
    expect(listed(tester), hasLength(5));
    expect(inDialog(find.text('Hide 2 chats')), findsOneWidget);
  });

  testApp('from a chat to signing out, which offers it at once', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Person 1'));
    await app.run(AppAction.chatDetails);
    await app.picture('signed out chat info');
    await app.tap(inDialog(find.text('Your account at \u2068Photos\u2069')));
    expect(
      inDialog(find.text('To sign out, open the account.')),
      findsOneWidget,
    );
    await app.tap(inDialog(find.text('\u2068anna_example\u2069')));
    await app.tap(inDialog(find.widgetWithText(AppButton, 'Sign out')));
    // What the bridge has said by then.
    account.services.out = {
      'one': _gone({'17'}, isAll: false),
    };
    await app.tap(inDialog(find.widgetWithText(AppButton, 'Sign out')));
    expect(connection.calls, contains('sign out 17'));
    expect(inDialog(find.textContaining('is signed out.')), findsOneWidget);
    expect(hide, findsNothing, reason: 'the page asks, no card does');
    await app.tap(inDialog(find.text('Hide 2 chats')));
    // The open one stays until somebody goes on.
    expect(listed(tester), {'chat-1', 'chat-3', 'chat-4', 'plain'});
  });

  testApp('signed out by the service: that is said first, then it is offered', (
    tester,
  ) async {
    final app = await open(
      tester,
      out: {
        'one': _gone({'17'}, isAll: false),
      },
    );
    account.services.signedOut = const [
      SignedOutService(
        id: 'one',
        service: 'instagram',
        name: 'Photos',
        account: 'anna_example',
        login: '17',
        chatId: 'talk',
      ),
    ];
    connection.logins = [
      login('17', name: 'anna_example', state: LoginState.signInAgain),
    ];
    await app.settle();
    expect(find.textContaining('has signed you out'), findsOneWidget);
    expect(hide, findsNothing);
    await app.press('Got it');
    await app.tap(hide);
    expect(listed(tester), {'chat-3', 'chat-4', 'plain'});
    expect(find.textContaining('signed you out'), findsNothing);
    expect(find.textContaining('signed out of'), findsNothing);
  });

  test('what is kept is read as it was, and nonsense is nothing', () {
    final decision = SignedOutDecision(
      accounts: {
        'one': {'17': DateTime.fromMillisecondsSinceEpoch(5, isUtc: true)},
      },
      asked: {
        'one': {'': DateTime.fromMillisecondsSinceEpoch(6, isUtc: true)},
      },
      chats: {
        'a': (
          service: 'one',
          account: null,
          since: (
            time: DateTime.fromMillisecondsSinceEpoch(7, isUtc: true),
            message: null,
          ),
        ),
      },
    );
    final again = SignedOutDecision.read(decision.write());
    expect(again.accounts, decision.accounts);
    expect(again.asked, decision.asked);
    expect(again.chats, decision.chats);
    expect(const SignedOutDecision().write(), isNull);
    for (final odd in [null, '', 'x', '[]', '{"chats":3}', '{"accounts":1}']) {
      expect(SignedOutDecision.read(odd).chats, isEmpty);
    }
  });
}
