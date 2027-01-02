// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../scene/moving.dart';
import '../scene/polar_strip.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_haptics.dart';

/// What a look for news has brought, in one line.
typedef AppPullNews = ({String text, bool isTrouble});

/// A finger that pulls a list down beyond its beginning looks for news, and
/// behind the list for a strip of polar sky. The list is the snow: the further
/// it goes down, the more is seen of the northern lights and of the fox that
/// sleeps there. From [reach] on the fox is awake, the phone answers, and
/// whoever lets go starts it.
///
/// The list begins with [AppPullRoom] and takes [AppPullHold.physics].
class AppPull extends StatefulWidget {
  const AppPull({
    super.key,
    required this.onPull,
    required this.head,
    required this.top,
    required this.releaseText,
    required this.lookingText,
    required this.failedText,
    required this.builder,
  });

  /// Ends when everything was looked at, with what is to be said. Null where
  /// there is nothing to look for; then a list only gives way.
  final Future<AppPullNews> Function()? onPull;

  /// Down to here something floats above the list, and at [top] it begins.
  final double head;
  final double top;

  /// A screen reader hears the first two. They are only seen where there is no
  /// motion, or no sky, to say the same.
  final String releaseText;
  final String lookingText;

  /// Where [onPull] throws.
  final String failedText;

  final Widget Function(BuildContext context, AppPullHold hold) builder;

  /// So far a finger pulls until letting go counts. The strip stays as high
  /// while it looks, so the list hardly moves then.
  static const reach = 124.0;

  /// Nothing of the strip comes closer to the list than this.
  static const air = 20.0;

  @override
  State<AppPull> createState() => _AppPullState();
}

enum _Step { rests, pulls, looks, isDone }

class _AppPullState extends State<AppPull> with SingleTickerProviderStateMixin {
  late final _all = MovingGroup(this)..onStep.add(_onStep);
  late final _hold = AppPullHold._();

  /// What the list keeps free at its beginning, without a finger.
  late final _room = _all.add(_spring(0.1));

  /// Of that, what the words take below the snow.
  late final _slot = _all.add(_spring(0.1));
  late final _awake = _all.add(_spring(0.005));
  late final _light = _all.add(SteadyMoving(1, AppDurations.grow));
  late final _flare = _all.add(SteadyMoving(0, AppDurations.wake));
  late final _wave = _all.add(SteadyMoving(0, AppDurations.draw));
  late final _words = _all.add(SteadyMoving(0, AppDurations.base));

  /// Longer than any look. It is only the clock of the lights.
  late final _drift = _all.add(SteadyMoving(0, _long));
  static const _long = Duration(minutes: 10);

  var _step = _Step.rests;
  bool _isArmed = false;
  AppPullNews? _news;
  Timer? _end;

  /// Where the room is going, also while a finger holds it.
  double _roomGoal = 0;
  int _fingers = 0;

  static SpringMoving _spring(double near) =>
      SpringMoving(0, response: AppSprings.soft.response, near: near);

  /// Without motion, or without a sky, words say what the picture would.
  bool _isQuiet = false;
  double _width = 0;
  double _line = 0;

  @override
  void didUpdateWidget(AppPull old) {
    super.didUpdateWidget(old);
    if (widget.onPull == null && _step == _Step.pulls) _rest();
  }

  void _measure() {
    final theme = AppTheme.of(context);
    _isQuiet = theme.reduceMotion || theme.reduceTransparency;
    _line = _heightOf(widget.releaseText);
    _hold
      .._isOn = widget.onPull != null
      .._reach = AppPull.reach + (_isQuiet ? _line + _gap : 0);
  }

  /// Between the snow and the words.
  static const _gap = 6.0;
  static const _side = 24.0;

  TextStyle get _style {
    final theme = AppTheme.of(context);
    return theme.text(
      AppTextSizes.small,
      color: _news?.isTrouble ?? false
          ? theme.colors.warning
          : theme.colors.textMuted,
    );
  }

  double _heightOf(String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(_style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      textAlign: TextAlign.center,
    )..layout(maxWidth: math.max(0, _width - 2 * _side));
    final height = painter.height;
    painter.dispose();
    return height;
  }

  @override
  void dispose() {
    _end?.cancel();
    _all.dispose();
    _hold._dispose();
    super.dispose();
  }

  void _onStep() {
    _hold._room.value = _room.value;
    if (_room.value == 0 && _roomGoal == 0) _restSoon();
  }

  // The finger.

  void _onPointerDown(PointerDownEvent _) {
    _fingers++;
    // What moves is caught where it is.
    if (!_room.isStill) _room.jump(_room.value);
  }

  void _onPointerUp(PointerEvent _) {
    _fingers = math.max(0, _fingers - 1);
    // The finger can go up after all of this has gone.
    if (_fingers > 0 || !mounted) return;
    _goToRoom();
    _restSoon();
  }

  void _goToRoom() {
    _all.send(_room, _roomGoal, atOnce: AppTheme.of(context).reduceMotion);
    _hold._room.value = _room.value;
  }

  bool _onScroll(ScrollNotification note) {
    if (note.depth != 0 ||
        note.metrics.axis != Axis.vertical ||
        widget.onPull == null) {
      return false;
    }
    final past = math.max(
      0.0,
      note.metrics.minScrollExtent - note.metrics.pixels,
    );
    // Others only say that the finger has turned round.
    if (note is! ScrollUpdateNotification && note is! ScrollEndNotification) {
      return false;
    }
    if (note is ScrollUpdateNotification && note.dragDetails != null) {
      _hold._speed = null;
      if (past > 0 && (_step == _Step.rests || _step == _Step.isDone)) _pull();
      if (_step == _Step.pulls) _arm(_room.value + past);
      return false;
    }
    if (_step != _Step.pulls || _fingers > 0) return false;
    final position = Scrollable.maybeOf(note.context!)?.position;
    void letGo() => _letGo(position);
    // A list can also come to rest while it is laid out, such as when a row is
    // added above. Nothing may change then, and not while it moves either.
    switch (SchedulerBinding.instance.schedulerPhase) {
      case SchedulerPhase.persistentCallbacks:
        SchedulerBinding.instance.addPostFrameCallback((_) => letGo());
      case SchedulerPhase.transientCallbacks:
        scheduleMicrotask(letGo);
      case _:
        letGo();
    }
    return false;
  }

  /// From rest, or while the last one is only being put away.
  void _pull() {
    _end?.cancel();
    setState(() {
      _step = _Step.pulls;
      _isArmed = false;
      _news = null;
    });
    _roomGoal = 0;
    _wave.jump(0);
    _flare.jump(0);
    _drift.jump(0);
    _light.jump(1);
    _all
      ..send(_words, _isQuiet ? 1 : 0, atOnce: true)
      ..send(_slot, _isQuiet ? _line + _gap : 0, atOnce: _isQuiet);
  }

  void _arm(double pulled) {
    final isStill = AppTheme.of(context).reduceMotion;
    if (!_isArmed && pulled >= _hold._reach - 0.5) {
      AppHaptics.of(context).mark();
      setState(() => _isArmed = true);
      if (!isStill) {
        _flare
          ..jump(1)
          ..target = 0;
      }
      _all.send(_awake, 1, atOnce: isStill);
    } else if (_isArmed && pulled < _hold._reach * 0.85) {
      // The finger has thought better of it.
      setState(() => _isArmed = false);
      _all.send(_awake, 0, atOnce: isStill);
    }
  }

  void _letGo(ScrollPosition? position) {
    if (!mounted || _step != _Step.pulls) return;
    if (!_isArmed) return _restSoon();
    if (position != null && position.hasPixels) {
      // What the finger has pulled is the room of the list from now on, which
      // comes to rest with the speed of the finger.
      final past = math.max(0.0, position.minScrollExtent - position.pixels);
      _step = _Step.looks;
      if (past > 0) {
        // That of the list, which has given way beyond the point.
        final speed =
            -(_hold._speed ?? 0) *
            _PullPhysics._part(
              position,
              math.max(0, _room.value + past - _hold._reach),
            );
        position.jumpTo(position.minScrollExtent);
        _room
          ..value += past
          ..velocity = speed;
        _hold._room.value = _room.value;
      }
    }
    unawaited(_look());
  }

  // What follows.

  Future<void> _look() async {
    setState(() {
      _step = _Step.looks;
      _isArmed = false;
    });
    _roomGoal = _hold._reach;
    _goToRoom();
    if (!AppTheme.of(context).reduceMotion) _all.send(_drift, 1);
    final failed = (text: widget.failedText, isTrouble: true);
    final (news, _) = await (
      widget.onPull!().onError((_, _) => failed),
      // Shorter it would only flicker.
      Future<void>.delayed(AppDurations.wake),
    ).wait;
    if (mounted) _say(news);
  }

  void _say(AppPullNews news) {
    setState(() {
      _step = _Step.isDone;
      _news = news;
    });
    final isStill = AppTheme.of(context).reduceMotion;
    final needs = _heightOf(news.text);
    _all.send(_awake, 0, atOnce: isStill);
    if (_isQuiet) {
      // The list moves once, at the end.
      _all.send(_slot, needs + _gap, atOnce: isStill);
      _roomGoal = math.max(_hold._reach, needs + _gap + AppPull.air);
    } else {
      // The snow comes up over the fox again, and the words stand below it.
      _words
        ..jump(0)
        ..delay = _seconds(AppDurations.look)
        ..target = 1;
      if (!news.isTrouble) {
        _wave
          ..jump(0)
          ..target = 1;
      }
      _light.target = 0;
      _all.send(_slot, needs + _gap);
      _roomGoal = needs + _gap + AppPull.air;
    }
    if (_fingers == 0) _goToRoom();
    _end = Timer(
      news.isTrouble ? AppDurations.linger : AppDurations.moment,
      _close,
    );
  }

  void _close() {
    _all.send(_words, 0);
    if (AppTheme.of(context).reduceMotion) {
      // First it fades, then the list is where it was.
      _all.send(_light, 0);
      _end = Timer(AppDurations.grow, _shut);
    } else {
      _shut();
    }
  }

  void _shut() {
    _roomGoal = 0;
    if (_fingers == 0) _goToRoom();
    _restSoon();
  }

  static double _seconds(Duration duration) =>
      duration.inMicroseconds / Duration.microsecondsPerSecond;

  /// Once the list has been laid out, as only then it is known where it is.
  void _restSoon() {
    if (_step != _Step.pulls && _step != _Step.isDone) return;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _restIfOver())
      ..scheduleFrame();
  }

  void _restIfOver() {
    if (!mounted ||
        _step != _Step.pulls && _step != _Step.isDone ||
        _roomGoal != 0 ||
        _hold._gap.value > 0 ||
        _room.value != 0 ||
        _fingers > 0) {
      return;
    }
    _rest();
  }

  void _rest() {
    _end?.cancel();
    _roomGoal = 0;
    for (final one in [_room, _slot, _awake, _flare, _wave, _words, _drift]) {
      one.jump(0);
    }
    _light.jump(1);
    _hold._room.value = 0;
    _step = _Step.rests;
    _isArmed = false;
    _news = null;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _width = box.maxWidth;
      _measure();
      return _build(context);
    },
  );

  Widget _build(BuildContext context) {
    final theme = AppTheme.of(context);
    final words = switch (_step) {
      _Step.looks => widget.lookingText,
      _Step.isDone => _news!.text,
      _ => _isArmed ? widget.releaseText : '',
    };
    final isSeen = _step == _Step.isDone || _isQuiet && words.isNotEmpty;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Listener(
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerUp,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (_step != _Step.rests)
              Positioned.fill(
                child: IgnorePointer(
                  child: Semantics(
                    liveRegion: true,
                    label: words,
                    excludeSemantics: true,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _StripPainter(this, theme),
                        child: !isSeen
                            ? null
                            : Flow(
                                delegate: _WordsPlace(this),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: _side,
                                    ),
                                    child: Text(
                                      words,
                                      textAlign: TextAlign.center,
                                      style: _style,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            widget.builder(context, _hold),
          ],
        ),
      ),
    );
  }

  /// Where the snow is now.
  double get _horizon =>
      widget.top + _hold._gap.value - AppPull.air - _slot.value;

  /// Where it is once the strip is open.
  double get _rested =>
      widget.top + _hold._reach - AppPull.air - (_isQuiet ? _line + _gap : 0);
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.state, this.theme)
    : head = state.widget.head,
      top = state.widget.top,
      super(repaint: Listenable.merge([state._all, state._hold._gap]));

  final _AppPullState state;
  final AppThemeData theme;
  final double head;
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = state._hold._gap.value;
    if (gap <= 0 && state._wave.value == 0) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    PolarStrip.paint(
      canvas,
      size,
      PolarPose(
        ceiling: head + AppEdge.below,
        horizon: state._horizon,
        rest: state._rested,
        open: (gap / state._hold._reach).clamp(0.0, 1.0),
        light: state._light.value,
        flare: state._flare.value * state._flare.value,
        awake: state._awake.value.clamp(0.0, 1.0),
        drift: state._drift.value * _AppPullState._seconds(_AppPullState._long),
        wave: state._wave.value,
        isStill: theme.reduceMotion,
        isPlain: theme.reduceTransparency,
      ),
      isDark: theme.isDark,
      line: theme.colors.text,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      old.theme != theme || old.head != head || old.top != top;
}

/// Puts the words close above the list, wherever that is.
class _WordsPlace extends FlowDelegate {
  _WordsPlace(this.state)
    : top = state.widget.top,
      super(repaint: Listenable.merge([state._all, state._hold._gap]));

  final _AppPullState state;
  final double top;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth);

  @override
  void paintChildren(FlowPaintingContext context) {
    final foot = top + state._hold._gap.value - AppPull.air;
    final y = foot - context.getChildSize(0)!.height;
    context.paintChild(
      0,
      transform: Matrix4.translationValues(0, y, 0),
      opacity: state._words.value,
    );
  }

  @override
  bool shouldRepaint(_WordsPlace old) => old.top != top;
}

/// Between the finger, the list and the strip behind it.
class AppPullHold {
  AppPullHold._();

  final _room = ValueNotifier<double>(0);

  /// How far the first row is from where it rests: the room, and what a finger
  /// has pulled beyond it or has scrolled away.
  final _gap = ValueNotifier<double>(0);

  bool _isOn = false;
  double _reach = AppPull.reach;

  /// Of the finger when it let go, until the next one. The list asks again for
  /// its way while it is already going back.
  double? _speed;

  /// For the list. It follows the finger exactly until letting go counts, and
  /// gives way less and less beyond that.
  late final ScrollPhysics physics = _PullPhysics(
    this,
    parent: const AlwaysScrollableScrollPhysics(),
  );

  void _dispose() {
    _room.dispose();
    _gap.dispose();
  }
}

class _PullPhysics extends BouncingScrollPhysics {
  const _PullPhysics(this.hold, {super.parent});

  final AppPullHold hold;

  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(hold, parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => true;

  @override
  SpringDescription get spring {
    const spring = AppSprings.soft;
    final pace = 2 * math.pi / spring.response;
    return SpringDescription(
      mass: 1,
      stiffness: pace * pace,
      damping: 2 * spring.damping * pace,
    );
  }

  /// Of the movement of the finger, [beyond] the point.
  static double _part(ScrollMetrics position, double beyond) {
    final share = (beyond / position.viewportDimension).clamp(0.0, 1.0);
    return 0.5 * (1 - share) * (1 - share);
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final past = position.minScrollExtent - position.pixels;
    if (!hold._isOn || past <= 0 && past + offset <= 0) {
      return super.applyPhysicsToUserOffset(position, offset);
    }
    final free = hold._reach - hold._room.value - math.max(0, past);
    if (offset > 0) {
      final toEdge = math.max(0.0, -past);
      final exact = math.min(offset, toEdge + math.max(0, free));
      return exact + (offset - exact) * _part(position, math.max(0, -free));
    }
    // The same way back, so that the list is again where the finger was.
    final beyond = math.min(past, math.max(0.0, -free));
    if (beyond <= 0) return offset;
    final part = _part(position, beyond);
    return -offset * part <= beyond
        ? offset * part
        : offset + beyond / part - beyond;
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    hold._speed ??= velocity;
    return super.createBallisticSimulation(position, velocity);
  }
}

/// The beginning of a list in an [AppPull]: [above] is always free, and what
/// the strip needs comes to it. Only laid out anew while that changes, and never
/// built.
class AppPullRoom extends LeafRenderObjectWidget {
  const AppPullRoom({super.key, required this.hold, required this.above});

  final AppPullHold hold;
  final double above;

  @override
  RenderSliver createRenderObject(BuildContext context) =>
      _RenderPullRoom(hold, above);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderPullRoom)
        ..hold = hold
        ..above = above;
}

class _RenderPullRoom extends RenderSliver {
  _RenderPullRoom(this._hold, this._above);

  AppPullHold _hold;
  set hold(AppPullHold value) {
    if (identical(value, _hold)) return;
    if (attached) {
      _hold._room.removeListener(markNeedsLayout);
      value._room.addListener(markNeedsLayout);
    }
    _hold = value;
    markNeedsLayout();
  }

  double _above;
  set above(double value) {
    if (value == _above) return;
    _above = value;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _hold._room.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _hold._room.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void performLayout() {
    final constraints = this.constraints;
    final extent = _above + _hold._room.value;
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintExtent: calculatePaintOffset(constraints, from: 0, to: extent),
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      maxPaintExtent: extent,
    );
    // Known only now, and drawn in this frame: the strip never lags behind the
    // list.
    _hold._gap.value = math.max(
      0,
      _hold._room.value -
          constraints.scrollOffset +
          math.max(0, -constraints.overlap),
    );
  }
}
