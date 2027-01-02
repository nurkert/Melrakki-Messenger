// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' show clampDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../people/app_unread_mark.dart';
import '../reactions/app_reactions.dart' show popSpring;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe.dart' show swipeSpring;
import 'lane_colors.dart';

/// One switch of an [AppWayFold]: a service, or the lines of all.
@immutable
final class AppWaySwitch {
  const AppWaySwitch({
    required this.icon,
    required this.name,
    this.detail,
    this.color,
    required this.isOn,
    this.count = 0,
    required this.label,
    required this.onPressed,
    this.onOnly,
    this.onlyLabel = '',
  }) : assert(onOnly == null || onlyLabel != '', 'it has to be said');

  final AppIconData icon;
  final String name;

  /// What tells it from another one of the same service.
  final String? detail;

  /// Of the service. Null has the colour of the words.
  final Color? color;
  final bool isOn;

  /// What is new there while it is off.
  final int count;

  /// All of it in words, with whether it is on.
  final String label;
  final VoidCallback onPressed;

  /// Only this one is on, or all again: a finger that rests, the other button of
  /// a mouse, the menu key, and an action of a screen reader, which calls it
  /// [onlyLabel].
  final VoidCallback? onOnly;
  final String onlyLabel;
}

/// The round button at the end of a title, out of which an [AppWayFold]
/// unfolds.
class AppWayFoldButton extends StatelessWidget {
  const AppWayFoldButton({
    super.key,
    required this.isOpen,
    required this.label,
    required this.hint,
    this.shortcut = const [],
    this.isPartial = false,
    this.hasNews = false,
    required this.onPressed,
    required this.onHold,
    required this.holdLabel,
  });

  final bool isOpen;

  /// With what is not shown, if [isPartial].
  final String label;

  /// For a pointer that rests on it.
  final String hint;
  final List<String> shortcut;

  /// Something is off. A point says it, green if there is something new in it.
  final bool isPartial, hasNews;
  final VoidCallback onPressed;

  /// Does the most frequent thing behind it at once, for those who know it.
  final VoidCallback onHold;
  final String holdLabel;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final size = AppFloat.heightOf(context);
    void hold() {
      AppHaptics.of(context).mark();
      onHold();
    }

    return AppGlass(
      isOnEdge: true,
      child: AppTooltip(
        text: hint,
        shortcut: shortcut,
        child: GestureDetector(
          excludeFromSemantics: true,
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.mouse,
          },
          onLongPress: hold,
          onSecondaryTap: hold,
          child: MergeSemantics(
            child: Semantics(
              expanded: isOpen,
              child: AppPressable(
                label: label,
                onPressed: onPressed,
                spokenActions: {holdLabel: onHold},
                builder: (context, state) => Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: state.hovered || state.pressed ? colors.hover : null,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedSwitcher(
                        duration: theme.duration(AppDurations.fast),
                        child: AppIcon(
                          isOpen ? AppIcons.close : AppIcons.graph,
                          key: ValueKey(isOpen),
                          inCircle: true,
                          // It grows with its circle.
                          size:
                              AppTextSizes.heading *
                              size /
                              AppControlSizes.touch,
                          color: colors.text,
                        ),
                      ),
                      if (isPartial && !isOpen)
                        PositionedDirectional(
                          end: size * 0.14,
                          top: size * 0.14,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: hasNews ? colors.news : colors.text,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Switches that come out of an [AppWayFoldButton], one below the other, each
/// with its sign in the line of that button. What they change is seen behind
/// them at once, so nothing covers it and they stay after a press.
///
/// Fills the room that they may take, with the button above its upper end. A
/// press beside them closes them, and what lies there can still be scrolled.
class AppWayFold extends StatefulWidget {
  const AppWayFold({
    super.key,
    required this.isOpen,
    required this.label,
    required this.switches,
    this.hint,
    required this.onClose,
    this.onLeft,
  });

  final bool isOpen;

  /// What a screen reader calls all of them.
  final String label;
  final List<AppWaySwitch> switches;

  /// What else a press can do, in quiet words below them.
  final String? hint;
  final VoidCallback onClose;

  /// They had the keyboard and are closed: somebody else takes it. Whoever had
  /// it before may be gone.
  final VoidCallback? onLeft;

  @override
  State<AppWayFold> createState() => _AppWayFoldState();
}

class _AppWayFoldState extends State<AppWayFold>
    with SingleTickerProviderStateMixin {
  late final _share = AnimationController.unbounded(
    vsync: this,
    value: widget.isOpen ? 1 : 0,
  )..addStatusListener((_) => setState(() {}));
  final _scope = FocusScopeNode(debugLabel: 'ways');

  final _first = FocusNode(debugLabel: 'first way');

  @override
  void didUpdateWidget(AppWayFold old) {
    super.didUpdateWidget(old);
    if (old.isOpen == widget.isOpen) return;
    final isStill = AppTheme.of(context).reduceMotion;
    if (isStill) {
      _share.value = widget.isOpen ? 1 : 0;
    } else {
      _share.animateWith(
        widget.isOpen
            ? popSpring(from: _share.value)
            : swipeSpring(from: _share.value, to: 0, velocity: 0, extent: 200),
      );
    }
    // A finger needs no focus, and would lose its keyboard.
    if (isTouchPlatform &&
        FocusManager.instance.highlightMode == FocusHighlightMode.touch) {
      return;
    }
    if (widget.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isOpen) _first.requestFocus();
      });
    } else if (_scope.hasFocus) {
      widget.onLeft?.call();
    }
  }

  @override
  void dispose() {
    _share.dispose();
    _first.dispose();
    _scope.dispose();
    super.dispose();
  }

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    if (!widget.isOpen && !_share.isAnimating && _share.value <= 0.01) {
      return const SizedBox();
    }
    final size = AppFloat.heightOf(context);
    final parts = [
      for (final (i, one) in widget.switches.indexed)
        _Switch(one, size: size, focusNode: i == 0 ? _first : null),
      if (widget.hint case final hint?) ExcludeSemantics(child: _Hint(hint)),
    ];
    return Stack(
      children: [
        if (widget.isOpen)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              onTap: widget.onClose,
            ),
          ),
        Align(
          alignment: AlignmentDirectional.topEnd,
          child: IgnorePointer(
            ignoring: !widget.isOpen,
            child: ExcludeSemantics(
              excluding: !widget.isOpen,
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                label: widget.label,
                child: FocusScope(
                  node: _scope,
                  onKeyEvent: (_, event) {
                    if (event.logicalKey != LogicalKeyboardKey.escape) {
                      return KeyEventResult.ignored;
                    }
                    if (event is KeyDownEvent) widget.onClose();
                    return KeyEventResult.handled;
                  },
                  canRequestFocus: widget.isOpen,
                  child: SingleChildScrollView(
                    // On their way they come from above.
                    clipBehavior: _share.isAnimating
                        ? Clip.none
                        : Clip.hardEdge,
                    // Room for the shadows.
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      24,
                      _gap,
                      14,
                      24,
                    ),
                    child: AnimatedBuilder(
                      animation: _share,
                      builder: (context, _) => Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final (i, part) in parts.indexed)
                            Padding(
                              padding: EdgeInsets.only(top: i == 0 ? 0 : _gap),
                              child: _coming(
                                i,
                                parts.length,
                                size + _gap,
                                part,
                                isRtl:
                                    Directionality.of(context) ==
                                    TextDirection.rtl,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Each begins below the button and a little later than the one above it.
  Widget _coming(
    int i,
    int count,
    double step,
    Widget part, {
    required bool isRtl,
  }) {
    final late = 0.06 * i;
    final share = (_share.value * (1 + 0.06 * count) - late).clamp(0.0, 1.06);
    final now = _share.isAnimating
        ? (_share.value >= 1 ? _share.value : math.min(share, 1.0))
        : 1.0;
    return Opacity(
      opacity: clampDouble(now * 2, 0, 1),
      child: Transform.translate(
        offset: Offset(0, -(i + 1) * step * (1 - now)),
        child: Transform.scale(
          scale: 0.6 + 0.4 * now,
          alignment: isRtl ? Alignment.topLeft : Alignment.topRight,
          child: part,
        ),
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch(this.one, {required this.size, this.focusNode});

  final AppWaySwitch one;

  /// As high as the button.
  final double size;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = one.color ?? colors.text;
    final ink = one.color == null ? colors.window : theme.onLane(color);
    final isOn = one.isOn;
    final disc = size - 12;
    void only() {
      AppHaptics.of(context).mark();
      one.onOnly!();
    }

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: one.onOnly == null
          ? null
          : (_, event) {
              final isMenu =
                  event.logicalKey == LogicalKeyboardKey.contextMenu ||
                  event.logicalKey == LogicalKeyboardKey.f10 &&
                      HardwareKeyboard.instance.isShiftPressed;
              if (!isMenu) return KeyEventResult.ignored;
              if (event is KeyDownEvent) one.onOnly!();
              return KeyEventResult.handled;
            },
      child: GestureDetector(
        excludeFromSemantics: true,
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.mouse,
        },
        onLongPress: one.onOnly == null ? null : only,
        onSecondaryTap: one.onOnly == null ? null : only,
        child: AppGlass(
          isSolid: true,
          radius: size / 2,
          child: MergeSemantics(
            child: Semantics(
              toggled: isOn,
              child: AppPressable(
                label: one.label,
                focusNode: focusNode,
                onPressed: one.onPressed,
                spokenActions: {
                  if (one.onOnly case final onOnly?) one.onlyLabel: onOnly,
                },
                builder: (context, state) => Container(
                  constraints: BoxConstraints(minHeight: size),
                  padding: const EdgeInsetsDirectional.only(start: 16, end: 6),
                  decoration: BoxDecoration(
                    color: state.hovered || state.pressed ? colors.hover : null,
                    borderRadius: BorderRadius.circular(size / 2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Not by its colour alone.
                      if (!isOn) ...[
                        AppIcon(
                          AppIcons.eyeOff,
                          size: AppTextSizes.title,
                          color: colors.textMuted,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                one.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.text(
                                  AppTextSizes.body,
                                  weight: FontWeight.w600,
                                  color: isOn ? colors.text : colors.textMuted,
                                ),
                              ),
                              if (one.detail case final detail?)
                                Text(
                                  detail,
                                  maxLines: 2,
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
                      if (one.count > 0) ...[
                        const SizedBox(width: 8),
                        AppUnreadMark(one.count, muted: false),
                      ],
                      const SizedBox(width: 12),
                      AnimatedContainer(
                        duration: theme.duration(AppDurations.fast),
                        width: disc,
                        height: disc,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isOn ? color : color.withValues(alpha: 0),
                          border: Border.all(
                            color: isOn ? color : colors.textMuted,
                            width: 1.5,
                          ),
                        ),
                        child: AppIcon(
                          one.icon,
                          size: disc * 0.56,
                          color: isOn ? ink : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return AppGlass(
      isSolid: true,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Text(
        text,
        style: theme.text(AppTextSizes.caption, color: theme.colors.textMuted),
      ),
    );
  }
}
