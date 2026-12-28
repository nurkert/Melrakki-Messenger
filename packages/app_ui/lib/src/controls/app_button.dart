// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart' show AppIconCircle;
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';
import 'app_spinner.dart';
import 'app_tooltip.dart';

enum AppButtonKind {
  primary,
  secondary,

  /// Destroys something. Only for the last step, after an explanation.
  danger,

  /// Text only, for a way that is there but not recommended.
  quiet,
}

/// A button with a text and optionally an icon before it.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.secondary,
    this.icon,
    this.autofocus = false,
    this.focusNode,
    this.busy = false,
    this.isWide = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final Widget? icon;
  final bool autofocus;
  final FocusNode? focusNode;

  /// As wide as there is room and higher, for the one way on of a sheet. When
  /// the [label] changes, the words fade over and the button stays.
  final bool isWide;

  /// Shows that the work has begun. Presses do nothing meanwhile, but the
  /// button keeps the keyboard focus.
  final bool busy;

  /// Nothing but the room that a wide button with this [label] takes.
  static Widget wideRoom(
    BuildContext context,
    String label, {
    bool hasLeading = false,
  }) => ExcludeSemantics(
    child: Opacity(
      opacity: 0,
      child: _wide(
        RichText(
          textAlign: TextAlign.center,
          text: TextSpan(
            text: label,
            style: DefaultTextStyle.of(context).style.merge(
              AppTheme.of(context)
                  .text(AppTextSizes.title, weight: FontWeight.w600),
            ),
          ),
          textScaler: MediaQuery.textScalerOf(context),
        ),
        leading: hasLeading ? AppTextSizes.title + 8 : 0,
      ),
    ),
  );

  static Widget _wide(Widget child, {double leading = 0}) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: AppControlSizes.wide),
    child: Padding(
      padding: EdgeInsets.fromLTRB(19 + leading, 8, 19, 8),
      child: Center(heightFactor: 1, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final (ground, foreground) = switch (kind) {
      AppButtonKind.primary => (colors.text, colors.window),
      AppButtonKind.secondary => (colors.tint, colors.text),
      AppButtonKind.danger => (colors.warning, colors.window),
      AppButtonKind.quiet => (
        const Color(0x00000000),
        isWide ? colors.textMuted : colors.text,
      ),
    };
    final leading = busy
        ? AppSpinner(size: AppTextSizes.title, color: foreground)
        : icon;
    return AppPressable(
      onPressed: busy && onPressed != null ? () {} : onPressed,
      autofocus: autofocus,
      focusNode: focusNode,
      minSize: AppControlSizes.touch,
      builder: (context, state) => AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        width: isWide ? double.infinity : null,
        constraints: BoxConstraints(
          minHeight: isWide && kind != AppButtonKind.quiet
              ? AppControlSizes.wide
              : AppControlSizes.regular,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 8),
        decoration: BoxDecoration(
          // Filled buttons already stand out; the press answers there.
          color:
              state.hovered &&
                  (kind == AppButtonKind.secondary ||
                      kind == AppButtonKind.quiet)
              ? Color.alphaBlend(colors.hover, ground)
              : ground,
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (leading != null) ...[
              IconTheme(
                data: IconThemeData(
                  color: foreground,
                  size: AppTextSizes.title,
                ),
                child: leading,
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: isWide
                  ? _FadingWords(
                      label,
                      color: foreground,
                      size: kind == AppButtonKind.quiet
                          ? AppTextSizes.body
                          : AppTextSizes.title,
                    )
                  : Text(
                      label,
                      textAlign: TextAlign.center,
                      style: theme.text(
                        AppTextSizes.body,
                        weight: FontWeight.w600,
                        color: foreground,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The words of a wide button. Old ones fade out in their place.
class _FadingWords extends StatelessWidget {
  const _FadingWords(this.label, {required this.color, required this.size});

  final String label;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppDurations.base,
    reverseDuration: AppDurations.fast,
    switchInCurve: const Interval(0.4, 1, curve: Curves.easeOut),
    switchOutCurve: Curves.easeIn,
    layoutBuilder: (now, before) => Stack(
      alignment: Alignment.center,
      children: [
        for (final old in before)
          Positioned.fill(
            child: ExcludeSemantics(
              // Longer than the new words, it goes as it was.
              child: OverflowBox(
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: old,
              ),
            ),
          ),
        ?now,
      ],
    ),
    child: Text(
      label,
      key: ValueKey(label),
      textAlign: TextAlign.center,
      style: AppTheme.of(context)
          .text(size, weight: FontWeight.w600, color: color),
    ),
  );
}

/// A round button that shows only an icon. [label] is read aloud and appears
/// as the tooltip together with [shortcut].
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.touch = false,
    this.size,
    this.shortcut = const [],
  });

  final Widget icon;
  final String label;

  /// The translated keys of the action, from the registry.
  final List<String> shortcut;
  final VoidCallback? onPressed;

  /// Whether fingers use it. The reacting area grows, the circle too.
  final bool touch;

  /// Another diameter, for one that floats beside something as high.
  final double? size;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final size =
        this.size ?? (touch ? AppControlSizes.touch : AppControlSizes.compact);
    return AppTooltip(
      text: label,
      shortcut: shortcut,
      child: AppPressable(
        onPressed: onPressed,
        label: label,
        builder: (context, state) => AnimatedContainer(
          duration: theme.duration(AppDurations.fast),
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: state.hovered || state.pressed
                ? theme.colors.hover
                : const Color(0x00000000),
            shape: BoxShape.circle,
          ),
          child: IconTheme(
            data: IconThemeData(
              color: theme.colors.text,
              // As large in its circle as at normal size, so that the sign grows
              // with the text too.
              size: this.size == null
                  ? AppTextSizes.heading
                  : AppTextSizes.heading * size / AppControlSizes.touch,
            ),
            child: AppIconCircle(child: icon),
          ),
        ),
      ),
    );
  }
}

/// A small way to act inside a line of text.
class AppTextLink extends StatelessWidget {
  const AppTextLink({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return AppPressable(
      onPressed: onPressed,
      // On phones as large as every other control.
      minSize: isTouchPlatform ? AppControlSizes.touch : 26,
      builder: (context, state) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          label,
          style: theme
              .text(AppTextSizes.caption, weight: FontWeight.w600)
              .copyWith(
                decoration: TextDecoration.underline,
                decorationColor: state.hovered
                    ? theme.colors.text
                    : theme.colors.textMuted,
              ),
        ),
      ),
    );
  }
}

/// What is set now, small in the lower corner of a sheet, and the way to change
/// it. Nobody has to know about it, and everybody can see it.
class AppCornerSetting extends StatelessWidget {
  const AppCornerSetting({
    super.key,
    required this.icon,
    required this.text,
    required this.action,
    required this.label,
    required this.onPressed,
  });

  final Widget icon;
  final String text;

  /// Such as "Change".
  final String action;

  /// All of it in one sentence, read aloud.
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: AppPressable(
        onPressed: onPressed,
        label: label,
        minSize: AppControlSizes.touch,
        radius: AppRadii.m,
        builder: (context, state) {
          final color = state.hovered
              ? theme.colors.text
              : theme.colors.textMuted;
          final style = theme.text(AppTextSizes.small, color: color);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconTheme(
                  data: IconThemeData(size: AppTextSizes.title, color: color),
                  child: icon,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: text),
                        const TextSpan(text: '  '),
                        TextSpan(
                          text: action,
                          style: style.copyWith(
                            decoration: TextDecoration.underline,
                            decorationColor: color,
                          ),
                        ),
                      ],
                    ),
                    style: style,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
