// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'service.dart';

/// Up to two initials: the first of the first and of the last word.
String initialsOf(String name) {
  final words = [
    for (final word in name.trim().split(RegExp(r'\s+')))
      // Skips brackets, quotes and the like, but keeps emoji.
      if (word.replaceFirst(RegExp(r'^[!-/:-@\[-`{-~]+'), '') case final w
          when w.isNotEmpty)
        w.characters.first.toUpperCase(),
  ];
  if (words.isEmpty) return '?';
  return words.length == 1 ? words.first : words.first + words.last;
}

/// The colour pair of a person. The same [id] gives the same colours on every
/// device and in every version, which Object.hashCode does not promise.
({Color light, Color deep, Color name}) avatarColorsFor(String id) {
  var hash = 0;
  for (final unit in id.codeUnits) {
    hash = (hash * 31 + unit) & 0x3FFFFFFF;
  }
  return AppAvatarColors.pairs[hash % AppAvatarColors.pairs.length];
}

extension PersonColors on AppThemeData {
  /// The name of somebody on a bubble that is not one's own: 4.5 on its ground,
  /// with the trace of any lane.
  Color personText(String id) {
    final pair = avatarColorsFor(id);
    return isDark ? pair.light : pair.name;
  }
}

/// The picture of a person, group or sender, or initials or an icon on a
/// calm ground. Decoration for screen readers, as the name stands next to it;
/// one that stands alone has a [label].
class AppAvatar extends StatelessWidget {
  const AppAvatar({
    super.key,
    required this.id,
    required this.name,
    this.picture,
    this.isComing = false,
    this.fadesIn = false,
    this.label,
    this.icon,
    this.service = ServiceLook.matrix,
    this.size = 40,
    this.ground,
  });

  /// A stable identifier, which decides the colour.
  final String id;
  final String name;

  /// Belongs to whoever builds this. It fills the circle and is cut at its
  /// longer sides.
  final ui.Image? picture;

  /// The picture is on this device and is shown in a moment. Until then the
  /// ground stays empty: letters that go at once would only flicker.
  final bool isComing;

  /// Whether [picture] fades in over the letters when it comes: where somebody
  /// has seen those for a while.
  final bool fadesIn;
  final String? label;
  final AppIconData? icon;
  final ServiceLook service;
  final double size;

  /// The colour behind the avatar, for the ring around the badge.
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final pair = avatarColorsFor(id);
    final background = theme.isDark
        ? Color.lerp(colors.onLight, pair.deep, 0.38)!
        : Color.lerp(colors.window, pair.deep, 0.24)!;
    final foreground = theme.isDark
        ? Color.lerp(colors.mixLight, pair.light, 0.70)!
        : Color.lerp(colors.mixDark, pair.deep, 0.50)!;
    final picture = this.picture;
    final letters = Center(
      child: icon != null
          ? AppIcon(icon!, size: size * 0.5, color: foreground)
          : Text(
              initialsOf(name),
              // The circle does not grow with the text, so neither may this.
              textScaler: TextScaler.noScaling,
              style: theme
                  .text(size * 0.37, weight: FontWeight.w600, color: foreground)
                  .copyWith(letterSpacing: 0, height: 1),
            ),
    );
    if (picture == null &&
        !isComing &&
        label == null &&
        service.icon == null &&
        !MediaQuery.highContrastOf(context)) {
      // Letters alone need nothing to lie on each other.
      return ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: background,
              shape: BoxShape.circle,
            ),
            child: letters,
          ),
        ),
      );
    }
    final face = switch (picture) {
      null => isComing ? null : letters,
      _ => _Appearing(
        // Another picture takes the place of the one before at once.
        duration: fadesIn ? theme.duration(AppDurations.fast) : Duration.zero,
        below: letters,
        // A picture can have holes, and no letter may look through them.
        child: ColoredBox(
          color: background,
          child: RawImage(
            image: picture,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    };
    final badge = service.icon;
    final result = ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            // The ground is a circle by itself. Cutting costs time in a list,
            // so only a picture is cut.
            DecoratedBox(
              decoration: BoxDecoration(
                color: background,
                shape: BoxShape.circle,
              ),
              child: picture == null ? face : ClipOval(child: face),
            ),
            if (MediaQuery.highContrastOf(context))
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.text),
                ),
              ),
            if (badge != null)
              PositionedDirectional(
                end: -3,
                bottom: -3,
                child: AppServiceBadge(
                  service: service,
                  size: size * 0.2 + 9,
                  ground: ground ?? colors.pane,
                ),
              ),
          ],
        ),
      ),
    );
    return label == null
        ? result
        : Semantics(image: true, label: label, child: result);
  }
}

/// Shows [child] over [below], which is gone once [child] is there.
class _Appearing extends StatefulWidget {
  const _Appearing({
    required this.duration,
    required this.below,
    required this.child,
  });

  final Duration duration;
  final Widget below;
  final Widget child;

  @override
  State<_Appearing> createState() => _AppearingState();
}

class _AppearingState extends State<_Appearing>
    with SingleTickerProviderStateMixin {
  /// Null without a fade: most pictures of a list never have one.
  AnimationController? _fade;

  @override
  void initState() {
    super.initState();
    if (widget.duration == Duration.zero) return;
    _fade = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        // What lies below need not be drawn any more.
        if (status.isCompleted) setState(() {});
      });
    unawaited(_fade!.forward());
  }

  @override
  void dispose() {
    _fade?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fade = _fade;
    if (fade == null || fade.isCompleted) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.below,
        FadeTransition(opacity: fade, child: widget.child),
      ],
    );
  }
}

/// A small circle with the symbol of a service.
class AppServiceBadge extends StatelessWidget {
  const AppServiceBadge({
    super.key,
    required this.service,
    required this.ground,
    this.size = 17,
  });

  final ServiceLook service;
  final Color ground;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: service.color(colors),
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: ground, spreadRadius: 2.5)],
      ),
      child: service.icon == null
          ? null
          : AppIcon(
              service.icon!,
              size: size * 0.7,
              color: service.ink(colors),
            ),
    );
  }
}
