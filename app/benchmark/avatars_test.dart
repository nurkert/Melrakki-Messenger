// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/app_tester.dart';
import '../test/support/fake_account.dart';
import '../test/support/sample_faces.dart';

/// How long the frames take in which a list of 500 chats moves, without
/// pictures and with one of its own for each chat: building, layout and the
/// commands to draw, but not the drawing itself. Run it alone:
/// flutter test benchmark/avatars_test.dart
void main() {
  for (final hasPictures in [false, true, false, true]) {
    testWidgets('500 chats, pictures: $hasPictures', (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      final account = app.account = FakeAccount(
        chats: [
          for (var i = 0; i < 500; i++)
            chat(
              'c$i',
              name: 'Chat $i',
              contactId: '@c$i:example.org',
              pictureId: hasPictures ? 'p$i' : null,
              last: message('A few words of message $i'),
            ),
        ],
      );
      await tester.runAsync(() async {
        final faces = [for (final face in Face.values) await facePng(face)];
        for (var i = 0; i < 500; i++) {
          account.pictures.here['p$i'] = faces[i % faces.length];
        }
      });
      await app.start(size: const Size(390, 800));
      await app.unlock();
      final list = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(list).position;
      final times = <int>[];
      final watch = Stopwatch();
      for (var round = 0; round < 2; round++) {
        for (var i = 0; i < 300; i++) {
          position.jumpTo(
            math.min(position.maxScrollExtent, position.pixels + 40),
          );
          // Room for the pictures, as between two frames.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
          watch
            ..reset()
            ..start();
          await tester.pump(const Duration(milliseconds: 16));
          times.add(watch.elapsedMicroseconds);
        }
        position.jumpTo(0);
        await tester.pump();
      }
      times.sort();
      String at(double share) =>
          (times[(times.length * share).floor()] / 1000).toStringAsFixed(1);
      final shown = tester
          .widgetList<AppAvatar>(find.byType(AppAvatar))
          .where((avatar) => avatar.picture != null)
          .length;
      // ignore: avoid_print, the result
      print(
        'pictures $hasPictures ($shown shown): median ${at(0.5)} ms, '
        '95 % ${at(0.95)} ms, 99 % ${at(0.99)} ms, longest '
        '${(times.last / 1000).toStringAsFixed(1)} ms',
      );
    });
  }
}
