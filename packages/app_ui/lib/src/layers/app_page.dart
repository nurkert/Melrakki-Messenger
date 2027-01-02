// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

enum AppNoticeTone { info, warning }

/// Something the person should know, in the place where it matters.
class AppNotice extends StatelessWidget {
  const AppNotice({
    super.key,
    required this.icon,
    required this.text,
    this.title,
    this.tone = AppNoticeTone.info,
    this.isNews = false,
    this.actions = const [],
    this.textLines,
  });

  final Widget icon;
  final String? title;
  final String text;

  /// Of [text] at most, where it is only the beginning of something longer that
  /// can be seen elsewhere.
  final int? textLines;
  final AppNoticeTone tone;

  /// Is read aloud when it appears, as a warning always is.
  final bool isNews;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Semantics(
      container: true,
      liveRegion: isNews || tone == AppNoticeTone.warning,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: IconTheme(
                data: IconThemeData(
                  size: AppTextSizes.heading,
                  color: tone == AppNoticeTone.warning
                      ? colors.warning
                      : colors.textMuted,
                ),
                child: icon,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null)
                    Text(
                      title!,
                      style: theme.text(
                        AppTextSizes.body,
                        weight: FontWeight.w600,
                      ),
                    ),
                  Text(
                    text,
                    maxLines: textLines,
                    overflow: textLines == null ? null : TextOverflow.ellipsis,
                    style: theme.text(
                      AppTextSizes.small,
                      color: colors.textMuted,
                    ),
                  ),
                  if (actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Wrap(spacing: 8, runSpacing: 6, children: actions),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A notice on one line that opens the rest, because it was read before or
/// there is no room for more. A warning is as clear as the text around it.
class AppNoticeLine extends StatelessWidget {
  const AppNoticeLine({
    super.key,
    required this.icon,
    required this.text,
    required this.onPressed,
    this.tone = AppNoticeTone.info,
    this.isTight = false,
    this.isWide = false,
    this.end = const [],
  });

  final Widget icon;
  final String text;

  /// Null if the line says everything.
  final VoidCallback? onPressed;
  final AppNoticeTone tone;

  /// Never more than one line, however long the text is.
  final bool isTight;

  /// Takes all of the width. Above the tabs of lanes, whose bends would seem to
  /// come out of a short one.
  final bool isWide;

  /// Small things to press at its end, or below the words if the letters are
  /// large. Then the line itself is no button.
  final List<Widget> end;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final warns = tone == AppNoticeTone.warning;
    // With very large text the words need the room more.
    final isLarge = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    final isStacked = isLarge && end.isNotEmpty;
    final leadsOn = isTight && onPressed != null && !isLarge;
    final row = Row(
      mainAxisSize: isWide || warns && isTight
          ? MainAxisSize.max
          : MainAxisSize.min,
      children: [
        IconTheme(
          data: IconThemeData(
            size: AppTextSizes.title,
            color: warns ? colors.warning : colors.textMuted,
          ),
          child: icon,
        ),
        const SizedBox(width: 7),
        Flexible(
          fit: warns && isTight || end.isNotEmpty
              ? FlexFit.tight
              : FlexFit.loose,
          child: Text(
            text,
            maxLines: isTight ? 1 : null,
            overflow: isTight ? TextOverflow.ellipsis : null,
            style: warns
                ? theme.text(AppTextSizes.small, weight: FontWeight.w600)
                : theme.text(AppTextSizes.small, color: colors.textMuted),
          ),
        ),
        if (leadsOn) ...[
          const SizedBox(width: 4),
          AppIcon(
            AppIcons.chevron,
            size: AppTextSizes.body,
            color: warns ? colors.text : colors.textMuted,
            mirrored: true,
          ),
        ],
        if (end.isNotEmpty && !isStacked) ...[const SizedBox(width: 4), ...end],
      ],
    );
    Widget line({required bool isHovered}) => Container(
      padding: EdgeInsetsDirectional.fromSTEB(
        12,
        end.isEmpty || isStacked ? 6 : 0,
        end.isNotEmpty
            ? 2
            : isTight
            ? 10
            : 14,
        end.isEmpty ? 6 : 0,
      ),
      decoration: BoxDecoration(
        color: isHovered
            ? Color.alphaBlend(colors.hover, colors.card)
            : colors.card,
        // With large letters the words have several lines.
        borderRadius: theme.radius(end.isEmpty ? AppRadii.full : AppRadii.l),
      ),
      child: isStacked
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row,
                Row(mainAxisAlignment: MainAxisAlignment.end, children: end),
              ],
            )
          : row,
    );
    return Semantics(
      liveRegion: warns,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: onPressed == null
            ? line(isHovered: false)
            : AppPressable(
                onPressed: onPressed,
                minSize: isTouchPlatform ? AppControlSizes.touch : 0,
                builder: (context, state) => line(isHovered: state.hovered),
              ),
      ),
    );
  }
}

/// A value with its name, to read and compare.
class AppFact extends StatelessWidget {
  const AppFact({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
            Text(value, style: theme.text(AppTextSizes.body)),
          ],
        ),
      ),
    );
  }
}
