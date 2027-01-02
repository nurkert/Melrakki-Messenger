// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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
  /// With another one than [service] there is no sign: a thin ring around the
  /// picture has a part for each, see [AppServiceRing]. Nothing says so aloud
  /// here, so whoever uses it has to.
  final List<ServiceLook> others;
  final double size;

  /// The colour behind the avatar, for the ring around the badge.
  final Color? ground;

  /// Whether it is the round end of something as high as it is. The mark of a
  /// service stays within that height then, and stands a little further out.
  final bool isEnd;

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
    final services = {?service, ...others};
    final face = services.length < 2
        ? _face(context, size, service: service, isEnd: isEnd)
        // Within its size: every picture of a list is equally large, and
        // nothing reaches out of a row. On the edge of a title the ring would
        // look like a broken one of that.
        : AppServiceRing(
            services: [...services],
            size: size,
            inset: isEnd ? 3 : 0,
            builder: _face,
          );
    return label == null
        ? face
        : Semantics(image: true, label: label, child: face);
  }

  /// The circle itself, with the sign of one [service].
  Widget _face(
    BuildContext context,
    double size, {
    ServiceLook? service,
    bool isEnd = false,
  }) {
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
    return ExcludeSemantics(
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
                child: AppServiceBadge(
                  service: service,
                  size: size * 0.2 + 9,
                  ground:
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

/// A thin ring around the picture of somebody who is reached in several ways:
/// a part for each of [services], in its colour. The first begins at the top,
/// and the others follow clockwise.
///
/// It takes the place of signs, which would lie on the face. Whoever does not
/// see the colours reads the names in the title.
class AppServiceRing extends StatelessWidget {
  const AppServiceRing({
    super.key,
    required this.services,
    required this.size,
    this.inset = 0,
    required this.builder,
  });

  /// Each of them once.
  final List<ServiceLook> services;

  /// Of all of it, and how much of that stays free around the ring.
  final double size, inset;

  /// The picture, as large as it is told.
  final Widget Function(BuildContext context, double size) builder;

  /// What stays free inside of it.
  static const _space = 2.0;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    final width = MediaQuery.highContrastOf(context) ? 3.0 : 1.5;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _ServiceRing(
          [for (final service in services) service.color(colors)],
          width: width,
          inset: inset,
        ),
        child: Center(
          child: builder(context, size - 2 * (inset + width + _space)),
        ),
      ),
    );
  }
}

class _ServiceRing extends CustomPainter {
  const _ServiceRing(this.colors, {required this.width, required this.inset});

  final List<Color> colors;
  final double width, inset;

  /// Between two parts.
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final area = (Offset.zero & size).deflate(inset + width / 2);
    final part = 2 * math.pi / colors.length;
    final gap = _gap / (area.width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    for (final (i, color) in colors.indexed) {
      canvas.drawArc(
        area,
        -math.pi / 2 + i * part + gap / 2,
        part - gap,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_ServiceRing old) =>
      width != old.width ||
      inset != old.inset ||
      !listEquals(colors, old.colors);
}
