// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/notices/system_notices.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show EditableText, Locale;
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart' show allDone;

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');

ShownService _shown({ServiceStop? stop}) => ShownService(
  id: 'one',
  service: 'whatsapp',
  name: 'WhatsApp',
  bot: _bot.id,
  stop: stop,
);

const _out = SignedOutService(
  id: 'telegram-1',
  service: 'whatsapp',
  name: 'WhatsApp',
  account: '+49 151 0000 0000',
  login: '15550100',
  chatId: 'talk',
);

List<FoundService> _six() => [
  foundService('whatsapp', 'WhatsApp', chats: 184, isReserved: true),
  foundService('signal', 'Signal', chats: 23, isAtLeast: true),
  foundService('telegram', 'Telegram', accounts: ['Anna']),
  foundService('instagram', 'Instagram'),
  foundService('discord', 'Discord'),
  foundService('linkedin', 'LinkedIn', chats: 1),
];

FoundService _doubtful() => foundService(
  'signal',
  'Signal',
  bot: '@mallory:example.org',
  doubts: {ServiceDoubt.unusualName, ServiceDoubt.several},
);

FakeAccount _account() => FakeAccount(
  chats: [
    chat(
      'lena',
      name: 'Lena',
      isDirect: false,
      people: ['Lena', _bot.name],
      last: message('See you'),
    ),
  ],
  messages: {
    'talk': [message('You were signed out', sender: _bot.id)],
  },
);

/// Bridges, as the user meets them: one question for all, and what is wrong
/// with one of them.
void main() {
  setUpAll(loadPictureFont);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  final note = find.byType(AppNotice);

  Future<AppTester> open(
    WidgetTester tester,
    FakeAccount account, {
    Look? look,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account;
    look == null
        ? await app.start()
        : await app.start(
            locale: look.locale,
            size: look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    await app.settle();
    return app;
  }

  Future<void> say(AppTester app, String label) =>
      app.tap(inDialog(find.widgetWithText(AppButton, label)));
  Finder row(String name) =>
      inDialog(find.widgetWithText(AppPersonRow, '\u2068$name\u2069'));
  bool? isTicked(WidgetTester tester, String name) =>
      tester.widget<AppPersonRow>(row(name)).isChosen;

  Future<void> openSettings(AppTester app) =>
      _openServices(app, 'Chats from other services');

  testApp('one tap makes all chats native, and it is asked once', (
    tester,
  ) async {
    final account = _account()..services.there = _six();
    account.services.onShown = (shown) => account.chats = [
      chat(
        'lena',
        name: 'Lena',
        people: ['Lena'],
        contactId: '@whatsapp_1:example.org',
        last: message('See you'),
        bridge: ChatBridge(
          service: 'whatsapp',
          name: 'WhatsApp',
          bot: _bot,
          hidden: [_bot],
          people: {'@whatsapp_1:example.org'},
        ),
      ),
    ];
    final app = await open(tester, account);
    expect(account.services.calls, ['look']);
    expect(find.byType(AppDialog), findsNothing, reason: 'never by itself');
    expect(
      find.text('Your server is connected to other services'),
      findsOneWidget,
    );
    expect(
      find.text(
        '\u2068WhatsApp\u2069, \u2068Signal\u2069, \u2068Telegram\u2069 and 3 '
        'more. Show these chats like all others?',
      ),
      findsOneWidget,
    );
    expect(note, findsOneWidget);

    await app.press('Show them');
    for (final one in _six()) {
      expect(isTicked(tester, one.name), isTrue, reason: one.name);
    }
    expect(inDialog(find.text('184 chats')), findsOneWidget);
    expect(inDialog(find.text('At least 23 chats')), findsOneWidget);
    expect(inDialog(find.text('One chat')), findsOneWidget);
    expect(inDialog(find.text('\u2068Anna\u2069')), findsOneWidget);
    expect(
      inDialog(find.text('Whoever runs your server can read these chats.')),
      findsOneWidget,
    );
    await say(app, 'Show them');
    expect(find.byType(AppDialog), findsNothing);
    expect(note, findsNothing);
    expect(account.services.calls.skip(1), [
      for (final one in _six()) 'show ${one.bot}',
    ]);
    expect(
      tester
          .widget<AppConversationTile>(find.byType(AppConversationTile))
          .service,
      'WhatsApp',
    );
  });

  testApp('one service is named, and can be left out', (tester) async {
    final account = _account()
      ..services.there = [foundService('whatsapp', 'WhatsApp')];
    final app = await open(tester, account);
    expect(
      find.text('Your server is connected to \u2068WhatsApp\u2069'),
      findsOneWidget,
    );
    await app.press('Show them');
    await app.tap(row('WhatsApp'));
    expect(isTicked(tester, 'WhatsApp'), isFalse);
    final button = tester.widget<AppButton>(
      inDialog(find.widgetWithText(AppButton, 'Show them')),
    );
    expect(button.onPressed, isNull, reason: 'nothing is chosen');
    // Closing decides nothing, "Later" does.
    await _key(app, LogicalKeyboardKey.escape);
    expect(note, findsOneWidget);
    expect(account.services.calls, ['look']);
  });

  testApp('"Later" is silent, also after a restart and with more chats', (
    tester,
  ) async {
    FakeAccount next() => _account()..services.there = _six();
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = next;
    await app.start();
    await app.unlock();
    await app.settle();
    await app.press('Later');
    expect(note, findsNothing);
    app.account.services.found = [
      ..._six().skip(1),
      foundService('whatsapp', 'WhatsApp', chats: 200),
    ];
    await app.settle();
    expect(note, findsNothing);
    await app.lock();
    await app.unlock();
    await app.settle();
    expect(note, findsNothing);
    expect(app.account.services.calls, isEmpty, reason: 'nothing to look at');

    // It waits in the account.
    await openSettings(app);
    expect(app.account.services.calls, ['look']);
    expect(
      // Behind it lies the one for the account, which has switches as well.
      find.descendant(
        of: find.byType(AppDialog).last,
        matching: find.byType(AppSwitchRow),
      ),
      findsNWidgets(7),
    );
    await _key(app, LogicalKeyboardKey.escape);
    await _key(app, LogicalKeyboardKey.escape);
    expect(note, findsNothing);

    // Another service that comes later is another question.
    app.account.services.found = [
      ..._six(),
      foundService('messenger', 'Messenger'),
    ];
    await app.settle();
    expect(note, findsOneWidget);
  });

  testApp('what is not certain is never ticked, and asked for alone', (
    tester,
  ) async {
    final account = _account()
      ..services.there = [foundService('whatsapp', 'WhatsApp'), _doubtful()];
    final app = await open(tester, account);
    // The card speaks only of what is certain.
    expect(
      find.text('Your server is connected to \u2068WhatsApp\u2069'),
      findsOneWidget,
    );
    await app.press('Show them');
    expect(row('Signal'), findsNothing);
    final line = inDialog(find.widgetWithText(AppRow, '\u2068Signal\u2069'));
    expect(line, findsOneWidget);
    expect(
      inDialog(find.text('\u2068@mallory:example.org\u2069')),
      findsOneWidget,
    );
    await app.tap(line);
    expect(
      inDialog(find.textContaining('Its name is not the usual one')),
      findsOneWidget,
    );
    expect(
      inDialog(find.textContaining('There is another connection to')),
      findsOneWidget,
    );
    expect(
      inDialog(find.text('Whoever runs your server can read these chats.')),
      findsWidgets,
    );
    // Enter passes nothing.
    await _key(app, LogicalKeyboardKey.enter);
    expect(account.services.calls, ['look']);
    await app.tap(line);
    await app.press('Show its chats all the same');
    expect(account.services.calls.last, 'show @mallory:example.org');
    // The one yes is still open for the other.
    expect(isTicked(tester, 'WhatsApp'), isTrue);
  });

  testApp('nothing certain, no card, but a line in the account', (
    tester,
  ) async {
    final account = _account()..services.there = [_doubtful()];
    final app = await open(tester, account);
    expect(note, findsNothing);
    await openSettings(app);
    expect(
      inDialog(find.widgetWithText(AppRow, '\u2068Signal\u2069')),
      findsOneWidget,
    );
  });

  testApp('every line leads to the whole address and the reason', (
    tester,
  ) async {
    final account = _account()..services.there = _six();
    final app = await open(tester, account);
    await app.press('Show them');
    await app.tap(find.bySemanticsLabel('About \u2068WhatsApp\u2069'));
    expect(
      inDialog(find.text('\u2068@whatsappbot:example.org\u2069')),
      findsOneWidget,
    );
    expect(
      inDialog(find.textContaining('Your server keeps this name')),
      findsOneWidget,
    );
    await _key(app, LogicalKeyboardKey.escape);
    await app.tap(find.bySemanticsLabel('About \u2068Telegram\u2069'));
    expect(inDialog(find.text('Your account there')), findsOneWidget);
    expect(
      inDialog(find.textContaining('the usual name of such a connection')),
      findsOneWidget,
    );
  });

  testApp('what did not work is named, and the rest counts', (tester) async {
    final account = _account()..services.there = _six();
    account.services.problems['@signalbot:example.org signal'] =
        ServiceProblem.changed;
    final app = await open(tester, account);
    await app.press('Show them');
    await say(app, 'Show them');
    expect(
      inDialog(find.textContaining('Not all of them worked')),
      findsOneWidget,
    );
    expect(account.services.shown, hasLength(5));
    expect(isTicked(tester, 'Signal'), isTrue);
    account.services.problems['@signalbot:example.org signal'] =
        ServiceProblem.noAnswer;
    await say(app, 'Show them');
    expect(
      inDialog(find.text('Your server did not answer. Nothing has changed.')),
      findsOneWidget,
    );
    await say(app, 'Show them');
    expect(find.byType(AppDialog), findsNothing);
    expect(note, findsNothing);
  });

  testApp('one tap for each takes it back, and brings it back', (tester) async {
    final account = _account()..services.shown = [_shown()];
    final app = await open(tester, account);
    await openSettings(app);
    Finder line(String name) =>
        inDialog(find.widgetWithText(AppSwitchRow, '\u2068$name\u2069'));
    expect(tester.widget<AppSwitchRow>(line('WhatsApp')).value, isTrue);
    await app.tap(line('WhatsApp'));
    // Looking alone writes to nobody.
    expect(account.services.calls.take(2), ['look', 'stop one']);
    expect(tester.widget<AppSwitchRow>(line('WhatsApp')).value, isFalse);
    expect(note, findsNothing, reason: 'nobody asks after that');
    await app.tap(line('WhatsApp'));
    expect(account.services.calls.last, 'show ${_bot.id}');
    expect(tester.widget<AppSwitchRow>(line('WhatsApp')).value, isTrue);
  });

  group('a connection that has made no chat', () {
    final search = inDialog(
      find.widgetWithText(AppRow, 'Look for connections'),
    );
    final type = inDialog(find.widgetWithText(AppRow, 'Enter an address'));
    final signal = inDialog(find.widgetWithText(AppRow, '\u2068Signal\u2069'));
    FakeAccount alone() => FakeAccount(
      chats: [chat('b', name: 'Ben', last: message('Hi'))],
    );

    testApp('is found on a tap, and its yes leads to signing in', (
      tester,
    ) async {
      final account = alone();
      account.services
        ..canSignIn = true
        ..named = [
          foundService(
            'signal',
            'Signal',
            isUsual: true,
            isReserved: true,
            doubts: {ServiceDoubt.noChats},
          ),
        ];
      account.connections.all['@signalbot:example.org signal'] =
          FakeConnection();
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      expect(account.services.calls, ['look'], reason: 'not by itself');
      expect(type, findsNothing, reason: 'the address is never first');
      await app.tap(search);
      expect(account.services.calls, ['look', 'search']);
      expect(inDialog(find.text('Found by name')), findsOneWidget);
      expect(type, findsOneWidget);
      expect(inDialog(find.byType(AppPersonRow)), findsNothing);
      expect(
        inDialog(find.byType(AppServiceBadge)),
        findsNothing,
        reason: 'no sign of the service',
      );
      await app.tap(signal);
      expect(
        inDialog(find.textContaining('has made no chat for you yet')),
        findsWidgets,
      );
      expect(inDialog(find.textContaining('keeps this name')), findsOneWidget);
      await _key(app, LogicalKeyboardKey.enter);
      expect(account.services.calls, ['look', 'search'], reason: 'cancelled');
      await app.tap(signal);
      await say(app, 'Use it all the same');
      expect(account.services.calls.last, 'show @signalbot:example.org');
      expect(
        inDialog(find.widgetWithText(AppButton, 'Sign in')),
        findsOneWidget,
      );
      expect(account.connections.all.values.single.calls, [
        'open',
      ], reason: 'nobody signs in without the user');
    });

    testApp('nothing found, or not everything answered, is said', (
      tester,
    ) async {
      final account = alone();
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      await app.tap(search);
      expect(inDialog(find.textContaining('Nothing more was')), findsOneWidget);
      account.services.leavesOpen = true;
      await app.tap(search);
      expect(inDialog(find.textContaining('Nothing more was')), findsNothing);
      expect(
        inDialog(find.textContaining('something may be missing')),
        findsOneWidget,
      );
    });

    testApp('an address asks for the service, and warns', (tester) async {
      const far = '@wa:elsewhere.org';
      final account = alone();
      account.services.addresses.addAll({
        '@me:example.org': const TypedAddress.not(AddressProblem.own),
        far: const TypedAddress.not(
          AddressProblem.whichService,
          services: {'signal': 'Signal', 'whatsapp': 'WhatsApp'},
        ),
        '$far signal': TypedAddress(
          foundService(
            'signal',
            'Signal',
            bot: far,
            isTyped: true,
            doubts: {ServiceDoubt.otherServer, ServiceDoubt.noChats},
          ),
        ),
      });
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      await app.tap(search);
      await app.tap(type);
      final field = inDialog(find.byType(EditableText));
      Future<void> look(String address) async {
        await tester.enterText(field, address);
        await app.settle();
        await say(app, 'Look at it');
      }

      await look('wa');
      expect(
        inDialog(find.textContaining('not a full address')),
        findsOneWidget,
      );
      await look('@me:example.org');
      expect(inDialog(find.text('That is your own address.')), findsOneWidget);
      await look(far);
      expect(inDialog(find.text('Which service is it for?')), findsOneWidget);
      // Another address is another question.
      await tester.enterText(field, '${far}x');
      await app.settle();
      expect(signal, findsNothing);
      await look(far);
      await app.tap(signal);
      expect(
        inDialog(find.textContaining('Another server runs it, not yours')),
        findsOneWidget,
      );
      expect(
        inDialog(find.textContaining('Whoever runs the other server')),
        findsOneWidget,
      );
      expect(inDialog(find.text('\u2068$far\u2069')), findsOneWidget);
      expect(account.services.calls.any((c) => c.startsWith('show')), isFalse);
      await say(app, 'Use it all the same');
      expect(account.services.calls.last, 'show $far');
    });

    testApp('also a typed one without a doubt needs a yes', (tester) async {
      const bot = '@signalbot:example.org';
      final account = alone()
        ..services.addresses[bot] = TypedAddress(
          foundService('signal', 'Signal', isTyped: true, isReserved: true),
        );
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      await app.tap(search);
      await app.tap(type);
      await tester.enterText(inDialog(find.byType(EditableText)), bot);
      await app.settle();
      await say(app, 'Look at it');
      expect(account.services.calls.any((c) => c.startsWith('show')), isFalse);
      expect(inDialog(find.text('What speaks against it')), findsNothing);
      await say(app, 'Use it');
      expect(account.services.calls.last, 'show $bot');
    });

    testApp('what the yes finds out about a typed one stands on its page', (
      tester,
    ) async {
      const bot = '@signalbot:example.org';
      FoundService typed(Set<ServiceDoubt> doubts) =>
          foundService('signal', 'Signal', isTyped: true, doubts: doubts);
      final before = typed({ServiceDoubt.noChats});
      final account = alone()
        ..services.addresses[bot] = TypedAddress(before)
        ..services.problems[before.id] = ServiceProblem.changed;
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      await app.tap(search);
      await app.tap(type);
      await tester.enterText(inDialog(find.byType(EditableText)), bot);
      await app.settle();
      await say(app, 'Look at it');
      final ordinary = find.textContaining('it is an account like any other');
      expect(ordinary, findsNothing);
      account.services.typedNow = typed({
        ServiceDoubt.noChats,
        ServiceDoubt.ordinaryAccount,
      });
      await say(app, 'Use it all the same');
      expect(ordinary, findsOneWidget);
      expect(find.textContaining('Look at it once more'), findsOneWidget);
    });

    testApp('a late answer to a yes does not take anybody elsewhere', (
      tester,
    ) async {
      final account = alone();
      account.services
        ..canSignIn = true
        ..named = [
          foundService('signal', 'Signal', doubts: {ServiceDoubt.noChats}),
        ];
      final connection =
          account.connections.all['@signalbot:example.org signal'] =
              FakeConnection();
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      await app.tap(search);
      await app.tap(signal);
      final gate = Completer<void>();
      account.services.delay = gate.future;
      await say(app, 'Use it all the same');
      await app.tap(find.bySemanticsLabel('Back').hitTestable());
      gate.complete();
      await app.settle();
      expect(account.services.calls, contains('show @signalbot:example.org'));
      expect(connection.calls, isEmpty);
    });

    testApp('two for one service are told apart, and none is chosen', (
      tester,
    ) async {
      ShownService one(String id, String bot, [List<String>? accounts]) =>
          ShownService(
            id: id,
            service: 'signal',
            name: 'Signal',
            bot: bot,
            canSignIn: true,
            hasAccounts: true,
            accounts: accounts ?? const [],
          );
      final account = alone()
        ..services.shown = [
          one('one', '@signalbot:example.org', ['Anna']),
          one('two', '@sb:example.org'),
        ];
      account.connections.all['two'] = FakeConnection();
      final app = await open(tester, account);
      await app.run(AppAction.openServices);
      expect(
        inDialog(
          find.text('\u2068Anna\u2069\n\u2068@signalbot:example.org\u2069'),
        ),
        findsNWidgets(2),
      );
      final never = inDialog(
        find.text('Never used\n\u2068@sb:example.org\u2069'),
      );
      expect(never, findsNWidgets(2));
      await app.tap(never.first);
      expect(account.connections.all['two']!.calls, ['open']);
      expect(
        find.text('\u2068@sb:example.org\u2069').hitTestable(),
        findsOneWidget,
        reason: 'the page says which one it is',
      );
    });
  });

  testApp('a new identity is one page, with everything that changed', (
    tester,
  ) async {
    final stop = ServiceStop(
      hasOtherIdentity: true,
      otherNames: const {'signal'},
    );
    final account = _account()
      ..services.shown = [_shown(stop: stop)]
      ..services.there = _six().skip(1).toList();
    final app = await open(tester, account);
    // One thing after the other: the question waits.
    expect(note, findsOneWidget);
    expect(
      find.text('The connection to \u2068WhatsApp\u2069 has changed'),
      findsOneWidget,
    );
    await app.press('Look at it');
    expect(inDialog(find.textContaining('It has a new key')), findsOneWidget);
    expect(
      inDialog(find.textContaining('other services as well: \u2068signal')),
      findsOneWidget,
    );
    expect(
      inDialog(find.text('\u2068@whatsappbot:example.org\u2069')),
      findsOneWidget,
    );
    await _key(app, LogicalKeyboardKey.enter);
    expect(find.byType(AppDialog), findsNothing, reason: 'that is "Cancel"');
    expect(account.services.calls, ['look']);
    await app.press('Look at it');
    account.services.problems['one'] = ServiceProblem.noAnswer;
    await app.press('Show them again');
    expect(
      inDialog(find.text('Your server did not answer. Nothing has changed.')),
      findsOneWidget,
    );
    await app.press('Show them again');
    expect(find.byType(AppDialog), findsNothing);
    expect(
      find.text('Your server is connected to other services'),
      findsOneWidget,
    );
  });

  testApp('one that is not checked here yet warns nobody', (tester) async {
    final account = _account()
      ..services.shown = [
        _shown(stop: ServiceStop(isProposal: true, isUnchecked: true)),
      ];
    final app = await open(tester, account);
    expect(note, findsNothing);
    await app.run(AppAction.openServices);
    final line = inDialog(
      find.text(
        'The connection to \u2068WhatsApp\u2069 is not checked here yet',
      ),
    );
    expect(line, findsOneWidget);
    await app.tap(line);
    expect(
      find.textContaining('could not ask your server yet'),
      findsOneWidget,
    );
  });

  testApp('one that is only new here is offered and warns nobody', (
    tester,
  ) async {
    final account = _account()
      ..services.shown = [
        _shown(
          stop: ServiceStop(
            isNew: true,
            doubts: const {ServiceDoubt.ordinaryAccount},
          ),
        ),
      ];
    final app = await open(tester, account);
    expect(note, findsNothing);
    await app.run(AppAction.openServices);
    await app.tap(
      inDialog(find.text('Show \u2068WhatsApp\u2069 like this here too?')),
    );
    expect(find.textContaining('Every device asks once'), findsOneWidget);
    expect(find.textContaining('an account like any other'), findsOneWidget);
    await app.press('Show them');
    expect(account.services.calls.last, 'again ${_bot.id}');
  });

  testApp('one that is not the same here says why', (tester) async {
    final account = _account()
      ..services.shown = [
        _shown(
          stop: ServiceStop(
            isProposal: true,
            hasOtherDescription: true,
            doubts: const {ServiceDoubt.ordinaryAccount},
          ),
        ),
      ];
    final app = await open(tester, account);
    expect(note, findsOneWidget);
    await app.press('Look at it');
    for (final words in [
      'is not the same here',
      'has found something else',
      'is not on this device',
      'an account like any other',
    ]) {
      expect(inDialog(find.textContaining(words)), findsOneWidget);
    }
    await app.press('Show them again');
    expect(account.services.calls.last, 'again ${_bot.id}');
  });

  testApp('one that another device has stopped says so', (tester) async {
    final account = _account()
      ..services.shown = [
        _shown(stop: ServiceStop(isTold: true, hasOtherIdentity: true)),
      ];
    final app = await open(tester, account);
    await app.press('Look at it');
    expect(
      inDialog(find.text('Another of your devices has noticed this.')),
      findsOneWidget,
    );
  });

  testApp('in a chat the same question leads to the same page', (tester) async {
    final account = _account()
      ..services.shown = [_shown(stop: ServiceStop(hasOtherIdentity: true))];
    account.timelines['lena'] = FakeTimeline([message('See you')])
      ..issues = [
        RecipientIssue(
          _bot.id,
          RecipientProblem.identityChanged,
          name: _bot.name,
          identity: 'new',
        ),
      ];
    final app = await open(tester, account);
    await app.tap(find.widgetWithText(AppConversationTile, 'Lena'));
    await app.press('Check');
    expect(inDialog(find.textContaining('It has a new key')), findsOneWidget);
    await say(app, 'Show them again');
    expect(account.services.calls, ['again ${_bot.id}']);
    expect(account.calls.where((c) => c.startsWith('confirm')), isEmpty);
  });

  testApp('signed out is said once, with a way to the bot', (tester) async {
    final account = _account()
      ..services.shown = [_shown()]
      ..services.signedOut = [_out]
      ..chatsWithBots = [
        chat('talk', people: [_bot.name], contactId: _bot.id),
      ];
    final app = await open(tester, account);
    expect(
      find.text('\u2068WhatsApp\u2069 has signed you out'),
      findsOneWidget,
    );
    expect(
      find.textContaining('\u2068+49 151 0000 0000\u2069'),
      findsOneWidget,
    );
    await app.press('Open the connection');
    expect(account.services.calls, ['dismiss 15550100']);
    expect(find.textContaining('You were signed out'), findsOneWidget);
    expect(find.textContaining('has signed you out'), findsNothing);

    account.services.signedOut = [_out];
    await app.settle();
    await app.press('Got it');
    expect(find.textContaining('has signed you out'), findsNothing);
  });

  testApp('what comes while the page is open has no tick', (tester) async {
    final account = _account()
      ..services.there = [foundService('whatsapp', 'WhatsApp')];
    final app = await open(tester, account);
    await app.press('Show them');
    account.services.there = [
      foundService('whatsapp', 'WhatsApp'),
      foundService('signal', 'Signal'),
    ];
    await account.services.look();
    await app.settle();
    expect(isTicked(tester, 'WhatsApp'), isTrue);
    expect(isTicked(tester, 'Signal'), isFalse);
    await say(app, 'Show them');
    expect(account.services.calls.last, 'show @whatsappbot:example.org');
  });

  testApp('"Later" is no answer about what was not asked', (tester) async {
    final unclear = foundService(
      'signal',
      'Signal',
      doubts: {ServiceDoubt.notChecked},
    );
    final account = _account()
      ..services.there = [foundService('whatsapp', 'WhatsApp'), unclear];
    final app = await open(tester, account);
    await app.press('Later');
    expect(note, findsNothing);
    // The server had not said whose name that is. Now it does.
    account.services.there = [
      foundService('whatsapp', 'WhatsApp'),
      foundService('signal', 'Signal'),
    ];
    account.state = AccountState.offline;
    await app.settle();
    account.state = AccountState.online;
    await app.settle();
    expect(account.services.calls, ['look', 'look']);
    expect(note, findsOneWidget);
    await app.press('Later');
    account.state = AccountState.offline;
    await app.settle();
    account.state = AccountState.online;
    await app.settle();
    expect(account.services.calls, hasLength(2));
    expect(note, findsNothing);
  });

  testApp('signed out is one line where the identity comes first', (
    tester,
  ) async {
    final account = _account()
      ..services.shown = [_shown()]
      ..services.there = [foundService('signal', 'Signal')]
      ..services.signedOut = [_out];
    final app = await open(tester, account);
    account.ownIdentity.status = const IdentityStatus(
      state: IdentityState.missing,
    );
    await app.settle();
    // First the page about it, then the line that it leaves.
    await app.tap(find.text('Later'));
    await app.arrive();
    expect(note, findsOneWidget);
    final line = find.widgetWithText(
      AppNoticeLine,
      '\u2068WhatsApp\u2069 has signed you out',
    );
    expect(line, findsOneWidget);
    await app.tap(line);
    expect(account.services.calls.last, 'dismiss 15550100');
    // The question waits.
    expect(find.byType(AppNoticeLine), findsNothing);
    account.ownIdentity.status = allDone;
    await app.settle();
    expect(find.textContaining('Your server is connected'), findsOneWidget);
  });

  testApp('what the bot said and nobody can read is told once', (tester) async {
    const closed = UnreadableService(
      id: 'signal-1',
      service: 'whatsapp',
      name: 'WhatsApp',
      chatId: 'talk',
    );
    final account = _account()
      ..services.shown = [_shown()]
      ..chatsWithBots = [
        chat('talk', people: [_bot.name], contactId: _bot.id),
      ];
    final app = await open(tester, account);
    account.ownIdentity.status = allDone.copyWith(
      backup: BackupState.restoring,
    );
    account.services.unreadable = [closed];
    await app.settle();
    expect(note, findsNothing, reason: 'the key can still come');
    account.ownIdentity.status = allDone;
    await app.settle();
    expect(
      find.text(
        'There is a message from the connection to \u2068WhatsApp\u2069',
      ),
      findsOneWidget,
    );
    await app.press('Got it');
    expect(note, findsNothing);
    account.services.unreadable = [closed];
    await app.settle();
    await app.press('Open the connection');
    expect(account.services.calls, ['dismiss talk', 'dismiss talk']);
    expect(find.textContaining('You were signed out'), findsOneWidget);
  });

  testApp('many chats that come are one quiet line', (tester) async {
    final account = _account()..services.shown = [_shown()];
    final app = await open(tester, account);
    account.services.arriving = 2;
    await app.settle();
    expect(find.textContaining('being added'), findsNothing);
    account.services.arriving = 184;
    await app.settle();
    expect(find.text('184 chats are being added'), findsOneWidget);
    expect(note, findsNothing);
  });

  testApp('waits until the identity is done, and stands before the question '
      'about notices', (tester) async {
    final account = _account()..services.there = _six();
    account.ownIdentity.status = const IdentityStatus(
      state: IdentityState.unconfirmed,
    );
    final app = await AppTester.create(tester);
    app.notices.allows = NoticePermission.open;
    await app.createVault();
    app.account = account;
    await app.start();
    await app.unlock();
    await app.settle();
    final asks = find.text('Your server is connected to other services');
    // First the page about it, then the line that it leaves.
    await app.tap(find.text('Later'));
    await app.arrive();
    expect(note, findsOneWidget);
    expect(asks, findsNothing);
    account.ownIdentity.status = allDone;
    await app.settle();
    expect(asks, findsOneWidget);
    expect(find.text('Allow'), findsNothing);
    await app.press('Later');
    expect(asks, findsNothing);
    expect(find.text('Allow'), findsOneWidget);
  });

  testApp('the reminder of a vault without protection waits for it', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createOpenVault();
    app.account = _account()..services.there = _six();
    await app.start();
    await app.until(() => app.phase is Unlocked);
    await app.settle();
    expect(note, findsOneWidget);
    expect(find.byType(AppNoticeLine), findsNothing);
    await app.press('Later');
    expect(find.byType(AppNoticeLine), findsOneWidget);
  });

  testApp('a small screen with large text shows who can read', (tester) async {
    final account = _account()..services.there = [..._six(), _doubtful()];
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account;
    await app.start(size: const Size(360, 640), textScale: 2);
    await app.unlock();
    await app.settle();
    await app.tap(find.text('Your server is connected to other services'));
    final reads = inDialog(
      find.text('Whoever runs your server can read these chats.'),
    );
    expect(reads.hitTestable(), findsOneWidget);
    expect(
      inDialog(find.text('\u2068WhatsApp\u2069')).hitTestable(),
      findsOneWidget,
    );
    expect(
      inDialog(find.widgetWithText(AppButton, 'Show them')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, platform: TargetPlatform.iOS);

  testApp('a screen reader hears each service and whether it is chosen', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final account = _account()..services.there = _six();
    final app = await open(tester, account);
    await app.press('Show them');
    expect(
      tester.getSemantics(
        find.descendant(of: row('WhatsApp'), matching: find.text('184 chats')),
      ),
      isSemantics(
        label: '\u2068WhatsApp\u2069\n184 chats',
        isSelected: true,
        isButton: true,
      ),
    );
    semantics.dispose();
  });

  for (final look in [
    ...looks,
    (
      name: 'phone-largest',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.dark,
    ),
  ]) {
    testWidgets(
      'pictures ${look.name}',
      (tester) async {
        final german = look.locale.languageCode == 'de';
        String t(String en, String de) => german ? de : en;
        final account = _account()..services.there = [..._six(), _doubtful()];
        final app = await open(tester, account, look: look);
        // With very large text the card is one line.
        Future<void> lead(String label) => look.scale > 1.5
            ? app.tap(find.byType(AppNoticeLine))
            : app.press(label);
        await app.picture('services card ${look.name}');
        await lead(t('Show them', 'So zeigen'));
        await app.picture('services question ${look.name}', isCut: true);
        await app.tap(
          find.bySemanticsLabel(
            t('About \u2068WhatsApp\u2069', 'Über \u2068WhatsApp\u2069'),
          ),
        );
        await app.picture('services about ${look.name}');
        await _key(app, LogicalKeyboardKey.escape);
        await app.tap(
          inDialog(find.widgetWithText(AppRow, '\u2068Signal\u2069')),
        );
        await app.picture('services doubt ${look.name}', isCut: true);
        await _key(app, LogicalKeyboardKey.escape);
        await _key(app, LogicalKeyboardKey.escape);
        account.services.signedOut = [_out];
        await app.settle();
        await app.picture('services out ${look.name}');
        account.services
          ..signedOut = []
          ..unreadable = [
            const UnreadableService(
              id: 'signal-1',
              service: 'whatsapp',
              name: 'WhatsApp',
              chatId: 'talk',
            ),
          ];
        await app.settle();
        await app.picture('services unreadable ${look.name}');
        account.services
          ..unreadable = []
          ..shown = [_shown(stop: ServiceStop(hasOtherIdentity: true))];
        await app.settle();
        await app.picture('services stopped ${look.name}');
        await lead(t('Look at it', 'Ansehen'));
        await app.picture('services stop ${look.name}');
        await _key(app, LogicalKeyboardKey.escape);
        account.services
          ..shown = [_shown()]
          ..arriving = 184;
        await _openServices(
          app,
          t('Chats from other services', 'Unterhaltungen anderer Dienste'),
        );
        await app.picture('services settings ${look.name}', isCut: true);
        final search = inDialog(
          find.widgetWithText(
            AppRow,
            t('Look for connections', 'Nach Verbindungen suchen'),
          ),
        );
        const far = '@wa:elsewhere.org';
        account.services
          ..arriving = 0
          ..shown = [
            const ShownService(
              id: 'one',
              service: 'whatsapp',
              name: 'WhatsApp',
              bot: '@whatsappbot:example.org',
              canSignIn: true,
              hasAccounts: true,
              accounts: ['+49 151 0000 0000'],
            ),
            const ShownService(
              id: 'two',
              service: 'whatsapp',
              name: 'WhatsApp',
              bot: '@wa:example.org',
              canSignIn: true,
              hasAccounts: true,
            ),
          ]
          ..named = [
            foundService(
              'messenger',
              'Messenger',
              isUsual: true,
              isReserved: true,
              doubts: {ServiceDoubt.noChats},
            ),
          ]
          ..addresses.addAll({
            far: const TypedAddress.not(
              AddressProblem.whichService,
              services: {'signal': 'Signal', 'whatsapp': 'WhatsApp'},
            ),
            '$far signal': TypedAddress(
              foundService(
                'signal',
                'Signal',
                bot: far,
                isTyped: true,
                doubts: {
                  ServiceDoubt.otherServer,
                  ServiceDoubt.noChats,
                  ServiceDoubt.unusualName,
                },
              ),
            ),
          });
        account.connections.all['two'] = FakeConnection();
        await app.settle();
        await app.picture('services two ${look.name}', isCut: true);
        Future<void> press(Finder row) async {
          await tester.ensureVisible(row);
          await app.settle();
          await app.tap(row);
        }

        await press(search);
        await tester.ensureVisible(search);
        await app.settle();
        await app.picture('services by name ${look.name}', isCut: true);
        await press(
          inDialog(find.widgetWithText(AppRow, '\u2068Messenger\u2069')),
        );
        await app.picture('services named ${look.name}', isCut: true);
        await _key(app, LogicalKeyboardKey.escape);
        await press(
          inDialog(
            find.widgetWithText(
              AppRow,
              t('Enter an address', 'Adresse eingeben'),
            ),
          ),
        );
        await tester.enterText(inDialog(find.byType(EditableText)), far);
        await app.settle();
        await say(app, t('Look at it', 'Ansehen'));
        await app.picture('services address ${look.name}', isCut: true);
        await press(
          inDialog(find.widgetWithText(AppRow, '\u2068Signal\u2069')),
        );
        await app.picture('services elsewhere ${look.name}', isCut: true);
        await _key(app, LogicalKeyboardKey.escape);
        await _key(app, LogicalKeyboardKey.escape);
        await press(
          inDialog(find.widgetWithText(AppRow, '\u2068WhatsApp\u2069')).last,
        );
        await app.picture('services which ${look.name}', isCut: true);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }
}

Future<void> _openServices(AppTester app, String title) async {
  await app.tap(
    find.bySemanticsLabel(title.startsWith('U') ? 'Konto' : 'Account'),
  );
  await app.tap(find.widgetWithText(AppRow, title));
}

Future<void> _key(AppTester app, LogicalKeyboardKey key) async {
  await app.tester.sendKeyEvent(key);
  await app.settle();
}
