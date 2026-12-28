// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../media/attachment_texts.dart';
import '../media/sound_views.dart';

/// What the service behind a chat does not take, and what happens instead. Only
/// a service that the user has confirmed limits anything, so it has a name.
extension AbilityTexts on AppLocalizations {
  String editBarrierOf(EditBarrier barrier, ChatAbilities abilities) {
    final service = abilities.service ?? '';
    return switch (barrier) {
      EditBarrier.tooOld => abilityEditOld(
        service,
        spokenLength(abilities.editsFor!),
      ),
      EditBarrier.tooOften => abilityEditOften(service),
      EditBarrier.never => abilityEditNever(service),
    };
  }

  /// Of how much a service takes in one message.
  String mostSigns(ChatAbilities abilities) => abilityTextLongText(
    abilities.service ?? '',
    NumberFormat.decimalPattern(localeName).format(abilities.longestText),
  );

  /// For words outside of the field that are too long by [excess].
  String tooLongBy(int excess, ChatAbilities abilities) =>
      '${abilityTextLong(excess)}. ${mostSigns(abilities)}';

  /// Why a file cannot go, or null.
  String? fileBarrierOf(FilePlan plan, ChatAbilities abilities) {
    final service = abilities.service ?? '';
    return switch (plan.barrier) {
      null => null,
      FileBarrier.tooLarge => abilityTooLarge(service, fileSize(plan.largest!)),
      FileBarrier.tooLong => abilityTooLong(
        service,
        spokenLength(plan.longest!),
      ),
      FileBarrier.notTaken => abilityNotTaken(service),
    };
  }

  /// Who says what can be done in a chat.
  String abilitiesFrom(ChatAbilities abilities) => switch (abilities.source) {
    AbilitySource.bridge => technicalAbilitiesSaid(abilities.service ?? ''),
    AbilitySource.known => technicalAbilitiesKnown(abilities.note ?? ''),
    _ => technicalAbilitiesUnsaid,
  };
}
