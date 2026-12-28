// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Names the open conversation. Floats above its messages, as high as what
/// stands beside it, see [AppFloat].
class AppTitlePill extends StatelessWidget {
  const AppTitlePill({
    super.key,
    required this.avatar,
    required this.title,
    this.subtitle,
    this.warns = false,
    this.warnIcon,
    this.onPressed,
    this.pressHint,
  });

  /// As large as [avatarSize].
  final Widget avatar;
  final String title;
  final String? subtitle;

  /// Whether [subtitle] is a warning.
  final bool warns;

  /// Stands before the warning. Without it that is the open lock, which is only
  /// for a chat without encryption.
  final AppIconData? warnIcon;

  /// Opens more about whom it names. Null makes it a plain title.
  final VoidCallback? onPressed;

  /// Read aloud: what a press does.
  final String? pressHint;

  static const avatarSize = 34.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = warns ? theme.colors.warning : theme.colors.textMuted;
    final pill = AppGlass(
      isOnEdge: true,
      padding: const EdgeInsetsDirectional.only(start: 5, end: 18),
      child: Semantics(
        container: true,
        header: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The height never comes from what the pill says at the moment.
            SizedBox(height: AppFloat.heightOf(context)),
            ExcludeSemantics(child: avatar),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme
                        .text(AppTextSizes.title, weight: FontWeight.w600)
                        .copyWith(height: AppFloat.lineHeight),
                  ),
                  if (subtitle != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (warns) ...[
                          AppIcon(
                            warnIcon ?? AppIcons.unlocked,
                            size: AppTextSizes.small,
                            color: color,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme
                                .text(AppTextSizes.small, color: color)
                                .copyWith(height: AppFloat.lineHeight),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (onPressed == null) return pill;
    return MergeSemantics(
      child: Semantics(
        hint: pressHint,
        child: AppPressable(onPressed: onPressed, builder: (_, _) => pill),
      ),
    );
  }
}
