// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_haptics.dart';
import 'app_swipe.dart';

/// What a swipe to one side does.
@immutable
final class AppSwipeAction {
  const AppSwipeAction(
    this.label,
    this.icon,
    this.onSwiped, {
    this.ground,
    this.takesAway = false,
  });

  /// One short word.
  final String label;
  final AppIconData icon;
  final VoidCallback onSwiped;

  /// Of its button, with `onColor` on it. Only towards the start.
  final Color? ground;

  /// Whether the row goes with it. Its owner takes it out of the list, see
  /// [AppSwipeActions.isAway].
  final bool takesAway;
}

/// A row with actions on both sides.
///
/// Towards the end there is one, and another for who pulls it further. The row
/// follows the finger, a field behind it says what will happen, and a tick marks
/// each point from which it counts. Afterwards the row comes back.
///
/// Towards the start the row uncovers buttons and stays open for a press.
/// Pulled over more than half of its width, and clearly further than where it
/// stays open, the one at [full] takes all of the room and is what letting go
/// does. A quick swipe alone never gets there, nor does a finger that slips on
/// an open row.
///
/// Only a shortcut: a menu offers the same.
class AppSwipeActions extends StatefulWidget {
  const AppSwipeActions({
    super.key,
    required this.towardsEnd,
    this.furtherTowardsEnd,
    required this.towardsStart,
    this.full,
    this.isAway = false,
    required this.child,
  }) : assert(full == null || full >= 0 && full < towardsStart.length);

  final AppSwipeAction towardsEnd;

  /// Takes the place of [towardsEnd] after twice the way and half of the row.
  final AppSwipeAction? furtherTowardsEnd;

  /// The last one is at the edge.
  final List<AppSwipeAction> towardsStart;

  /// The place in [towardsStart] of what a swipe all the way does. Null does
  /// nothing: then the row only opens.
  final int? full;

  /// The row is over, and its owner closes the gap. If that is taken back it
  /// slides in again.
  final bool isAway;
  final Widget child;

  @override
  State<AppSwipeActions> createState() => _AppSwipeActionsState();
}

class _AppSwipeActionsState extends State<AppSwipeActions>
    with TickerProviderStateMixin {
  /// From here it counts, and from here on it follows with resistance.
  static const _counts = 76.0;
  static const _countsFurther = 152.0;

  /// What is further, without the slack. A quick swipe that is long out of
  /// habit does not get there.
  double _further = _countsFurther;
  static const _slack = 20.0;
  static const _gap = 4.0;

  /// Of a button towards the start, and what is between two and at the edge.
  static const _button = 84.0;
  static const _between = 6.0;
  static const _edge = 12.0;

  /// The part of the row from which a swipe towards the start is all the way.
  static const _all = 0.56;

  /// At least so much further than the open buttons. On a narrow phone they take
  /// more than that part of the row already.
  static const _beyondOpen = 48.0;

  /// From how far on the swipe that runs now is all the way.
  double _whole = double.infinity;

  /// How far the row is to the right of its place, in pixels.
  late final _at = AnimationController.unbounded(vsync: this);

  /// 1 while the button of [AppSwipeActions.full] has all of the room.
  late final AnimationController _isAll;
  late final _right = _recognizer(AxisDirection.right);
  late final _left = _recognizer(AxisDirection.left);

  /// 1 to the right, -1 to the left, 0 at rest.
  int _side = 0;
  double _pulled = 0;

  /// 0 while nothing counts, 1 for the action of the side, 2 for the further.
  int _step = 0;

  /// The buttons stay until somebody goes elsewhere.
  bool _isOpen = false;

  /// It has slid out by a swipe or a button of its own.
  bool _hasLeft = false;

  bool get _hasFurther =>
      _isToEnd(_side) ? widget.furtherTowardsEnd != null : widget.full != null;
  double get _width => context.size!.width;
  double get _opened =>
      widget.towardsStart.length * (_button + _between) + _edge;

  AppSwipeRecognizer _recognizer(AxisDirection towards) {
    final side = towards == AxisDirection.right ? 1 : -1;
    return AppSwipeRecognizer(
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
      )
      ..towards = towards
      ..onStart = (() => _onStart(side))
      ..onUpdate = ((pixels) => _onUpdate(pixels * side))
      ..onEnd = ((velocity) => _onEnd(velocity * side))
      ..onCancel = (() => _release(0));
  }

  @override
  void initState() {
    super.initState();
    _isAll = AnimationController(vsync: this, duration: AppDurations.fast);
  }

  @override
  void didUpdateWidget(AppSwipeActions old) {
    super.didUpdateWidget(old);
    if (old.isAway && !widget.isAway && _hasLeft) {
      _hasLeft = false;
      _release(0);
    }
  }

  @override
  void dispose() {
    if (_isOpen) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onElsewhere);
    }
    _right.dispose();
    _left.dispose();
    _at.dispose();
    _isAll.dispose();
    super.dispose();
  }

  void _onStart(int side) {
    if (_hasLeft) return;
    _at.stop();
    _further = math.max(_countsFurther, _width / 2);
    // An open row belongs to its buttons: the way back only closes it.
    final next = _isOpen ? _side : side;
    setState(() {
      _side = next;
      _step = 0;
    });
    // From where it is, if it was still on its way back to the same side.
    _pulled = math.max(0, _at.value * _side);
    _whole = math.max(_width * _all, _opened + _beyondOpen);
    if (_isOpen) _whole = math.max(_whole, _pulled + _counts);
  }

  /// [pixels] to the right.
  void _onUpdate(double pixels) {
    if (_hasLeft) return;
    _pulled = math.max(0, _pulled + pixels * _side);
    final isToEnd = _isToEnd(_side);
    final free = isToEnd
        ? (_hasFurther ? _further : _counts) + _slack
        : _hasFurther
        ? double.infinity
        : _opened;
    final beyond = math.max(0.0, _pulled - free);
    final away = math.min(_pulled, free) + 40 * (1 - math.exp(-beyond / 60));
    _at.value = away * _side;
    final further = isToEnd ? _further : _whole;
    final step = _hasFurther && away >= further
        ? 2
        : away >= _counts
        ? 1
        : 0;
    if (step > _step && !(_isOpen && step == 1)) AppHaptics.of(context).mark();
    if (step == _step) return;
    setState(() => _step = step);
    if (!isToEnd) _setAll(step == 2);
  }

  void _setAll(bool isAll) {
    if (AppTheme.of(context).reduceMotion) {
      _isAll.value = isAll ? 1 : 0;
    } else {
      unawaited(isAll ? _isAll.forward() : _isAll.reverse());
    }
  }

  /// [speed] to the right.
  void _onEnd(double speed) {
    if (_hasLeft) return;
    final velocity = speed * _side;
    // Whoever flicks it back does not mean it.
    final counts = _step > 0 && velocity > -200;
    if (!_isToEnd(_side)) {
      if (counts && _step == 2) return _run(widget.towardsStart[widget.full!]);
      // Where it would come to rest decides, from the point of the tick on.
      const whole = 2 * _counts;
      return swipeCounts(_pulled / whole, velocity / whole)
          ? _open(velocity)
          : _release(velocity);
    }
    final action = _step == 2 ? widget.furtherTowardsEnd! : widget.towardsEnd;
    _release(velocity);
    if (counts) action.onSwiped();
  }

  /// By a button or a swipe all the way.
  void _run(AppSwipeAction action) {
    _setOpen(false);
    if (!action.takesAway) {
      _release(0);
      return action.onSwiped();
    }
    _hasLeft = true;
    _setAll(true);
    final out = _side * (_width + _edge);
    if (AppTheme.of(context).reduceMotion) {
      _at.value = out;
    } else {
      unawaited(
        _at.animateTo(
          out,
          duration: AppDurations.fast,
          curve: Curves.easeOutCubic,
        ),
      );
    }
    action.onSwiped();
    // If nobody has taken it out of the list, it has not gone.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || widget.isAway || !_hasLeft) return;
        _hasLeft = false;
        _release(0);
      })
      ..scheduleFrame();
  }

  void _setOpen(bool isOpen) {
    if (isOpen == _isOpen) return;
    final router = GestureBinding.instance.pointerRouter;
    isOpen
        ? router.addGlobalRoute(_onElsewhere)
        : router.removeGlobalRoute(_onElsewhere);
    setState(() => _isOpen = isOpen);
  }

  /// Anything that somebody touches beside the row closes it.
  void _onElsewhere(PointerEvent event) {
    if (event is! PointerDownEvent && event is! PointerScrollEvent) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return;
    if ((Offset.zero & box.size).contains(box.globalToLocal(event.position))) {
      return;
    }
    _release(0);
  }

  void _open(double velocity) {
    _setOpen(true);
    _step = 1;
    _setAll(false);
    _moveTo(_opened * _side, velocity);
  }

  void _release(double velocity) {
    _setOpen(false);
    _setAll(false);
    // Never further out by itself.
    _moveTo(0, math.min(0, velocity));
  }

  /// [velocity] is away from the place of the row.
  void _moveTo(double to, double velocity) {
    void arrived() {
      if (mounted && !_isOpen) setState(() => _side = 0);
    }

    if (AppTheme.of(context).reduceMotion) {
      _at.value = to;
      return arrived();
    }
    unawaited(
      _at
          .animateWith(
            swipeSpring(
              from: _at.value,
              to: to,
              velocity: velocity * _side,
              extent: 1,
            ),
          )
          .then((_) => arrived()),
    );
  }

  bool _isToEnd(int side) =>
      (side > 0) == (Directionality.of(context) == TextDirection.ltr);

  AppSwipeAction _action(int side) =>
      _step == 2 ? widget.furtherTowardsEnd! : widget.towardsEnd;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    // Where the system itself goes back from both edges, it is asked first.
    final system = media.systemGestureInsets;
    return Listener(
      onPointerDown: (event) {
        final left = event.position.dx - media.padding.left;
        final right =
            media.size.width - media.padding.right - event.position.dx;
        // The leading edge of the screen belongs to going back.
        if ((isLtr ? left : right) <= swipeEdge) return;
        if (system.left > 0 && left < system.left ||
            system.right > 0 && right < system.right) {
          return;
        }
        _right.addPointer(event);
        _left.addPointer(event);
      },
      child: AnimatedBuilder(
        animation: _at,
        builder: (context, child) => Stack(
          children: [
            if (_side != 0 && _isToEnd(_side))
              Positioned(
                top: 0,
                bottom: 0,
                left: _side > 0 ? 0 : null,
                right: _side < 0 ? 0 : null,
                width: math.max(0, _at.value * _side - _gap),
                child: IgnorePointer(
                  child: _Field(_action(_side), counts: _step > 0),
                ),
              ),
            if (_side != 0 && !_isToEnd(_side))
              Positioned.fill(child: _buttons()),
            Transform.translate(offset: Offset(_at.value, 0), child: child),
          ],
        ),
        child: GestureDetector(
          excludeFromSemantics: true,
          onTap: _isOpen ? () => _release(0) : null,
          child: AbsorbPointer(absorbing: _isOpen, child: widget.child),
        ),
      ),
    );
  }

  /// They share what the row has uncovered.
  Widget _buttons() {
    final actions = widget.towardsStart;
    final full = widget.full ?? actions.length - 1;
    return LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: _isAll,
        builder: (context, _) {
          final all = Curves.easeOutCubic.transform(_isAll.value);
          final away = math.min(_at.value * _side, box.maxWidth + _between);
          final room = math.max(0.0, away - _edge - actions.length * _between);
          final share = room / actions.length;
          double widthOf(int i) =>
              i == full ? share + (room - share) * all : share * (1 - all);
          return Padding(
            padding: const EdgeInsetsDirectional.only(end: _edge - _between),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                for (final (i, action) in actions.indexed) ...[
                  SizedBox(
                    width: widthOf(i),
                    height: double.infinity,
                    child: _Button(
                      action,
                      onPressed: _isOpen ? () => _run(action) : null,
                    ),
                  ),
                  const SizedBox(width: _between),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One of the buttons that the row uncovers. They can be pressed once it rests.
class _Button extends StatelessWidget {
  const _Button(this.action, {required this.onPressed});

  final AppSwipeAction action;
  final VoidCallback? onPressed;

  static const _width = 76.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final face = Container(
      clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints.expand(),
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: action.ground ?? colors.text,
        borderRadius: theme.radius(AppRadii.l),
      ),
      child: OverflowBox(
        minWidth: _width,
        maxWidth: _width,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: _Words(
            action,
            color: action.ground == null ? colors.window : colors.onColor,
          ),
        ),
      ),
    );
    if (onPressed == null) {
      return IgnorePointer(child: ExcludeSemantics(child: face));
    }
    return AppPressable(
      label: action.label,
      onPressed: onPressed,
      radius: AppRadii.l,
      shrinks: false,
      builder: (context, state) => face,
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(this.action, {required this.color});

  final AppSwipeAction action;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(action.icon, color: color),
        const SizedBox(height: 2),
        Text(
          action.label,
          style: AppTheme.of(
            context,
          ).text(AppTextSizes.caption, weight: FontWeight.w600, color: color),
        ),
      ],
    ),
  );
}

/// The ground that the row uncovers.
class _Field extends StatelessWidget {
  const _Field(this.action, {required this.counts});

  final AppSwipeAction action;
  final bool counts;

  static const _width = 68.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: counts ? colors.text : colors.fill,
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: OverflowBox(
          minWidth: _width,
          maxWidth: _width,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _Words(action, color: counts ? colors.window : colors.text),
          ),
        ),
      ),
    );
  }
}
