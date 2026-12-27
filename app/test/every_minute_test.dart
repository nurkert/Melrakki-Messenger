// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/scheduled/every_minute.dart';
import 'package:app/src/scheduled/scheduled_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var now = DateTime(2026, 1, 9, 12, 0, 30);
  setUp(() => now = DateTime(2026, 1, 9, 12, 0, 30));

  Future<ProviderContainer> show(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [serverClockProvider.overrideWithValue(() => now)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: EveryMinute(
          builder: (_, now) =>
              Text('${now.minute}', textDirection: TextDirection.ltr),
        ),
      ),
    );
    return container;
  }

  testWidgets('draws again when a minute is over', (tester) async {
    final container = await show(tester);
    addTearDown(container.dispose);
    expect(find.text('0'), findsOneWidget);
    now = now.add(const Duration(seconds: 40));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('a lock without a frame after it is no error', (tester) async {
    final container = await show(tester);
    container.dispose();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
