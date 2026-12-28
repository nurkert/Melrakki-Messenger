// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';

/// The keys of [action] as they are bound now, for tooltips and hints.
List<String> shortcutOf(BuildContext context, AppAction action) =>
    AppLocalizations.of(context).keys(
      ActionScope.keymapOf(context).comboFor(action),
      onApple: isApplePlatform,
    );

/// An icon that runs an action of the registry, with its name and shortcut.
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.action,
    required this.icon,
    this.label,
    this.face,
  }) : size = null;

  /// On glass, as high as everything else that floats at the top.
  const ActionButton.floating({
    super.key,
    required this.action,
    required this.icon,
    this.label,
    this.face,
    required double this.size,
  });

  final AppAction action;
  final AppIconData icon;

  /// Stands in place of the [icon], such as the picture of somebody.
  final Widget? face;

  /// Where the name of the action does not say what happens next.
  final String? label;

  /// Null does not float.
  final double? size;

  @override
  Widget build(BuildContext context) {
    final button = AppIconButton(
      icon: face ?? AppIcon(icon),
      label: label ?? AppLocalizations.of(context).action(action),
      shortcut: isTouchPlatform ? const [] : shortcutOf(context, action),
      touch: isTouchPlatform,
      size: size,
      onPressed: () => ActionScope.registryOf(context).run(action),
    );
    return size == null ? button : AppGlass(isOnEdge: true, child: button);
  }
}

/// The way back in the corner of a page of an [AppPageStack].
class BackCorner extends StatelessWidget {
  const BackCorner({super.key, this.size, this.onPressed});

  /// As high as what floats beside it. Null is the size for a finger.
  final double? size;

  /// Null does what the [AppPageStack] around it does.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: AppIcon(AppIcons.back, mirrored: true),
    label: AppLocalizations.of(context).back,
    touch: true,
    size: size,
    onPressed: onPressed ?? AppPageStack.backOf(context),
  );
}
