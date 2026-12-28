// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import '../tokens.g.dart';

/// How a lane swings where a drop hits it: the spring `pop`, pushed once.
abstract final class LaneSwing {
  /// As far as it goes to the side at most.
  static const reach = 3.0;

  static final double _speed = 2 * math.pi / AppSprings.pop.response;
  static final double _fades = AppSprings.pop.damping * _speed;
  static final double _turns =
      _speed * math.sqrt(1 - AppSprings.pop.damping * AppSprings.pop.damping);
  static double _spring(double t) =>
      math.exp(-_fades * t) * math.sin(_turns * t);
  static final double _most = _spring(math.atan(_turns / _fades) / _turns);

  /// After this it is less than a tenth of a pixel away.
  static final length = Duration(
    microseconds: (math.log(10 * reach / _most) / _fades * 1e6).ceil(),
  );

  /// How far the middle of the row is to the side after so many [seconds].
  static double at(double seconds) => reach * _spring(seconds) / _most;

  /// The part of it at a height, from 0 at the upper edge of the row to 1. At
  /// both edges the line goes straight on.
  static double shape(double share) {
    final sine = math.sin(math.pi * share.clamp(0, 1));
    return sine * sine;
  }
}
