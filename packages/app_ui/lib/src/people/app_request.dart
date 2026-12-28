// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// One way to answer an [AppRequest].
@immutable
final class AppRequestAnswer {
  const AppRequestAnswer({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isYes = false,
    this.isBusy = false,
  });

  final String label;
  final AppIconData icon;
  final VoidCallback onPressed;

  /// The green one.
  final bool isYes;

  /// It was given, and the server has not answered yet.
  final bool isBusy;
}

/// Where a request stands.
enum AppRequestLook {
  /// Quiet: nothing connects the user with them yet.
  waiting,

  /// The same, and it has come this moment: the ring turns once.
  arriving,

  /// The server has said yes. The ring closes, and the row takes on its colours.
  accepted,
}

/// Somebody waits for an answer, as a row between the chats. Only the answers
/// stand out. A press on the rest shows everything about it.
class AppRequest extends StatefulWidget {
  const AppRequest({
    super.key,
    required this.avatarBuilder,
    required this.avatarSize,
    required this.title,
    required this.text,
    this.address,
    this.answers = const [],
    this.look = AppRequestLook.waiting,
    this.isRinged = true,
    this.warning,
    this.slowText,
    this.onPressed,
    this.onArrived,
  });

  /// How quiet the picture is, from 1 to 0, see `AppAvatar.quiet`.
  final Widget Function(BuildContext context, double quiet) avatarBuilder;
  final double avatarSize;
  final String title;
  final String text;

  /// The one thing that says who it is. Never cut off here: whoever gives a
  /// long one shortens it where nobody is mistaken.
  final String? address;
  final List<AppRequestAnswer> answers;
  final AppRequestLook look;

  /// Only for somebody who can be connected with: a broken ring says that it
  /// did not happen yet.
  final bool isRinged;

  /// What went wrong with an answer. It takes the place of [text].
  final String? warning;

  /// Takes the place of [text] while an answer takes unusually long.
  final String? slowText;
  final VoidCallback? onPressed;

  /// The ring has turned. It does not do so again.
  final VoidCallback? onArrived;

  @override
  State<AppRequest> createState() => _AppRequestState();
}

class _AppRequestState extends State<AppRequest> with TickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: AppDurations.turn,
    value: 1,
  );

  /// 0 is broken and grey, 1 closed and green.
  late final _close = AnimationController(
    vsync: this,
    duration: AppDurations.grow,
    value: widget.look == AppRequestLook.accepted ? 1 : 0,
  );
  Timer? _patience;
  bool _isSlow = false;

  /// It has just pushed another row away, perhaps from below a finger that was
  /// on its way there. The answers can be pressed a moment later.
  Timer? _settling;

  bool get _isBusy => widget.answers.any((answer) => answer.isBusy);

  @override
  void initState() {
    super.initState();
    _waitIfBusy();
    if (widget.look == AppRequestLook.arriving) {
      _turn.value = 0;
      _settling = Timer(
        AppDurations.hint,
        () => setState(() => _settling = null),
      );
    }
    _turn.addStatusListener((status) {
      // Whoever listens may not change anything while widgets are built.
      if (status.isCompleted) {
        scheduleMicrotask(() {
          if (mounted) widget.onArrived?.call();
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_turn.value == 1) return;
    if (AppTheme.of(context).reduceMotion) {
      _turn.value = 1;
    } else if (!_turn.isAnimating) {
      unawaited(_turn.forward());
    }
  }

  @override
  void didUpdateWidget(AppRequest old) {
    super.didUpdateWidget(old);
    final isAccepted = widget.look == AppRequestLook.accepted;
    if (isAccepted != (old.look == AppRequestLook.accepted)) {
      if (AppTheme.of(context).reduceMotion) {
        _close.value = isAccepted ? 1 : 0;
      } else {
        unawaited(isAccepted ? _close.forward() : _close.reverse());
      }
    }
    _waitIfBusy();
  }

  void _waitIfBusy() {
    if (!_isBusy) {
      _patience?.cancel();
      _patience = null;
      _isSlow = false;
    } else {
      _patience ??= Timer(
        AppDurations.wait,
        () => setState(() => _isSlow = true),
      );
    }
  }

  @override
  void dispose() {
    _patience?.cancel();
    _settling?.cancel();
    _turn.dispose();
    _close.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final AppRequest(:warning, :slowText, :address, :answers) = widget;
    // In very large words the answers would take the room of the name.
    final isBelow =
        answers.isNotEmpty && MediaQuery.textScalerOf(context).scale(1) > 1.4;
    final said = Semantics(
      liveRegion: warning != null || _isSlow,
      child: Text(
        warning ?? (_isSlow ? slowText : null) ?? widget.text,
        // Somebody else chose some of it. The rest stands behind a press.
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: theme.text(
          AppTextSizes.small,
          color: warning == null ? colors.textMuted : colors.warning,
        ),
      ),
    );
    Widget row(double closed) {
      final picture = Stack(
        clipBehavior: Clip.none,
        children: [
          widget.avatarBuilder(context, 1 - closed),
          if (widget.isRinged)
            Positioned.fill(
              left: -_ringGap,
              top: -_ringGap,
              right: -_ringGap,
              bottom: -_ringGap,
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _Ring(
                    turn: _turn,
                    closed: closed,
                    waiting: colors.textMuted,
                    done: colors.news,
                  ),
                ),
              ),
            ),
        ],
      );
      final words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.title,
            maxLines: isBelow ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: theme.text(
              AppTextSizes.body,
              weight: FontWeight.w600,
              color: Color.lerp(colors.textMuted, colors.text, closed),
            ),
          ),
          said,
          if (address != null)
            Text(
              address,
              style: theme.text(
                AppTextSizes.caption,
                weight: FontWeight.w600,
                color: colors.textMuted,
              ),
            ),
        ],
      );
      return Row(
        children: [
          picture,
          const SizedBox(width: 12),
          Expanded(child: words),
        ],
      );
    }

    final what = AnimatedBuilder(
      animation: _close,
      builder: (context, _) =>
          row(Curves.easeOutCubic.transform(_close.value.clamp(0, 1))),
    );
    final buttons = AbsorbPointer(
      absorbing: _settling != null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, answer) in answers.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            _Answer(answer, isOpen: !_isBusy),
          ],
        ],
      ),
    );
    final padding = EdgeInsets.symmetric(
      horizontal: 10,
      vertical: theme.space(9),
    );
    final pressable = widget.onPressed == null
        ? Padding(padding: padding, child: what)
        : AppPressable(
            onPressed: widget.onPressed,
            radius: AppRadii.l,
            ringGap: -3,
            shrinks: false,
            builder: (context, state) => AnimatedContainer(
              duration: theme.duration(AppDurations.fast),
              padding: padding,
              decoration: BoxDecoration(
                color: state.hovered || state.pressed
                    ? colors.hover
                    : const Color(0x00000000),
                borderRadius: theme.radius(AppRadii.l),
              ),
              child: what,
            ),
          );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: isBelow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                pressable,
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: 22 + widget.avatarSize,
                    bottom: 6,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: buttons,
                  ),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: pressable),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: buttons,
                ),
              ],
            ),
    );
  }

  static const _ringGap = 5.0;
}

/// Round, and at full strength beside the quiet words.
class _Answer extends StatelessWidget {
  const _Answer(this.answer, {required this.isOpen});

  final AppRequestAnswer answer;

  /// Nothing else was answered.
  final bool isOpen;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final size = isTouchPlatform
        ? AppControlSizes.touch
        : AppControlSizes.compact;
    final (ground, ink) = answer.isYes
        ? (colors.news, colors.onNews)
        : (colors.fill, colors.text);
    return AppTooltip(
      text: answer.label,
      child: AppPressable(
        label: answer.label,
        // The one that works keeps the keyboard.
        onPressed: answer.isBusy
            ? () {}
            : isOpen
            ? answer.onPressed
            : null,
        builder: (context, state) => Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: state.hovered
                ? Color.alphaBlend(colors.hover, ground)
                : ground,
            shape: BoxShape.circle,
          ),
          child: answer.isBusy
              ? AppSpinner(size: AppTextSizes.title, color: ink)
              : AppIcon(answer.icon, size: AppTextSizes.heading, color: ink),
        ),
      ),
    );
  }
}

/// Broken as long as nothing connects the two, closed once it does.
class _Ring extends CustomPainter {
  _Ring({
    required this.turn,
    required this.closed,
    required this.waiting,
    required this.done,
  }) : super(repaint: turn);

  final Animation<double> turn;
  final double closed;
  final Color waiting;
  final Color done;

  static const _width = 2.0;
  static const _strength = 0.75;
  static const _way = 200 / 360;
  static const _settles = Cubic(0.3, 0.7, 0.2, 1);

  /// A dash and the gap after it, as long as they are on the smallest picture.
  static const _piece = 11.4;
  static const _dash = 0.54;

  @override
  void paint(Canvas canvas, Size size) {
    final area = (Offset.zero & size).deflate(_width);
    final radius = area.shortestSide / 2;
    final count = math.max(8, (2 * math.pi * radius / _piece).round());
    final piece = 2 * math.pi / count;
    // It fades in during the first part of its way.
    final seen = turn.value < 0.3 ? turn.value / 0.3 : 1.0;
    final color = Color.lerp(waiting, done, closed)!;
    final paint = Paint()
      ..color = color.withValues(
        alpha: color.a * seen * (_strength + (1 - _strength) * closed),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = _width;
    if (closed == 1) {
      canvas.drawCircle(area.center, radius, paint);
      return;
    }
    paint.strokeCap = StrokeCap.round;
    final begin =
        -math.pi / 2 -
        (1 - _settles.transform(turn.value)) * _way * 2 * math.pi;
    final sweep = piece * (_dash + (1 - _dash) * closed);
    for (var i = 0; i < count; i++) {
      canvas.drawArc(area, begin + i * piece, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(_Ring old) =>
      closed != old.closed || waiting != old.waiting || done != old.done;
}
