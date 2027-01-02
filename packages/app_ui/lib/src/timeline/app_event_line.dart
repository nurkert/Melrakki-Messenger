// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Something that happened in a conversation and that nobody has written, such
/// as a call: a quiet line between the bubbles. A press says more.
class AppEventLine extends StatelessWidget {
  const AppEventLine({super.key, required this.text, required this.onPressed});

  final String text;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Center(
      child: AppPressable(
        onPressed: onPressed,
        minSize: isTouchPlatform ? AppControlSizes.touch : 26,
        builder: (context, state) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: theme.text(
              AppTextSizes.caption,
              color: state.hovered ? theme.colors.text : theme.colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
