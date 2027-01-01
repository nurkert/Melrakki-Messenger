// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_glass.dart';

/// Something to do with all that is checked. Without [onPressed] it does not
/// fit to them.
typedef AppSelectionAction = ({
  AppIconData icon,
  String label,
  VoidCallback? onPressed,
});

/// Floats where the search field is, while rows of a list are checked: how many
/// they are, and what can be done with all of them.
class AppSelectionBar extends StatelessWidget {
  const AppSelectionBar({
    super.key,
    required this.count,
    required this.actions,
    required this.closeLabel,
    required this.onClose,
  });

  /// Such as "3 selected". Read when it changes.
  final String count;
  final List<AppSelectionAction> actions;
  final String closeLabel;

  /// Also after Esc.
  final VoidCallback onClose;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    onClose();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: AppGlass(
        radius: AppRadii.xl,
        child: Container(
          constraints: BoxConstraints(minHeight: AppFloat.heightOf(context)),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          // In large letters the words go above the buttons.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIconButton(
                    icon: AppIcon(AppIcons.close),
                    label: closeLabel,
                    touch: isTouchPlatform,
                    onPressed: onClose,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        count,
                        style: theme.text(
                          AppTextSizes.body,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (:icon, :label, :onPressed) in actions)
                    AppIconButton(
                      icon: AppIcon(icon),
                      label: label,
                      touch: isTouchPlatform,
                      onPressed: onPressed,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
