// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Messages with a format, in the looks of screens_test.dart, which also says
// how to see the pictures.
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_formatted.dart';

void main() {
  setUpAll(loadPictureFont);

  for (final look in looks) {
    final isGerman = look.locale.languageCode == 'de';
    testWidgets(
      'fit in ${look.name}',
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
      (tester) async {
        final now = DateTime.now();
        final noon = DateTime(now.year, now.month, now.day, 12);
        final talk = [
          message(
            '',
            sender: anna,
            time: noon.add(const Duration(minutes: 4)),
            content: formatted(
              '**Yes**, with `--checksum`:\n```\nrsync -c\n```',
              '<p><strong>${isGerman ? 'Ja' : 'Yes'}</strong>, '
                  '${isGerman ? 'mit' : 'with'} <code>--checksum</code>:</p>'
                  '<pre><code>rsync -c photos/ backup:/\n</code></pre>'
                  '<blockquote>${isGerman ? 'sonntags' : 'on Sundays'}'
                  '</blockquote>',
            ),
          ),
          message(
            '',
            time: noon,
            content: assistantAnswer(isGerman: isGerman),
          ),
        ];
        final app = await AppTester.create(tester);
        await app.createVault();
        app.newAccount = () => FakeAccount(
          chats: [chat('a', name: 'Helper', last: talk.first)],
        )..timelines['a'] = FakeTimeline(talk);
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        await app.tap(find.text('Helper'));
        await app.picture('1-end-${look.name}');
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 420));
        await app.settle();
        await app.picture('2-beginning-${look.name}');
      },
    );
  }
}
