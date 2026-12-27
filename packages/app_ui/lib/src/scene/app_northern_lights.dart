// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show VertexMode, Vertices;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Two quiet curtains of northern lights that wander slowly, as the ground of
/// the list of chats. Decoration: nothing depends on them.
///
/// They move ten times a second, only while the app is in front, this place can
/// be seen, no dialog lies above it, and somebody has touched something a moment ago. Then they settle,
/// and no frame is drawn any more. With reduced motion they stand still, and
/// with reduced transparency or high contrast there are none.
class AppNorthernLights extends StatefulWidget {
  const AppNorthernLights({super.key, this.mayMove = true});

  /// False while the system saves power.
  final bool mayMove;

  @override
  State<AppNorthernLights> createState() => AppNorthernLightsState();
}

@visibleForTesting
class AppNorthernLightsState extends State<AppNorthernLights> {
  late final AppLifecycleListener _lifecycle;
  final _moment = ValueNotifier<double>(NorthernLights.first);
  Timer? _clock;

  /// Since the last touch, in seconds.
  double _idle = 0;
  bool _isInFront = true;
  bool _isSeen = true;
  bool _isWanted = true;

  bool get isMoving => _clock != null;

  /// The moment that is drawn now.
  double get moment => _moment.value;

  static double _seconds(Duration duration) =>
      duration.inMicroseconds / Duration.microsecondsPerSecond;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _isInFront = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isInFront = state == AppLifecycleState.resumed;
        _idle = 0;
        _run();
      },
    );
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = AppTheme.of(context);
    // Below a dialog nobody looks at them, and every touch in it would keep them
    // moving.
    _isSeen =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _isWanted = !theme.reduceMotion && !theme.reduceTransparency;
    _run();
  }

  @override
  void didUpdateWidget(AppNorthernLights oldWidget) {
    super.didUpdateWidget(oldWidget);
    _run();
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _clock?.cancel();
    _lifecycle.dispose();
    _moment.dispose();
    super.dispose();
  }

  void _onPointer(PointerEvent _) {
    _idle = 0;
    if (_clock == null) _run();
  }

  void _run() {
    final runs =
        widget.mayMove &&
        _isInFront &&
        _isSeen &&
        _isWanted &&
        _idle < _seconds(AppDurations.rest);
    if (!runs) {
      _clock?.cancel();
      _clock = null;
    } else {
      _clock ??= Timer.periodic(AppDurations.wander, (_) => _step());
    }
  }

  void _step() {
    final step = _seconds(AppDurations.wander);
    _idle += step;
    // Slower and slower at the end, so that nobody sees them stop.
    final left = _seconds(AppDurations.rest) - _idle;
    final pace = (left / _seconds(AppDurations.settle)).clamp(0.0, 1.0);
    _moment.value += step * pace;
    _run();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    if (theme.reduceTransparency) return const SizedBox.expand();
    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _LightsPainter(
              NorthernLights.of(isDark: theme.isDark),
              _moment,
            ),
          ),
        ),
      ),
    );
  }
}

/// How bright the lights are and in which colour, at a place and a moment.
final class NorthernLights {
  const NorthernLights._(this._strength, this._curtains);

  static NorthernLights of({required bool isDark}) => isDark ? _night : _day;

  static const _day = NorthernLights._(
    AppAuroraColors.light,
    AppAuroraColors.lightCurtains,
  );
  static const _night = NorthernLights._(
    AppAuroraColors.dark,
    AppAuroraColors.darkCurtains,
  );

  /// The moment at which they begin, and stand where nothing moves.
  static const first = 6.0;

  final double _strength;
  final List<({Color head, Color foot})> _curtains;

  int get curtains => _curtains.length;

  /// Where the foot of each curtain hangs and how high it is, as parts of the
  /// height, how fast it wanders, where it begins, and how bright it is.
  static const _hanging = [
    (foot: 0.378, height: 0.354, pace: 0.10, from: 0.0, part: 1.0),
    (foot: 0.720, height: 0.378, pace: -0.07, from: 2.4, part: 0.72),
  ];

  /// Of a curtain at [x], from 0 at the left to 1 at the right.
  ({double foot, double height, double light}) at(
    int curtain,
    double x,
    double t,
  ) {
    final (:foot, :height, :pace, :from, :part) = _hanging[curtain];
    final fold =
        0.5 +
        0.5 *
            math.sin(x * 10.14 + t * pace * 4 + from) *
            math.sin(x * 3.2 - t * pace * 2.2 + from * 2);
    return (
      foot:
          foot +
          0.055 * math.sin(x * 4.84 + t * pace * 2 + from) +
          0.03 * math.sin(x * 1.64 - t * pace),
      height: height * (0.55 + 0.45 * fold),
      light: _strength * part * (0.22 + 0.78 * fold),
    );
  }

  /// The colour of a curtain at [way] from its head, 0, to its foot, 1. It runs
  /// out softly on both ends.
  Color colorAt(int curtain, double way, double light) {
    final (:head, :foot) = _curtains[curtain];
    final rise = math.pow((way / 0.88).clamp(0.0, 1.0), 1.6).toDouble();
    final end = ((1.08 - way) / 0.24).clamp(0.0, 1.0);
    return Color.lerp(
      head,
      foot,
      ((way - 0.55) / 0.33).clamp(0, 1),
    )!.withValues(alpha: light * rise * end * end * (3 - 2 * end));
  }

  /// The ways at which a curtain is drawn.
  static const steps = [
    0.0, 0.15, 0.3, 0.45, 0.6, 0.72, 0.8, 0.86, 0.92, 0.98, 1.03, 1.08, //
  ];
}

class _LightsPainter extends CustomPainter {
  _LightsPainter(this.lights, this.moment) : super(repaint: moment);

  final NorthernLights lights;
  final ValueNotifier<double> moment;

  static const _columns = 40;

  /// Two triangles between each two columns and steps. The same for ever.
  static final _corners = () {
    final rows = NorthernLights.steps.length;
    return Uint16List.fromList([
      for (var x = 0; x < _columns; x++)
        for (var y = 0; y < rows - 1; y++) ...[
          x * rows + y,
          x * rows + y + 1,
          (x + 1) * rows + y,
          x * rows + y + 1,
          (x + 1) * rows + y,
          (x + 1) * rows + y + 1,
        ],
    ]);
  }();

  @override
  void paint(Canvas canvas, Size size) {
    const steps = NorthernLights.steps;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (var curtain = 0; curtain < lights.curtains; curtain++) {
      final places = Float32List((_columns + 1) * steps.length * 2);
      final colors = Int32List((_columns + 1) * steps.length);
      var i = 0;
      for (var column = 0; column <= _columns; column++) {
        final x = column / _columns;
        final (:foot, :height, :light) = lights.at(curtain, x, moment.value);
        for (final way in steps) {
          places[2 * i] = x * size.width;
          places[2 * i + 1] = (foot - height * (1 - way)) * size.height;
          colors[i++] = lights.colorAt(curtain, way, light).toARGB32();
        }
      }
      final vertices = Vertices.raw(
        VertexMode.triangles,
        places,
        colors: colors,
        indices: _corners,
      );
      canvas.drawVertices(vertices, BlendMode.dst, Paint());
      vertices.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LightsPainter old) =>
      lights != old.lights || moment != old.moment;
}
