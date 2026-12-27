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

/// Above the chats, as long as something is wrong with a scheduled message and
/// nobody has decided about it. Leads to its chat. Only the most important is
/// said, so that the chats keep their place.
class ScheduledNote extends ConsumerWidget {
  const ScheduledNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(hasScheduledNoteProvider)) return const SizedBox();
    final trouble = ref.watch(scheduledTroubleProvider);
    final plain = ref.watch(scheduledPlainProvider);
    final failed = [
      for (final message in trouble)
        if (message.state != ScheduleState.gone) message,
    ];
    final texts = AppLocalizations.of(context);
    final (messages, text) = failed.isNotEmpty
        ? (
            failed,
            texts.scheduledTrouble(
              failed.length,
              areEarly: failed.every((m) => m.state == ScheduleState.sentEarly),
            ),
          )
        : plain.isNotEmpty
        ? (plain, texts.scheduledPlain(plain.length))
        : (trouble, texts.scheduledGone(trouble.length));
    final chats = {for (final chat in ref.watch(chatsProvider)) chat.id};
    final chatId = messages
        .map((message) => message.chatId)
        .where(chats.contains)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: text,
        actions: [
          if (chatId != null)
            AppButton(
              label: texts.scheduledOpenChat,
              onPressed: () => ref.read(openChatProvider.notifier).open(chatId),
            ),
        ],
      ),
    );
  }
}
