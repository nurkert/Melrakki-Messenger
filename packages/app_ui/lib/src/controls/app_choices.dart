// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';

/// A choice with what follows from it.
typedef AppChoice<T> = ({T value, String title, String? text});

/// One of a few choices below one another, each with its explanation.
class AppChoices<T> extends StatelessWidget {
  const AppChoices({
    super.key,
    required this.label,
    required this.choices,
    required this.value,
    required this.onChanged,
    this.autofocus = false,
  });

  /// Read aloud for all of them.
  final String label;
  final List<AppChoice<T>> choices;

  /// Null while nothing is chosen.
  final T? value;
  final ValueChanged<T>? onChanged;

  /// The keyboard begins at the first one, which chooses nothing yet.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final title = theme.text(AppTextSizes.body, weight: FontWeight.w600);
    // The mark stands in the middle of the first line, however large it is.
    final line =
        MediaQuery.textScalerOf(context).scale(title.fontSize!) * title.height!;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, choice) in choices.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: AppPressable(
                autofocus: autofocus && i == 0,
                selected: choice.value == value,
                onPressed: onChanged == null
                    ? null
                    : () => onChanged!(choice.value),
                radius: AppRadii.l,
                shrinks: false,
                builder: (context, state) {
                  final isOn = choice.value == value;
                  return AnimatedContainer(
                    duration: theme.duration(AppDurations.fast),
                    constraints: const BoxConstraints(
                      minHeight: AppControlSizes.touch,
                    ),
                    padding: EdgeInsetsDirectional.fromSTEB(
                      12,
                      theme.space(10),
                      14,
                      theme.space(10),
                    ),
                    decoration: BoxDecoration(
                      color: isOn
                          ? colors.tint
                          : state.hovered || state.pressed
                          ? colors.hover
                          : const Color(0x00000000),
                      borderRadius: theme.radius(AppRadii.l),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(minHeight: line),
                          child: Center(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: AppCheckMark(isOn: isOn),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(choice.title, style: title),
                              if (choice.text != null)
                                Text(
                                  choice.text!,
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
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Something to agree to, off until it is pressed.
class AppCheckRow extends StatelessWidget {
  const AppCheckRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.focusNode,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final style = theme.text(AppTextSizes.body, weight: FontWeight.w600);
    // The mark stands in the middle of the first line, however large it is.
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return MergeSemantics(
      child: Semantics(
        checked: value,
        child: AppPressable(
          focusNode: focusNode,
          onPressed: onChanged == null ? null : () => onChanged!(!value),
          radius: AppRadii.l,
          minSize: AppControlSizes.touch,
          shrinks: false,
          builder: (context, state) => AnimatedContainer(
            duration: theme.duration(AppDurations.fast),
            constraints: const BoxConstraints(minHeight: AppControlSizes.touch),
            padding: EdgeInsetsDirectional.fromSTEB(
              12,
              theme.space(10),
              14,
              theme.space(10),
            ),
            decoration: BoxDecoration(
              color: state.hovered || state.pressed
                  ? Color.alphaBlend(colors.hover, colors.tint)
                  : colors.tint,
              borderRadius: theme.radius(AppRadii.l),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: line),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: AppCheckMark(isOn: value),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(label, style: style)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A ring, filled with a check while something is chosen. The control around
/// it says so to screen readers.
class AppCheckMark extends StatelessWidget {
  const AppCheckMark({super.key, required this.isOn});

  final bool isOn;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return AnimatedContainer(
      duration: theme.duration(AppDurations.fast),
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isOn ? colors.accent : const Color(0x00000000),
        shape: BoxShape.circle,
        border: Border.all(
          color: isOn ? colors.accent : colors.textMuted,
          width: 1.5,
        ),
      ),
      child: isOn
          ? AppIcon(
              AppIcons.check,
              size: AppTextSizes.small,
              color: colors.onAccent,
            )
          : null,
    );
  }
}
