// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester, {
  String host = '',
  String? loading,
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
  Brightness brightness = Brightness.light,
}) => tester.pumpWidget(
  MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(scale),
      platformBrightness: brightness,
      disableAnimations: true,
    ),
    child: Directionality(
      textDirection: direction,
      child: AppTheme(
        child: Center(
          child: SizedBox(
            width: 320,
            height: 500,
            child: AppServicePage(
              host: host,
              hostLabel: 'Page of $host',
              loadingLabel: loading,
              child: const SizedBox.expand(key: ValueKey('page')),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('the whole address stands there, however long it is', (
    tester,
  ) async {
    final host = '${'very-long-part.' * 12}service.test';
    for (final brightness in Brightness.values) {
      for (final direction in TextDirection.values) {
        for (final scale in [1.0, 1.3, 2.0]) {
          await _pump(
            tester,
            host: host,
            scale: scale,
            direction: direction,
            brightness: brightness,
          );
          expect(tester.takeException(), isNull);
          final text = tester.widget<Text>(
            find.text(host.replaceAll('.', '\u200B.')),
          );
          // Its end is in view, and the page keeps half of the room.
          final frame = tester.getRect(find.byType(AppServicePage));
          final page = tester.getRect(find.byKey(const ValueKey('page')));
          expect(page.height, greaterThan(frame.height / 2 - 4));
          expect(
            tester.getRect(find.byWidget(text)).bottom,
            lessThanOrEqualTo(page.top),
          );
          expect(text.maxLines, isNull);
          expect(text.overflow, isNull);
          expect(text.textDirection, TextDirection.ltr);
          expect(
            text.style!.color,
            AppTheme.of(tester.element(find.byType(AppServicePage)))
                .colors
                .text,
          );
        }
      }
    }
  });

  testWidgets('it says what loads until there is an address', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, loading: 'Loading the page');
    expect(find.bySemanticsLabel('Loading the page'), findsOneWidget);
    expect(find.text('Loading the page'), findsOneWidget);
    await _pump(tester, host: 'service.test', loading: 'Loading the page');
    expect(find.bySemanticsLabel('Page of service.test'), findsOneWidget);
    expect(find.text('Loading the page'), findsNothing);
    expect(find.byType(AppLateSpinner), findsOneWidget);
    await _pump(tester, host: 'service.test');
    expect(find.byType(AppLateSpinner), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('page'))).width, 318);
    handle.dispose();
  });
}
