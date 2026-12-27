// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Pictures that two people hold against each other. Every one has its name
/// below, because fonts draw them differently.
class AppComparedPictures extends StatelessWidget {
  const AppComparedPictures(this.pictures, {super.key});

  /// What is drawn, and what it is called.
  final List<(String symbol, String name)> pictures;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final style = theme.text(AppTextSizes.small, weight: FontWeight.w600);
    // The longest name decides how many stand beside each other.
    final longest = [
      for (final (_, name) in pictures)
        TextPainter.computeWidth(
          text: TextSpan(
            text: name,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        ),
    ].fold(0.0, max);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 18),
      decoration: BoxDecoration(
        color: theme.colors.card,
        borderRadius: theme.radius(AppRadii.xl),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          double cell(int columns) =>
              ((box.maxWidth - 6 * (columns - 1)) / columns).floorToDouble();
          // Four and three, as other apps show the seven, if names fit almost.
          final columns = [4, 3].firstWhere(
            (n) => cell(n) >= longest * 0.85 && cell(n) >= 56,
            orElse: () => 2,
          );
          return Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 14,
            children: [
              for (final (i, (symbol, name)) in pictures.indexed)
                Semantics(
                  container: true,
                  label: '${i + 1}: $name',
                  excludeSemantics: true,
                  child: SizedBox(
                    width: min(cell(columns), max(longest, 96)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(symbol, style: theme.text(AppTextSizes.hero)),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(name, style: style),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
