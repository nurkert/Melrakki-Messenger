// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';

import '../../l10n/generated/app_localizations.dart';

/// What has to be done between the first start and the chats. Each part colours
/// the lane of the tail with its place here, whether the ones before it are
/// done or not.
enum StartPart {
  /// Everything on this device is protected by a passphrase.
  passphrase,

  /// There is a way back if the passphrase is forgotten.
  key,

  /// The Matrix account.
  account,

  /// This device is confirmed.
  identity;

  /// For a screen reader.
  String say(AppLocalizations texts) =>
      texts.stepOf(index + 1, StartPart.values.length);
}

/// The landscape with everything in [done].
AppPlaceScene startScene(
  Set<StartPart> done, {
  AppFoxLook look = AppFoxLook.sheet,
  bool isShy = false,
}) => AppPlaceScene(
  lanes: [for (final part in StartPart.values) done.contains(part)],
  look: look,
  isShy: isShy,
);

/// Everything is locked, or cannot be opened: only the sign of the app.
const closed = AppPlaceScene.sign();
