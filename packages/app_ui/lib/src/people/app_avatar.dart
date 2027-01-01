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
    this.isLogo = false,
    this.label,
    this.icon,
    this.service,
    this.others = const [],
    this.size = 40,
    this.ground,
    this.isEnd = false,
    this.isSeveral = false,
    this.quiet = 0,
  }) : assert(quiet >= 0 && quiet <= 1);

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

  /// [picture] is the logo of a company. Many are white to the edge, so the
  /// circle has a thin line of its own.
  final bool isLogo;
  final String? label;
  final AppIconData? icon;

  /// Whose sign stands on it. Null for none.
  final ServiceLook? service;

  /// More services through which somebody is reached, the more important first.
  /// The sign of one looks out beside that of [service], and of further ones
  /// only their number.
  final List<ServiceLook> others;
  final double size;

  /// The colour behind the avatar, for the ring around the badge.
  final Color? ground;

  /// Whether it is the round end of something as high as it is. The mark of a
  /// service stays within that height then, and stands a little further out.
  final bool isEnd;

  /// It stands for more than one: another circle looks out behind it. Nothing
  /// says so aloud here, so whoever uses it has to.
  final bool isSeveral;

  /// 1 takes the colour out: nothing connects the user with them yet. 0 is as
  /// everywhere, and in between it is on its way.
  final double quiet;

  /// How much of its colour the ground keeps while it is [quiet].
  static const _trace = 0.35;

  static Color _paler(Color color, double quiet) {
    if (quiet == 0) return color;
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withSaturation(hsl.saturation * (1 - quiet * (1 - _trace)))
        .toColor();
  }

  /// The colours of a picture fade to grey, by how bright they look.
  static ColorFilter _grey(double quiet) {
    final keeps = 1 - quiet;
    final (r, g, b) = (0.2126 * quiet, 0.7152 * quiet, 0.0722 * quiet);
    return ColorFilter.matrix([
      r + keeps, g, b, 0, 0, //
      r, g + keeps, b, 0, 0, //
      r, g, b + keeps, 0, 0, //
      0, 0, 0, 1, 0, //
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final pair = avatarColorsFor(id);
    final background = _paler(
      theme.isDark
          ? Color.lerp(colors.onLight, pair.deep, 0.38)!
          : Color.lerp(colors.window, pair.deep, 0.24)!,
      quiet,
    );
    final foreground = Color.lerp(
      theme.isDark
          ? Color.lerp(colors.mixLight, pair.light, 0.70)!
          : Color.lerp(colors.mixDark, pair.deep, 0.50)!,
      colors.textMuted,
      quiet,
    )!;
    final picture = this.picture;
    final service = this.service;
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
        service == null &&
        !isSeveral &&
        !isEnd &&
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
    final result = ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            if (isSeveral) ...[
              PositionedDirectional(
                start: size * 0.13,
                end: -size * 0.13,
                top: -size * 0.07,
                bottom: size * 0.07,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color.lerp(background, ground ?? colors.pane, 0.25),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Positioned.fill(
                left: -2,
                right: -2,
                top: -2,
                bottom: -2,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ground ?? colors.pane,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
            // The ground is a circle by itself. Cutting costs time in a list,
            // so only a picture is cut.
            DecoratedBox(
              decoration: BoxDecoration(
                color: background,
                shape: BoxShape.circle,
              ),
              child: picture == null
                  ? face
                  : ClipOval(
                      child: quiet == 0
                          ? face
                          : ColorFiltered(
                              colorFilter: _grey(quiet),
                              child: face,
                            ),
                    ),
            ),
            if (MediaQuery.highContrastOf(context))
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.text),
                ),
              ),
            if (isLogo && !(isEnd && theme.isDark))
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.separator),
                ),
              ),
            // In the dark the edge of the pill goes on above the picture, or a
            // black one would have none. In the light its shadow is edge enough,
            // and a white line on a picture would be a flaw.
            if (isEnd && theme.isDark)
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colors.glassRim.first.color,
                    width: 0.5,
                  ),
                ),
              ),
            if (service != null)
              PositionedDirectional(
                end: isEnd ? -size * 0.145 : -3,
                bottom: isEnd ? size * 0.07 : -3,
                child: _signs(
                  service,
                  size * 0.2 + 9,
                  ground ??
                      (isEnd
                          ? Color.alphaBlend(colors.glass, colors.window)
                          : colors.pane),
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

  Widget _signs(ServiceLook service, double size, Color ground) {
    Widget sign(ServiceLook service) =>
        AppServiceBadge(service: service, size: size, ground: ground);
    if (others.isEmpty) return sign(service);
    // The first one lies on top, at the place that it has alone.
    final signs = [
      if (others.length > 1)
        _MoreServices(others.length - 1, size: size, ground: ground),
      sign(others.first),
      sign(service),
    ];
    // Each covers a part of the one before it.
    final step = size * 0.84;
    return SizedBox(
      width: size + step * (signs.length - 1),
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (i, sign) in signs.indexed)
            PositionedDirectional(start: step * i, top: 0, child: sign),
        ],
      ),
    );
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
      child: AppIcon(
        service.icon,
        size: size * 0.7,
        color: service.ink(colors),
      ),
    );
  }
}

/// How many more there are, in the place of a sign.
class _MoreServices extends StatelessWidget {
  const _MoreServices(this.count, {required this.size, required this.ground});

  final int count;
  final double size;
  final Color ground;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colors.textMuted,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: ground, spreadRadius: 2.5)],
      ),
      child: Text(
        '+$count',
        // The circle does not grow with the text.
        textScaler: TextScaler.noScaling,
        style: theme
            .text(
              size * 0.52,
              weight: FontWeight.w700,
              color: theme.colors.background,
            )
            .copyWith(letterSpacing: 0, height: 1),
      ),
    );
  }
}
