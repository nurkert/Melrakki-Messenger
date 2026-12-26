// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../tokens.g.dart';

/// How wide the lines of lanes are.
@immutable
final class AppLaneWidths {
  const AppLaneWidths(this.selected, this.other, this.single);

  static const usual = AppLaneWidths(
    AppSizes.laneSelected,
    AppSizes.laneOther,
    AppSizes.laneSingle,
  );

  /// Where the system asks for more contrast.
  static const strong = AppLaneWidths(
    AppSizes.laneSelectedStrong,
    AppSizes.laneOtherStrong,
    AppSizes.laneSingleStrong,
  );

  /// The lane that the field writes to, the others, and one that stands alone.
  final double selected, other, single;

  /// In whole pixels of a screen with this [ratio]. Halves go up, but the other
  /// lanes always down: on an ordinary screen they would look like the single
  /// one.
  ({int selected, int other, int single}) on(double ratio) => (
    selected: math.max(1, (selected * ratio + 0.5).floor()),
    other: math.max(1, (other * ratio).floor()),
    single: math.max(1, (single * ratio + 0.5).floor()),
  );
}

/// The pixels of the screen, seen from something that lies at [origin].
@immutable
final class LaneGrid {
  const LaneGrid(this.ratio, [this.origin = Offset.zero]);

  final double ratio;
  final Offset origin;

  static double _middle(double at, int pixels, double ratio, double origin) =>
      (((at + origin) * ratio - pixels / 2).roundToDouble() + pixels / 2) /
          ratio -
      origin;

  /// The middle of a line of so many [pixels], closest to [at], whose edges lie
  /// between two pixels.
  double x(double at, int pixels) => _middle(at, pixels, ratio, origin.dx);
  double y(double at, int pixels) => _middle(at, pixels, ratio, origin.dy);

  /// The closest place between two pixels.
  double edge(double at) => _middle(at, 0, ratio, origin.dy);
}

/// Measures of the table "Lanes" in DESIGN.md, and what follows from them.
abstract final class LaneGeometry {
  /// The largest corner of a bend. Two of them fit between neighbours.
  static const corner = 11.0;

  /// Between the level parts of two bends into the tabs.
  static const step = 10.0;

  /// The last straight piece above a tab.
  static const lead = 6.0;

  static const node = 5.0;

  /// The free edge around a node and a symbol.
  static const nodeRim = 2.0;
  static const symbolRim = 3.0;
  static const pinRim = 1.5;

  /// The line from a node to its message, and how much of the colour it has.
  static const tie = 1.5;
  static const tieShare = 0.4;

  /// A bend begins so far below the middle of its node, where the free edge
  /// around it ends: all of its way can be seen.
  static const below = node + nodeRim;

  /// What a lane leaves free on both sides of a bend that crosses it.
  static const bridge = 3.0;

  /// The dashes where nobody wrote for hours, with the gap after each.
  static const dash = 3.0;
  static const period = 7.0;

  /// So much wider, in pixels, is the round part of a line of a single pixel. It
  /// falls between the pixels of the screen and would look paler.
  static const round = 0.45;

  static double cornerFor(double gap) => math.min(corner, gap / 2);

  /// The room that the bends of so many lanes need above the tabs. The first
  /// lane runs straight down.
  static double turn(int bends) =>
      bends <= 0 ? 0 : 2 * corner + lead + (bends - 1) * step;

  /// Straight down from ([from], [top]), a quarter circle, level, a quarter
  /// circle, straight down to ([to], [bottom]). With [isRoundOnly] without the
  /// straight pieces.
  static Path bend(
    double from,
    double top,
    double to,
    double bottom, {
    required double level,
    double corner = LaneGeometry.corner,
    bool isRoundOnly = false,
  }) {
    final path = Path()..moveTo(from, top);
    final way = (to - from).abs();
    if (way < 0.5) return isRoundOnly ? path : (path..lineTo(from, bottom));
    final r = math.min(corner, way / 2);
    final by = to > from ? r : -r;
    final round = Radius.circular(r);
    if (isRoundOnly) {
      return path
        ..moveTo(from, level - r)
        ..arcToPoint(Offset(from + by, level), radius: round, clockwise: by < 0)
        ..moveTo(to - by, level)
        ..arcToPoint(Offset(to, level + r), radius: round, clockwise: by > 0);
    }
    return path
      ..lineTo(from, level - r)
      ..arcToPoint(Offset(from + by, level), radius: round, clockwise: by < 0)
      ..lineTo(to - by, level)
      ..arcToPoint(Offset(to, level + r), radius: round, clockwise: by > 0)
      ..lineTo(to, bottom);
  }

  /// How high the level parts lie for lanes at [from] that end at [to], both
  /// from the first to the last. The outermost bends first, so that no two of
  /// them cross.
  static List<double> levels(List<double> from, List<double> to, double tabs) {
    final order = [
      for (var i = from.length - 1; i >= 0; i--)
        if (to[i] < from[i] - 0.5) i,
      for (var i = 0; i < from.length; i++)
        if (to[i] > from[i] + 0.5) i,
    ];
    return [
      for (var i = 0; i < from.length; i++)
        tabs - lead - corner - math.max(0, order.indexOf(i)) * step,
    ];
  }
}
