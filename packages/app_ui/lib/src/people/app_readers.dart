// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_tooltip.dart';
import '../theme/app_theme.dart';
import 'app_avatar.dart';

/// Somebody who has read up to a message.
@immutable
final class AppReader {
  const AppReader(this.id, this.name, {this.picture, this.edge});

  final String id;
  final String name;

  /// Draws them so large. Without it their letters are shown.
  final Widget Function(double size)? picture;

  /// The colour of the service on which they have, where there are several.
  final Color? edge;
}

/// Who has read up to a message, and nothing further.
@immutable
final class AppReadHere {
  const AppReadHere(this.people, {required this.names, this.onPressed})
    : assert(people.length > 0);

  final List<AppReader> people;

  /// All of them in words, while the pointer rests there.
  final String names;

  /// Shows who and when.
  final VoidCallback? onPressed;
}

/// The small pictures of who has read up to a message. They stand beside its
/// time, see `AppBubbleCorner`, and lie on each other. The last of three places
/// is a number if there are more than three.
///
/// Nothing for a screen reader: the label of the message has the names.
class AppReaders extends StatelessWidget {
  const AppReaders(this.here, {super.key, required this.size, this.color});

  final AppReadHere here;

  /// Of each picture.
  final double size;

  /// Of the words beside it.
  final Color? color;

  static const most = 3;

  /// From one picture to the next, as a part of their size.
  static const _step = 0.56;

  /// How wide they are at [places] of them.
  static double widthOf(int places, double size) =>
      places == 0 ? 0 : size * (1 + (math.min(places, most) - 1) * _step);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = this.color ?? theme.colors.textMuted;
    final people = here.people;
    final isMany = people.length > most;
    final shown = [
      for (final person in people.take(isMany ? most - 1 : most))
        _Reader(person, size: size, color: color),
      if (isMany) _More(people.length - most + 1, size: size, color: color),
    ];
    final step = size * _step;
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    Widget pictures = SizedBox(
      width: widthOf(shown.length, size),
      height: size,
      child: shown.length == 1
          ? shown.single
          : Stack(
              clipBehavior: Clip.none,
              children: [
                for (final (i, one) in shown.indexed)
                  PositionedDirectional(
                    start: i * step,
                    width: size,
                    height: size,
                    // The ground of a bubble has no single colour for a ring,
                    // so the next one takes a bite out of it.
                    child: i == shown.length - 1
                        ? one
                        : ClipPath(
                            clipper: _Bite(isLtr ? step : -step),
                            child: one,
                          ),
                  ),
              ],
            ),
    );
    if (here.onPressed case final onPressed?) {
      // A finger has more room, see `AppBubble`. The keyboard gets there through
      // the menu of the message.
      pictures = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onPressed,
          child: pictures,
        ),
      );
    }
    return ExcludeSemantics(
      child: AppTooltip(text: here.names, child: pictures),
    );
  }
}

class _Reader extends StatelessWidget {
  const _Reader(this.person, {required this.size, required this.color});

  final AppReader person;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget face(double size) =>
        person.picture?.call(size) ??
        AppAvatar(id: person.id, name: person.name, size: size);
    final edge = person.edge;
    if (edge == null) return face(size);
    return CustomPaint(
      painter: _Edge(edge, around: color),
      child: Center(child: face(size - 2 * _Edge.width)),
    );
  }
}

/// The colour of a service, with a hairline around it: that of a bubble can be
/// the same.
class _Edge extends CustomPainter {
  const _Edge(this.color, {required this.around});

  final Color color, around;

  static const width = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.width / 2;
    canvas
      ..drawCircle(centre, radius + 0.75, Paint()..color = around)
      ..drawCircle(centre, radius, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Edge old) => color != old.color || around != old.around;
}

/// How many more there are.
class _More extends StatelessWidget {
  const _More(this.count, {required this.size, required this.color});

  final int count;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: color.a * 0.22),
      shape: BoxShape.circle,
    ),
    child: Padding(
      padding: EdgeInsets.all(size * 0.1),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '+$count',
          // The circle has grown with the text already.
          textScaler: TextScaler.noScaling,
          style: AppTheme.of(context)
              .text(size * 0.56, weight: FontWeight.w700, color: color)
              .copyWith(letterSpacing: 0, height: 1),
        ),
      ),
    ),
  );
}

/// A circle without what the next one covers, [step] further.
class _Bite extends CustomClipper<Path> {
  const _Bite(this.step);

  final double step;

  @override
  Path getClip(Size size) => Path.combine(
    PathOperation.difference,
    Path()..addRect((Offset.zero & size).inflate(1)),
    Path()..addOval((Offset(step, 0) & size).inflate(1.25)),
  );

  @override
  bool shouldReclip(_Bite old) => step != old.step;
}
