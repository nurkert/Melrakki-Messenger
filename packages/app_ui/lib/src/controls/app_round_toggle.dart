// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';
import 'app_tooltip.dart';

/// Floats at the end of the title of a conversation: a sign that is on or off.
/// On, it lies on a disc.
class AppRoundToggle extends StatelessWidget {
  const AppRoundToggle({
    super.key,
    required this.icon,
    required this.isOn,
    required this.label,
    required this.hint,
    this.shortcut = const [],
    required this.onChanged,
  });

  final AppIconData icon;
  final bool isOn;

  /// What it is about, the same on and off: a screen reader says the state.
  final String label;

  /// What a press does now, for a pointer that rests on it.
  final String hint;
  final List<String> shortcut;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final size = AppFloat.heightOf(context);
    return AppGlass(
      isOnEdge: true,
      child: AppTooltip(
        text: hint,
        shortcut: shortcut,
        child: MergeSemantics(
          child: Semantics(
            toggled: isOn,
            child: AppPressable(
              label: label,
              onPressed: () => onChanged(!isOn),
              builder: (context, state) => SizedBox.square(
                dimension: size,
                child: Center(
                  child: AnimatedContainer(
                    duration: theme.duration(AppDurations.fast),
                    width: size - 8,
                    height: size - 8,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isOn
                          ? colors.text
                          : state.hovered || state.pressed
                          ? colors.hover
                          : colors.text.withValues(alpha: 0),
                    ),
                    child: AppIcon(
                      icon,
                      // It grows with its circle.
                      size: AppTextSizes.heading * size / AppControlSizes.touch,
                      color: isOn ? colors.window : colors.text,
                    ),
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
