// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Where another way to the same person goes on in their conversation, if its
/// lane shares its place with others.
class AppWayLabel extends StatelessWidget {
  const AppWayLabel({super.key, required this.icon, required this.name});

  final AppIconData icon;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, theme.space(14), 14, 0),
      child: Semantics(
        header: true,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(
              icon,
              size: MediaQuery.textScalerOf(context).scale(AppTextSizes.small),
              color: colors.textMuted,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.text(
                  AppTextSizes.caption,
                  weight: FontWeight.w600,
                  color: colors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
