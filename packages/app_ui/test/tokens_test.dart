// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final json = jsonDecode(
    File('../../docs/design/tokens.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('dark inherits every value it does not set itself', () {
    expect((json['dark'] as Map).containsKey('onlight'), isFalse);
    expect(AppColors.dark.onLight, AppColors.light.onLight);
    expect(AppColors.dark.window, const Color(0xFF0C0C0D));
  });

  test('alpha is resolved', () {
    expect(AppColors.light.glass, const Color(0x80FFFFFF));
  });

  test('over the northern lights only what is said there differs', () {
    expect(AppColors.darkOver.window, AppColors.dark.window);
    expect(AppColors.darkOver.news, AppColors.dark.news);
    expect(AppColors.darkOver.newsText, AppColors.dark.newsText);
    expect(AppColors.lightOver.newsText, isNot(AppColors.light.newsText));
    expect(AppColors.lightOver.textMuted, isNot(AppColors.light.textMuted));
  });

  test('shadows keep their layers in order', () {
    expect(AppColors.light.floatingShadow, hasLength(2));
    expect(AppColors.light.floatingShadow.first.spread, 0.5);
    expect(AppColors.light.glassRim.every((s) => s.inset), isTrue);
  });
}
