// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart' show isTouchPlatform;
import 'package:app_vault/app_vault.dart' show KeyPlace;

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../media/attachment_texts.dart';
import 'protection.dart';

/// What it means to go without protection here, in one honest sentence.
String withoutProtectionText(AppLocalizations texts, KeyPlace place) =>
    switch (place) {
      KeyPlace.system when isTouchPlatform => texts.withoutPhone,
      KeyPlace.system => texts.withoutComputer,
      KeyPlace.file => texts.withoutFile(Brand.shortName),
    };

/// Title and text of the page after a change of the protection.
(String, String) saidOf(
  AppLocalizations texts,
  ProtectionNews news,
  String appName,
) {
  final before = news.wasAdding
      ? texts.protectKeyVoid
      : texts.unprotectStaysText;
  final reason = switch (news.outcome) {
    ProtectionOutcome.added => texts.protectDoneText(appName),
    ProtectionOutcome.removed => texts.unprotectDoneText(appName),
    ProtectionOutcome.stopped => texts.protectStopped,
    ProtectionOutcome.diskFull => texts.protectDiskFull(
      texts.fileSize(news.room),
    ),
    ProtectionOutcome.damaged => texts.protectDamaged,
    ProtectionOutcome.keyRefused => texts.protectRefused,
    ProtectionOutcome.busy => texts.protectBusy(appName),
    ProtectionOutcome.failed => texts.protectFailed,
  };
  return switch (news.outcome) {
    ProtectionOutcome.added => (texts.protectDoneTitle, reason),
    ProtectionOutcome.removed => (texts.unprotectDoneTitle, reason),
    _ => (
      news.wasAdding ? texts.protectNotTitle : texts.unprotectNotTitle,
      '$reason $before',
    ),
  };
}
