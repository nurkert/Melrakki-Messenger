// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_progress_line.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// A page of somebody else and its address, as one surface with round corners.
/// The address is drawn by the app, in the middle above the page, because only
/// it says whose page this is.
class AppServicePage extends StatelessWidget {
  const AppServicePage({
    super.key,
    required this.host,
    required this.hostLabel,
    required this.child,
    required this.leading,
    required this.trailing,
    this.loadingLabel,
  });

  /// The whole host. Nothing in it is stressed: which part belongs to whom
  /// cannot be told from the name alone. See [shownHost] for a long one.
  final String host;

  /// Read out in place of [host], such as "Page of www.example.org", with the
  /// whole of it.
  final String hostLabel;

  /// Something is on its way. Read out, and shown while there is no [host] yet.
  final String? loadingLabel;

  /// What else there is to know.
  final Widget leading;

  /// The way out.
  final Widget trailing;

  /// Fills the rest, down to the round corners.
  final Widget child;

  /// How round the corners are. The view of an engine that lies above Flutter
  /// has to round its own.
  static double radiusOf(BuildContext context) =>
      AppTheme.of(context).radius(AppRadii.l).topLeft.x;

  /// As much of the end of [host] as [fits], cut between two names. The last
  /// three names always stay, because they say whose it is. The dot after the
  /// dots shows that a whole name begins there.
  static String shownHost(String host, bool Function(String text) fits) {
    final names = host.split('.');
    var shown = host;
    for (var from = 1; !fits(shown) && names.length - from >= 3; from++) {
      shown = '\u2026.${names.skip(from).join('.')}';
    }
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final radius = theme.radius(AppRadii.l);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: theme.shadow(colors.liftShadow),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          // Also what is seen until the page has something to show.
          color: colors.dialog,
          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  // Where there is hardly any room, the page gets it.
                  padding: box.maxHeight < 200
                      ? const EdgeInsets.symmetric(horizontal: 6)
                      : const EdgeInsets.all(6),
                  child: Row(
                    children: [
                      leading,
                      const SizedBox(width: 6),
                      Expanded(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: AppControlSizes.touch,
                            maxHeight: math.max(
                              AppControlSizes.touch,
                              box.maxHeight / 2 - 14,
                            ),
                          ),
                          child: Center(
                            heightFactor: 1,
                            child: _address(theme),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      trailing,
                    ],
                  ),
                ),
                AppProgressLine(isRunning: loadingLabel != null),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _address(AppThemeData theme) => Semantics(
    liveRegion: true,
    container: true,
    label: host.isEmpty ? loadingLabel : hostLabel,
    excludeSemantics: true,
    child: host.isEmpty
        ? Text(
            loadingLabel ?? '',
            textAlign: TextAlign.center,
            style: theme.text(AppTextSizes.body, color: theme.colors.textMuted),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                AppIcons.lock,
                size: AppTextSizes.title,
                color: theme.colors.textMuted,
              ),
              const SizedBox(width: 7),
              Flexible(child: LayoutBuilder(builder: _host)),
            ],
          ),
  );

  Widget _host(BuildContext context, BoxConstraints box) {
    final style = AppTheme.of(context)
        .text(AppTextSizes.body, weight: FontWeight.w600);
    // An address runs from left to right everywhere.
    const direction = TextDirection.ltr;
    bool fits(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width <= box.maxWidth;
    }

    // Three endless names need several lines, and scroll with their end in view.
    return SingleChildScrollView(
      reverse: true,
      child: Text(
        // A break only between two names.
        shownHost(host, fits).replaceAll('.', '\u200B.'),
        textDirection: direction,
        textAlign: TextAlign.center,
        style: style,
      ),
    );
  }
}

/// What stands in the window while the page of a service does not: a question
/// before it opens, or why it cannot.
class AppServiceQuestion extends StatelessWidget {
  const AppServiceQuestion({
    super.key,
    required this.title,
    required this.text,
    required this.children,
  });

  final String title, text;
  final List<Widget> children;

  static const _width = 400.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final around =
        MediaQuery.paddingOf(context) +
        const EdgeInsets.fromLTRB(24, 32, 24, 32);
    return ColoredBox(
      color: theme.colors.window,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: around,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, box.maxHeight - around.vertical),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _width),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: theme.text(
                          AppTextSizes.display,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      text,
                      textAlign: TextAlign.center,
                      style: theme.text(
                        AppTextSizes.title,
                        color: theme.colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 28),
                    ...children,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
