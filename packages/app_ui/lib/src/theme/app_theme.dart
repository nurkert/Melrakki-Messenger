// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../tokens.g.dart';

/// The ground of what the user has written themself.
enum AppOwnBubbles {
  /// Northern lights across the screen.
  lights,
  green,
  indigo,

  /// Black in the light mode, white in the dark one.
  plain,
}

/// What a person sets under "Appearance". Factors apply on top of all tokens.
@immutable
final class AppearanceSettings {
  const AppearanceSettings({
    this.brightness,
    this.textScale = 1,
    this.radiusScale = 1,
    this.density = 1,
    this.reduceMotion = false,
    this.reduceTransparency = false,
  }) : assert(textScale > 0 && radiusScale >= 0 && density > 0);

  /// Null follows the system.
  final Brightness? brightness;
  final double textScale;
  final double radiusScale;

  /// Row spacing: below 1 is tighter.
  final double density;
  final bool reduceMotion;
  final bool reduceTransparency;

  @override
  bool operator ==(Object other) =>
      other is AppearanceSettings &&
      brightness == other.brightness &&
      textScale == other.textScale &&
      radiusScale == other.radiusScale &&
      density == other.density &&
      reduceMotion == other.reduceMotion &&
      reduceTransparency == other.reduceTransparency;

  @override
  int get hashCode => Object.hash(
    brightness,
    textScale,
    radiusScale,
    density,
    reduceMotion,
    reduceTransparency,
  );
}

/// The design values for this place in the tree: tokens combined with the
/// person's settings and those of the system. Components read nothing else.
@immutable
final class AppThemeData {
  const AppThemeData({
    this.brightness = Brightness.light,
    this.radiusScale = 1,
    this.density = 1,
    this.reduceMotion = false,
    this.reduceTransparency = false,
    this.isOverLights = false,
    this.ownBubbles = AppOwnBubbles.lights,
    this.isOnOwn = false,
  });

  final Brightness brightness;
  final double radiusScale;
  final double density;
  final bool reduceMotion;
  final bool reduceTransparency;

  /// Whether the northern lights can be behind this place: then quiet and
  /// green words stand out more, see [AppOverLights].
  final bool isOverLights;

  final AppOwnBubbles ownBubbles;

  /// Whether this place is on the coloured ground of an own message, see
  /// [AppOnAccent].
  final bool isOnOwn;

  AppThemeData _with({
    Brightness? brightness,
    bool? isOverLights,
    AppOwnBubbles? ownBubbles,
    bool? isOnOwn,
  }) => AppThemeData(
    brightness: brightness ?? this.brightness,
    radiusScale: radiusScale,
    density: density,
    reduceMotion: reduceMotion,
    reduceTransparency: reduceTransparency,
    isOverLights: isOverLights ?? this.isOverLights,
    ownBubbles: ownBubbles ?? this.ownBubbles,
    isOnOwn: isOnOwn ?? this.isOnOwn,
  );

  /// From the top of the screen to its bottom, or only one. Without motion the
  /// colour does not change while somebody scrolls.
  List<Color> get ownGrounds => switch (ownBubbles) {
    AppOwnBubbles.lights when reduceMotion => [AppOwnColors.lights[1]],
    AppOwnBubbles.lights => AppOwnColors.lights,
    AppOwnBubbles.green => const [AppOwnColors.green],
    AppOwnBubbles.indigo => const [AppOwnColors.indigo],
    AppOwnBubbles.plain => [colors.accent],
  };

  /// The ground of an own reaction. It belongs to the own bubbles and is the same
  /// wherever on the screen it stands.
  Color get ownReaction => ownGrounds.first;

  /// For words on an own bubble.
  Color get ownText =>
      ownBubbles == AppOwnBubbles.plain ? colors.onAccent : AppColors.own.text;

  /// For quiet words there. The muted colour would be hard to read.
  Color get ownMuted => ownBubbles == AppOwnBubbles.plain
      ? colors.onAccent.withValues(alpha: 0.78)
      : AppColors.own.textMuted;

  /// For a surface there, such as that of a quote.
  Color get ownQuote => ownBubbles == AppOwnBubbles.plain
      ? colors.quoteOnAccent
      : AppColors.own.quoteOnAccent;

  bool get isDark => brightness == Brightness.dark;

  AppColors get colors => switch ((isDark, isOverLights)) {
    _ when isOnOwn => AppColors.own,
    (false, false) => AppColors.light,
    (true, false) => AppColors.dark,
    (false, true) => AppColors.lightOver,
    (true, true) => AppColors.darkOver,
  };

  /// One of [AppRadii]. A full radius stays full at every setting.
  BorderRadius radius(double token) => BorderRadius.circular(
    token == AppRadii.full ? token : token * radiusScale,
  );

  /// One of the shadows in [AppColors], without its inset layers.
  List<BoxShadow> shadow(List<TokenShadow> token) => [
    for (final s in token)
      if (!s.inset)
        BoxShadow(
          color: s.color,
          offset: Offset(s.x, s.y),
          blurRadius: s.blur,
          spreadRadius: s.spread,
        ),
  ];

  double space(double value) => value * density;

  /// One of [AppDurations], or nothing with reduced motion.
  Duration duration(Duration token) => reduceMotion ? Duration.zero : token;

  /// A text style from [AppTextSizes]. The text scale comes from [MediaQuery],
  /// so the system's setting always counts too.
  TextStyle text(double size, {FontWeight? weight, Color? color}) => TextStyle(
    fontSize: size,
    fontWeight: weight ?? FontWeight.w400,
    color: color ?? colors.text,
    // Large text needs tighter lines and letters than small text.
    height: size >= AppTextSizes.heading ? 1.2 : 1.4,
    letterSpacing: size >= AppTextSizes.large ? size * -0.02 : 0,
    decoration: TextDecoration.none,
  );

  @override
  bool operator ==(Object other) =>
      other is AppThemeData &&
      brightness == other.brightness &&
      radiusScale == other.radiusScale &&
      density == other.density &&
      reduceMotion == other.reduceMotion &&
      reduceTransparency == other.reduceTransparency &&
      isOverLights == other.isOverLights &&
      ownBubbles == other.ownBubbles &&
      isOnOwn == other.isOnOwn;

  @override
  int get hashCode => Object.hash(
    brightness,
    radiusScale,
    density,
    reduceMotion,
    reduceTransparency,
    isOverLights,
    ownBubbles,
    isOnOwn,
  );
}

/// Provides [AppThemeData] to everything below.
class AppTheme extends StatelessWidget {
  const AppTheme({
    super.key,
    this.settings = const AppearanceSettings(),
    required this.child,
  });

  final AppearanceSettings settings;
  final Widget child;

  static AppThemeData of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ThemeScope>();
    assert(scope != null, 'AppTheme is missing above this widget');
    return scope!.data;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final data = AppThemeData(
      brightness: settings.brightness ?? media.platformBrightness,
      radiusScale: settings.radiusScale,
      density: settings.density,
      // Either side can ask for less; neither can overrule the other.
      reduceMotion: settings.reduceMotion || media.disableAnimations,
      reduceTransparency: settings.reduceTransparency || media.highContrast,
    );
    return MediaQuery(
      data: media.copyWith(
        textScaler: _CombinedScaler(media.textScaler, settings.textScale),
      ),
      child: _ThemeScope(
        data: data,
        child: DefaultTextStyle.merge(
          style: data.text(AppTextSizes.body),
          child: child,
        ),
      ),
    );
  }
}

/// What stands on the northern lights. Their ground changes, so words that are
/// quiet or green have colours of their own there.
class AppOverLights extends StatelessWidget {
  const AppOverLights({super.key, this.isOn = true, required this.child});

  /// Whether they are there now.
  final bool isOn;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return _ThemeScope(
      data: theme._with(
        // Without them the ground is the one that every colour is made for.
        isOverLights: isOn && !theme.reduceTransparency,
      ),
      child: child,
    );
  }
}

/// Gives own bubbles below it the ground that the user has chosen.
class AppOwnBubblesScope extends StatelessWidget {
  const AppOwnBubblesScope({
    super.key,
    required this.value,
    required this.child,
  });

  final AppOwnBubbles value;
  final Widget child;

  @override
  Widget build(BuildContext context) => _ThemeScope(
    data: AppTheme.of(context)._with(ownBubbles: value),
    child: child,
  );
}

/// What stands on the ground of an own message. Where that is black in the light
/// mode and white in the dark one, the colours of the other mode belong on it,
/// and on a coloured one those that are made for it.
class AppOnAccent extends StatelessWidget {
  const AppOnAccent({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return _ThemeScope(
      data: theme.ownBubbles == AppOwnBubbles.plain
          ? theme._with(
              brightness: theme.isDark ? Brightness.light : Brightness.dark,
              isOverLights: false,
            )
          : theme._with(
              brightness: Brightness.dark,
              isOverLights: false,
              isOnOwn: true,
            ),
      child: child,
    );
  }
}

class _ThemeScope extends InheritedWidget {
  const _ThemeScope({required this.data, required super.child});

  final AppThemeData data;

  @override
  bool updateShouldNotify(_ThemeScope old) => data != old.data;
}

/// The system's text scale, which may not be linear, times our own factor.
final class _CombinedScaler extends TextScaler {
  const _CombinedScaler(this.system, this.factor);

  final TextScaler system;
  final double factor;

  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _CombinedScaler &&
      system == other.system &&
      factor == other.factor;

  @override
  int get hashCode => Object.hash(system, factor);
}

/// [style] with letters that are all as wide, for keys and for source.
TextStyle inFixedWidth(TextStyle style) => style.copyWith(
  fontFamily: 'Menlo',
  fontFamilyFallback: const [
    'Consolas',
    'DejaVu Sans Mono',
    'Liberation Mono',
    'monospace',
  ],
);
