// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _bot = Person('@examplebot:example.org', 'Bridge bot');

/// Messages for which this device has no key.
void main() {
  setUpAll(loadPictureFont);

  late FakeAccount account;

  Future<AppTester> open(WidgetTester tester, {Look? look}) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    Message closed(int day) => message(
      'closed $day',
      sender: day.isEven ? ben : anna,
      time: DateTime(2026, 3, day, 12),
      content: const UndecryptableContent(isBeforeDevice: true),
    );
    final hello = message('Hello', time: DateTime(2026, 4, 2, 9));
    account = app.account = FakeAccount(
      chats: [
        chat('ben', name: 'Ben', last: hello),
        chat('new', name: 'Mira', last: closed(9)),
      ],
      messages: {
        'ben': [hello, for (var i = 12; i > 0; i--) closed(i)],
        'new': [closed(9)],
      },
    );
    account.timelines['ben']!.bridge = BridgeCheck(
      bot: _bot,
      service: 'Example',
      trust: BridgeTrust.signed,
      refusesOldKeys: true,
    );
    look == null
        ? await app.start()
        : await app.start(
            locale: look.locale,
            size: look.name == 'phone-large' ? const Size(360, 640) : look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    return app;
  }

  testWidgets(
    'the list says it in one calm word, and the line opens by a key',
    (tester) async {
      final app = await open(tester);
      expect(find.text('Cannot be read here'), findsOneWidget);
      expect(find.textContaining('decrypted'), findsNothing);
      await app.tap(find.widgetWithText(AppConversationTile, 'Ben'));
      final line = find.textContaining('12 messages cannot be read');
      expect(line, findsOneWidget);
      final more = find.text('What helps');
      for (var i = 0; i < 40; i++) {
        if (Focus.of(tester.element(more)).hasPrimaryFocus) break;
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await app.settle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.text('Messages that cannot be read here'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('new ones stand below the line for what is new', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    Message closed(int day) => message(
      'closed $day',
      sender: ben,
      time: DateTime(2026, 3, day, 12),
      content: const UndecryptableContent(),
    );
    app.account = FakeAccount(
      chats: [chat('ben', name: 'Ben', last: closed(9), unread: 2)],
      messages: {
        'ben': [for (var i = 9; i > 4; i--) closed(i)],
      },
    );
    await app.start();
    await app.unlock();
    await app.tap(find.widgetWithText(AppConversationTile, 'Ben'));
    double at(String words) => tester.getCenter(find.textContaining(words)).dy;
    expect(at('3 messages cannot'), lessThan(at('New messages')));
    expect(at('New messages'), lessThan(at('2 messages cannot')));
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
        final app = await open(tester, look: look);
        await app.picture('locked list ${look.name}');
        await app.tap(find.widgetWithText(AppConversationTile, 'Ben'));
        await app.picture('locked line ${look.name}');
        await app.tap(find.byType(AppTextLink).first);
        await app.picture('locked help ${look.name}');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }
}
