// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Quiet chats, requests and blocking at a service, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/shared/failure_text.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_pictures.dart';

const _contact = '@invented_1:example.org';

void main() {
  setUpAll(loadPictureFont);
  for (final look in [
    ...looks,
    (
      name: 'phone-largest',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.light,
    ),
  ]) {
    _pictures(look);
  }
}

void _pictures(Look look) {
  final texts = lookupAppLocalizations(look.locale);
  final isDesktop = look.size == desktop;
  final platform = TargetPlatformVariant.only(
    isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);

  testWidgets('standing ${look.name}', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final service = foreignName('Instagram');
    app.account = FakeAccount(
      chats: [
        chat(
          'a',
          name: 'Lena Fischer',
          contactId: _contact,
          bridge: ChatBridge(
            service: 'instagram',
            name: 'Instagram',
            bot: const Person('@bot:example.org', 'Bot'),
          ),
          last: message('Hello!', sender: _contact, time: noon),
        ),
        chat(
          'b',
          name: 'Choir',
          isDirect: false,
          isQuiet: true,
          unread: 3,
          last: message('On Tuesday', time: noon),
        ),
        chat(
          'c',
          name: 'Flea market',
          isDirect: false,
          isQuiet: true,
          last: message('Sold', time: noon),
        ),
      ],
      messages: {
        'a': [message('Hello!', sender: _contact, time: noon)],
      },
    );
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    await app.picture('standing-list-${look.name}');
    await app.tap(find.widgetWithText(AppRow, texts.quietChats));
    await app.picture('standing-quiet-${look.name}');

    await app.tap(find.widgetWithText(AppConversationTile, 'Lena Fischer'));
    app.account.timelines['a']!
      ..answersThere = false
      ..abilities = const ChatAbilities(
        source: AbilitySource.bridge,
        service: 'Instagram',
        standing: StandingThere(
          canBlock: true,
          canUnblock: true,
          isRequest: true,
          canAccept: true,
        ),
      );
    await app.settle();
    await app.picture('standing-request-${look.name}');
    await app.run(AppAction.chatDetails);
    await app.tap(find.widgetWithText(AppRow, texts.contactMore));
    await app.tap(find.widgetWithText(AppRow, texts.ignore));
    await app.picture('standing-block-${look.name}');
    await app.tap(find.widgetWithText(AppRow, texts.blockThere(service)));
    await app.picture('standing-unknown-${look.name}');
  }, variant: platform);
}
