// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// What is new in a conversation: how many messages, or a point in a disc of
/// the same size if it was set to unread by hand. Decoration for screen
/// readers, which hear it in words.
class AppUnreadMark extends StatelessWidget {
  /// A [count] of 0 is the point.
  const AppUnreadMark(this.count, {super.key, required this.muted});

  final int count;

  /// Without the green of what is new.
  final bool muted;

  /// How high it is. More than a line of text beside it at normal size.
  static double sizeOf(BuildContext context) => math.max(
    22,
    MediaQuery.textScalerOf(context).scale(AppTextSizes.small) + 7,
  );

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final ink = muted ? colors.text : colors.onNews;
    final size = sizeOf(context);
    return Container(
      constraints: BoxConstraints(minWidth: size, minHeight: size),
      padding: EdgeInsets.symmetric(horizontal: count > 9 ? 6 : 0),
      decoration: BoxDecoration(
        color: muted ? colors.fill : colors.news,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: count == 0
            ? Container(
                width: size * 0.36,
                height: size * 0.36,
                decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
              )
            : Text(
                count > 999 ? '999+' : '$count',
                textAlign: TextAlign.center,
                style: theme
                    .text(
                      AppTextSizes.small,
                      weight: FontWeight.w700,
                      color: ink,
                    )
                    .copyWith(height: 1.1),
              ),
      ),
    );
  }
}
