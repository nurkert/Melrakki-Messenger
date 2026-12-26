// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import 'app_lane_lines.dart';

final _letters = <(String, double, TextStyle), TextPainter>{};

/// The symbol of a lane where it begins, or waiting at the upper edge while its
/// beginning is further up. [ground] keeps the line away from it.
void paintLaneSymbol(
  Canvas canvas,
  AppLaneSymbol symbol,
  Offset center,
  double size, {
  required Color color,
  required Color ink,
  required TextStyle letters,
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
  // As many as can be seen at once, with a few for the other look.
  if (_letters.length > 64) {
    for (final painter in _letters.values) {
      painter.dispose();
    }
    _letters.clear();
  }
  final style = letters.copyWith(
    color: ink,
    fontSize: size * 0.58,
    height: 1,
    fontWeight: FontWeight.w700,
  );
  final painter = _letters[(letter, size, style)] ??= TextPainter(
    text: TextSpan(text: letter, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, center - painter.size.center(Offset.zero));
}
