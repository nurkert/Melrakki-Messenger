// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../tokens.g.dart';

/// How a service looks. Which services exist is decided in the bridges
/// package; one without a look of its own gets [other].
enum ServiceLook {
  matrix,
  whatsapp,
  signal,
  telegram,
  instagram,
  messenger,
  discord,
  linkedin,
  mail,
  other;

  /// The look of the service that the data call [id]. Never that of Matrix or of
  /// mail, whatever a bridge calls itself.
  static ServiceLook named(String id) =>
      const {
        whatsapp,
        signal,
        telegram,
        instagram,
        messenger,
        discord,
        linkedin,
      }.where((look) => look.name == id).firstOrNull ??
      other;

  /// That of Matrix is a drawing of our own, never its trademark.
  AppIconData get icon => switch (this) {
    matrix => AppIcons.matrix,
    whatsapp => AppIcons.whatsapp,
    signal => AppIcons.signal,
    telegram => AppIcons.telegram,
    instagram => AppIcons.instagram,
    messenger => AppIcons.messenger,
    discord => AppIcons.discord,
    linkedin => AppIcons.linkedin,
    mail => AppIcons.mail,
    other => AppIcons.link,
  };

  Color color(AppColors colors) => switch (this) {
    matrix => colors.matrix,
    whatsapp => colors.whatsapp,
    signal => colors.signal,
    telegram => colors.telegram,
    instagram => colors.instagram,
    messenger => colors.messenger,
    discord => colors.discord,
    linkedin => colors.linkedin,
    mail => colors.mail,
    other => colors.textMuted,
  };

  /// For the symbol on [color].
  Color ink(AppColors colors) =>
      this == other ? colors.background : colors.onColor;
}
