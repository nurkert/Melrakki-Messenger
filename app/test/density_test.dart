// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How many messages fit on a screen, in invented groups with many changes of
// person.
import 'dart:io';

import 'package:app/src/shared/clock.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/busy_chats.dart';
import 'support/fake_account.dart';
import 'support/gallery.dart';
import 'support/story.dart';

/// So many fitted before time, name and picture moved into and beside the
/// bubble, measured by this test at 15d80ec0.
const _before = {
  'busy-phone-1.0': 5.69,
  'busy-phone-1.3': 4.70,
  'busy-computer-1.0': 6.56,
  'busy-computer-1.3': 5.43,
  'bridged-phone-1.0': 5.69,
  'bridged-phone-1.3': 4.42,
  'bridged-computer-1.0': 6.56,
  'bridged-computer-1.3': 5.43,
};

void main() {
  setUpAll(loadGalleryFonts);
  for (final isBridged in [false, true]) {
    for (final place in [onPhone, onComputer]) {
      for (final scale in [1.0, 1.3]) {
        final name = '${isBridged ? 'bridged' : 'busy'}-${place.device}-$scale';
        testWidgets(name, variant: TargetPlatformVariant.only(place.platform), (
          tester,
        ) async {
          otherClock = () => storyNow;
          addTearDown(() => otherClock = null);
          final app = await AppTester.create(tester);
          await app.createVault();
          final talk = busyTalk(isBridged: isBridged);
          app.account = FakeAccount(chats: [busyChat(isBridged: isBridged)])
            ..timelines[isBridged ? 'bridged' : 'busy'] = (FakeTimeline([
              ...talk.reversed,
            ])..rights = busyRights);
          await app.start(
            size: place.size,
            pixelRatio: place.ratio,
            safe: place.safe,
            textScale: scale,
          );
          await app.unlock();
          await app.tap(find.text('Lake on Saturday'));
          await app.settle();
          final view = tester.widget<AppTimelineView>(
            find.byType(AppTimelineView),
          );
          final list = tester.getRect(find.byType(AppTimelineView));
          // Between what floats at the top and the field.
          final room = list.height - view.topPadding - view.bottomPadding;
          final position = Scrollable.of(
            tester.element(find.byType(AppBubble).first),
          ).position;
          final folder = Platform.environment['DENSITY'];
          if (folder != null) await app.picture(name, into: folder);
          // All of it, so that no chance of the place counts.
          position.jumpTo(position.maxScrollExtent);
          await app.settle();
          final all =
              position.maxScrollExtent -
              position.minScrollExtent +
              position.viewportDimension -
              view.topPadding -
              view.bottomPadding;
          final fit = room / (all / talk.length);
          expect(
            fit / _before[name]!,
            greaterThanOrEqualTo(1.4),
            reason: '${fit.toStringAsFixed(2)} fit',
          );
          if (folder != null) {
            // ignore: avoid_print
            print('$name fit ${fit.toStringAsFixed(2)}');
          }
        });
      }
    }
  }
}
