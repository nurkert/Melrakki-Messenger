// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'scene_painter.dart';

/// How the sheet and the landscape share a window. Knows no widgets, so that
/// every size can be tried in a test.
@immutable
final class PlaceRoom {
  const PlaceRoom({
    required this.size,
    this.top = 0,
    this.bottom = 0,
    this.keyboard = 0,
    this.isLtr = true,
  });

  final Size size;

  /// What the clock of a phone or the controls of the window take.
  final double top;

  /// Of the safe area, without a keyboard.
  final double bottom;

  /// How much of the lower edge a keyboard covers.
  final double keyboard;
  final bool isLtr;

  /// The sheet stands beside the fox, otherwise below it.
  bool get isWide => size.width >= 800 && size.width > size.height * 0.9;

  /// The sheet reaches the edges, as on a phone.
  bool get isFlush => !isWide && size.width <= 560;

  double get sheetWidth => isWide
      ? 444
      : isFlush
      ? size.width
      : 520;

  double get _side => 28 + (size.width - 800).clamp(0, 380) / 380 * 28;
  double get _edge => size.height - keyboard < 560 ? 10 : 24;

  /// The way back stands above the sheet, or beside it.
  double get _ceiling => isWide ? math.max(top, _edge) : top + 60;

  double get maxHeight =>
      math.max(120, size.height - keyboard - _ceiling - (isFlush ? 0 : _edge));

  /// Where a sheet of this [height] stands.
  Rect sheet(double height) {
    final h = math.min(height, maxHeight);
    if (!isWide) {
      return Rect.fromLTWH(
        (size.width - sheetWidth) / 2,
        size.height - keyboard - (isFlush ? 0 : _edge) - h,
        sheetWidth,
        h,
      );
    }
    final middle = (size.height - keyboard - h) / 2;
    return Rect.fromLTWH(
      isLtr ? size.width - sheetWidth - _side : _side,
      math.max(_ceiling, middle),
      sheetWidth,
      h,
    );
  }

  /// Out of sight, before it comes.
  Rect get away {
    final last = sheet(320);
    return isWide
        ? last.translate(0, 48)
        : Rect.fromLTWH(last.left, size.height + 40, last.width, last.height);
  }

  // The camera.

  /// The hills go from [_left] to [_right], and nobody sees them end.
  static const _left = -4800.0;
  static const _right = 6000.0;

  SceneCamera _camera(
    double scale,
    double Function(double scale) x,
    double Function(double scale) y,
  ) {
    final s = math.max(scale, size.width / (_right - _left));
    return (x: x(s).clamp(_left, _right - size.width / s), y: y(s), scale: s);
  }

  /// No larger than this, or an enormous window shows an enormous fox.
  static const _most = 1.7;

  /// The free part beside a [sheet]: its left edge and its width.
  (double, double) _beside(Rect sheet) => isLtr
      ? (0, math.max(sheet.left, 1))
      : (sheet.right, math.max(size.width - sheet.right, 1));

  /// Follows the room that the [sheet] leaves: the whole fox, its face, or
  /// only its eyes above the edge. [step] moves it a little with each part.
  SceneCamera awake(Rect sheet, {int step = 0}) {
    if (isWide) {
      final (from, room) = _beside(sheet);
      final height = size.height - keyboard;
      final near = 1 + step * 0.006;
      return _camera(
        math.min(_most, math.min(room / 604, height / 657) * near),
        // With the sheet at the left, the tail has to fit beside the fox.
        (s) =>
            532 -
            (from + room * (isLtr ? 0.63 : 0.4)) / s -
            (step.isOdd ? 8 : 0),
        (s) => 857 - height / s,
      );
    }
    return _above(sheet.top);
  }

  /// For what stands above [edge], on a phone.
  SceneCamera _above(double edge) {
    final whole = math.min(size.width / 455, (edge - top * 0.6 - 22) / 430);
    if (whole >= 0.78) {
      return _camera(math.min(_most, whole), (s) {
        final seen = size.width / s;
        return 545 + math.max(0, seen - 455) * 0.1 - seen / 2;
      }, (s) => 826 + (22 - edge) / s);
    }
    var scale = (edge / 184).clamp(size.width / 520, size.width / 362);
    // The eyes stay above the sheet as long as there is any room for them.
    if (edge / scale < 146) scale = edge / 146;
    return _camera(
      scale,
      (s) => 492 - size.width / s / 2,
      (s) => 402 - math.max(0, math.min(46 / s, (edge / s - 190) / 2)),
    );
  }

  SceneCamera asleep(Rect sheet) {
    if (isWide) {
      final (from, room) = _beside(sheet);
      final height = size.height - keyboard;
      return _camera(
        math.min(_most, math.min(room / 622, height / 520)),
        (s) => 600 - (from + room * (isLtr ? 0.594 : 0.5)) / s,
        (s) => 797 - height * 0.69 / s,
      );
    }
    final edge = math.min(sheet.top, size.height * 0.7);
    return _camera(
      math.max(
        0.25,
        math.min(
          math.min(_most, size.width / (edge > 330 ? 560 : 500)),
          (edge - top * 0.5 - 22) / 232,
        ),
      ),
      (s) => 604 - size.width / s / 2,
      (s) => math.min(592, 828 + (22 - edge) / s),
    );
  }

  /// Without a sheet: everything, at the end.
  SceneCamera get open => _above(size.height * 0.74);

  /// The pane beside a list that takes [list]. [foot] is kept free below the
  /// fox.
  SceneCamera beside(Rect list, {double foot = 0}) {
    final from = isLtr ? list.right : 0.0;
    final room = math.max(1.0, isLtr ? size.width - list.right : list.left);
    return _camera(
      math.min(_most, math.min(room / 785, (size.height - foot) / 679)),
      (s) => 532 - (from + room * 0.29) / s,
      (s) => 857 - (size.height - foot) / s,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlaceRoom &&
      size == other.size &&
      top == other.top &&
      bottom == other.bottom &&
      keyboard == other.keyboard &&
      isLtr == other.isLtr;

  @override
  int get hashCode => Object.hash(size, top, bottom, keyboard, isLtr);
}
