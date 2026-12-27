// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A key from paper is right group by group exactly where the vault takes it.
import 'package:app/src/shared/sheet_parts.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show NewRecoveryKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

void main() {
  final shown = ['A0B1', for (var i = 0; i < 12; i++) 'ABCD'];

  testWidgets('letters that are mistaken for digits are right', (tester) async {
    final app = await AppTester.create(tester);
    await app.start();
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await app.showMirrored(
      WrittenKeyField(
        controller: controller,
        focusNode: focus,
        label: 'Key',
        shown: shown,
        read: NewRecoveryKey.read,
        onSubmitted: () {},
      ),
    );
    final field = tester.widget<AppKeyField>(find.byType(AppKeyField));
    for (final group in ['A0B1', 'AOBI', 'AOBL', 'aobl']) {
      expect(field.isRight!(0, group), isTrue, reason: group);
    }
    expect(field.isRight!(0, 'AQB1'), isFalse);
  });

  test('says which group is wrong or missing, in what the key counts as', () {
    String read(List<String> groups) => NewRecoveryKey.read(groups.join('-'));
    final rest = shown.skip(1).toList();
    expect(firstWrongGroup(read(['aobl', ...rest]), shown), isNull);
    expect(firstWrongGroup(read(['AQB1', ...rest]), shown), 1);
    expect(isUnfinishedKey(read(['AQB1', ...rest]), shown), isFalse);
    expect(firstWrongGroup(read(['aobl', 'ABCD']), shown), 3);
    expect(isUnfinishedKey(read(['aobl', 'ABCD']), shown), isTrue);
  });
}
