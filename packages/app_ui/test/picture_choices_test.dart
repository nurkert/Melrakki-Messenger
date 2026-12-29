// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final picture = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    ),
  );

  Future<List<int>> show(
    WidgetTester tester, {
    double width = 400,
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
    bool isOff = false,
  }) async {
    final chosen = <int>[];
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, _) => MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: direction,
            child: AppTheme(
              settings: const AppearanceSettings(),
              child: FocusScope(
                autofocus: true,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: AppPictureChoices<int>(
                      label: 'Icon',
                      value: 1,
                      choices: [
                        (value: 1, title: 'Schlafend', picture: picture),
                        (value: 2, title: 'Wach', picture: picture),
                        (value: 3, title: 'Weit weg', picture: picture),
                      ],
                      onChanged: isOff ? null : chosen.add,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    return chosen;
  }

  double x(WidgetTester tester, String name) =>
      tester.getCenter(find.text(name)).dx;

  testWidgets('a press chooses, and one says which is chosen', (tester) async {
    final semantics = tester.ensureSemantics();
    final chosen = await show(tester);
    await tester.tap(find.text('Wach'));
    expect(chosen, [2]);
    expect(
      tester.getSemantics(find.text('Schlafend')),
      isSemantics(label: 'Schlafend', isSelected: true, isButton: true),
    );
    expect(
      tester.getSemantics(find.text('Wach')),
      isSemantics(label: 'Wach', isSelected: false, isButton: true),
    );
    semantics.dispose();
  });

  testWidgets('the keyboard reaches every picture', (tester) async {
    final chosen = await show(tester);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    }
    expect(chosen, [1, 2, 3]);
  });

  testWidgets('nothing can be chosen while it is off', (tester) async {
    final chosen = await show(tester, isOff: true);
    await tester.tap(find.text('Wach'), warnIfMissed: false);
    expect(chosen, isEmpty);
  });

  testWidgets('from right to left the first one is on the right', (
    tester,
  ) async {
    await show(tester, direction: TextDirection.rtl);
    expect(x(tester, 'Schlafend'), greaterThan(x(tester, 'Wach')));
  });

  testWidgets('large text in a narrow window breaks into rows', (tester) async {
    await show(tester, width: 300, textScale: 2);
    expect(x(tester, 'Schlafend'), x(tester, 'Wach'));
  });
}
