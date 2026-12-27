// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// What is new in a conversation: how many messages, or a point if it was set
/// to unread by hand. Decoration for screen readers, which hear it in words.
class AppUnreadMark extends StatelessWidget {
  /// A [count] of 0 is the point.
  const AppUnreadMark(this.count, {super.key, required this.muted});

  final int count;

  /// Without the signal colour.
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    if (count == 0) {
      return Container(
        width: 10,
        height: 10,
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: muted ? colors.textMuted : colors.unreadDot,
          shape: BoxShape.circle,
        ),
      );
    }
    return Container(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: muted ? colors.fill : colors.badge,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Text(
        count > 999 ? '999+' : '$count',
        textAlign: TextAlign.center,
        style: theme.text(
          AppTextSizes.caption,
          weight: FontWeight.w600,
          color: muted ? colors.text : colors.onColor,
        ),
      ),
    );
  }
}
