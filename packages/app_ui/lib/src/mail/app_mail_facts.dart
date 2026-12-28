// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../controls/app_segmented.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_mail_texts.dart';

/// The one line above a mail: what there is to know about it in a few words, and
/// the way to the original, which is there on every mail. A press on the words
/// opens what they mean and what can be done.
class AppMailFacts extends StatefulWidget {
  const AppMailFacts({
    super.key,
    required this.texts,
    required this.edge,
    required this.mayHideText,
    required this.waiting,
    required this.onLoad,
    required this.isPlain,
    required this.onVersion,
    required this.onSource,
  });

  final AppMailTexts texts;

  /// Where the words of the mail begin, so that these do too.
  final double edge;
  final bool mayHideText;

  /// Pictures from the web that nobody asked for yet.
  final int waiting;
  final VoidCallback onLoad;

  /// Null if there is only one version.
  final bool? isPlain;
  final ValueChanged<bool> onVersion;
  final VoidCallback onSource;

  @override
  State<AppMailFacts> createState() => _AppMailFactsState();
}

class _AppMailFactsState extends State<AppMailFacts> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final AppMailFacts(:texts, :edge, :mayHideText, :waiting, :isPlain) =
        widget;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    final facts = [
      if (mayHideText) (AppIcons.eyeOff, texts.hidden),
      if (waiting > 0) (AppIcons.picture, texts.waiting(waiting)),
      // Most letters to many people have two, so it is said only alone.
      if (isPlain != null && !mayHideText && waiting == 0)
        (AppIcons.file, texts.twoVersions),
    ];
    final source = AppPressable(
      onPressed: widget.onSource,
      minSize: AppControlSizes.touch,
      radius: AppRadii.s,
      builder: (context, state) => Padding(
        padding: EdgeInsets.symmetric(horizontal: edge, vertical: 6),
        child: Text(
          texts.source,
          style: theme
              .text(AppTextSizes.small, weight: FontWeight.w600)
              .copyWith(
                decoration: state.hovered ? TextDecoration.underline : null,
              ),
        ),
      ),
    );
    if (facts.isEmpty) {
      return Align(alignment: AlignmentDirectional.centerEnd, child: source);
    }
    final words = MergeSemantics(
      child: Semantics(
        expanded: _isOpen,
        child: AppPressable(
          onPressed: () => setState(() => _isOpen = !_isOpen),
          minSize: AppControlSizes.touch,
          radius: AppRadii.s,
          shrinks: false,
          builder: (context, state) => Padding(
            padding: EdgeInsetsDirectional.fromSTEB(edge, 6, 6, 6),
            child: Wrap(
              spacing: 12,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (index, (icon, text)) in facts.indexed)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(
                        icon,
                        size: AppTextSizes.title,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          text,
                          style: state.hovered
                              ? quiet.copyWith(color: colors.text)
                              : quiet,
                        ),
                      ),
                      if (index == facts.length - 1) ...[
                        const SizedBox(width: 3),
                        AnimatedRotation(
                          turns: _isOpen ? 0.5 : 0,
                          duration: theme.duration(AppDurations.fast),
                          child: AppIcon(
                            AppIcons.chevronDown,
                            size: AppTextSizes.body,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    Widget detail(String text, [Widget? action]) => Padding(
      padding: EdgeInsets.fromLTRB(edge, 0, edge, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: theme.text(AppTextSizes.small)),
          if (action != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: action),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: theme.radius(AppRadii.l),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Beside each other while there is room, below each other with large
          // letters.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [words, source],
          ),
          if (_isOpen) ...[
            const SizedBox(height: 4),
            if (mayHideText) detail(texts.mayHide),
            if (waiting > 0)
              detail(
                texts.pictures,
                AppButton(
                  label: texts.loadPictures(waiting),
                  onPressed: widget.onLoad,
                ),
              ),
            if (isPlain != null)
              detail(
                texts.versions,
                AppSegmented<bool>(
                  touch: isTouchPlatform,
                  options: {false: texts.formatted, true: texts.plain},
                  value: isPlain,
                  onChanged: widget.onVersion,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
