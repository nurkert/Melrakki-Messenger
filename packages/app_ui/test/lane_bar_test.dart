// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required double scale}) =>
      tester.pumpWidget(
        WidgetsApp(
          color: AppColors.light.accent,
          localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
          pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
            settings: route,
            pageBuilder: (context, _, _) => builder(context),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: AppTheme(
              settings: const AppearanceSettings(),
              child: child!,
            ),
          ),
          home: Center(
            child: SizedBox(
              // What a phone of 360 leaves.
              width: 332,
              child: AppLaneBar(
                symbol: AppLaneSymbol(AppIcons.eyeOff),
                color: AppColors.light.textMuted,
                title: '12345 12345',
                detail: '1 new · more',
                news: '1 new',
                actionLabel: 'All',
                isWide: true,
                onAction: () {},
              ),
            ),
          ),
        ),
      );

  bool isCut(WidgetTester tester, String text) => tester
      .renderObject<RenderParagraph>(
        find.descendant(of: find.text(text), matching: find.byType(RichText)),
      )
      .didExceedMaxLines;

  testWidgets('says everything that matters in the largest text', (
    tester,
  ) async {
    await pump(tester, scale: 2);
    expect(isCut(tester, '12345 12345'), isFalse);
    expect(isCut(tester, '1 new'), isFalse);
    await pump(tester, scale: 1);
    expect(find.text('1 new · more'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(isCut(tester, '12345 12345'), isFalse);
  });
}
