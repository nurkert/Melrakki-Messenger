// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_bubble_shape.dart';
import 'app_way_light.dart';

/// Somebody is writing. See [AppWritingBubble].
@immutable
final class AppWriting {
  const AppWriting({required this.label, this.words, this.way});

  /// Who, in a sentence: for a screen reader.
  final String label;

  /// Beside the orb, where that alone does not say who or through what.
  final String? words;

  /// Of the service on which it comes, as for a message, see `AppBubble.way`.
  final Color? way;

  @override
  bool operator ==(Object other) =>
      other is AppWriting &&
      other.label == label &&
      other.words == words &&
      other.way == way;

  @override
  int get hashCode => Object.hash(label, words, way);
}

/// A bubble below the newest message that opens while somebody writes. In it
/// hangs a small orb in which northern lights move: what comes is not there yet,
/// but it is on its way.
///
/// It takes its room with a spring and gives it back; without [writing] it has
/// no height and no clock runs.
class AppWritingBubble extends StatefulWidget {
  const AppWritingBubble({super.key, required this.writing, this.inset = 0});

  final AppWriting? writing;

  /// Of the bubbles of others, from the start.
  final double inset;

  @override
  State<AppWritingBubble> createState() => _AppWritingBubbleState();
}

class _AppWritingBubbleState extends State<AppWritingBubble>
    with TickerProviderStateMixin {
  late final AnimationController _open;

  /// Seconds since the orb was lit.
  late final AnimationController _time;

  /// What is shown, also while it closes.
  AppWriting? _shown;

  @override
  void initState() {
    super.initState();
    _shown = widget.writing;
    _open = AnimationController.unbounded(
      vsync: this,
      value: widget.writing == null ? 0 : 1,
    )..addStatusListener(_onStatus);
    _time = AnimationController.unbounded(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(AppWritingBubble old) {
    super.didUpdateWidget(old);
    if (widget.writing != null) _shown = widget.writing;
    if ((old.writing == null) != (widget.writing == null)) _go();
  }

  @override
  void dispose() {
    _open.dispose();
    _time.dispose();
    super.dispose();
  }

  void _go() {
    final to = widget.writing == null ? 0.0 : 1.0;
    if (AppTheme.of(context).reduceMotion) {
      _open.value = to;
      _onStatus(AnimationStatus.completed);
    } else {
      final (:damping, :response) = to == 1
          ? AppSprings.pop
          // Nothing swings where a message has just come.
          : AppSprings.soft;
      _open.animateWith(
        SpringSimulation(
          SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: math.pow(2 * math.pi / response, 2).toDouble(),
            ratio: damping,
          ),
          _open.value,
          to,
          _open.velocity,
          snapToEnd: true,
        ),
      );
    }
    _run();
  }

  void _onStatus(AnimationStatus status) {
    if (_open.isAnimating || widget.writing != null || _shown == null) return;
    setState(() => _shown = null);
    _run();
  }

  /// The orb moves only while it can be seen.
  void _run() {
    final moves = _shown != null && !AppTheme.of(context).reduceMotion;
    if (moves == _time.isAnimating) return;
    if (!moves) return _time.stop();
    _time.animateWith(_Clock(_time.value));
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    if (shown == null) return const SizedBox(width: double.infinity);
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final round = theme.radius(AppRadii.xl).topLeft;
    final bubble = Semantics(
      container: true,
      liveRegion: true,
      label: shown.label,
      excludeSemantics: true,
      child: CustomPaint(
        painter: AppShapePainter(
          AlwaysStoppedAnimation(
            BorderRadiusDirectional.only(
              topStart: theme.radius(AppRadii.xs).topLeft,
              topEnd: round,
              bottomStart: round,
              bottomEnd: round,
            ).resolve(Directionality.of(context)),
          ),
          color: colors.bubbleTheirs,
          light: switch (shown.way) {
            null => null,
            final way => AppWayLight.on(
              theme,
              way,
              grounds: [colors.bubbleTheirs],
              isAtRight: Directionality.of(context) == TextDirection.rtl,
            ),
          },
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            13,
            theme.space(7),
            shown.words == null ? 13 : 15,
            theme.space(7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  size: const Size.square(AppWritingOrb.size),
                  painter: AppWritingOrb(
                    _time,
                    // In the ball it is night, whatever is around it.
                    lights: AppAuroraColors.darkRing,
                    night: AppAuroraColors.orbNight,
                    shine: AppAuroraColors.orbShine,
                  ),
                ),
              ),
              if (shown.words case final words?) ...[
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    words,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(
                      AppTextSizes.small,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _open,
      builder: (context, child) {
        final open = _open.value;
        final start = AlignmentDirectional.bottomStart.resolve(
          Directionality.of(context),
        );
        return ClipRect(
          clipper: const _Above(),
          child: Align(
            alignment: start,
            heightFactor: open.clamp(0, 1),
            child: Opacity(
              opacity: ((open - 0.2) / 0.6).clamp(0, 1),
              child: Transform.scale(
                scale: 0.5 + 0.5 * math.max(0, open),
                alignment: start,
                child: child,
              ),
            ),
          ),
        );
      },
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: widget.inset,
          end: widget.inset,
          top: theme.space(8),
        ),
        child: bubble,
      ),
    );
  }
}

/// Cuts nothing off at the sides and above, where the spring swings over.
class _Above extends CustomClipper<Rect> {
  const _Above();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-20, -20, size.width + 20, size.height + 20);

  @override
  bool shouldReclip(_Above old) => false;
}

/// Goes on for ever, in seconds.
class _Clock extends Simulation {
  _Clock(this.from);

  final double from;

  @override
  double x(double time) => from + time;

  @override
  double dx(double time) => 1;

  @override
  bool isDone(double time) => false;
}

/// A ball of night in which three lights go round each other, with a glow around
/// it that breathes. Gradients only, no blur.
class AppWritingOrb extends CustomPainter {
  AppWritingOrb(
    this.time, {
    required this.lights,
    required this.night,
    required this.shine,
  }) : super(repaint: time);

  static const size = 28.0;

  final Animation<double> time;
  final List<Color> lights;
  final Color night;
  final Color shine;

  /// One breath, in seconds.
  static const _breath = 1.9;

  @override
  void paint(Canvas canvas, Size size) {
    final now = time.value;
    final center = size.center(Offset.zero);
    final breath = 0.5 - 0.5 * math.cos(now / _breath * 2 * math.pi);
    final radius = size.width * (0.35 + 0.035 * breath);
    Color light(int i) => lights[i % lights.length];
    // The colour of the glow goes along the ring.
    final at = now * 0.35;
    final glow = Color.lerp(
      light(at.floor()),
      light(at.floor() + 1),
      at - at.floor(),
    )!;
    final reach = size.width * (0.56 + 0.1 * breath);
    canvas.drawCircle(
      center,
      reach,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          reach,
          [
            glow.withValues(alpha: 0.5),
            glow.withValues(alpha: 0.28 + 0.14 * breath),
            glow.withValues(alpha: 0),
          ],
          [0, radius / reach, 1],
        ),
    );
    final ball = Rect.fromCircle(center: center, radius: radius);
    canvas
      ..save()
      ..clipPath(Path()..addOval(ball))
      ..drawRect(ball, Paint()..color = night);
    for (var i = 0; i < 3; i++) {
      // Each on its own way, and none of them in step.
      final turn = now * (1.15 + 0.32 * i) + i * 2.1;
      final spot =
          center +
          Offset(
            math.cos(turn) * radius * 0.52,
            math.sin(turn * 0.83 + i) * radius * 0.58,
          );
      final wide = radius * (1.05 + 0.14 * math.sin(now * 1.7 + i));
      final color = light(i * 2);
      canvas.drawRect(
        ball,
        Paint()
          ..blendMode = BlendMode.screen
          ..shader = ui.Gradient.radial(spot, wide, [
            color,
            color.withValues(alpha: 0),
          ]),
      );
    }
    // Light from above, as on glass.
    final top = center + Offset(-radius * 0.32, -radius * 0.42);
    canvas
      ..drawRect(
        ball,
        Paint()
          ..shader = ui.Gradient.radial(top, radius * 0.75, [
            shine.withValues(alpha: 0.62),
            shine.withValues(alpha: 0),
          ]),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(AppWritingOrb old) =>
      old.time != time ||
      old.lights != lights ||
      old.night != night ||
      old.shine != shine;
}
