// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The frame around a page of somebody else. The address above it is drawn by
/// the app and always there in full, because only it says whose page this is.
class AppServicePage extends StatelessWidget {
  const AppServicePage({
    super.key,
    required this.host,
    required this.hostLabel,
    required this.child,
    this.loadingLabel,
  });

  /// The whole host. It is never cut and nothing in it is stressed: which part
  /// belongs to whom cannot be told from the name alone.
  final String host;

  /// Read out in place of [host], such as "Page of www.example.org".
  final String hostLabel;

  /// Something is on its way. Read out, and shown while there is no [host] yet.
  final String? loadingLabel;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    // Square below: the view of an engine has no round corners everywhere.
    final radius = BorderRadius.vertical(top: theme.radius(AppRadii.l).topLeft);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(color: colors.separator),
        borderRadius: radius,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                // One that somebody made endless scrolls, and shows its end: there
                // stands whose it is.
                constraints: BoxConstraints(
                  minHeight: AppControlSizes.touch,
                  maxHeight: math.max(AppControlSizes.touch, box.maxHeight / 2),
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: theme.space(8),
                ),
                color: colors.card,
                child: Row(
                  children: [
                    IconTheme(
                      data: IconThemeData(
                        size: AppTextSizes.title,
                        color: colors.textMuted,
                      ),
                      child: ExcludeSemantics(child: AppIcon(AppIcons.lock)),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        container: true,
                        label: host.isEmpty ? loadingLabel : hostLabel,
                        excludeSemantics: true,
                        // An address runs from left to right everywhere.
                        child: host.isEmpty
                            ? Text(
                                loadingLabel ?? '',
                                style: theme.text(
                                  AppTextSizes.body,
                                  color: colors.textMuted,
                                ),
                              )
                            : SingleChildScrollView(
                                reverse: true,
                                child: Text(
                                  // A break only between two names.
                                  host.replaceAll('.', '\u200B.'),
                                  textDirection: TextDirection.ltr,
                                  style: theme.text(
                                    AppTextSizes.body,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    if (loadingLabel != null) ...[
                      const SizedBox(width: 9),
                      const AppLateSpinner(),
                    ],
                  ],
                ),
              ),
              Container(height: 1, color: colors.separator),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(1, 0, 1, 1),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
