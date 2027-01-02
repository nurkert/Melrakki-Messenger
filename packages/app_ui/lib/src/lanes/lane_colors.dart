// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import '../theme/app_theme.dart';

/// The colours of lanes. They follow from the column alone and are never the
/// only sign of a lane.
extension LaneColors on AppThemeData {
  /// Column 0 is the main lane. Null is the column of all lanes that found no
  /// other place.
  Color laneColor(int? column) => switch (column) {
    null => colors.textMuted,
    0 => colors.accent,
    _ => [colors.lane1, colors.lane2, colors.lane3][(column - 1) % 3],
  };

  /// For words and symbols on a ground of [lane].
  Color onLane(Color lane) =>
      _contrast(colors.onColor, lane) >= _contrast(colors.onLight, lane)
      ? colors.onColor
      : colors.onLight;

  /// For words in the colour of a lane, on the ground of the messages.
  Color laneText(Color lane) =>
      isDark ? Color.lerp(lane, colors.mixLight, 0.3)! : lane;

  /// The quiet ground of a lane that is not chosen.
  Color laneGround(Color lane) => Color.alphaBlend(
    lane.withValues(alpha: isDark ? 0.24 : 0.13),
    colors.background,
  );

  /// The ground of a message of a lane, where it is usually [on].
  Color laneTrace(Color lane, {required Color on}) =>
      Color.alphaBlend(lane.withValues(alpha: isDark ? 0.1 : 0.08), on);

  /// The ground of an own message, from the top of the screen to its bottom, or
  /// only one. With the trace of a [lane], if it has one.
  List<Color> ownGroundsOf(Color? lane) => lane == null
      ? ownGrounds
      : [for (final color in ownGrounds) laneTrace(lane, on: color)];

  /// The light of a service at the edge of a message. On the ground of own ones
  /// its colour could be the same as the ground, so it gets lighter there, or
  /// darker on a light one, until it is seen everywhere.
  Color wayLight(Color service, {required List<Color> on}) {
    final towards = on.first.computeLuminance() < 0.18
        ? colors.onColor
        : colors.onLight;
    var light = service;
    for (var i = 1; i <= 10; i++) {
      if (on.every((ground) => _contrast(light, ground) >= leastOfLight)) break;
      light = Color.lerp(service, towards, i / 10)!;
    }
    return light;
  }

  /// Against the ground, where the light is strongest.
  static const leastOfLight = 2.6;

  static double _contrast(Color a, Color b) {
    final (one, other) = (a.computeLuminance(), b.computeLuminance());
    return one > other
        ? (one + 0.05) / (other + 0.05)
        : (other + 0.05) / (one + 0.05);
  }
}
