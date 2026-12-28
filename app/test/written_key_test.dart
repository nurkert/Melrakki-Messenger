// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether somebody has kept a key: three groups by chance, or all in one piece.
import 'dart:math';

import 'package:app/src/shared/key_check.dart';
import 'package:app/src/shared/sheet_parts.dart';
import 'package:app_vault/app_vault.dart' show NewRecoveryKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

void main() {
  final shown = [
    'A0B1',
    for (var i = 1; i < 13; i++) 'K${i.toString().padLeft(3, 'M')}',
  ];
  KeyCheck check([int seed = 1]) =>
      KeyCheck(shown, read: NewRecoveryKey.read, random: Random(seed));

  test('asks for one group of each line, and for others after a look back', () {
    final asked = <int>{};
    for (var seed = 0; seed < 300; seed++) {
      final first = check(seed);
      final [a, b, c] = first.places;
      expect(a, inInclusiveRange(0, 3));
      expect(b, inInclusiveRange(4, 8));
      expect(c, inInclusiveRange(9, 12));
      expect(first.numbers, [a + 1, b + 1, c + 1]);
      asked.addAll(first.places);
      final next = first.again(random: Random(seed));
      expect(next.places.toSet().intersection(first.places.toSet()), isEmpty);
    }
    expect(asked, hasLength(13), reason: 'every group can be asked for');
  });

  test('the key of an account has three lines of four', () {
    for (var seed = 0; seed < 100; seed++) {
      final [a, b, c] = KeyCheck([
        for (var i = 0; i < 12; i++) 'Es${i.toString().padLeft(2, 'T')}',
      ], random: Random(seed)).places;
      expect([a ~/ 4, b ~/ 4, c ~/ 4], [0, 1, 2]);
    }
  });

  test('the asked groups are enough, and nothing less is', () {
    final asked = check();
    final right = [for (final place in asked.places) shown[place]];
    expect(asked.passes(right.join('-')), isTrue);
    expect(asked.passes(right.join('-').toLowerCase()), isTrue);
    expect(asked.passes(right.join(' ')), isTrue);
    expect(asked.passes(''), isFalse);
    expect(asked.passes(right.take(2).join('-')), isFalse);
    expect(asked.passes(right.reversed.join('-')), isFalse);
    // Any three others, such as the first line.
    expect(asked.passes(shown.take(3).join('-')), isFalse);
    expect(asked.passes([...right, right.last].join('-')), isFalse);
    final missing = asked.firstWrong(right.take(2).join('-'));
    expect(missing, (number: asked.numbers.last, isMissing: true));
    final wrong = asked.firstWrong([right[0], 'ZZZZ', right[2]].join('-'));
    expect(wrong, (number: asked.numbers[1], isMissing: false));
  });

  test('the whole key is taken in one piece, however it is divided', () {
    for (final between in ['-', ' ', '', '\n', ' - ']) {
      expect(check().passes(shown.join(between)), isTrue, reason: between);
    }
    expect(check().passes('${shown.join('-')}\n'), isTrue);
    expect(check().passes(shown.take(12).join('-')), isFalse);
    expect(check().passes([...shown, 'K000'].join('-')), isFalse);
    expect(check().passes(['AOBL', ...shown.skip(1)].join('-')), isTrue);
    expect(check().firstWrong(['AQB1', ...shown.skip(1)].join('-')), (
      number: 1,
      isMissing: false,
    ));
  });

  test('the vault looks at what was typed itself', () {
    final key = NewRecoveryKey(shown.join('-'));
    for (var seed = 0; seed < 50; seed++) {
      final asked = check(seed);
      final right = [for (final place in asked.places) shown[place]];
      expect(key.confirmGroups(asked.byPlace(right.join('-'))), isNotNull);
      for (final typed in [
        '',
        right.take(2).join('-'),
        right.reversed.join('-'),
        [...right.take(2), 'ZZZZ'].join('-'),
        shown.skip(1).join('-'),
      ]) {
        expect(key.confirmGroups(asked.byPlace(typed)), isNull, reason: typed);
      }
      expect(key.confirmGroups(asked.byPlace(key.text)), isNotNull);
    }
  });

  test('where capitals count, they count here', () {
    const key = ['EsTa', 'bbbb', 'cccc', 'dddd', 'eeee', 'ffff'];
    final asked = KeyCheck(key, random: Random(3));
    final right = [for (final place in asked.places) key[place]].join('-');
    expect(asked.passes(right), isTrue);
    expect(asked.passes(right.toUpperCase()), isFalse);
  });

  testWidgets('each field stands where its group is on the paper, and a pasted '
      'key fills all of them', (tester) async {
    final app = await AppTester.create(tester);
    await app.start();
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    final asked = check();
    await app.showAlone(
      Center(
        child: SizedBox(
          width: 420,
          child: WrittenKeyField(
            controller: controller,
            focusNode: focus,
            label: 'Key',
            check: asked,
            onSubmitted: () {},
          ),
        ),
      ),
    );
    expect(find.text('····'), findsNWidgets(10));
    for (final number in asked.numbers) {
      expect(find.bySemanticsLabel('Group $number: empty'), findsOneWidget);
    }
    // What is typed goes from one asked group to the next.
    var typed = '';
    for (final letter in [
      for (final place in asked.places) shown[place],
    ].join().split('')) {
      typed += letter;
      await tester.enterText(find.byType(EditableText), typed);
      typed = controller.text;
    }
    await tester.pump();
    for (final place in asked.places) {
      expect(
        find.bySemanticsLabel(
          'Group ${place + 1}: ${shown[place].split('').join(' ')}, right',
        ),
        findsOneWidget,
      );
    }
    expect(asked.passes(controller.text), isTrue);
    await tester.enterText(find.byType(EditableText), shown.join(' '));
    await tester.pump();
    expect(find.text('····'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('right')), findsNWidgets(13));
  });
}
