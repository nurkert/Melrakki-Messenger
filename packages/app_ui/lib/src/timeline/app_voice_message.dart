// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_slider.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_overlap.dart';
import '../media/app_picture.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_bubble_corner.dart';

/// How loud something is over its time, as a row of bars.
class AppWaveform extends StatelessWidget {
  const AppWaveform({
    super.key,
    required this.levels,
    required this.color,
    this.value = 1,
    this.isLive = false,
    this.height = 28,
  });

  /// From 0 to 1. As many as there are; the bars are as many as fit.
  final List<double> levels;
  final Color color;

  /// Up to here, from 0 to 1, it was heard already.
  final double value;

  /// It grows at its end: each level is one bar, and only the last ones are
  /// seen.
  final bool isLive;
  final double height;

  /// How strong the bars are that were not heard yet. On every bubble they
  /// stand out with at least 3:1: new messages are not to look switched off.
  static const quiet = 0.5;

  /// Nobody knows how loud it is, or it is the same everywhere. A row of equal
  /// points would look broken.
  bool get isUnknown =>
      !isLive && (levels.isEmpty || levels.every((l) => l == levels.first));

  @override
  Widget build(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: isUnknown
            ? _CalmLine(color: color, value: value, isRtl: isRtl)
            : _Bars(
                levels: levels,
                count: levels.length,
                color: color,
                value: value,
                isLive: isLive,
                isRtl: isRtl,
              ),
      ),
    );
  }
}

/// A slim line with the place on it, where no waveform is known.
class _CalmLine extends CustomPainter {
  const _CalmLine({
    required this.color,
    required this.value,
    required this.isRtl,
  });

  static const _width = 3.0, _knob = 5.0;

  final Color color;
  final double value;
  final bool isRtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 * _knob) return;
    // Its ends stand where the first and the last bar would.
    const end = _width / 2;
    final y = size.height / 2;
    double x(double share) =>
        end + (size.width - 2 * end) * (isRtl ? 1 - share : share);
    final share = value.clamp(0.0, 1.0);
    final at = x(share).clamp(_knob, size.width - _knob);
    final line = Paint()
      ..strokeWidth = _width
      ..strokeCap = StrokeCap.round;
    // Two parts that never lie on each other, or their colours would add up.
    canvas
      ..drawLine(
        Offset(at, y),
        Offset(x(1), y),
        line..color = color.withValues(alpha: AppWaveform.quiet),
      )
      ..drawLine(Offset(x(0), y), Offset(at, y), line..color = color)
      ..drawCircle(Offset(at, y), _knob, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CalmLine old) =>
      color != old.color || value != old.value || isRtl != old.isRtl;
}

class _Bars extends CustomPainter {
  const _Bars({
    required this.levels,
    required this.count,
    required this.color,
    required this.value,
    required this.isLive,
    required this.isRtl,
  });

  static const _width = 3.0;
  static const _least = 5.0;

  final List<double> levels;

  /// A list that grows stays the same one.
  final int count;
  final Color color;
  final double value;
  final bool isLive;
  final bool isRtl;

  /// The loudest of the levels that share a bar: a mean would make every long
  /// message look the same.
  double _level(int i, int bars) {
    if (isLive) {
      final at = count - bars + i;
      return at < 0 ? 0 : levels[at];
    }
    if (count == 0) return 0;
    if (count <= bars) return levels[i * count ~/ bars];
    var highest = 0.0;
    final end = math.max((i + 1) * count ~/ bars, i * count ~/ bars + 1);
    for (var at = i * count ~/ bars; at < end; at++) {
      highest = math.max(highest, levels[at]);
    }
    return highest;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bars = ((size.width + _least - _width) / _least).floor();
    if (bars <= 0) return;
    // From one end of the place to the other, whatever its width is.
    final step = isLive || bars == 1
        ? _least
        : (size.width - _width) / (bars - 1);
    final heard = value * size.width;
    final quiet = color.withValues(alpha: AppWaveform.quiet);
    for (var i = 0; i < bars; i++) {
      final isEmpty = isLive && i < bars - count;
      final height = isEmpty
          ? _width
          : _width + (size.height - _width) * _level(i, bars).clamp(0.0, 1.0);
      final left = i * step;
      final x = isRtl ? size.width - left - _width : left;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, (size.height - height) / 2, _width, height),
          const Radius.circular(_width / 2),
        ),
        Paint()
          ..color = isEmpty
              ? quiet
              // The bar at the edge fills slowly, so that nothing jumps.
              : Color.lerp(
                  quiet,
                  color,
                  ((heard - left) / step).clamp(0.0, 1.0),
                )!,
      );
    }
  }

  @override
  bool shouldRepaint(_Bars old) =>
      levels != old.levels ||
      count != old.count ||
      color != old.color ||
      value != old.value;
}

/// The round button that plays and pauses. While something is loaded a ring
/// says how far it is, and a press stops that.
class AppPlayButton extends StatelessWidget {
  const AppPlayButton({
    super.key,
    required this.isPlaying,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.progress,
    this.color,
    this.ground,
  });

  final bool isPlaying;

  /// What a press does.
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  /// From 0 to 1. Null if nobody knows.
  final double? progress;
  final Color? color;
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = this.color ?? theme.colors.text;
    const size = AppControlSizes.touch;
    return AppPressable(
      onPressed: onPressed,
      label: label,
      builder: (context, state) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            state.hovered ? theme.colors.hover : const Color(0x00000000),
            ground ?? theme.colors.quoteTheirs,
          ),
          shape: BoxShape.circle,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (isLoading)
              AppProgressRing(value: progress, size: size - 6, color: color),
            AnimatedSwitcher(
              duration: theme.duration(AppDurations.fast),
              child: AppIcon(
                inCircle: true,
                isLoading
                    ? AppIcons.close
                    : isPlaying
                    ? AppIcons.pause
                    : AppIcons.play,
                key: ValueKey((isPlaying, isLoading)),
                size: isLoading ? AppTextSizes.title : AppTextSizes.large,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How fast something plays. A press takes the next speed.
class AppSpeedButton extends StatelessWidget {
  const AppSpeedButton({
    super.key,
    required this.text,
    required this.label,
    required this.onPressed,
    this.color,
    this.ground,
    this.isQuiet = false,
    this.touch = false,
  });

  /// The same for every speed.
  static const width = 42.0;

  /// Such as "1.5x".
  final String text;
  final String label;
  final VoidCallback onPressed;
  final Color? color;
  final Color? ground;

  /// Nothing plays at this speed yet.
  final bool isQuiet;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return AppPressable(
      onPressed: onPressed,
      label: label,
      minSize: touch ? AppControlSizes.touch : 0,
      builder: (context, state) => Container(
        // The same for every speed and in every font.
        width: MediaQuery.textScalerOf(context).scale(width),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            state.hovered ? theme.colors.hover : const Color(0x00000000),
            ground ?? theme.colors.quoteTheirs,
          ),
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            // "1.5×" in every direction of writing.
            textDirection: TextDirection.ltr,
            style: theme.text(
              AppTextSizes.caption,
              weight: isQuiet ? FontWeight.w600 : FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

/// A text that counts, with digits of one width, so that nothing beside it
/// moves.
TextStyle countingStyle(TextStyle style) =>
    style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

/// A voice message in its bubble: a button, its waveform to move through it and
/// the speed on one line through their middles, and below the waveform how long
/// it is. The time of the message stands at the end of that line, see
/// [AppCornerLine]. Nothing moves when it is played.
class AppVoiceMessage extends StatelessWidget {
  const AppVoiceMessage({
    super.key,
    required this.levels,
    required this.value,
    required this.time,
    this.longestTime,
    required this.isPlaying,
    required this.playLabel,
    required this.onPlay,
    required this.texts,
    required this.onSeek,
    this.onStep,
    this.isLoading = false,
    this.progress,
    this.isUnheard = false,
    this.speed,
    this.isActive = false,
    this.warning,
    this.onAccent = false,
    this.touch = false,
    this.end,
    this.below,
  });

  /// See [AppWaveform]. Only its look: how long it is says [time].
  final List<double> levels;

  /// Up to where it was heard, from 0 to 1.
  final double value;
  final String time;

  /// What [time] can become. It has the room for that from the beginning, so the
  /// time of the message never goes to another line.
  final String? longestTime;
  final bool isPlaying;
  final String playLabel;
  final VoidCallback? onPlay;
  final AppPlaceTexts texts;
  final ValueChanged<double>? onSeek;
  final ValueChanged<int>? onStep;
  final bool isLoading;
  final double? progress;

  /// A quiet point beside the time. The label of the message says it in words.
  final bool isUnheard;

  /// Quiet until it is [isActive]. Null where it cannot be played.
  final ({String text, String label, VoidCallback onPressed})? speed;

  /// Whether it is the one that plays or is paused.
  final bool isActive;

  /// What is wrong with it, below everything.
  final String? warning;

  /// Whether it lies on an own bubble.
  final bool onAccent;
  final bool touch;

  /// A control at its end, such as sending it again. It has the place of
  /// [speed].
  final Widget? end;

  /// Below it in the same bubble, such as its words.
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? theme.ownText : colors.text;
    final muted = onAccent ? theme.ownMuted : colors.textMuted;
    final ground = onAccent ? theme.ownQuote : colors.quoteTheirs;
    const button = AppControlSizes.touch, gap = 11.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            AppPlayButton(
              isPlaying: isPlaying,
              isLoading: isLoading,
              progress: progress,
              label: playLabel,
              onPressed: onPlay,
              color: color,
              ground: ground,
            ),
            const SizedBox(width: gap),
            Expanded(
              child: AppScrub(
                value: value,
                texts: texts,
                onChanged: onSeek,
                onStep: onStep,
                builder: (context, value, {required isHeld}) => Padding(
                  // Fingers reach it a little above and below.
                  padding: EdgeInsets.symmetric(vertical: touch ? 9 : 5),
                  child: AppWaveform(
                    levels: levels,
                    color: color,
                    value: value,
                    height: 26,
                  ),
                ),
              ),
            ),
            const SizedBox(width: gap),
            // Always there, so that the waveform keeps its width.
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: math.max(
                  touch ? AppControlSizes.touch : AppControlSizes.regular,
                  MediaQuery.textScalerOf(context).scale(AppSpeedButton.width),
                ),
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: switch ((end, speed)) {
                  (final end?, _) => end,
                  (_, (:final text, :final label, :final onPressed)) =>
                    AppSpeedButton(
                      text: text,
                      label: label,
                      onPressed: onPressed,
                      color: isActive ? color : muted,
                      ground: ground,
                      isQuiet: !isActive,
                      touch: touch,
                    ),
                  _ => const SizedBox(),
                },
              ),
            ),
          ],
        ),
        AppOverlap(
          // Into the room that the button has below its middle.
          above: 5,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: button + gap),
            child: AppCornerLine(
              child: ExcludeSemantics(
                child: Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [
                    if (longestTime case final longest?)
                      Visibility.maintain(
                        visible: false,
                        child: Padding(
                          // The dot behind it.
                          padding: const EdgeInsetsDirectional.only(end: 14),
                          child: Text(
                            longest,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: countingStyle(
                              theme.text(AppTextSizes.caption, color: muted),
                            ),
                          ),
                        ),
                      ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            time,
                            maxLines: 1,
                            // Beside lanes there can be a little too little room.
                            // The place of the dot is free then.
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: countingStyle(
                              theme.text(AppTextSizes.caption, color: muted),
                            ),
                          ),
                        ),
                        AnimatedOpacity(
                          opacity: isUnheard ? 1 : 0,
                          duration: theme.duration(AppDurations.base),
                          child: Container(
                            width: 7,
                            height: 7,
                            margin: const EdgeInsetsDirectional.only(start: 7),
                            decoration: BoxDecoration(
                              color: colors.news,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (warning case final warning?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: AppWarningLine(warning, onAccent: onAccent),
          ),
        ?below,
      ],
    );
  }
}

/// What is wrong with a file, on a line in its bubble.
class AppWarningLine extends StatelessWidget {
  const AppWarningLine(this.text, {super.key, this.onAccent = false});

  final String text;
  final bool onAccent;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // On the dark bubble the warning colour is hard to read; the symbol and the
    // words say it.
    final color = onAccent ? theme.ownText : theme.colors.warning;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppIcon(
            AppIcons.warning,
            size: AppTextSizes.body,
            color: color,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            text,
            style: theme.text(
              AppTextSizes.small,
              weight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}
