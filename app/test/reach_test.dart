// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/home/issue_note.dart';
import 'package:app/src/home/reach_note.dart';
import 'package:app_bridges/app_bridges.dart' show BridgeSettings;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _device = BridgeDevice(
  'INVENTEDID',
  'aBcD1234efGH5678ijKL90+/mnOPqrSTuvWXyzAB012',
);

Person _bot(String service) =>
    Person('@${service}bot:example.org', '$service bridge bot');

BridgeCheck _check({
  String service = 'whatsapp',
  String? name = 'WhatsApp',
  BridgeTrust trust = BridgeTrust.unsigned,
  List<BridgeDevice> unsigned = const [_device],
}) => BridgeCheck(
  bot: _bot(service),
  service: name,
  trust: trust,
  unsigned: trust == BridgeTrust.unsigned ? unsigned : const [],
  encrypts: true,
  startsEncryption: true,
);

Chat _chat(String id, String name, Message last) =>
    chat(id, name: name, people: [name], last: last);

/// What is written has to arrive, or the app says so.
void main() {
  setUpAll(loadPictureFont);

  const ghost = '@whatsapp_4915550100:example.org';

  late FakeAccount account;
  FakeTimeline timeline(String id) => account.timelines[id]!;

  /// Two chats of one bridge, one of another, and one of people.
  Future<AppTester> open(
    WidgetTester tester, {
    String? name = 'WhatsApp',
    BridgeTrust trust = BridgeTrust.unsigned,
    Look? look,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final lost = message(
      'Are you there?',
      sender: anna,
      unreached: Unreached.everybody,
    );
    final hello = message('Hello', sender: ghost, name: 'Lena');
    account = app.account = FakeAccount(
      chats: [
        _chat('lena', 'Lena', lost),
        _chat('paul', 'Paul', hello),
        _chat('nora', 'Nora', hello),
        _chat('mira', 'Mira', message('Hi', sender: mira)),
      ],
      messages: {
        'lena': [lost, hello],
        'paul': [hello],
        'nora': [hello],
        'mira': [message('Hi', sender: mira)],
      },
    );
    for (final id in ['lena', 'paul', 'nora']) {
      timeline(id)
        ..bridge = id == 'nora'
            ? _check(service: 'signal', name: name == null ? null : 'Signal')
            : _check(name: name, trust: trust)
        ..unreached = Unreached.everybody
        ..issues = const [
          RecipientIssue(ghost, RecipientProblem.noKeys, name: ghost),
        ];
    }
    look == null
        ? await app.start()
        : await app.start(
            locale: look.locale,
            size: look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    return app;
  }

  Future<void> go(AppTester app, String name) =>
      app.tap(find.widgetWithText(AppConversationTile, name));

  Finder card() => find.descendant(
    of: find.byType(ReachNote),
    matching: find.byType(AppNotice),
  );
  Finder line(String text) => find.descendant(
    of: find.byType(ReachNote),
    matching: find.widgetWithText(AppNoticeLine, text),
  );

  List<String> clipboard(WidgetTester tester) {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return copied;
  }

  void expectNoIds() {
    expect(find.textContaining(':example.org'), findsNothing);
    expect(find.textContaining('whatsapp_'), findsNothing);
    expect(find.byType(IssueNote), findsNothing);
    // Nor behind another bar.
    expect(find.bySemanticsLabel(RegExp('Not everyone')), findsNothing);
  }

  testApp('one notice for all bridges, and a mark in each chat', (
    tester,
  ) async {
    final app = await open(tester);
    await go(app, 'Lena');
    expect(card(), findsOneWidget);
    expect(find.text('Does not reach WhatsApp yet'), findsOneWidget);
    expect(
      find.textContaining('A setting on your server is missing'),
      findsOneWidget,
    );
    expectNoIds();
    await app.press('Got it');
    expect(card(), findsNothing);
    expect(line('Does not reach WhatsApp yet'), findsOneWidget);
    for (final (chat, text) in [
      ('Paul', 'Does not reach WhatsApp yet'),
      // Another bridge, which lacks the same.
      ('Nora', 'Does not reach Signal yet'),
    ]) {
      await go(app, chat);
      expect(card(), findsNothing);
      expect(line(text), findsOneWidget);
      expectNoIds();
    }
    await go(app, 'Mira');
    expect(find.byType(ReachNote), findsNothing);
  });

  testApp('an own message does not look as if it had arrived', (tester) async {
    final app = await open(tester);
    // In the list.
    expect(
      find.descendant(
        of: find.widgetWithText(AppConversationTile, 'Lena'),
        matching: find.textContaining('Did not arrive: Are you there?'),
      ),
      findsOneWidget,
    );
    await go(app, 'Lena');
    final note = find.widgetWithText(AppTextLink, 'Send again');
    expect(find.textContaining('Did not reach WhatsApp'), findsOneWidget);
    expect(note, findsNothing, reason: 'it would not arrive now either');
    final bubble = tester.widget<AppBubble>(
      find.widgetWithText(AppBubble, 'Are you there?'),
    );
    expect(bubble.semanticLabel, contains('Did not reach WhatsApp'));
  });

  testApp('once the bridge signs, all of it goes by itself', (tester) async {
    final app = await open(tester);
    await go(app, 'Lena');
    expect(card(), findsOneWidget);
    timeline('lena')
      ..issues = const []
      ..bridge = _check(trust: BridgeTrust.signed)
      ..unreached = null;
    await app.settle();
    expect(find.byType(ReachNote), findsNothing);
    // What went out before is still not there.
    expect(find.textContaining('Did not reach WhatsApp'), findsOneWidget);
    await app.tap(find.widgetWithText(AppTextLink, 'Send again'));
    expect(
      timeline('lena').calls.where((c) => c.startsWith('sendAgain')),
      hasLength(1),
    );
    expect(find.textContaining('Did not reach WhatsApp'), findsNothing);
    expect(find.widgetWithText(AppBubble, 'Are you there?'), findsOneWidget);

    // If it breaks once more, that is news.
    timeline('lena')
      ..bridge = _check()
      ..unreached = Unreached.everybody;
    await app.settle();
    expect(card(), findsOneWidget);
  });

  testApp('a bridge that is not confirmed has no name', (tester) async {
    final app = await open(tester, name: null);
    await go(app, 'Lena');
    expect(find.text('Does not arrive on the other side yet'), findsOneWidget);
    expect(find.textContaining('Did not arrive'), findsWidgets);
    expect(find.textContaining('WhatsApp'), findsNothing);
    expectNoIds();
  });

  testApp('says what helps, for both who can do something', (tester) async {
    final app = await open(tester);
    final copied = clipboard(tester);
    await go(app, 'Lena');
    await app.press('What to do');
    expect(find.byType(ReachDialog), findsOneWidget);
    expect(find.text('If you run the server'), findsOneWidget);
    await app.press('Copy message');
    expect(copied.single, contains(BridgeSettings.signs));
    expect(copied.single, startsWith('Hello!'));
    expect(find.text('Copied'), findsOneWidget);
    await app.press('Copy setting');
    expect(copied.last, BridgeSettings.signs);
    // Somebody has set it meanwhile.
    timeline('lena')
      ..bridge = _check(trust: BridgeTrust.signed)
      ..unreached = null;
    await app.settle();
    expect(find.text('Everything arrives now.'), findsOneWidget);
    expect(find.text('Copy message'), findsNothing);
  });

  testApp('a bridge without a device has to be set up first', (tester) async {
    final app = await open(tester, trust: BridgeTrust.noDevice);
    final copied = clipboard(tester);
    await go(app, 'Lena');
    await app.press('What to do');
    expect(
      find.descendant(
        of: find.byType(ReachDialog),
        matching: find.textContaining('not set up for encrypted'),
      ),
      findsOneWidget,
    );
    await app.press('Copy setting');
    expect(copied.single, BridgeSettings.encrypts);
    expect(find.text('Compare the key by hand'), findsNothing);
  });

  testApp('comparing by hand says what is compared', (tester) async {
    final app = await open(tester);
    final copied = clipboard(tester);
    await go(app, 'Lena');
    await app.press('What to do');
    await app.tap(find.widgetWithText(AppRow, 'Compare the key by hand'));
    // Whose device it is, and the whole key.
    expect(find.textContaining('@whatsappbot:example.org'), findsOneWidget);
    expect(find.textContaining(_device.id), findsOneWidget);
    expect(find.byType(AppKeySheet), findsOneWidget);
    expect(
      find.textContaining('Do not take the key from anywhere else'),
      findsOneWidget,
    );
    await app.press('Copy database query');
    expect(copied.single, contains("'@whatsappbot:example.org'"));
    // Enter is no yes.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(timeline('lena').calls, isNot(contains('trustBridge INVENTEDID')));
    expect(find.byType(AppKeySheet), findsNothing);

    await app.tap(find.widgetWithText(AppRow, 'Compare the key by hand'));
    timeline('lena').failure = AccountFailure.unexpected;
    await app.press('They are the same');
    expect(find.byType(ReachDialog), findsOneWidget);
    await app.press('They are the same');
    expect(timeline('lena').calls, contains('trustBridge INVENTEDID'));
    expect(find.byType(ReachDialog), findsNothing);
    expect(find.byType(ReachNote), findsNothing);
  });

  testApp('what is compared cannot change below the finger', (tester) async {
    final app = await open(tester);
    await go(app, 'Lena');
    await app.press('What to do');
    await app.tap(find.widgetWithText(AppRow, 'Compare the key by hand'));
    timeline('lena').bridge = _check(
      unsigned: [BridgeDevice(_device.id, 'Z' * 43)],
    );
    await app.settle();
    expect(
      tester
          .widget<AppButton>(
            find.widgetWithText(AppButton, 'They are the same'),
          )
          .onPressed,
      isNull,
    );
    expect(find.textContaining('its key has changed'), findsOneWidget);
  });

  testApp('an account with a strange ID is not to be compared', (tester) async {
    final app = await open(tester);
    timeline('lena').bridge = BridgeCheck(
      bot: const Person(r'@$(id):example.org', 'Bot'),
      trust: BridgeTrust.unsigned,
      unsigned: const [_device],
    );
    await go(app, 'Lena');
    await app.press('What to do');
    expect(find.byType(ReachDialog), findsOneWidget);
    expect(find.text('Compare the key by hand'), findsNothing);
  });

  testApp('a comparison can be taken back', (tester) async {
    final app = await open(tester, trust: BridgeTrust.compared);
    timeline('lena')
      ..unreached = null
      ..issues = const [];
    await go(app, 'Lena');
    expect(find.byType(ReachNote), findsNothing);
    await app.tap(find.byType(AppTitlePill));
    await app.tap(find.widgetWithText(AppRow, 'Technical'));
    final row = find.widgetWithText(AppRow, 'Take back the comparison');
    await tester.ensureVisible(row);
    await app.tap(row);
    expect(timeline('lena').calls, contains('distrustBridge'));
    expect(row, findsNothing);
    expect(find.text('No, so it gets no keys'), findsOneWidget);
  });

  testApp('what others have read is not to be sent again', (tester) async {
    final app = await open(tester);
    await go(app, 'Lena');
    await app.press('What to do');
    expect(find.textContaining('can then be sent again'), findsOneWidget);
    timeline('lena').unreached = Unreached.service;
    await app.settle();
    expect(find.textContaining('can then be sent again'), findsNothing);
  });

  testApp('several at once keep their order', (tester) async {
    final app = await open(tester);
    // Pictures sent together are one row with one "Send again".
    final files = [
      for (var i = 0; i < 3; i++)
        message(
          '',
          sender: anna,
          content: AttachmentContent(
            kind: AttachmentKind.picture,
            name: 'p$i.jpg',
            type: 'image/jpeg',
            size: 1000,
            width: 400,
            height: 300,
          ),
          unreached: Unreached.everybody,
        ),
    ];
    files.forEach(timeline('mira').receive);
    await go(app, 'Mira');
    await app.tap(find.widgetWithText(AppTextLink, 'Send again').first);
    expect(timeline('mira').calls.where((c) => c.startsWith('sendAgain')), [
      for (final file in files) 'sendAgain ${file.id}',
    ]);
  });

  testApp('new words that did not arrive', (tester) async {
    final app = await open(tester);
    timeline('mira')
        .receive(message('Later', sender: anna, unreached: Unreached.change));
    await go(app, 'Mira');
    expect(find.textContaining('The change did not arrive'), findsOneWidget);
    expect(find.widgetWithText(AppTextLink, 'Send again'), findsNothing);
  });

  testApp('a stranger who cannot read along stays named', (tester) async {
    final app = await open(tester);
    timeline('lena').issues = const [
      RecipientIssue(ghost, RecipientProblem.noKeys),
      RecipientIssue(
        '@mallory:example.org',
        RecipientProblem.unconfirmedDevices,
        name: 'Mallory',
      ),
    ];
    await go(app, 'Lena');
    expect(card(), findsOneWidget);
    // Behind it, with the sign of what is behind.
    await app.press('Got it');
    await tester.tap(find.bySemanticsLabel(RegExp('Not everyone')).first);
    await app.settle();
    expect(find.textContaining('Mallory'), findsWidgets);
    expect(find.textContaining(ghost), findsNothing);
  });

  testApp('without a bridge it says who has no device', (tester) async {
    final app = await open(tester);
    timeline('mira')
      ..unreached = Unreached.everybody
      ..issues = const [
        RecipientIssue(mira, RecipientProblem.noKeys, name: 'Mira'),
      ];
    await go(app, 'Mira');
    expect(line('Nobody else can read this chat yet'), findsOneWidget);
    await app.tap(line('Nobody else can read this chat yet'));
    expect(find.text('No device'), findsOneWidget);
  });

  for (final look in looks) {
    testWidgets(
      'pictures ${look.name}',
      (tester) async {
        final app = await open(tester, look: look);
        await app.picture('reach list ${look.name}');
        await go(app, 'Lena');
        await app.picture('reach notice ${look.name}');
        // With large letters there is room for one line only.
        final isCard = card().evaluate().isNotEmpty;
        await app.tap(
          isCard
              ? find
                    .descendant(of: card(), matching: find.byType(AppButton))
                    .first
              : find.byType(ReachNote),
        );
        await app.picture('reach help ${look.name}');
        await app.tap(find.byType(AppRow));
        await app.picture('reach compare ${look.name}');
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }
}
