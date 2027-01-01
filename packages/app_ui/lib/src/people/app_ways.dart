// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_unread_mark.dart';

/// One of the ways in which a person can be reached.
@immutable
final class AppWay {
  const AppWay({
    required this.id,
    required this.name,
    required this.icon,
    required this.label,
    this.unread = 0,
    this.muted = false,
  });

  final String id;

  /// Such as the name of the service.
  final String name;
  final AppIconData icon;

  /// Read aloud: [name] and what is new there, in words.
  final String label;
  final int unread;
  final bool muted;
}

/// Floats below the title of a conversation with somebody who is reached in
/// several ways: one of them is open, and a press goes to another.
class AppWays extends StatefulWidget {
  const AppWays({
    super.key,
    required this.ways,
    required this.open,
    required this.onOpen,
    required this.isTogether,
    required this.togetherLabel,
    required this.onTogether,
  }) : assert(ways.length > 1);

  final List<AppWay> ways;

  /// The ID of the open one.
  final String open;
  final ValueChanged<String> onOpen;

  /// Whether the messages of all ways stand in one conversation.
  final bool isTogether;
  final String togetherLabel;
  final VoidCallback onTogether;

  @override
  State<AppWays> createState() => _AppWaysState();
}

class _AppWaysState extends State<AppWays> {
  final _open = GlobalKey();

  @override
  void initState() {
    super.initState();
    // With many of them the open one can be outside.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_open.currentContext case final context? when mounted) {
        Scrollable.ensureVisible(context, alignment: 0.5);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: AppGlass(
        isOnEdge: true,
        padding: const EdgeInsets.all(3),
        child: ClipRRect(
          borderRadius: theme.radius(AppRadii.full),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final way in widget.ways)
                  AppPressable(
                    key: way.id == widget.open ? _open : ValueKey(way.id),
                    label: way.label,
                    selected: way.id == widget.open,
                    onPressed: () {
                      if (way.id != widget.open) widget.onOpen(way.id);
                    },
                    builder: (context, state) => _way(
                      context,
                      way,
                      isOpen: way.id == widget.open,
                      ground: way.id == widget.open
                          ? colors.fill
                          : state.hovered
                          ? colors.hover
                          : null,
                    ),
                  ),
                AppTooltip(
                  text: widget.togetherLabel,
                  child: AppPressable(
                    label: widget.togetherLabel,
                    selected: widget.isTogether,
                    onPressed: widget.onTogether,
                    builder: (context, state) => Container(
                      width: AppControlSizes.touch,
                      height: AppControlSizes.touch - 6,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: state.hovered ? colors.hover : null,
                        borderRadius: theme.radius(AppRadii.full),
                      ),
                      child: AppIcon(
                        widget.isTogether ? AppIcons.eye : AppIcons.eyeOff,
                        size: AppTextSizes.title,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _way(
    BuildContext context,
    AppWay way, {
    required bool isOpen,
    required Color? ground,
  }) {
    final theme = AppTheme.of(context);
    final color = isOpen ? theme.colors.text : theme.colors.textMuted;
    return AnimatedContainer(
      duration: theme.duration(AppDurations.fast),
      constraints: const BoxConstraints(minHeight: AppControlSizes.touch - 6),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(
            way.icon,
            size: MediaQuery.textScalerOf(context).scale(AppTextSizes.title),
            color: color,
          ),
          const SizedBox(width: 7),
          Text(
            way.name,
            maxLines: 1,
            style: theme.text(
              AppTextSizes.small,
              // Weight and ground change too: colour is not the only cue.
              weight: isOpen ? FontWeight.w600 : FontWeight.w500,
              color: color,
            ),
          ),
          if (way.unread > 0) ...[
            const SizedBox(width: 7),
            AppUnreadMark(way.unread, muted: way.muted),
          ],
        ],
      ),
    );
  }
}

/// Where another way to the same person goes on in their conversation. Leads to
/// that way, unless it is the one that is open.
class AppWayLabel extends StatelessWidget {
  const AppWayLabel({
    super.key,
    required this.icon,
    required this.name,
    this.hint,
    this.onPressed,
  });

  final AppIconData icon;
  final String name;

  /// Read aloud: what a press does.
  final String? hint;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    Widget content(Color? ground) => Container(
      constraints: BoxConstraints(
        minHeight: onPressed == null ? 0 : AppControlSizes.touch,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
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
    );
    return Padding(
      padding: EdgeInsets.only(top: theme.space(onPressed == null ? 14 : 2)),
      child: Center(
        child: onPressed == null
            ? Semantics(header: true, child: content(null))
            : Semantics(
                hint: hint,
                child: AppPressable(
                  label: name,
                  onPressed: onPressed,
                  builder: (context, state) =>
                      content(state.hovered ? colors.hover : null),
                ),
              ),
      ),
    );
  }
}
