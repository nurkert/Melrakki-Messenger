// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a list that changes while it is let go is looked at all the '
      'same', (tester) async {
    final rows = ValueNotifier(30);
    addTearDown(rows.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var looks = 0;
    final isDone = Completer<void>();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: AppTheme(
            child: ValueListenableBuilder(
              valueListenable: rows,
              builder: (context, count, _) => AppPull(
                onPull: () {
                  looks++;
                  return isDone.future;
                },
                top: 0,
                releaseText: 'Let go',
                lookingText: 'Looking',
                doneText: 'Done',
                builder: (context, room) => ListView(
                  controller: scroll,
                  physics: AppPull.physics,
                  children: [
                    LayoutBuilder(
                      builder: (_, _) {
                        if (count > 30) scroll.position.correctPixels(0);
                        return SizedBox(height: room);
                      },
                    ),
                    for (var i = 0; i < count; i++)
                      SizedBox(height: 50, child: Text('$i')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(const Offset(400, 100));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 50));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('Let go'), findsOneWidget);
    await finger.up();
    // A mail comes, what is looked at keeps its place, and the list comes to rest
    // while it is laid out.
    rows.value = 31;
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(looks, 1);
    expect(find.text('Looking'), findsOneWidget);
    isDone.complete();
    await tester.pump(AppDurations.grow);
    await tester.pump(AppDurations.grow);
    await tester.pumpAndSettle();
    expect(find.text('Looking'), findsNothing);
  });
}
