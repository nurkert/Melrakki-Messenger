// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_overlap.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_avatar.dart';

/// Who has read up to a message: small pictures below it.
class AppReaders extends StatelessWidget {
  const AppReaders({
    super.key,
    required this.people,
    this.avatarOf,
    required this.label,
    required this.names,
    required this.onPressed,
    this.isBefore = false,
  });

  final List<({String id, String name})> people;

  /// Draws one of [people] at its place in the list, so large. Without it
  /// their letters are shown.
  final Widget Function(int index, double size)? avatarOf;

  /// Read aloud.
  final String label;

  /// While the pointer rests on them.
  final String names;

  /// Shows who and when.
  final VoidCallback onPressed;

  /// Whether they stand before the message in the direction of reading, as
  /// beside an own one.
  final bool isBefore;

  static const _size = 16.0;
  static const _step = 11.0;
  static const _most = 4;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // Beside a wide bubble there may be room for one only. All are named.
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < _size) return const SizedBox();
        final shown = _build(
          theme,
          math.min(_most, 1 + (box.maxWidth - _size) ~/ _step),
          isTight: box.maxWidth < AppControlSizes.touch,
        );
        // A finger needs more than what is left there. The rest lies on the
        // bubble, and the pictures stay at the outer end.
        const touch = AppControlSizes.touch;
        if (!isTouchPlatform || box.maxWidth >= touch) return shown;
        final isLeft =
            isBefore == (Directionality.of(context) == TextDirection.ltr);
        return AppOverlap(
          left: isLeft ? 0 : touch - box.maxWidth,
          right: isLeft ? touch - box.maxWidth : 0,
          child: shown,
        );
      },
    );
  }

  Widget _build(AppThemeData theme, int most, {required bool isTight}) {
    final shown = people.take(most).toList();
    return AppTooltip(
      text: names,
      child: AppPressable(
        onPressed: onPressed,
        label: label,
        builder: (context, _) => Container(
          height: isTouchPlatform ? AppControlSizes.touch : null,
          constraints: BoxConstraints(
            minWidth: isTouchPlatform ? AppControlSizes.touch : 0,
          ),
          alignment: isTouchPlatform
              ? isBefore == isTight
                    ? AlignmentDirectional.bottomStart
                    : AlignmentDirectional.bottomEnd
              : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: _size + _step * (shown.length - 1),
                height: _size,
                child: Stack(
                  children: [
                    for (final (i, person) in shown.indexed)
                      PositionedDirectional(
                        start: i * _step,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: theme.colors.window,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child:
                              avatarOf?.call(i, _size) ??
                              AppAvatar(
                                id: person.id,
                                name: person.name,
                                size: _size,
                              ),
                        ),
                      ),
                  ],
                ),
              ),
              if (people.length > _most && most == _most) ...[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '+${people.length - _most}',
                    maxLines: 1,
                    style: theme.text(
                      AppTextSizes.caption,
                      color: theme.colors.textMuted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
