// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import 'app_lane_lines.dart';

/// The letters of symbols, as they were drawn last. Each view has its own,
/// because they are the first ones of messages: nothing of them stays when it
/// closes.
final class LaneLetters {
  final _painters = <(String, double, TextStyle), TextPainter>{};

  TextPainter _of(String letter, double size, TextStyle style) {
    // As many as can be seen at once, with a few for the other look.
    if (_painters.length > 64) dispose();
    return _painters[(letter, size, style)] ??= TextPainter(
      text: TextSpan(text: letter, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void dispose() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }
}

/// The symbol of a lane where it begins, or waiting at the upper edge while its
/// beginning is further up. [ground] keeps the line away from it.
void paintLaneSymbol(
  Canvas canvas,
  AppLaneSymbol symbol,
  Offset center,
  double size, {
  required Color color,
  required Color ink,
  required TextStyle style,
  required LaneLetters letters,
  required Color ground,
  required double rim,
}) {
  final fill = Paint();
  canvas
    ..drawCircle(center, size / 2 + rim, fill..color = ground)
    ..drawCircle(center, size / 2, fill..color = color);
  final letter = symbol.letter;
  if (letter == null) {
    paintAppIcon(
      canvas,
      symbol.icon,
      Rect.fromCircle(center: center, radius: size * 0.34),
      ink,
    );
    return;
  }
  final painter = letters._of(
    letter,
    size,
    style.copyWith(
      color: ink,
      fontSize: size * 0.58,
      height: 1,
      fontWeight: FontWeight.w700,
    ),
  );
  painter.paint(canvas, center - painter.size.center(Offset.zero));
}
