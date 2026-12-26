// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_unread_mark.dart';

/// One conversation that stays at the top of the list: its picture and its
/// name. Stands in an `AppPinnedGrid`, which moves it and opens its menu.
class AppPinnedTile extends StatelessWidget {
  const AppPinnedTile({
    super.key,
    required this.avatar,
    required this.avatarSize,
    required this.name,
    this.address,
    this.unread = 0,
    this.isMarked = false,
    this.muted = false,
    this.hasDraft = false,
    required this.spoken,
    this.selected = false,
    this.focusNode,
    required this.onPressed,
    required this.onMenu,
    this.menuHint,
    this.spokenActions = const {},
  });

  final Widget avatar;

  /// How wide and high [avatar] is.
  final double avatarSize;
  final String name;

  /// Tells it from another conversation with the same [name].
  final String? address;
  final int unread;

  /// Set to unread by hand: a mark without a number.
  final bool isMarked;

  /// Shown by a symbol; what is new counts quietly, without the signal colour.
  final bool muted;

  /// Something was written and not sent.
  final bool hasDraft;

  /// What the signs mean, in words, and what a row of the list would show
  /// besides. Read aloud after the name.
  final List<String> spoken;
  final bool selected;
  final FocusNode? focusNode;
  final VoidCallback onPressed;

  /// For a screen reader. Gets the place that the menu belongs to.
  final ValueChanged<Rect> onMenu;

  /// Read aloud: what a long press does.
  final String? menuHint;

  /// The entries of the menu for screen readers.
  final Map<String, VoidCallback> spokenActions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final caption = MediaQuery.textScalerOf(context)
        .scale(AppTextSizes.caption);
    return MergeSemantics(
      child: Semantics(
        onLongPressHint: menuHint,
        onLongPress: () {
          final box = context.findRenderObject()! as RenderBox;
          onMenu(box.localToGlobal(Offset.zero) & box.size);
        },
        customSemanticsActions: {
          for (final MapEntry(:key, :value) in spokenActions.entries)
            CustomSemanticsAction(label: key): value,
        },
        child: AppPressable(
          onPressed: onPressed,
          selected: selected,
          focusNode: focusNode,
          radius: AppRadii.l,
          label: [
            name,
            ?address,
            ...spoken,
          ].where((part) => part.isNotEmpty).join(', '),
          builder: (context, state) => AnimatedContainer(
            duration: theme.duration(AppDurations.fast),
            width: double.infinity,
            padding: EdgeInsets.symmetric(
              horizontal: 4,
              vertical: theme.space(9),
            ),
            decoration: BoxDecoration(
              color: selected
                  ? colors.selected
                  : state.hovered
                  ? colors.hover
                  : const Color(0x00000000),
              borderRadius: theme.radius(AppRadii.l),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    avatar,
                    if (unread > 0 || isMarked)
                      PositionedDirectional(
                        top: -2,
                        // It grows outwards, or a large number would lie on
                        // the picture.
                        start: avatarSize * 0.7,
                        child: DecoratedBox(
                          // The quiet one lets through what is below it.
                          decoration: BoxDecoration(
                            color: unread > 0 && muted ? colors.card : null,
                            borderRadius: theme.radius(AppRadii.full),
                          ),
                          child: AppUnreadMark(unread, muted: muted),
                        ),
                      ),
                    if (hasDraft)
                      PositionedDirectional(
                        bottom: -2,
                        end: -6,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: colors.card,
                            shape: BoxShape.circle,
                          ),
                          child: AppIcon(
                            AppIcons.edit,
                            size: AppTextSizes.body,
                            color: colors.text,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (muted) ...[
                      AppIcon(
                        AppIcons.bellOff,
                        size: caption,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: 3),
                    ],
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.text(
                          AppTextSizes.small,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (address != null)
                  Text(
                    address!,
                    textAlign: TextAlign.center,
                    // Never cut: its end says whose it is.
                    style: theme.text(
                      AppTextSizes.caption,
                      weight: FontWeight.w600,
                      color: colors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
