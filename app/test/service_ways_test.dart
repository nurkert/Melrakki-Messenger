// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/services/service_ways.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// The bot of the package itself, so that the screens stand on the real thing.
import '../../packages/app_bridges/test/invented_bot.dart';
import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _name = '\u2068Example\u2069';

String _file(String path) =>
    File('../packages/app_bridges/$path').readAsStringSync();

/// The invented service, with [logins] in place of the ways its profile knows.
ProfileBook _book(List<Map<String, Object?>> logins) {
  final example =
      jsonDecode(_file('test/data/example.json')) as Map<String, Object?>;
  return ProfileBook.read({
    'mautrix-bridgev2.json': _file('profiles/mautrix-bridgev2.json'),
    'example.json': jsonEncode({...example, 'logins': logins}),
  });
}

const _logins = <Map<String, Object?>>[
  {'flow': 'phone', 'kind': 'phone'},
  {'flow': 'code', 'kind': 'phone'},
];
const _scan = <Map<String, Object?>>[
  {'flow': 'qr', 'kind': 'qr', 'recommended': true},
];
const _offered = {'phone': 'Get a code by SMS', 'code': 'Pair with a code'};

final class _Chats implements BotChats {
  _Chats(this.bot);
  final InventedBot bot;

  @override
  Future<BotChatOpening> open(
    String _, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  }) async => BotChatOpened(bot, isNew: false);

  @override
  Future<List<BotDevice>> botDevices(String bot) async => const [];

  @override
  Future<bool> checkByHand(String bot, BotDevice device) async => true;
}

/// The screens over the real connection to an invented bot. What the app does is
/// what a person does; what the bot says is what a bot of the framework says.
final class _World {
  _World(this.app, this.bot, this.connections, this.connection);

  final AppTester app;
  final InventedBot bot;
  final OpenConnections connections;
  final BridgeConnection connection;

  static Future<_World> open(
    WidgetTester tester, {
    Map<String, String> accounts = const {},
    List<Map<String, Object?>> logins = _logins,
    Map<String, String> ways = _offered,
    bool hasPage = false,
    bool isPhone = false,
  }) async {
    final bot = InventedBot(accounts: {...accounts})
      ..ways = ways
      ..hasPage = hasPage
      ..hasNewWay = false;
    final book = _book(logins);
    final (registry, bridge) = await confirmedForTest(
      bot: InventedBot.bot,
      book: book,
    );
    final connections = OpenConnections(
      registry: () => registry,
      profiles: () async => book,
      chats: _Chats(bot),
      looksLikeOwnKey: (entry) => entry.startsWith('EsTx'),
      now: () => bot.time,
    );
    final account = FakeAccount(chats: [chat('one', name: 'Anna')])
      ..services.shown = [
        ShownService(
          id: bridge.id.value,
          service: 'example',
          name: 'Example',
          bot: InventedBot.bot,
          canSignIn: book['example']!.hasWayHere,
          hasAccounts: true,
        ),
      ];
    final connection = connections[bridge.id]!;
    account.connections.real[bridge.id.value] = connection;
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = account
      ..suspendsInBackground = isPhone
      ..clock = () => bot.time;
    await app.start(size: isPhone ? const Size(390, 844) : desktop);
    await app.unlock();
    await app.settle();
    final world = _World(app, bot, connections, connection);
    await world.look();
    return world;
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  Finder says(String text) => inDialog(find.textContaining(text));
  Finder button(String label) =>
      inDialog(find.widgetWithText(AppButton, label));
  Finder get field => inDialog(find.byType(EditableText));

  /// The bot has had its time. No wait for the clock of the computer.
  Future<void> wait([int seconds = 10]) async {
    for (var i = 0; i < seconds; i++) {
      await app.tester.pump(const Duration(seconds: 1));
    }
    await app.settle();
  }

  Future<void> look() async {
    await app.run(AppAction.openServices);
    await app.tap(inDialog(find.widgetWithText(AppRow, _name)));
    await wait();
  }

  Future<void> press(String label) async {
    await app.tap(button(label));
    await wait();
  }

  Future<void> enter(String text) async {
    await app.tester.enterText(field, text);
    await press('Continue');
  }

  String get typed => app.tester.widget<EditableText>(field).controller.text;

  /// Nothing that was entered or shown is left in the chat or on the screen.
  Future<void> expectClean(Iterable<String> values) async {
    unawaited(connections.close(patience: const Duration(seconds: 1)));
    // The bot of the test looks once more for its last code.
    await wait(25);
    for (final message in bot.messages.values) {
      if (message.isDeleted) continue;
      for (final value in values) {
        expect(message.body, isNot(contains(value)));
      }
    }
    for (final value in values) {
      expect(find.textContaining(value), findsNothing);
    }
  }
}

void main() {
  setUpAll(loadPictureFont);

  testApp('a number, a code and a password, each wrong once', (tester) async {
    final world = await _World.open(tester);
    expect(world.says('No account of yours'), findsOneWidget);
    await world.press('Sign in');
    expect(find.text('What is your telephone number?'), findsOneWidget);
    // Which country is meant is not guessed, and nothing has left.
    final before = world.bot.sent.length;
    await world.enter('0170 1234567');
    expect(world.says('Begin with the code of the country'), findsOneWidget);
    expect(world.bot.sent, hasLength(before));
    // Nor is one sent that nobody could have.
    await world.enter('+49 0171 1234567');
    expect(world.says('Leave out the 0'), findsOneWidget);
    expect(world.bot.sent, hasLength(before));
    await tester.enterText(world.field, '+1 (555) 010-0100');
    await world.app.settle();
    expect(world.says('+1 555 010 0100'), findsOneWidget);
    await world.press('Continue');
    expect(world.bot.sent.last, '+15550100100');

    expect(find.text('Enter the code'), findsOneWidget);
    await world.enter('98765');
    expect(world.says('was not accepted'), findsOneWidget);
    expect(world.typed, isEmpty);
    await world.enter('12345');
    expect(find.text('Enter the password'), findsOneWidget);
    await world.enter('wrong horse');
    expect(world.says('was not accepted'), findsOneWidget);
    expect(find.textContaining('is connected'), findsNothing);
    await world.enter('right horse');
    expect(find.text('Example is connected'), findsOneWidget);
    expect(world.bot.accounts, {'15550100': 'CONNECTED'});
    await world.expectClean([
      ...['+15550100100', '98765', '12345', 'wrong horse', 'right horse'],
    ]);
  });

  testApp('a code to type on the phone, beside an account that was there', (
    tester,
  ) async {
    final world = await _World.open(
      tester,
      accounts: {'15550199': 'CONNECTED'},
    );
    expect(world.button('Add an account'), findsOneWidget);
    await world.press('Another way');
    // Both ask for a number, so the words of the bridge tell them apart.
    await world.app.tap(world.says('Pair with a code'));
    await world.wait();
    await tester.enterText(world.field, '+15550100100');
    await world.app.tap(world.button('Continue'));
    await world.wait(2);
    expect(find.text('Enter this code at Example'), findsOneWidget);
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.bySemanticsLabel('A B C D - E F G H'), findsOneWidget);
    expect(world.says('runs out soon'), findsOneWidget);
    expect(find.textContaining('is connected'), findsNothing);
    // Whoever closes this finds it again.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await world.app.settle();
    expect(find.text('ABCD-EFGH'), findsNothing);
    await world.wait();
    await world.look();
    expect(find.text('Example is connected'), findsOneWidget);
    expect(world.says('15550100'), findsWidgets);
    await world.expectClean(['ABCD-EFGH']);
  });

  testApp('an account that was there proves nothing', (tester) async {
    final world = await _World.open(
      tester,
      accounts: {'15550100': 'CONNECTED'},
    );
    await world.press('Another way');
    await world.app.tap(world.says('Pair with a code'));
    await world.wait();
    // The bot claims it, and its list is the same as before.
    world.bot.worksAtOnce = true;
    await world.enter('+15550100100');
    await world.wait(60);
    expect(find.textContaining('Example is connected'), findsNothing);
    await tester.pump(const Duration(minutes: 12));
    await world.wait();
    expect(find.text('Example was not connected'), findsOneWidget);
    await world.expectClean(['ABCD-EFGH']);
  });

  testApp('cancelled while the code is shown, it is over at the bot too', (
    tester,
  ) async {
    final world = await _World.open(tester);
    await world.press('Another way');
    await world.app.tap(world.says('Pair with a code'));
    await world.wait();
    await tester.enterText(world.field, '+15550100100');
    await world.app.tap(world.button('Continue'));
    await world.wait(2);
    await world.press('Cancel');
    expect(world.says('Nothing was connected'), findsOneWidget);
    expect(world.bot.isSignInOpen, isFalse);
    expect(world.bot.accounts, isEmpty);
    await world.expectClean(['ABCD-EFGH', '+15550100100']);
  });

  testApp('nobody answers in time, and the same way begins again', (
    tester,
  ) async {
    final world = await _World.open(tester);
    await world.press('Sign in');
    await world.enter('+15550100100');
    await tester.enterText(world.field, '123');
    await tester.pump(const Duration(minutes: 16));
    await world.wait();
    expect(world.says('It took too long'), findsOneWidget);
    expect(find.textContaining('123'), findsNothing);
    final before = world.bot.sent.length;
    await world.wait(60);
    expect(world.bot.sent, hasLength(before), reason: 'never by itself');
    await world.press('Try again');
    expect(world.bot.sent.last, 'login phone');
    await world.expectClean(['+15550100100']);
  });

  testApp('a bridge that was started again in the middle has lost it', (
    tester,
  ) async {
    final world = await _World.open(tester);
    await world.press('Sign in');
    await world.enter('+15550100100');
    world.bot.restart();
    await world.enter('12345');
    expect(world.says('has lost the sign-in'), findsOneWidget);
    expect(world.bot.sent.where((one) => one == '12345'), hasLength(1));
    await world.expectClean(['+15550100100', '12345']);
  });

  testApp('a new code and a new beginning ask first', (tester) async {
    final world = await _World.open(tester);
    await world.press('Sign in');
    expect(world.button('Start again'), findsNothing, reason: 'the beginning');
    await world.enter('+1 555 010 0100');
    final before = world.bot.sent.length;
    await world.press('Get a new code');
    expect(world.says('you enter everything once more'), findsOneWidget);
    expect(world.bot.sent, hasLength(before));
    await world.press('Cancel');
    expect(find.text('Enter the code'), findsOneWidget);
    expect(world.bot.sent, hasLength(before));
    await world.press('Get a new code');
    await world.press('Get a new code');
    expect(world.bot.sent, contains('cancel'));
    expect(find.text('What is your telephone number?'), findsOneWidget);
    // A name is not typed again. It is sent only by the button.
    expect(world.typed, '+1 555 010 0100');
    expect(world.bot.sent.last, 'login phone');
    await world.expectClean(['+15550100100']);
  });

  group('a code to scan', () {
    final code = find.byType(AppScanCode);
    Future<_World> scan(
      WidgetTester tester, {
      Map<String, String> ways = const {'qr': 'Scan a QR code'},
      bool isPhone = false,
    }) => _World.open(
      tester,
      logins: [..._scan, if (ways.length > 1) ..._logins],
      ways: ways,
      isPhone: isPhone,
    );
    void shows(WidgetTester tester, int number) {
      final squares = tester.widget<AppScanCode>(code).squares;
      final right = ScanSquares.of(
        'https://example.com/link#invented-$number',
      )!;
      expect(squares.count, right.count);
      for (var row = 0; row < right.count; row++) {
        for (var column = 0; column < right.count; column++) {
          expect(squares.isDark(row, column), right.isDark(row, column));
        }
      }
    }

    testApp('stands there at once, renews in its place, and leads on', (
      tester,
    ) async {
      final world = await scan(tester);
      await world.app.tap(world.button('Sign in'));
      await world.wait(3);
      expect(find.text('Scan this code with Example'), findsOneWidget);
      shows(tester, 1);
      final place = tester.getRect(code);
      expect(find.bySemanticsLabel('Code to scan with $_name'), findsOneWidget);
      // Neither the words nor the tree nor a screen reader has its content.
      final handle = tester.ensureSemantics();
      await tester.pump();
      for (final all in [
        tester.binding.rootElement!.toStringDeep(),
        tester
            .binding
            .renderViews
            .first
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!
            .toStringDeep(),
      ]) {
        expect(all, isNot(contains('invented')));
      }
      handle.dispose();
      await world.wait(20);
      shows(tester, 2);
      expect(tester.getRect(code), place);
      await world.wait(40);
      expect(code, findsNothing);
      await world.enter('right horse');
      expect(find.text('Example is connected'), findsOneWidget);
      await world.expectClean(['#invented', 'right horse']);
    });

    testApp('runs out with its sentence', (tester) async {
      final world = await scan(tester);
      world.bot.nextAccount = 'nobody';
      await world.app.tap(world.button('Sign in'));
      await world.wait(70);
      expect(world.says('It took too long'), findsOneWidget);
      expect(code, findsNothing);
      final before = world.bot.sent.length;
      await world.wait(60);
      expect(world.bot.sent, hasLength(before));
      await world.expectClean(['#invented']);
    });

    testApp('goes when it is cancelled', (tester) async {
      final world = await scan(tester);
      await world.app.tap(world.button('Sign in'));
      await world.wait(3);
      await world.press('Cancel');
      expect(code, findsNothing);
      expect(world.says('Nothing was connected'), findsOneWidget);
      expect(world.bot.isSignInOpen, isFalse);
      await world.expectClean(['#invented']);
    });

    testApp('goes with the lock', (tester) async {
      final world = await scan(tester);
      await world.app.tap(world.button('Sign in'));
      await world.wait(3);
      expect(code, findsOneWidget);
      await world.app.lock();
      expect(code, findsNothing);
      await world.expectClean(['#invented']);
      expect(world.connection.now.step, isNot(isA<ShowStep>()));
    });

    testApp(
      'on a phone the other screen comes first, and out of sight there '
      'is nothing',
      platform: TargetPlatform.iOS,
      (tester) async {
        final world = await scan(tester, isPhone: true);
        final before = world.bot.sent.length;
        await world.press('Sign in');
        expect(find.text('The code needs another screen'), findsOneWidget);
        expect(
          world.says('on a computer, or on a second phone'),
          findsOneWidget,
        );
        expect(world.bot.sent, hasLength(before), reason: 'no code runs out');
        await world.app.tap(world.button('Show the code here'));
        await world.wait(3);
        shows(tester, 1);
        final spoken = find.semantics.byLabel('Code to scan with $_name');
        bool isPainted() => tester
            .widget<Visibility>(
              find.ancestor(of: code, matching: find.byType(Visibility)).first,
            )
            .visible;
        expect(spoken, findsOneWidget);
        expect(isPainted(), isTrue);
        // The phone shows its open apps.
        final place = tester.getRect(code);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(spoken, findsNothing);
        expect(isPainted(), isFalse);
        expect(tester.getRect(code), place);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(isPainted(), isTrue);
        await world.expectClean(['#invented']);
      },
    );

    testApp(
      'comes last on a phone where there is another way',
      platform: TargetPlatform.iOS,
      (tester) async {
        final world = await scan(
          tester,
          ways: const {'qr': 'Scan a QR code', 'phone': 'Get a code by SMS'},
          isPhone: true,
        );
        await world.press('Sign in');
        expect(find.text('What is your telephone number?'), findsOneWidget);
        await world.expectClean(const []);
      },
    );

    testApp('comes first on a computer', (tester) async {
      final world = await scan(
        tester,
        ways: const {'qr': 'Scan a QR code', 'phone': 'Get a code by SMS'},
      );
      await world.app.tap(world.button('Sign in'));
      await world.wait(3);
      expect(code, findsOneWidget);
      await world.expectClean(['#invented']);
    });
  });

  testApp('a passkey ends the sign-in, and another way is offered', (
    tester,
  ) async {
    final world = await _World.open(
      tester,
      ways: const {'code': 'Pair with a code', 'passkey': 'The new way'},
    );
    await world.press('Another way');
    await world.app.tap(world.says('The new way'));
    await world.wait();
    expect(world.says('does not offer this way'), findsOneWidget);
    expect(world.bot.isSignInOpen, isFalse);
    await world.press('Another way');
    await world.app.tap(world.says('With your telephone number'));
    await world.wait();
    expect(find.text('What is your telephone number?'), findsOneWidget);
    await world.expectClean(const []);
  });

  testApp('the page of the service comes before a password', (tester) async {
    final world = await _World.open(
      tester,
      logins: const [
        {'flow': 'login', 'kind': 'password', 'recommended': true},
        {'flow': 'page', 'kind': 'web'},
      ],
      ways: const {'login': 'With a password'},
      hasPage: true,
    );
    await world.press('Sign in');
    expect(world.bot.sent.last, 'login page');
    expect(find.byType(WebSignInPage), findsOneWidget);
    await world.expectClean(const []);
  });

  testApp('on a phone it says before what leaving does', (tester) async {
    final world = await _World.open(tester, isPhone: true);
    await world.press('Sign in');
    expect(world.says('sign in on a computer instead'), findsOneWidget);
    await world.expectClean(const []);
  });

  group('signing out', () {
    Future<_World> asked(WidgetTester tester) async {
      final world = await _World.open(
        tester,
        accounts: {'15550199': 'CONNECTED', '15550100': 'BAD_CREDENTIALS'},
      );
      await world.app.tap(
        world.inDialog(find.widgetWithText(AppRow, '\u2068+15550199\u2069')),
      );
      expect(world.says('Connected'), findsOneWidget);
      await world.press('Sign out');
      expect(find.text('Sign out of Example?'), findsOneWidget);
      return world;
    }

    testApp('asks once, and the list says that it is done', (tester) async {
      final world = await asked(tester);
      // Enter does not do it.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await world.wait();
      expect(world.bot.accounts, contains('15550199'));
      await world.press('Sign out');
      await world.press('Sign out');
      expect(world.bot.accounts.keys, ['15550100']);
      expect(world.says('15550199\u2069 is signed out'), findsOneWidget);
      expect(world.button('Sign in again'), findsOneWidget);
      expect(
        world.bot.sent.where((one) => one.startsWith('logout')),
        hasLength(1),
      );
      await world.expectClean(const []);
    });

    testApp('without an answer it claims nothing and repeats nothing', (
      tester,
    ) async {
      final world = await asked(tester);
      world.bot.isSilent = true;
      await world.app.tap(world.button('Sign out'));
      await world.wait(20);
      expect(world.says('You can close this, it goes on'), findsOneWidget);
      await world.wait(400);
      expect(find.textContaining('is signed out.'), findsNothing);
      expect(world.says('You can close this'), findsNothing);
      expect(world.says('did not answer in time'), findsOneWidget);
      expect(
        world.bot.sent.where((one) => one.startsWith('logout')).length,
        lessThan(2),
      );
      await world.expectClean(const []);
    });
  });

  testApp('a list that was not understood in full proves no sign-out', (
    tester,
  ) async {
    final world = await _World.open(
      tester,
      accounts: {'15550199': 'CONNECTED', '15550100': 'CONNECTED'},
    );
    await world.app.tap(
      world.inDialog(find.widgetWithText(AppRow, '\u2068+15550199\u2069')),
    );
    await world.press('Sign out');
    int lists() => world.bot.sent.where((one) => one == 'list-logins').length;
    final before = lists();
    world.bot.isSilent = true;
    await world.app.tap(world.button('Sign out'));
    world.bot.accounts
      ..remove('15550199')
      ..['what is this'] = 'CONNECTED';
    // The answers to the sign-out and to the question after it are lost.
    for (var i = 0; i < 300 && lists() == before; i++) {
      await world.wait(1);
    }
    world.bot.isSilent = false;
    await world.wait(200);
    expect(find.textContaining('is signed out.'), findsNothing);
    expect(world.button('Sign out'), findsNothing, reason: 'nothing to press');
    await world.expectClean(const []);
  });

  test('every way to sign in has a name and a text in both languages', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final texts = lookupAppLocalizations(locale);
      final all = [
        for (final kind in SignInKind.values) texts.signInWay(kind, 'Example'),
      ];
      expect(all.map((one) => one.$1).toSet(), hasLength(all.length));
      for (final (title, text) in all) {
        expect(title.trim(), isNotEmpty);
        expect(text.trim(), isNotEmpty);
      }
    }
  });
}
