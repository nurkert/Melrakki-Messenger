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
///
/// The picture is as high as the pill and is its round end, so it is as large as
/// the circle beside it. It is always a whole circle.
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

  /// The picture, as large as it is told. A mark on it stays within its height,
  /// see [AppAvatar.isEnd].
  final Widget Function(double size) avatar;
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

  /// Between the picture and the words, as a part of its size: a mark on it
  /// reaches in there. After the words the round end needs more.
  static const _gap = 0.25, _end = 20.0;

  /// The words need so many times their own size, and a warning more. In very
  /// large text on a small screen the picture gives way before they do.
  static const _least = 3.7, _leastWarning = 6.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final height = AppFloat.heightOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, box) => _build(
        theme,
        height,
        sign: scaler.scale(AppTextSizes.small),
        hasPicture:
            box.maxWidth - height * (1 + _gap) - _end >=
            (warns ? _leastWarning : _least) * scaler.scale(AppTextSizes.title),
      ),
    );
  }

  Widget _build(
    AppThemeData theme,
    double height, {
    required double sign,
    required bool hasPicture,
  }) {
    final color = warns ? theme.colors.warning : theme.colors.textMuted;
    final pill = AppGlass(
      isOnEdge: true,
      padding: EdgeInsetsDirectional.only(
        start: hasPicture ? 0 : _end,
        end: _end,
      ),
      child: Semantics(
        container: true,
        header: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The height never comes from what the pill says at the moment.
            SizedBox(height: height),
            if (hasPicture) ...[
              ExcludeSemantics(child: avatar(height)),
              SizedBox(width: height * _gap),
            ],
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
                            size: sign,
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
