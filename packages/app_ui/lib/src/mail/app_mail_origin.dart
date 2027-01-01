// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// From which address a mail came, above its bubble, where a group has the name
/// of the sender.
///
/// The domain is always there whole, because its end says whose the address is.
/// Only what stands before the @ is cut. If the domain alone is wider than the
/// line, it goes on below.
class AppMailOrigin extends StatelessWidget {
  const AppMailOrigin({
    super.key,
    required this.local,
    required this.domain,
    required this.color,
    this.way,
    this.doubt,
    this.icon,
    this.warns = false,
    this.isBrief = false,
    this.onDoubt,
  });

  /// Before and behind the @. Nobody but the app says how they are written: what
  /// a sender calls itself never stands here.
  final String local;
  final String domain;
  final Color color;

  /// How it came, such as through a service that passes mails on.
  final String? way;

  /// That nothing confirms the address, with [icon] in front.
  final String? doubt;
  final AppIconData? icon;
  final bool warns;

  /// Of the [doubt] only the [icon] is seen, because it says no more than that
  /// nobody has looked yet. The words come with a press.
  final bool isBrief;

  /// Says why there is a [doubt].
  final VoidCallback? onDoubt;

  /// So much of the [local] part is seen at least.
  static const _least = 24.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final muted = theme.colors.textMuted;
    final style = theme.text(
      AppTextSizes.caption,
      weight: FontWeight.w500,
      color: color,
    );
    final strong = style.copyWith(fontWeight: FontWeight.w700);
    final doubtColor = warns ? theme.colors.warning : muted;
    final quiet = theme.text(AppTextSizes.caption, color: muted);
    final address = LayoutBuilder(
      builder: (context, box) {
        final end = TextPainter(
          text: TextSpan(
            text: '@$domain',
            style: DefaultTextStyle.of(context).style.merge(strong),
          ),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final width = end.width.ceilToDouble();
        end.dispose();
        final scaled = MediaQuery.textScalerOf(context).scale(_least);
        final fits = width + scaled <= box.maxWidth;
        // An address is written from left to right everywhere. Each part keeps
        // its letters to itself, so that none of them turns the other round.
        return Directionality(
          textDirection: TextDirection.ltr,
          child: fits
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '\u2068$local\u2069',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                    Text(
                      '@$domain',
                      maxLines: 1,
                      softWrap: false,
                      style: strong,
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '\u2068$local\u2069',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                    Text('@$domain', style: strong),
                  ],
                ),
        );
      },
    );
    final said = [
      if (way case final way?)
        Text(way, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
      if (doubt case final doubt?)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AppIcon(icon!, size: AppTextSizes.body, color: doubtColor),
              if (!isBrief) const SizedBox(width: 4),
            ],
            if (!isBrief)
              Flexible(
                child: Text(
                  doubt,
                  style: theme.text(
                    AppTextSizes.caption,
                    weight: warns ? FontWeight.w600 : null,
                    color: doubtColor,
                  ),
                ),
              ),
          ],
        ),
    ];
    final line = Wrap(
      spacing: 6,
      runSpacing: 1,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [address, ...said],
    );
    // The label of the mail has it in words.
    return ExcludeSemantics(
      child: onDoubt == null
          ? line
          : AppPressable(
              onPressed: onDoubt,
              radius: AppRadii.s,
              shrinks: false,
              minSize: isTouchPlatform ? AppControlSizes.touch : 0,
              builder: (context, state) => line,
            ),
    );
  }
}
