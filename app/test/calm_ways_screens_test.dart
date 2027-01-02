// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Somebody who is reached in several ways, without and with the lines of the
// services, in the sizes and looks of the app. With PICTURES they are written
// to that folder.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/lanes/lane_graph.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/calm_ways.dart';
import 'support/person_mail.dart';

const _small = Size(360, 740);

void main() {
  setUpAll(loadPictureFont);

  for (final (name, size, scale, brightness, locale, bubbles) in const [
    ('phone-light', phone, 1.0, Brightness.light, 'en', AppOwnBubbles.lights),
    ('phone-dark', phone, 1.0, Brightness.dark, 'de', AppOwnBubbles.lights),
    ('phone-plain', phone, 1.0, Brightness.light, 'en', AppOwnBubbles.plain),
    ('plain-dark', phone, 1.0, Brightness.dark, 'en', AppOwnBubbles.plain),
    ('phone-green', phone, 1.0, Brightness.light, 'en', AppOwnBubbles.green),
    ('phone-indigo', phone, 1.0, Brightness.dark, 'en', AppOwnBubbles.indigo),
    ('small-200', _small, 2.0, Brightness.light, 'de', AppOwnBubbles.lights),
    (
      'desktop-light',
      desktop,
      1.0,
      Brightness.light,
      'de',
      AppOwnBubbles.lights,
    ),
    ('desktop-dark', desktop, 1.0, Brightness.dark, 'en', AppOwnBubbles.lights),
  ]) {
    for (final hasMedia in [false, true]) {
      final look = '$name${hasMedia ? '-media' : ''}';
      testWidgets(
        'one chat, or a line for each service: $look',
        variant: TargetPlatformVariant.only(
          size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
        ),
        (tester) async {
          final app = await openCalm(
            tester,
            size: size,
            scale: scale,
            brightness: brightness,
            locale: Locale(locale),
            bubbles: bubbles,
            hasMedia: hasMedia,
          );
          expect(tester.takeException(), isNull);
          expect(find.byType(AppWaySign), findsOneWidget);
          await app.picture('$look-off', isCut: true);
          app.account.timelines['whatsapp']!.typing = [
            Person(calmContact('whatsapp'), 'Lena'),
          ];
          await app.settle();
          expect(find.byType(AppWritingBubble), findsOneWidget);
          await app.picture('$look-writing', isCut: true);
          app.account.timelines['whatsapp']!.typing = const [];
          await app.settle();
          if (!hasMedia) {
            await app.tap(find.byType(AppWayFoldButton));
            expect(app.content.read(openSwitchesProvider), isTrue);
            expect(tester.takeException(), isNull);
            app.content.read(hiddenWaysProvider.notifier).hide('whatsapp');
            await app.settle();
            await app.picture('$look-unfolded', isCut: true);
            await app.tap(find.byType(AppWayFoldButton));
            await app.picture('$look-partial', isCut: true);
            app.content.read(hiddenWaysProvider.notifier).showOnly('signal');
            await app.settle();
            await app.picture('$look-only', isCut: true);
            app.content.read(hiddenWaysProvider.notifier).showAll();
            await app.settle();
          }
          app.content.read(laneGraphProvider.notifier).set(isOn: true);
          await app.settle();
          expect(find.byType(AppWaySign), findsNothing);
          expect(tester.takeException(), isNull);
          await app.picture('$look-on', isCut: true);
          app.account.timelines['whatsapp']!.typing = [
            Person(calmContact('whatsapp'), 'Lena'),
          ];
          await app.settle();
          await app.picture('$look-on-writing', isCut: true);
        },
      );
    }
  }
}
