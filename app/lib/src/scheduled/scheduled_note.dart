// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import 'scheduled_providers.dart';

extension ScheduledTexts on AppLocalizations {
  /// What is wrong with [count] scheduled messages. Nothing about them.
  String scheduledTrouble(int count, {required bool areEarly}) =>
      areEarly ? scheduledEarly(count) : scheduledFailed(count);
}

/// Above the chats, as long as a scheduled message did not go out as planned
/// and nobody has decided about it. Leads to its chat.
class ScheduledNote extends ConsumerWidget {
  const ScheduledNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trouble = ref.watch(scheduledTroubleProvider);
    if (trouble.isEmpty) return const SizedBox();
    final texts = AppLocalizations.of(context);
    final chats = {for (final chat in ref.watch(chatsProvider)) chat.id};
    final chatId = trouble
        .map((message) => message.chatId)
        .where(chats.contains)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Semantics(
        liveRegion: true,
        hint: chatId == null ? null : texts.scheduledOpenChat,
        child: AppNoticeLine(
          icon: AppIcon(AppIcons.warning),
          tone: AppNoticeTone.warning,
          text: texts.scheduledTrouble(
            trouble.length,
            areEarly: trouble.every((m) => m.state == ScheduleState.sentEarly),
          ),
          onPressed: chatId == null
              ? null
              : () => ref.read(openChatProvider.notifier).open(chatId),
        ),
      ),
    );
  }
}
