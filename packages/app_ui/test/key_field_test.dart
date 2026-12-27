// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/input/app_key_field.dart' show KeyGrid, keyRows;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final key = [
  for (var i = 0; i < 13; i++)
    '${'ABCDEFGHJKLMN'[i]}1X$i'.padRight(4, 'Z').substring(0, 4),
];

Widget app(Widget child, {double width = 380, double scale = 1}) => WidgetsApp(
  color: AppColors.light.accent,
  localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
  builder: (_, _) => AppTheme(
    settings: AppearanceSettings(textScale: scale),
    child: Overlay.wrap(
      child: Center(
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  ),
);

void main() {
  TextEditingValue type(
    String before,
    String after, {
    int? caret,
    int? from,
    bool keepsCase = false,
  }) => AppKeyFormatter(keepsCase: keepsCase).formatEditUpdate(
    TextEditingValue(
      text: before,
      selection: TextSelection.collapsed(offset: from ?? before.length),
    ),
    TextEditingValue(
      text: after,
      selection: TextSelection.collapsed(offset: caret ?? after.length),
    ),
  );

  group('AppKeyFormatter', () {
    test('makes groups while somebody types', () {
      expect(type('ABC', 'ABCd').text, 'ABCD');
      final next = type('ABCD', 'ABCDe');
      expect(next.text, 'ABCD-E');
      expect(next.selection.end, 6);
      expect(type('ABC', 'ABCd', keepsCase: true).text, 'ABCd');
    });

    test('takes a pasted key however its groups are divided', () {
      for (final between in ['-', ' ', '', ' - ', '\n', '–']) {
        expect(type('', key.join(between)).text, key.join('-'));
      }
    });

    test('a group in the middle is typed again without moving the others', () {
      final all = key.join('-');
      // The second group is selected, and Q replaces it.
      final once = type(all, '${key[0]}-Q-${key.skip(2).join('-')}', caret: 6);
      expect(once.text, '${key[0]}-Q-${key.skip(2).join('-')}');
      expect(once.selection.end, 6);
      var now = once;
      for (final letter in ['R', 'S', 'T']) {
        final at = now.selection.end;
        now = type(
          now.text,
          now.text.replaceRange(at, at, letter),
          from: at,
          caret: at + 1,
        );
      }
      expect(now.text, [key[0], 'QRST', ...key.skip(2)].join('-'));
      expect(now.selection.end, now.text.length, reason: 'all are done');
    });

    test('what is too much for a group goes on in the next', () {
      expect(type('ABCD-EF', 'ABCDX-EF', caret: 5).text, 'ABCD-XEF');
    });

    test('a hyphen is no letter to take away', () {
      final back = type('ABCD-EF', 'ABCDEF', from: 5, caret: 4);
      expect(back.text, 'ABC-EF');
      expect(back.selection.end, 3);
      final forward = type('ABCD-EF', 'ABCDEF', from: 4, caret: 4);
      expect(forward.text, 'ABCD-F');
    });

    test('takes no letter more than a key has, but shows a longer one', () {
      final all = key.join('-');
      expect(type(all, '${all}Q').text, all);
      final long = '$all QQQQ';
      expect(type('', long).text, long);
      expect(AppKeyFormatter.groupsOf(long, 13), hasLength(14));
    });

    test('never loses or adds a letter, wherever it is typed', () {
      // Every place in a half-typed key, by the slow way.
      const text = 'ABCD-EF-GHJK-L';
      for (var at = 0; at <= text.length; at++) {
        final value = type(
          text,
          text.replaceRange(at, at, 'x'),
          from: at,
          caret: at + 1,
        );
        String letters(String s) => s.replaceAll('-', '');
        expect(
          letters(value.text),
          letters(text.replaceRange(at, at, 'X')),
          reason: '$at',
        );
        expect(value.selection.end, inInclusiveRange(0, value.text.length));
        expect(
          value.text.split('-').every((g) => g.length <= 4),
          isTrue,
          reason: value.text,
        );
      }
    });

    test('waits for the end of a composed letter', () {
      const now = TextEditingValue(
        text: 'abc',
        composing: TextRange(start: 0, end: 3),
      );
      expect(
        AppKeyFormatter().formatEditUpdate(TextEditingValue.empty, now),
        now,
      );
    });
  });

  test('the groups stand symmetrically in every width', () {
    expect(keyRows(13, 5), [4, 5, 4]);
    expect(keyRows(13, 9), [4, 5, 4]);
    expect(keyRows(13, 4), [3, 2, 3, 2, 3]);
    expect(keyRows(13, 2), List.filled(13, 1));
    expect(keyRows(12, 6), [4, 4, 4]);
    expect(keyRows(12, 3), [3, 3, 3, 3]);
    expect(keyRows(3, 5), [3]);
    for (var count = 1; count < 16; count++) {
      for (var fit = 1; fit < 16; fit++) {
        final rows = keyRows(count, fit);
        expect(rows.fold(0, (a, b) => a + b), count);
        expect(rows, rows.reversed.toList());
        expect(rows.every((row) => row <= fit), isTrue);
      }
    }
  });

  testWidgets('a group stands at the same place when it is shown and typed', (
    tester,
  ) async {
    for (final (width, scale) in [(330.0, 1.0), (300.0, 1.6), (260.0, 2.0)]) {
      final controller = TextEditingController(text: key.join('-'));
      final focus = FocusNode();
      List<Offset> places() => [
        for (final group in key)
          tester.getCenter(
                find.descendant(
                  of: find.byType(KeyGrid),
                  matching: find.text(group),
                ),
              ) -
              tester.getTopLeft(find.byType(KeyGrid)),
      ];
      List<int> rows(List<Offset> places) {
        final lines = <double, int>{};
        for (final place in places) {
          lines[place.dy] = (lines[place.dy] ?? 0) + 1;
        }
        return lines.values.toList();
      }

      await tester.pumpWidget(
        app(
          AppKeySheet(text: key.join('-'), label: 'Key'),
          width: width,
          scale: scale,
        ),
      );
      final shown = places();
      await tester.pumpWidget(
        app(
          AppKeyField(
            controller: controller,
            focusNode: focus,
            label: 'Key',
            describe: (n, l, s) => '$n: $l ${s.name}',
            onSubmitted: () {},
          ),
          // Without the ground around a shown one.
          width: width - 12,
          scale: scale,
        ),
      );
      final typed = places();
      expect(rows(typed), rows(shown));
      expect(
        [for (final p in typed) p.dx],
        [for (final p in shown) closeTo(p.dx, 0.5)],
      );
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      focus.dispose();
    }
  });

  testWidgets('says of each complete group whether it is right', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        said.add(((message! as Map)['data'] as Map)['message'] as String);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      app(
        AppKeyField(
          controller: controller,
          focusNode: focus,
          label: 'Key',
          isRight: (i, group) => key[i] == group,
          describe: (n, l, s) => '$n: $l ${s.name}',
          onSubmitted: () {},
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    final first = key[0];
    for (var i = 1; i <= 4; i++) {
      expect(said, isEmpty);
      await tester.enterText(find.byType(EditableText), first.substring(0, i));
      await tester.pump();
    }
    expect(said, ['1: ${first.split('').join(' ')} right']);
    await tester.enterText(find.byType(EditableText), '${first}WRNG');
    await tester.pump();
    expect(said.last, '2: W R N G wrong');
    expect(find.bySemanticsLabel('2: W R N G wrong'), findsOneWidget);
    expect(find.bySemanticsLabel('3:  empty'), findsOneWidget);
    // Not by colour alone.
    Border frame(String group) =>
        (tester
                        .widget<AnimatedContainer>(
                          find.ancestor(
                            of: find.text(group),
                            matching: find.byType(AnimatedContainer),
                          ),
                        )
                        .foregroundDecoration!
                    as BoxDecoration)
                .border!
            as Border;
    expect(frame('WRNG').top.color, AppColors.light.warning);
    expect(frame(first).top.color.a, 0);
    semantics.dispose();
  });

  testWidgets('a touch on a group replaces it, and pasting is offered', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.hasStrings' => {'value': true},
        'Clipboard.getData' => {'text': key.join(' ')},
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final controller = TextEditingController(text: key.join('-'));
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      app(
        AppKeyField(
          controller: controller,
          focusNode: focus,
          label: 'Key',
          describe: (n, l, s) => '$n',
          onSubmitted: () {},
        ),
      ),
    );
    await tester.tap(find.text(key[6]));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(controller.selection.textInside(controller.text), key[6]);

    controller.clear();
    await tester.longPress(find.byType(KeyGrid));
    await tester.pumpAndSettle();
    expect(find.byType(AppTextMenu), findsOneWidget);
    await tester.tap(find.text('Paste').last);
    await tester.pumpAndSettle();
    expect(controller.text, key.join('-'));
  });
}
