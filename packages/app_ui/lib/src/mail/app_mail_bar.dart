// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Above the field of a conversation by mail, always: that the text goes out as
/// a mail, to whom, and below which subject.
class AppMailBar extends StatelessWidget {
  const AppMailBar({
    super.key,
    required this.to,
    required this.subject,
    this.warning,
    this.toAllLabel,
    this.isToAll = false,
    this.onToAll,
    this.closeLabel,
    this.onClose,
    this.files = const [],
  }) : assert((onToAll == null) == (toAllLabel == null)),
       assert((onClose == null) == (closeLabel == null));

  /// Such as "Mail to anna@example.org". The address is never cut.
  final String to;
  final String subject;

  /// What is unusual about the address.
  final String? warning;

  /// For a mail that went to several people.
  final String? toAllLabel;
  final bool isToAll;
  final ValueChanged<bool>? onToAll;

  /// Lets go of a mail that was chosen to be answered.
  final String? closeLabel;
  final VoidCallback? onClose;

  /// What goes along, see `AppFileRow`.
  final List<Widget> files;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    final toAll = switch (onToAll) {
      null => null,
      final onToAll => Semantics(
        toggled: isToAll,
        child: AppButton(
          label: toAllLabel!,
          icon: isToAll ? AppIcon(AppIcons.check) : null,
          onPressed: () => onToAll(!isToAll),
        ),
      ),
    };
    return LayoutBuilder(
      builder: (context, box) {
        // The address needs the room of a line first.
        final isBeside =
            box.maxWidth / MediaQuery.textScalerOf(context).scale(1) > 480;
        return AppGlass(
          radius: AppRadii.xl,
          isSolid: true,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
          child: Row(
            children: [
              AppIcon(
                AppIcons.mail,
                size: AppTextSizes.title,
                color: colors.mail,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      to,
                      style: theme.text(
                        AppTextSizes.small,
                        weight: FontWeight.w600,
                      ),
                    ),
                    if (subject.isNotEmpty)
                      Text(
                        subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                    if (warning case final warning?)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          warning,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                            color: colors.warning,
                          ),
                        ),
                      ),
                    for (final file in files)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: file,
                      ),
                    if (toAll != null && !isBeside)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: toAll,
                      ),
                  ],
                ),
              ),
              if (toAll != null && isBeside) ...[
                const SizedBox(width: 8),
                toAll,
              ],
              if (onClose case final onClose?)
                AppIconButton(
                  icon: AppIcon(AppIcons.close),
                  label: closeLabel!,
                  touch: isTouchPlatform,
                  onPressed: onClose,
                ),
            ],
          ),
        );
      },
    );
  }
}
