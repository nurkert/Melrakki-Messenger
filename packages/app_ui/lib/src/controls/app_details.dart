// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Technical lines that somebody may look at and copy, but does not have to
/// understand.
class AppDetails extends StatelessWidget {
  const AppDetails({super.key, required this.text, required this.label});

  final String text;

  /// What it is, for a screen reader.
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Semantics(
      container: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colors.tint,
          borderRadius: theme.radius(AppRadii.l),
        ),
        // Names of parts and places in the program, in every language.
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            text,
            style: theme.text(
              AppTextSizes.caption,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
