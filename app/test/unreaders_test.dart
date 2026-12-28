// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/home/issue_note.dart';
import 'package:app/src/home/unreaders_dialog.dart';
import 'package:app/src/shared/avatars.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

RecipientIssue _issue(
  String id, [
  RecipientProblem problem = RecipientProblem.unconfirmedDevices,
  String? name,
]) => RecipientIssue('@$id:example.org', problem, name: name ?? id);

/// Who cannot read along, for people who have never heard of keys.
void main() {
  setUpAll(loadPictureFont);

  late FakeAccount account;

  Future<AppTester> open(
    WidgetTester tester,
    List<RecipientIssue> issues, {
    Look? look,
    Size? size,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    account = app.account = FakeAccount(
      chats: [
        chat('trip', name: 'Trip', isDirect: false, last: message('Hello')),
        chat('ben', name: 'Ben', contactId: ben, last: message('Hi')),
      ],
      messages: {
        'trip': [message('Hello')],
        'ben': [message('Hi')],
      },
    );
    account.timelines['trip']!.issues = issues;
    look == null
        ? await app.start()
        : await app.start(
            locale: look.locale,
            size: size ?? look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    await app.tap(find.widgetWithText(AppConversationTile, 'Trip'));
    return app;
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(UnreadersDialog), matching: finder);
  Finder group(String title) => inDialog(
    find.byWidgetPredicate((w) => w is AppPersonGroup && w.title == title),
  );
  Finder row(String name) => inDialog(find.widgetWithText(AppPersonRow, name));
  AppNotice card(WidgetTester tester) => tester.widget(
    find.descendant(
      of: find.byType(IssueNote),
      matching: find.byType(AppNotice),
    ),
  );
  String plain(String text) => text.replaceAll(RegExp('[\u2068\u2069]'), '');

  for (final (issues, title, names) in [
    ([_issue('Anna')], 'One person cannot read along yet', 'Anna'),
    (
      [_issue('Anna'), _issue('Ben'), _issue('Cem', RecipientProblem.noKeys)],
      '3 people cannot read along yet',
      'Anna, Ben and 1 more',
    ),
    (
      [for (var i = 1; i <= 40; i++) _issue('P$i')],
      '40 people cannot read along yet',
      'P1, P2 and 38 more',
    ),
    (
      [_issue('Anna', RecipientProblem.someDevices)],
      'One person cannot read along on every device',
      'Anna',
    ),
    (
      [_issue('Anna', RecipientProblem.noKeys)],
      'One person has no device to read along',
      'Anna',
    ),
    // Who reads along on one device is not counted among those who do not.
    (
      [_issue('Anna', RecipientProblem.someDevices), _issue('Ben')],
      'One person cannot read along yet',
      'Ben',
    ),
  ]) {
    testApp('the card says it on two lines: $title', (tester) async {
      final app = await open(tester, issues);
      expect(card(tester).title, title);
      expect(plain(card(tester).text), names);
      expect(card(tester).textLines, 1);
      expect(find.textContaining(':example.org'), findsNothing);
      final buttons = find.descendant(
        of: find.byType(IssueNote),
        matching: find.byType(AppButton),
      );
      expect(buttons, findsNWidgets(2));
      expect(
        tester.getCenter(buttons.first).dy,
        tester.getCenter(buttons.last).dy,
      );
      await app.press('Got it');
      expect(find.widgetWithText(AppNoticeLine, title), findsOneWidget);
    });
  }

  testApp('the list shows the pictures of people', (tester) async {
    final app = await open(tester, [
      const RecipientIssue(
        ben,
        RecipientProblem.someDevices,
        name: 'Ben',
        pictureId: 'mxc://example.org/ben',
      ),
    ]);
    await app.press('Show');
    final avatar = tester.widget<PersonAvatar>(
      inDialog(find.byType(PersonAvatar)),
    );
    expect(avatar.person.pictureId, 'mxc://example.org/ben');
    expect(avatar.chatId, 'trip');
  });

  testApp('nobody has a name: then it is only the number', (tester) async {
    await open(tester, [
      const RecipientIssue('@x1:example.org', RecipientProblem.noKeys),
      const RecipientIssue('@x2:example.org', RecipientProblem.noKeys),
    ]);
    expect(card(tester).title, isNull);
    expect(card(tester).text, '2 people have no device to read along');
  });

  testApp('the details are groups by reason', (tester) async {
    final app = await open(tester, [
      _issue('Anna'),
      _issue('Cem', RecipientProblem.noKeys),
      const RecipientIssue(ben, RecipientProblem.someDevices, name: 'Ben'),
      _issue('Dana'),
    ]);
    await app.press('Show');
    // What stands above all of them has to be true of Ben too.
    final above = inDialog(
      find.text('Your messages can only be read on confirmed devices.'),
    );
    expect(above, findsOneWidget);
    expect(
      tester.getTopLeft(above).dy,
      lessThan(tester.getTopLeft(group('Device not confirmed')).dy),
    );
    expect(
      find.descendant(
        of: group('Can read along, but not on every device'),
        matching: find.textContaining('stays closed'),
      ),
      findsNothing,
    );
    for (final (title, people) in [
      ('Device not confirmed', ['Anna', 'Dana']),
      ('No device', ['Cem']),
      ('Can read along, but not on every device', ['Ben']),
    ]) {
      expect(group(title), findsOneWidget);
      for (final name in people) {
        expect(
          find.descendant(of: group(title), matching: find.text(name)),
          findsOneWidget,
        );
      }
    }
    // The reason is said once, not for each of them.
    expect(inDialog(find.textContaining('confirm their device')), findsOne);
    expect(find.textContaining(':example.org'), findsNothing);

    // Who exactly that is, stands under "Technical".
    await app.tap(row('Anna'));
    expect(inDialog(find.text('Technical')), findsOneWidget);
    expect(inDialog(find.textContaining('@Anna:example.org')), findsOneWidget);
  });

  testApp('somebody who reads along is not called unable to', (tester) async {
    final app = await open(tester, [
      const RecipientIssue(ben, RecipientProblem.someDevices, name: 'Ben'),
    ]);
    await app.press('Show');
    expect(inDialog(find.text('Not on every device')), findsOneWidget);
    expect(find.text('Not everyone can read along'), findsNothing);
  });

  test('German says of one person what is true of one', () {
    final texts = lookupAppLocalizations(const Locale('de'));
    for (final (text, one, many) in [
      (texts.issueNotConfirmedText, 'kann ihr Gerät', 'können ihre Geräte'),
      (texts.issueNoDeviceText, 'Person hat', 'Sie haben'),
      (texts.issueNoDeviceWay, 'Sie muss', 'Sie müssen'),
      (texts.issueNoDeviceBridge, 'Nutzt', 'Nutzen'),
      (texts.issueSome, 'Kann', 'Können'),
      (texts.issueSomeText, 'Person hat', 'Sie haben'),
    ]) {
      expect(text(1), contains(one));
      for (final count in [3, 40]) {
        expect(text(count), contains(many));
        expect(text(count), isNot(contains(one)));
      }
    }
  });

  testApp('people behind something that calls itself a bridge get no advice', (
    tester,
  ) async {
    final app = await open(tester, [_issue('Cem', RecipientProblem.noKeys)]);
    account.timelines['trip']!.bridge = BridgeCheck(
      bot: const Person('@bot:example.org', 'Bot'),
      trust: BridgeTrust.signed,
    );
    await app.settle();
    await app.press('Show');
    expect(row('Cem'), findsOneWidget);
    expect(find.textContaining('sign in with an app'), findsNothing);
    expect(find.textContaining('the bridge passes your'), findsOneWidget);
    // One that cannot read itself passes nothing on.
    account.timelines['trip']!.bridge = BridgeCheck(
      bot: const Person('@bot:example.org', 'Bot'),
      trust: BridgeTrust.unsigned,
    );
    await app.settle();
    expect(find.textContaining('the bridge passes your'), findsNothing);
    expect(find.text('Copy text for them'), findsNothing);
  });

  testApp('asking sends nothing by itself', (tester) async {
    final app = await open(tester, [
      _issue('Anna'),
      const RecipientIssue(ben, RecipientProblem.someDevices, name: 'Ben'),
    ]);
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
    await app.press('Show');
    // Anna could not read what she is asked, and there is no chat with her.
    expect(inDialog(find.text('Ask')), findsOneWidget);
    await app.tap(
      find.descendant(
        of: group('Device not confirmed'),
        matching: find.text('Copy text for them'),
      ),
    );
    expect(copied.single, contains('confirm it in the settings'));
    await app.tap(inDialog(find.text('Ask')));
    expect(find.byType(UnreadersDialog), findsNothing);
    // The words wait in the field of the private chat.
    expect(
      find.descendant(
        of: find.byType(AppComposer),
        matching: find.textContaining('confirm it in the settings'),
      ),
      findsOneWidget,
    );
    expect(account.timelines['ben']!.calls, isEmpty);
  });

  testApp('nobody is asked where they could not read it', (tester) async {
    final app = await open(tester, [
      const RecipientIssue(ben, RecipientProblem.unconfirmedDevices),
    ]);
    await app.press('Show');
    expect(inDialog(find.text('Ask')), findsNothing);
  });

  testApp('asking leaves alone what waits in the field', (tester) async {
    final app = await open(tester, [
      const RecipientIssue(ben, RecipientProblem.someDevices, name: 'Ben'),
    ]);
    await account.saveDraft('ben', const Draft('half a word'));
    await app.press('Show');
    await app.tap(inDialog(find.text('Ask')));
    final field = find.byType(AppComposer);
    expect(
      find.descendant(of: field, matching: find.text('half a word')),
      findsOneWidget,
    );
  });

  testApp('two with the same name are told apart', (tester) async {
    final app = await open(tester, [
      _issue('anna1', RecipientProblem.noKeys, 'Anna'),
      _issue('anna2', RecipientProblem.noKeys, 'Anna'),
      _issue('Cem', RecipientProblem.noKeys),
    ]);
    await app.press('Show');
    expect(inDialog(find.textContaining('@anna1:example.org')), findsOne);
    expect(inDialog(find.textContaining('@anna2:example.org')), findsOne);
    expect(inDialog(find.textContaining('@Cem:example.org')), findsNothing);
  });

  testApp('of forty the next ones come when asked for', (tester) async {
    final app = await open(tester, [
      for (var i = 1; i <= 40; i++) _issue('P$i'),
    ]);
    await app.press('Show');
    expect(inDialog(find.byType(AppPersonRow)), findsNWidgets(20));
    await app.press('Show 20 more');
    expect(inDialog(find.byType(AppPersonRow)), findsNWidgets(40));
  });

  testApp('a changed identity never becomes a number', (tester) async {
    final app = await open(tester, [
      _issue('Anna'),
      const RecipientIssue(
        ben,
        RecipientProblem.identityChanged,
        name: 'Ben',
        identity: 'k1',
      ),
    ]);
    // It stands first, by name, and stops sending.
    expect(find.textContaining('has a new identity'), findsOneWidget);
    account.timelines['trip']!.issues = const [
      RecipientIssue(
        ben,
        RecipientProblem.identityChanged,
        name: 'Ben',
        identity: 'k1',
      ),
    ];
    await app.settle();
    expect(find.textContaining('has a new identity'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Not everyone')), findsNothing);
    account.timelines['trip']!.issues = [_issue('Anna')];
    await app.settle();
    expect(card(tester).title, 'One person cannot read along yet');
  });

  testApp('a screen reader hears a group as a group', (tester) async {
    final app = await open(tester, [
      _issue('Anna'),
      _issue('Cem', RecipientProblem.noKeys),
    ]);
    await app.press('Show');
    for (final (title, name, other) in [
      ('Device not confirmed', 'Anna', 'Cem'),
      ('No device', 'Cem', 'Anna'),
    ]) {
      final node = tester.getSemantics(group(title));
      final heard = <String>[];
      void hear(SemanticsNode node) {
        heard.add(node.label);
        node.visitChildren((child) {
          hear(child);
          return true;
        });
      }

      hear(node);
      expect(heard, contains(title));
      expect(heard.join(' '), contains(name));
      expect(heard.join(' '), isNot(contains(other)));
    }
  });

  for (final look in looks) {
    testWidgets(
      'pictures ${look.name}',
      (tester) async {
        final app = await open(
          tester,
          [
            _issue('Anna'),
            _issue('Benedikt Oberhuber-Lang'),
            _issue('Cem', RecipientProblem.noKeys),
            const RecipientIssue(
              ben,
              RecipientProblem.someDevices,
              name: 'Ben',
            ),
          ],
          look: look,
          size: look.name == 'phone-large' ? const Size(360, 640) : null,
        );
        await app.picture('unreaders card ${look.name}');
        final button = find.descendant(
          of: find.byType(IssueNote),
          matching: find.byType(AppButton),
        );
        await app.tap(
          button.evaluate().isEmpty ? find.byType(IssueNote) : button.last,
        );
        await app.picture('unreaders list ${look.name}');
        await tester.ensureVisible(row('Anna'));
        await app.settle();
        await app.tap(row('Anna'));
        await app.picture('unreaders person ${look.name}');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }
}
