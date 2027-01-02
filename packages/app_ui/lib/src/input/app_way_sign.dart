// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../lanes/lane_colors.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';

/// Before the words of a field: the sign of the service on which they go out. A
/// press offers the others, so the field never says one thing and does another.
class AppWaySign extends StatelessWidget {
  const AppWaySign({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.onPressed,
    this.onMenu,
    this.onRest,
  });

  final AppIconData icon;

  /// Of the service. Its name stands beside it, in the empty field.
  final Color color;

  /// Where the text goes, in words.
  final String label;

  /// With its place on the screen, for the others to choose from.
  final ValueChanged<Rect> onPressed;

  /// What else can be done with this service: the other button of a mouse, or a
  /// finger that rests.
  final ValueChanged<Rect>? onMenu;

  /// Whether a pointer is on it.
  final ValueChanged<bool>? onRest;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    void at(ValueChanged<Rect>? open) {
      final box = context.findRenderObject()! as RenderBox;
      open?.call(box.localToGlobal(Offset.zero) & box.size);
    }

    return MouseRegion(
      onEnter: onRest == null ? null : (_) => onRest!(true),
      onExit: onRest == null ? null : (_) => onRest!(false),
      child: GestureDetector(
        excludeFromSemantics: true,
        onSecondaryTapUp: onMenu == null ? null : (_) => at(onMenu),
        onLongPress: onMenu == null
            ? null
            : () {
                AppHaptics.of(context).mark();
                at(onMenu);
              },
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.mouse,
        },
        child: AppPressable(
          label: label,
          onPressed: () => at(onPressed),
          radius: AppRadii.full,
          ringGap: -2,
          builder: (context, state) => SizedBox(
            width: AppControlSizes.touch.toDouble(),
            height: AppControlSizes.touch.toDouble(),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: theme.duration(AppDurations.fast),
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: AppIcon(icon, size: 14, color: theme.onLane(color)),
                ),
                const SizedBox(width: 2),
                AppIcon(
                  AppIcons.chevronDown,
                  size: AppTextSizes.caption,
                  color: state.hovered
                      ? theme.colors.text
                      : theme.colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
