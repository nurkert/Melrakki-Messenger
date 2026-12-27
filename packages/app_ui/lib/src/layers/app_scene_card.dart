// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_key_cap.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// What can be done while nothing is open, at the feet of the fox. The
/// landscape around it belongs to the `AppPlace` below.
class AppSceneCard extends StatelessWidget {
  const AppSceneCard({
    super.key,
    required this.title,
    required this.text,
    required this.button,
    this.keys = const [],
  });

  /// So much of the lower edge the card takes with normal text.
  static const room = 112.0;

  final String title;
  final String text;
  final Widget button;

  /// The translated keys for [button].
  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final padding = MediaQuery.paddingOf(context);
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: theme.text(AppTextSizes.title, weight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          text,
          style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
        ),
      ],
    );
    final way = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        if (keys.isNotEmpty) ...[const SizedBox(height: 6), AppKeyCaps(keys)],
      ],
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: SingleChildScrollView(
        padding:
            EdgeInsets.only(bottom: padding.bottom, top: padding.top) +
            const EdgeInsets.all(20),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 540),
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
          decoration: BoxDecoration(
            color: theme.colors.dialog,
            borderRadius: theme.radius(AppRadii.xl),
            boxShadow: theme.shadow(theme.colors.sheetShadow),
            border: MediaQuery.highContrastOf(context)
                ? Border.all(color: theme.colors.text, width: 2)
                : null,
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final needs = MediaQuery.textScalerOf(context).scale(420);
              return box.maxWidth >= needs
                  ? Row(
                      children: [
                        Expanded(child: words),
                        const SizedBox(width: 16),
                        way,
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [words, const SizedBox(height: 12), way],
                    );
            },
          ),
        ),
      ),
    );
  }
}
