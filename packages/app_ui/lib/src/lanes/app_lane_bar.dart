// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_lane_lines.dart';
import 'lane_colors.dart';

/// Says that not all lanes are shown, and leads back to all of them, or that one
/// of them is not here yet. It stands at the title of the conversation.
class AppLaneBar extends StatelessWidget {
  const AppLaneBar({
    super.key,
    required this.symbol,
    required this.color,
    required this.title,
    this.detail,
    this.news,
    required this.actionLabel,
    this.actionIcon,
    this.shortcut = const [],
    this.isWide = false,
    required this.onAction,
  });

  /// The sign of the only lane that is shown, or of hiding.
  final AppLaneSymbol symbol;
  final Color color;
  final String title;

  /// What is hidden, and what is new in there.
  final String? detail;

  /// Only the part of [detail] that is new. Large text on a narrow screen has no
  /// room for more: there the whole [title] is said, on two lines if needed.
  final String? news;
  final String actionLabel;

  /// In place of the words where there is no room for them. Null is a cross.
  final AppIconData? actionIcon;
  final List<String> shortcut;
  final VoidCallback onAction;

  /// Takes all of the width, where it has a line of its own.
  final bool isWide;

  /// Narrower than this the action is only a symbol.
  static const _forWords = 300.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final scale =
        MediaQuery.textScalerOf(context).scale(AppTextSizes.small) /
        AppTextSizes.small;
    final size = 24 * scale.clamp(1.0, 1.4);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: AppGlass(
        isOnEdge: true,
        radius: AppRadii.xxl,
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
        child: LayoutBuilder(
          builder: (context, box) {
            final isTight = box.maxWidth < _forWords * scale;
            final isLarge = isTight && scale > 1.5;
            return Row(
              mainAxisSize: isWide ? MainAxisSize.max : MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: size,
                    height: size,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                    child: _sign(theme, size),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  fit: isWide ? FlexFit.tight : FlexFit.loose,
                  child: MergeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: isLarge || isTight && detail == null
                              ? 2
                              : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                          ),
                        ),
                        if (isLarge ? news : detail case final detail?)
                          Text(
                            detail,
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
                const SizedBox(width: 8),
                if (isTight)
                  AppIconButton(
                    icon: AppIcon(actionIcon ?? AppIcons.close),
                    label: actionLabel,
                    shortcut: shortcut,
                    touch: isTouchPlatform,
                    onPressed: onAction,
                  )
                else
                  AppTooltip(
                    text: actionLabel,
                    shortcut: shortcut,
                    child: AppPressable(
                      onPressed: onAction,
                      minSize: AppControlSizes.touch,
                      builder: (context, state) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: state.hovered
                              ? Color.alphaBlend(colors.hover, colors.fill)
                              : colors.fill,
                          borderRadius: theme.radius(AppRadii.full),
                        ),
                        child: Text(
                          actionLabel,
                          maxLines: 1,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _sign(AppThemeData theme, double size) {
    final ink = theme.onLane(color);
    return switch (symbol) {
      AppLaneSymbol(:final letter?) => Text(
        letter,
        textScaler: TextScaler.noScaling,
        style: theme
            .text(AppTextSizes.small, weight: FontWeight.w700, color: ink)
            .copyWith(fontSize: size * 0.56, height: 1),
      ),
      AppLaneSymbol(:final AppIconData icon) => AppIcon(
        icon,
        size: size * 0.66,
        color: ink,
      ),
    };
  }
}
