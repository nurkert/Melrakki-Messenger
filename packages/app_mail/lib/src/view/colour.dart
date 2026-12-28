// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

/// A colour as mails write them. Others, such as `lab()` or a variable, are not
/// understood on purpose.
final class Colour {
  const Colour(this.red, this.green, this.blue, [this.alpha = 1]);

  factory Colour._of(int value) =>
      Colour(value >> 16 & 255, value >> 8 & 255, value & 255);

  static const black = Colour(0, 0, 0);
  static const white = Colour(255, 255, 255);
  static const clear = Colour(0, 0, 0, 0);

  final num red;
  final num green;
  final num blue;
  final num alpha;

  /// [text] in small letters. Null if it is not understood.
  static Colour? read(String text) {
    if (text == 'transparent') return clear;
    if (_names[text] case final value?) return Colour._of(value);
    if (text.startsWith('#')) return _hex(text.substring(1));
    final parts = _rgb.firstMatch(text) ?? _spacedRgb.firstMatch(text);
    if (parts == null) return null;
    double channel(int index) => min(double.parse(parts[index]!), 255);
    final alpha = double.parse(parts[4] ?? '1') / (parts[5] == '%' ? 100 : 1);
    return Colour(channel(1), channel(2), channel(3), min(alpha, 1));
  }

  /// As `bgcolor` and the like have it. Null also for the odd ones, in which a
  /// browser still finds a colour.
  static Colour? ofAttribute(String text) =>
      read(text) ?? (_bareHex.hasMatch(text) ? _hex(text) : null);

  static Colour? _hex(String text) {
    if (!_hexOnly.hasMatch(text)) return null;
    final hex = text.length < 6
        ? text.split('').map((digit) => digit * 2).join()
        : text;
    final colour = Colour._of(int.parse(hex.substring(0, 6), radix: 16));
    return hex.length == 6
        ? colour
        : colour.faded(int.parse(hex.substring(6), radix: 16) / 255);
  }

  static final _hexOnly = RegExp(
    r'^(?:[0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$',
  );
  static final _bareHex = RegExp(r'^[0-9a-f]{6}$');
  static const _part = r'(\d{1,5}(?:\.\d{1,9})?|\.\d{1,9})';
  static final _rgb = RegExp(
    '^rgba?\\( ?$_part ?, ?$_part ?, ?$_part ?(?:, ?$_part(%?) ?)?\\)\$',
  );
  static final _spacedRgb = RegExp(
    '^rgba?\\( ?$_part $_part $_part ?(?:/ ?$_part(%?) ?)?\\)\$',
  );

  Colour faded(num opacity) => Colour(red, green, blue, alpha * opacity);

  Colour over(Colour below) => Colour(
    red * alpha + below.red * (1 - alpha),
    green * alpha + below.green * (1 - alpha),
    blue * alpha + below.blue * (1 - alpha),
  );

  double get _light {
    double linear(num channel) {
      final part = channel / 255;
      return part <= .03928
          ? part / 12.92
          : pow((part + .055) / 1.055, 2.4).toDouble();
    }

    return .2126 * linear(red) + .7152 * linear(green) + .0722 * linear(blue);
  }

  /// How far letters of this colour stand out from [below], as WCAG counts:
  /// from 1, not at all, to 21.
  double contrastOn(Colour below) {
    final one = over(below)._light;
    final other = below._light;
    return (max(one, other) + .05) / (min(one, other) + .05);
  }

  /// Whether one of the channels does, as with yellow on white: hard to read, but
  /// not hidden.
  bool differsFrom(Colour below) {
    final seen = over(below);
    return [
      seen.red - below.red,
      seen.green - below.green,
      seen.blue - below.blue,
    ].any((by) => by.abs() > 40);
  }

  @override
  bool operator ==(Object other) =>
      other is Colour &&
      other.red == red &&
      other.green == green &&
      other.blue == blue &&
      other.alpha == alpha;

  @override
  int get hashCode => Object.hash(red, green, blue, alpha);

  /// The names of CSS.
  static final _names = {
    for (final [name, value] in _written.split(' ').map((e) => e.split(':')))
      name: int.parse(value, radix: 16),
  };
  static const _written =
      'aliceblue:f0f8ff antiquewhite:faebd7 aqua:00ffff aquamarine:7fffd4 '
      'azure:f0ffff beige:f5f5dc bisque:ffe4c4 black:000000 '
      'blanchedalmond:ffebcd blue:0000ff blueviolet:8a2be2 brown:a52a2a '
      'burlywood:deb887 cadetblue:5f9ea0 chartreuse:7fff00 chocolate:d2691e '
      'coral:ff7f50 cornflowerblue:6495ed cornsilk:fff8dc crimson:dc143c '
      'cyan:00ffff darkblue:00008b darkcyan:008b8b darkgoldenrod:b8860b '
      'darkgray:a9a9a9 darkgreen:006400 darkgrey:a9a9a9 darkkhaki:bdb76b '
      'darkmagenta:8b008b darkolivegreen:556b2f darkorange:ff8c00 '
      'darkorchid:9932cc darkred:8b0000 darksalmon:e9967a darkseagreen:8fbc8f '
      'darkslateblue:483d8b darkslategray:2f4f4f darkslategrey:2f4f4f '
      'darkturquoise:00ced1 darkviolet:9400d3 deeppink:ff1493 '
      'deepskyblue:00bfff dimgray:696969 dimgrey:696969 dodgerblue:1e90ff '
      'firebrick:b22222 floralwhite:fffaf0 forestgreen:228b22 fuchsia:ff00ff '
      'gainsboro:dcdcdc ghostwhite:f8f8ff gold:ffd700 goldenrod:daa520 '
      'gray:808080 green:008000 greenyellow:adff2f grey:808080 honeydew:f0fff0 '
      'hotpink:ff69b4 indianred:cd5c5c indigo:4b0082 ivory:fffff0 khaki:f0e68c '
      'lavender:e6e6fa lavenderblush:fff0f5 lawngreen:7cfc00 '
      'lemonchiffon:fffacd lightblue:add8e6 lightcoral:f08080 lightcyan:e0ffff '
      'lightgoldenrodyellow:fafad2 lightgray:d3d3d3 lightgreen:90ee90 '
      'lightgrey:d3d3d3 lightpink:ffb6c1 lightsalmon:ffa07a '
      'lightseagreen:20b2aa lightskyblue:87cefa lightslategray:778899 '
      'lightslategrey:778899 lightsteelblue:b0c4de lightyellow:ffffe0 '
      'lime:00ff00 limegreen:32cd32 linen:faf0e6 magenta:ff00ff maroon:800000 '
      'mediumaquamarine:66cdaa mediumblue:0000cd mediumorchid:ba55d3 '
      'mediumpurple:9370db mediumseagreen:3cb371 mediumslateblue:7b68ee '
      'mediumspringgreen:00fa9a mediumturquoise:48d1cc mediumvioletred:c71585 '
      'midnightblue:191970 mintcream:f5fffa mistyrose:ffe4e1 moccasin:ffe4b5 '
      'navajowhite:ffdead navy:000080 oldlace:fdf5e6 olive:808000 '
      'olivedrab:6b8e23 orange:ffa500 orangered:ff4500 orchid:da70d6 '
      'palegoldenrod:eee8aa palegreen:98fb98 paleturquoise:afeeee '
      'palevioletred:db7093 papayawhip:ffefd5 peachpuff:ffdab9 peru:cd853f '
      'pink:ffc0cb plum:dda0dd powderblue:b0e0e6 purple:800080 '
      'rebeccapurple:663399 red:ff0000 rosybrown:bc8f8f royalblue:4169e1 '
      'saddlebrown:8b4513 salmon:fa8072 sandybrown:f4a460 seagreen:2e8b57 '
      'seashell:fff5ee sienna:a0522d silver:c0c0c0 skyblue:87ceeb '
      'slateblue:6a5acd slategray:708090 slategrey:708090 snow:fffafa '
      'springgreen:00ff7f steelblue:4682b4 tan:d2b48c teal:008080 '
      'thistle:d8bfd8 tomato:ff6347 turquoise:40e0d0 violet:ee82ee '
      'wheat:f5deb3 white:ffffff whitesmoke:f5f5f5 yellow:ffff00 '
      'yellowgreen:9acd32';
}
