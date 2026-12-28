// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final services = {
    for (final file in Directory(
      '../packages/app_bridges/profiles',
    ).listSync().whereType<File>())
      if (jsonDecode(file.readAsStringSync()) case {
        'service': {'id': final String id},
      })
        id,
  };

  test('every service that the app knows has a sign of its own', () {
    expect(services, containsAll(['whatsapp', 'instagram', 'linkedin']));
    final looks = {for (final id in services) id: ServiceLook.named(id)};
    expect(looks.values, isNot(contains(ServiceLook.other)));
    expect({
      for (final look in looks.values) look.icon,
    }, hasLength(looks.length));
    for (final colors in [AppColors.light, AppColors.dark]) {
      expect({
        for (final look in looks.values) look.color(colors),
      }, hasLength(looks.length));
    }
  });

  test('a service that is not known never looks like another one', () {
    for (final id in ['matrix', 'mail', 'other', 'Instagram', 'irc', '']) {
      expect(ServiceLook.named(id), ServiceLook.other, reason: id);
    }
  });

  test('every sign can be told from its ground', () {
    double light(Color c) => c.computeLuminance() + 0.05;
    for (final colors in [AppColors.light, AppColors.dark]) {
      for (final look in ServiceLook.values) {
        if (look.icon == null) continue;
        final both = [light(look.ink(colors)), light(look.color(colors))];
        expect(
          both.reduce(max) / both.reduce(min),
          greaterThanOrEqualTo(3),
          reason: look.name,
        );
      }
    }
  });
}
