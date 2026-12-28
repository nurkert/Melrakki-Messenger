// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'scheduled_providers.dart';

/// What this device has scheduled, all of it or only in one chat: how many the
/// server may send, and how many it does not have. Of the first, how many the
/// user has cancelled or changed without an answer of the server.
({int atServer, int notThere, int cancelling, int changing}) scheduledFromHere(
  List<ScheduledMessage> all, {
  String? chatId,
}) {
  final here = [
    for (final message in all)
      if (message.isFromHere && (chatId == null || message.chatId == chatId))
        message,
  ];
  int count(bool Function(ScheduledMessage message) isMeant) =>
      here.where(isMeant).length;
  return (
    atServer: count((m) => m.mayGoOut),
    notThere: count((m) => !m.mayGoOut),
    cancelling: count((m) => m.state == ScheduleState.cancelling),
    changing: count((m) => m.state == ScheduleState.replacing),
  );
}

/// What becomes of the scheduled messages before this device lets go of them,
/// because the user signs out or takes a chat from it. Part of the question
/// about that. Empty if there are none.
class ScheduledBeforeEnding extends ConsumerWidget {
  const ScheduledBeforeEnding({
    super.key,
    required this.cancels,
    required this.onChanged,
    this.chatId,
    this.hasFailed = false,
  });

  /// Whether they are cancelled first. The server sends them otherwise, as the
  /// user has asked it to once.
  final bool cancels;

  /// Null while something is done.
  final ValueChanged<bool>? onChanged;

  /// Only those of this chat.
  final String? chatId;

  /// Whether the server has not confirmed that they are cancelled.
  final bool hasFailed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final (:atServer, :notThere, :cancelling, :changing) = scheduledFromHere(
      ref.watch(scheduledProvider),
      chatId: chatId,
    );
    if (atServer + notThere == 0) return const SizedBox();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (atServer > 0) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              texts.scheduledWhatNow(atServer),
              style: AppTheme.of(context)
                  .text(AppTextSizes.body, weight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 8),
          AppChoices<bool>(
            label: texts.scheduledWhatNow(atServer),
            value: cancels,
            onChanged: onChanged,
            choices: [
              (
                value: false,
                title: texts.scheduledStillSend,
                text: texts.scheduledStillSendText,
              ),
              (
                value: true,
                title: texts.scheduledNotSend,
                text: texts.scheduledNotSendText,
              ),
            ],
          ),
          for (final text in [
            if (!cancels && cancelling > 0)
              texts.scheduledStillCancelling(cancelling),
            if (!cancels && changing > 0)
              texts.scheduledStillChanging(changing),
          ]) ...[
            const SizedBox(height: 10),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              isNews: true,
              text: text,
            ),
          ],
          if (hasFailed && cancels) ...[
            const SizedBox(height: 10),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              isNews: true,
              text: texts.scheduledNotAllCancelled(texts.scheduledStillSend),
            ),
          ],
        ],
        if (notThere > 0) ...[
          const SizedBox(height: 14),
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.scheduledNotConfirmed(notThere),
          ),
        ],
      ],
    );
  }
}
