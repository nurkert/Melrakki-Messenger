// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';

/// Why no page can be shown on this system.
enum WebLack {
  /// Its engine opens frames and forms outside of the allowed addresses
  /// without asking, and keeps something of a page that was closed. Android:
  /// see docs/prototypes/17-web-sign-in.md.
  engineIsTooOpen,

  /// Nobody has built it for this system yet.
  notBuilt,

  /// The engine is not installed, as can be on Linux.
  noEngine,

  /// iOS 15 and macOS 12 cannot keep a page from the microphone and the camera
  /// without a question of the system.
  systemIsTooOld,
}

/// What can be read from a page here.
enum WebReading {
  /// All cookies, also those that scripts cannot see.
  cookies,

  /// The headers of every request a page makes.
  headers,

  /// How the engine names itself.
  userAgent,

  /// What a script returns that was given to the page.
  scripts,
}

/// What the engine of this system can do. A fact to be asked for before
/// anything is offered, never found out by a page that fails.
@immutable
final class WebAbilities {
  const WebAbilities(this.reads) : lack = null;
  const WebAbilities.none(WebLack this.lack) : reads = const {};

  /// Everywhere on Apple systems: WebKit tells an app only of navigations.
  static const onApple = WebAbilities({
    WebReading.cookies,
    WebReading.userAgent,
    WebReading.scripts,
  });
  static const onLinux = WebAbilities({
    WebReading.cookies,
    WebReading.headers,
    WebReading.userAgent,
    WebReading.scripts,
  });

  /// Null if pages can be shown.
  final WebLack? lack;
  final Set<WebReading> reads;

  bool get showsPages => lack == null;

  /// For a system whose native side is not even asked. Null where it is.
  static WebAbilities? without(TargetPlatform platform) => switch (platform) {
    TargetPlatform.android => const WebAbilities.none(WebLack.engineIsTooOpen),
    TargetPlatform.windows ||
    TargetPlatform.fuchsia => const WebAbilities.none(WebLack.notBuilt),
    TargetPlatform.iOS || TargetPlatform.macOS || TargetPlatform.linux => null,
  };
}
