// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'scheduled_dialog.dart';
import 'scheduled_providers.dart';

extension ScheduledTexts on AppLocalizations {
  /// What is wrong with [count] scheduled messages. Nothing about them.
  String scheduledTrouble(int count, {required bool areEarly}) =>
      areEarly ? scheduledEarly(count) : scheduledFailed(count);

  /// The most important thing that is wrong with scheduled messages: first what
  /// did not go out, then what waits unencrypted, then what is gone. Null if
  /// there is nothing. If it [isShort], the rest is said behind it.
  String? scheduledWarning({
    required List<ScheduledMessage> trouble,
    required List<ScheduledMessage> plain,
    bool isShort = false,
  }) {
    final failed = [
      for (final message in trouble)
        if (message.state != ScheduleState.gone) message,
    ];
    return failed.isNotEmpty
        ? scheduledTrouble(
            failed.length,
            areEarly: failed.every((m) => m.state == ScheduleState.sentEarly),
          )
        : plain.isNotEmpty
        ? (isShort ? scheduledBarPlain : scheduledPlain)(plain.length)
        : trouble.isNotEmpty
        ? (isShort ? scheduledBarGone : scheduledGone)(trouble.length)
        : null;
  }
}

/// Above the chats, as long as something is wrong with a scheduled message and
/// nobody has decided about it. Leads to the list. Only the most important is
/// said, so that the chats keep their place.
class ScheduledNote extends ConsumerWidget {
  const ScheduledNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(hasScheduledNoteProvider)) return const SizedBox();
    final texts = AppLocalizations.of(context);
    final said = texts.scheduledWarning(
      trouble: ref.watch(scheduledTroubleProvider),
      plain: ref.watch(scheduledPlainProvider),
    );
    if (said == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: said,
        actions: [
          AppButton(
            label: texts.scheduledShow,
            onPressed: () => unawaited(openScheduled(context)),
          ),
        ],
      ),
    );
  }
}
