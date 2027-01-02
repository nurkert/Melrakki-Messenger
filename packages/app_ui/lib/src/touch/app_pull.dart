// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_spinner.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_haptics.dart';

/// A finger that pulls a list down beyond its beginning looks for news. A ring
/// closes while it pulls; once it is closed the phone answers, and whoever lets
/// go then starts it.
///
/// The list has to give way at its beginning ([physics]) and to keep the room
/// that [builder] gets there.
class AppPull extends StatefulWidget {
  const AppPull({
    super.key,
    required this.onPull,
    required this.top,
    required this.releaseText,
    required this.lookingText,
    required this.doneText,
    required this.builder,
  });

  /// Ends when everything was looked at. Null where there is nothing to do.
  final Future<void> Function()? onPull;

  /// What floats above the list covers so much of it.
  final double top;

  /// While the ring is closed, while it looks, and after that.
  final String releaseText;
  final String lookingText;
  final String doneText;

  /// The list, with so much room before its first row.
  final Widget Function(BuildContext context, double room) builder;

  /// So far a finger pulls until the ring is closed.
  static const reach = 76.0;

  /// For the list.
  static const physics = AlwaysScrollableScrollPhysics(
    parent: BouncingScrollPhysics(),
  );

  @override
  State<AppPull> createState() => _AppPullState();
}

enum _Step { rests, pulls, looks, isDone }

class _AppPullState extends State<AppPull> {
  final _pulled = ValueNotifier<double>(0);
  var _step = _Step.rests;
  bool _isClosed = false;
  Timer? _end;

  /// The ring and its words.
  static const _room = 58.0;

  @override
  void dispose() {
    _end?.cancel();
    _pulled.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification note) {
    if (note.depth != 0 ||
        note.metrics.axis != Axis.vertical ||
        widget.onPull == null) {
      return false;
    }
    final ScrollMetrics(:minScrollExtent, :pixels) = note.metrics;
    final pulled = math.max(0.0, minScrollExtent - pixels);
    if (_step == _Step.looks || _step == _Step.isDone) return false;
    final isHeld = switch (note) {
      ScrollUpdateNotification(:final dragDetails) => dragDetails != null,
      _ => false,
    };
    if (isHeld) {
      _pulled.value = pulled;
      if (pulled > 0 && _step == _Step.rests) {
        setState(() => _step = _Step.pulls);
      }
      if (!_isClosed && pulled >= AppPull.reach) {
        AppHaptics.of(context).mark();
        setState(() => _isClosed = true);
      } else if (_isClosed && pulled < AppPull.reach * 0.75) {
        // The finger has thought better of it.
        setState(() => _isClosed = false);
      }
      return false;
    }
    if (_step != _Step.pulls) return false;
    // A list can also come to rest while it is laid out, such as when a row is
    // added above. Nothing may change then.
    SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks
        ? SchedulerBinding.instance.addPostFrameCallback((_) => _letGo(pulled))
        : _letGo(pulled);
    return false;
  }

  void _letGo(double pulled) {
    if (!mounted || _step != _Step.pulls) return;
    if (_isClosed) return unawaited(_look());
    _pulled.value = pulled;
    if (pulled == 0) setState(() => _step = _Step.rests);
  }

  Future<void> _look() async {
    setState(() {
      _step = _Step.looks;
      _isClosed = false;
    });
    await Future.wait([
      widget.onPull!().onError((_, _) {}),
      // Shorter it would only flicker.
      Future<void>.delayed(AppDurations.grow),
    ]);
    if (!mounted) return;
    setState(() => _step = _Step.isDone);
    _end = Timer(AppDurations.grow, () {
      _pulled.value = 0;
      setState(() => _step = _Step.rests);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final isBusy = _step == _Step.looks || _step == _Step.isDone;
    final words = switch (_step) {
      _Step.looks => widget.lookingText,
      _Step.isDone => widget.doneText,
      _ => _isClosed ? widget.releaseText : '',
    };
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          TweenAnimationBuilder(
            tween: Tween(end: isBusy ? _room : 0.0),
            duration: theme.duration(AppDurations.base),
            curve: Curves.easeOutCubic,
            builder: (context, room, _) => widget.builder(context, room),
          ),
          if (_step != _Step.rests)
            Positioned(
              top: widget.top,
              left: 0,
              right: 0,
              height: _room,
              child: IgnorePointer(
                child: Semantics(
                  liveRegion: true,
                  label: words,
                  excludeSemantics: true,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox.square(
                        dimension: 24,
                        child: switch (_step) {
                          _Step.looks => const Center(child: AppSpinner()),
                          _Step.isDone => AppIcon(
                            AppIcons.check,
                            size: AppTextSizes.heading,
                            color: colors.success,
                          ),
                          _ => CustomPaint(
                            painter: _Ring(
                              _pulled,
                              ground: colors.separator,
                              color: _isClosed ? colors.success : colors.text,
                            ),
                          ),
                        },
                      ),
                      const SizedBox(height: 4),
                      Text(
                        words,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.text(
                          AppTextSizes.caption,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Closes as far as the finger has pulled.
class _Ring extends CustomPainter {
  _Ring(this.pulled, {required this.ground, required this.color})
    : super(repaint: pulled);

  final ValueNotifier<double> pulled;
  final Color ground;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final share = (pulled.value / AppPull.reach).clamp(0.0, 1.0);
    final place = (Offset.zero & size).deflate(3);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      place,
      0,
      2 * math.pi,
      false,
      line..color = ground.withValues(alpha: ground.a * share),
    );
    if (share > 0) {
      canvas.drawArc(
        place,
        -math.pi / 2,
        2 * math.pi * share,
        false,
        line..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_Ring old) => old.ground != ground || old.color != color;
}
