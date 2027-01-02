// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../theme/app_theme.dart';
import '../timeline/app_bubble.dart' show foundTextStyle, splitAt;
import '../tokens.g.dart';

/// A message or a mail that was found, in the list: where it stands, when it was
/// written, and what was looked for in its words.
class AppSearchHit extends StatelessWidget {
  const AppSearchHit({
    super.key,
    required this.avatar,
    required this.name,
    this.address,
    required this.time,
    this.sender = '',
    this.title,
    this.titleFound = const [],
    required this.text,
    required this.found,
    this.selected = false,
    required this.label,
    required this.onPressed,
  });

  final Widget avatar;

  /// Of the chat.
  final String name;

  /// Tells it from another chat with the same [name].
  final String? address;
  final String time;

  /// Who wrote it, before the text, with everything between the two. Before the
  /// [title] if there is one.
  final String sender;

  /// Of a mail, on a line of its own, so that a long one does not push the words
  /// that were found out of sight.
  final String? title;
  final List<TextRange> titleFound;

  /// On one line, beginning a little before the first of [found].
  final String text;
  final List<TextRange> found;

  /// Whether it is the one that is open beside the list.
  final bool selected;

  /// All of it in words. Read aloud.
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final caption = theme.text(AppTextSizes.caption, color: colors.textMuted);
    return AppPressable(
      onPressed: onPressed,
      selected: selected,
      radius: AppRadii.l,
      label: label,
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            avatar,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.text(
                            AppTextSizes.body,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(time, style: caption),
                    ],
                  ),
                  if (address != null)
                    Text(
                      address!,
                      // Never cut: its end says whose it is.
                      style: caption.copyWith(fontWeight: FontWeight.w600),
                    ),
                  if (title case final title?)
                    Text.rich(
                      _marked(theme, title, titleFound, before: sender),
                      // What is said of the sender takes its room.
                      maxLines: sender.isEmpty ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.text(AppTextSizes.small),
                    ),
                  if (text.isNotEmpty)
                    Text.rich(
                      _marked(
                        theme,
                        text,
                        found,
                        before: title == null ? sender : '',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.text(
                        AppTextSizes.small,
                        color: colors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static TextSpan _marked(
    AppThemeData theme,
    String text,
    List<TextRange> found, {
    required String before,
  }) => TextSpan(
    children: [
      if (before.isNotEmpty) TextSpan(text: before),
      for (final (start, end, isFound) in splitAt(found, 0, text.length))
        TextSpan(
          text: text.substring(start, end),
          style: isFound ? foundTextStyle(theme) : null,
        ),
    ],
  );
}
