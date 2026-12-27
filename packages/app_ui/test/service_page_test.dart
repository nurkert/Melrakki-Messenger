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
  bool isStill = true,
}) => tester.pumpWidget(
  MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(scale),
      platformBrightness: brightness,
      disableAnimations: isStill,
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
              leading: const SizedBox.square(dimension: 32),
              trailing: const SizedBox.square(dimension: 32),
              child: const SizedBox.expand(key: ValueKey('page')),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  final shown = find.descendant(
    of: find.byType(AppServicePage),
    matching: find.byType(RichText),
  );
  String textOf(WidgetTester tester) => tester
      .widget<RichText>(shown)
      .text
      .toPlainText()
      .replaceAll('\u200B', '');

  test('a long address keeps its end, cut between two names', () {
    String cut(String host, int room) =>
        AppServicePage.shownHost(host, (text) => text.length <= room);
    expect(cut('www.service.test', 16), 'www.service.test');
    expect(cut('a.b.www.service.test', 18), '\u2026.www.service.test');
    // Never less than three names, and never a part of one.
    expect(cut('a.b.www.service.test', 5), '\u2026.www.service.test');
    expect(cut('www.service.test', 5), 'www.service.test');
    expect(cut('service.test.foreign.test', 20), '\u2026.test.foreign.test');
  });

  testWidgets('the end of the address is seen, however long it is', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    for (final host in [
      '${'very-long-part.' * 12}service.test',
      '${'a' * 63}.${'b' * 63}.${'c' * 63}.service.test',
      '${'a' * 63}.${'b' * 63}.${'c' * 59}.test',
    ]) {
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
            final text = textOf(tester);
            expect(host, endsWith(text.replaceFirst('\u2026', '')));
            // Its end is in view, and the page keeps half of the room.
            final frame = tester.getRect(find.byType(AppServicePage));
            final page = tester.getRect(find.byKey(const ValueKey('page')));
            expect(page.height, greaterThanOrEqualTo(frame.height / 2 - 4));
            expect(tester.getRect(shown).bottom, lessThanOrEqualTo(page.top));
            final widget = tester.widget<RichText>(shown);
            expect(widget.overflow, TextOverflow.clip);
            expect(widget.maxLines, isNull);
            expect(widget.textDirection, TextDirection.ltr);
            expect(find.bySemanticsLabel('Page of $host'), findsOneWidget);
          }
        }
      }
    }
    handle.dispose();
  });

  testWidgets('the address stands in the middle of one round surface', (
    tester,
  ) async {
    await _pump(tester, host: 'www.service.test');
    final frame = tester.getRect(find.byType(AppServicePage));
    final page = tester.getRect(find.byKey(const ValueKey('page')));
    expect(page.left, frame.left);
    expect(page.right, frame.right);
    expect(page.bottom, frame.bottom);
    final clip = tester.widget<ClipRRect>(
      find.descendant(
        of: find.byType(AppServicePage),
        matching: find.byType(ClipRRect),
      ),
    );
    expect(clip.borderRadius, BorderRadius.circular(AppRadii.l));
    final address = tester
        .getRect(find.byType(AppIcon))
        .expandToInclude(tester.getRect(shown));
    expect(address.center.dx, moreOrLessEquals(frame.center.dx, epsilon: 1));
  });

  testWidgets('it says what loads until there is an address', (tester) async {
    final handle = tester.ensureSemantics();
    AppProgressLine line() => tester.widget(find.byType(AppProgressLine));
    await _pump(tester, loading: 'Loading the page');
    expect(find.bySemanticsLabel('Loading the page'), findsOneWidget);
    expect(find.text('Loading the page'), findsOneWidget);
    expect(find.byType(AppIcon), findsNothing, reason: 'nothing is safe yet');
    await _pump(tester, host: 'service.test', loading: 'Loading the page');
    expect(find.bySemanticsLabel('Page of service.test'), findsOneWidget);
    expect(find.text('Loading the page'), findsNothing);
    expect(line().isRunning, isTrue);
    expect(tester.hasRunningAnimations, isFalse, reason: 'reduced motion');
    await _pump(tester, host: 'service.test');
    expect(line().isRunning, isFalse);
    handle.dispose();
  });

  testWidgets('the line runs only while something loads', (tester) async {
    await _pump(tester, loading: 'Loading', isStill: false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.hasRunningAnimations, isTrue);
    await _pump(tester, host: 'service.test', isStill: false);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });
}
