// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_choices.dart' show AppCheckMark;
import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_overlap.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import 'app_unread_mark.dart';

/// One conversation in the list.
class AppConversationTile extends StatelessWidget {
  const AppConversationTile({
    super.key,
    required this.avatar,
    required this.name,
    required this.preview,
    required this.time,
    this.timeLabel,
    this.unread = 0,
    this.unreadLabel,
    this.isMarked = false,
    this.markedLabel,
    this.address,
    this.service,
    this.muted = false,
    this.mutedLabel,
    this.calls = true,
    this.selected = false,
    this.isChosen,
    this.focusNode,
    required this.onPressed,
    this.onMenu,
    this.menuHint,
    this.spokenActions = const {},
  }) : assert(unread == 0 || unreadLabel != null),
       assert(!isMarked || markedLabel != null),
       assert(!muted || mutedLabel != null);

  final Widget avatar;

  /// While several are selected: whether this is one of them, which a mark at
  /// its beginning shows.
  final bool? isChosen;
  final String name;
  final String preview;
  final String time;

  /// The whole date where [time] is a short form. Read aloud.
  final String? timeLabel;
  final int unread;

  /// The number in words, such as "3 unread messages". Read aloud.
  final String? unreadLabel;

  /// Set to unread by hand: a mark without a number.
  final bool isMarked;
  final String? markedLabel;

  /// Tells it from another conversation with the same [name].
  final String? address;

  /// What the sign at the [avatar] means. Read aloud.
  final String? service;

  /// Shown by a symbol; what is new counts quietly, without the signal colour.
  final bool muted;
  final String? mutedLabel;

  /// False where what is new is nothing to look at now, such as spam: then it
  /// counts as quietly as if [muted], without the symbol.
  final bool calls;
  final bool selected;
  final FocusNode? focusNode;
  final VoidCallback onPressed;

  /// Right click and long press. Gets the place that the menu belongs to.
  final ValueChanged<Rect>? onMenu;

  /// Read aloud: what a long press does.
  final String? menuHint;

  /// The entries of the menu for screen readers.
  final Map<String, VoidCallback> spokenActions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    // Never by colour alone: a number or a point, heavier words, and the text
    // for a screen reader say it too.
    final isNew = unread > 0 || isMarked;
    final isCalling = isNew && !muted && calls;
    final line = theme.text(AppTextSizes.small);
    final beyond = math.max(
      0.0,
      (AppUnreadMark.sizeOf(context) -
                  MediaQuery.textScalerOf(context).scale(line.fontSize!) *
                      line.height!) /
              // A line can be a part of a pixel lower than that.
              2 +
          0.5,
    );
    final tile = AppPressable(
      onPressed: onPressed,
      selected: isChosen ?? selected,
      focusNode: focusNode,
      radius: AppRadii.l,
      label: [
        name,
        ?address,
        if (service != address) ?service,
        if (muted) mutedLabel!,
        if (unread > 0) unreadLabel! else if (isMarked) markedLabel!,
        preview,
        timeLabel ?? time,
      ].where((part) => part.isNotEmpty).join(', '),
      builder: (context, state) => AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: theme.space(9)),
        decoration: BoxDecoration(
          color: selected
              ? colors.selected
              : state.hovered
              ? colors.hover
              : const Color(0x00000000),
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: Row(
          children: [
            if (isChosen case final isOn?) ...[
              AppCheckMark(isOn: isOn),
              const SizedBox(width: 12),
            ],
            avatar,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  LayoutBuilder(
                    builder: (context, box) => Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(
                              AppTextSizes.body,
                              weight: isNew ? FontWeight.w800 : FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (muted) ...[
                          AppIcon(
                            AppIcons.bellOff,
                            size: AppTextSizes.body,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: 4),
                        ],
                        // In large text it leaves some room for the name.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: box.maxWidth * 0.6,
                          ),
                          child: Text(
                            time,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(
                              AppTextSizes.caption,
                              weight: isCalling ? FontWeight.w600 : null,
                              color: isCalling
                                  ? colors.newsText
                                  : colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (address != null)
                    Text(
                      address!,
                      // Never cut: its end says whose it is.
                      style: theme.text(
                        AppTextSizes.caption,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: isNew ? FontWeight.w500 : null,
                            color: isNew ? colors.text : colors.textMuted,
                          ),
                        ),
                      ),
                      if (isNew) ...[
                        const SizedBox(width: 8),
                        // No row is higher because of it, or the chats would
                        // move when one is read.
                        AppOverlap(
                          above: beyond,
                          below: beyond,
                          child: AppUnreadMark(unread, muted: muted || !calls),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final onMenu = this.onMenu;
    if (onMenu == null) return tile;
    return MergeSemantics(
      child: Semantics(
        onLongPressHint: menuHint,
        onLongPress: () => onMenu(_placeOf(context)),
        customSemanticsActions: {
          for (final MapEntry(:key, :value) in spokenActions.entries)
            CustomSemanticsAction(label: key): value,
        },
        child: GestureDetector(
          excludeFromSemantics: true,
          onSecondaryTapUp: (details) =>
              onMenu(details.globalPosition & Size.zero),
          onLongPressStart: isTouchPlatform
              ? (_) {
                  AppHaptics.of(context).mark();
                  onMenu(_placeOf(context));
                }
              : null,
          child: tile,
        ),
      ),
    );
  }

  static Rect _placeOf(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}
