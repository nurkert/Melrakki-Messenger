// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    AppWriting? writing, {
    bool reduceMotion = false,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: AppTheme(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: AppWritingBubble(writing: writing),
          ),
        ),
      ),
    ),
  );

  double height(WidgetTester tester) =>
      tester.getSize(find.byType(AppWritingBubble)).height;
  const ben = AppWriting(label: 'Ben is writing', words: 'Ben');

  testWidgets('opens, moves while somebody writes, and rests afterwards', (
    tester,
  ) async {
    await show(tester, null);
    expect(height(tester), 0);
    expect(tester.binding.transientCallbackCount, 0);
    await show(tester, ben);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 60));
    expect(height(tester), inExclusiveRange(0, 40));
    await tester.pump(const Duration(seconds: 2));
    expect(height(tester), greaterThan(40));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    // It closes with what it said.
    await show(tester, null);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('Ben'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(height(tester), 0);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('whoever goes on writing while it closes opens it again', (
    tester,
  ) async {
    await show(tester, ben);
    await tester.pump(const Duration(seconds: 1));
    await show(tester, null);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 90));
    final between = height(tester);
    await show(tester, ben);
    await tester.pump();
    expect(height(tester), closeTo(between, 1), reason: 'nothing jumps');
    await tester.pump(const Duration(seconds: 2));
    expect(height(tester), greaterThan(40));
  });

  testWidgets('is there at once and still with reduced motion', (tester) async {
    await show(tester, null, reduceMotion: true);
    await show(tester, ben, reduceMotion: true);
    expect(height(tester), greaterThan(40));
    expect(tester.binding.transientCallbackCount, 0);
    await show(tester, null, reduceMotion: true);
    await tester.pump();
    expect(height(tester), 0);
  });
}
