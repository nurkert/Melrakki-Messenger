// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_choices.dart';
import 'app_pressable.dart';

/// A choice that is a square picture with a name.
typedef AppPictureChoice<T> = ({T value, String title, ImageProvider picture});

/// One of a few pictures beside one another, each with its name below it.
class AppPictureChoices<T> extends StatelessWidget {
  const AppPictureChoices({
    super.key,
    required this.label,
    required this.choices,
    required this.value,
    required this.onChanged,
  });

  /// Read aloud for all of them.
  final String label;
  final List<AppPictureChoice<T>> choices;
  final T value;
  final ValueChanged<T>? onChanged;

  static const _picture = 72.0;
  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final style = theme.text(AppTextSizes.small, weight: FontWeight.w600);
    // Large words need wide places, and at last a row of their own.
    final wanted = max(
      _picture + 40,
      MediaQuery.textScalerOf(context).scale(_picture + 40),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: LayoutBuilder(
        builder: (context, box) => Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final choice in choices)
              SizedBox(
                width: min(wanted, box.maxWidth),
                child: AppPressable(
                  selected: choice.value == value,
                  onPressed: onChanged == null
                      ? null
                      : () => onChanged!(choice.value),
                  radius: AppRadii.l,
                  builder: (context, state) {
                    final isOn = choice.value == value;
                    return AnimatedContainer(
                      duration: theme.duration(AppDurations.fast),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: isOn
                            ? colors.tint
                            : state.hovered || state.pressed
                            ? colors.hover
                            : const Color(0x00000000),
                        borderRadius: theme.radius(AppRadii.l),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: theme.radius(AppRadii.l),
                            child: Image(
                              image: choice.picture,
                              width: _picture,
                              height: _picture,
                              filterQuality: FilterQuality.medium,
                              excludeFromSemantics: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AppCheckMark(isOn: isOn),
                              const SizedBox(width: 8),
                              Flexible(child: Text(choice.title, style: style)),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
