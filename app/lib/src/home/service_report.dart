// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_controller.dart';
import '../shared/chat_texts.dart';
import 'composer_bars.dart';
import 'reach_note.dart';

/// Several messages that the service behind a chat has not taken: one line for
/// all of them. A single one says it itself.
ComposerBar? notTakenBar(WidgetRef ref, String chatId) {
  final (count, service) = ref.watch(
    timelineProvider(chatId)
        .select((view) => (view.notTaken.length, view.state.bridge?.service)),
  );
  if (count < 2) return null;
  final texts = AppLocalizations.of(ref.context);
  final title = texts.serviceSeveral(count, service ?? texts.anotherService);
  return noticeBar(
    BarRank.notSent,
    id: 'not taken',
    icon: AppIcons.warning,
    tone: AppNoticeTone.warning,
    title: title,
    text: title,
    showsTitle: false,
    ways: [
      (
        label: texts.retry,
        go: () {
          // Those of this moment, each of them once.
          final view = ref.read(timelineProvider(chatId));
          unawaited(
            ref.read(timelineProvider(chatId).notifier).sendAgain([
              for (final message in view.notTaken) message.id,
            ]),
          );
        },
      ),
    ],
  );
}

/// Why a message, its deletion or its change [changeId] is not at the service,
/// and what helps.
class ServiceReportDialog extends ConsumerWidget {
  const ServiceReportDialog({
    super.key,
    required this.chatId,
    required this.messageKey,
    this.changeId,
  });

  final String chatId;
  final String messageKey;
  final String? changeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final style = AppTheme.of(context).text(AppTextSizes.body);
    final view = ref.watch(timelineProvider(chatId));
    final message = view.find(messageKey);
    final bridge = view.state.bridge;
    final service = bridge?.service ?? texts.anotherService;
    final change = message?.pending
        .where((change) => change.id == changeId)
        .firstOrNull;
    final report = changeId == null ? message?.report : change?.report;
    // It has arrived meanwhile, or was sent again.
    if (message == null || report == null || !report.isFailure) {
      return AppDialog(
        title: texts.whyButton,
        closeLabel: texts.close,
        child: Text(switch (report?.answer) {
          ServiceAnswer.trying => texts.whyTrying(service),
          _ => texts.unreachedDone,
        }, style: style),
      );
    }
    final isDeaf = bridge?.isDeaf ?? false;
    final timeline = ref.read(timelineProvider(chatId).notifier);
    final again = change != null
        ? report.helpsAgain
              ? () => timeline.retry(change.id)
              : null
        : view.canTryAgain(message)
        ? () => timeline.sendAgain([message.id])
        : null;
    return AppDialog(
      title: change != null
          ? texts.changeProblem(change, bridge)
          : texts.reported(message, bridge)!,
      closeLabel: texts.close,
      actions: [
        // Without the keys the next one would end the same way.
        if (isDeaf)
          AppButton(
            label: texts.unreachedHelp,
            kind: AppButtonKind.primary,
            onPressed: () => unawaited(
              showAppDialog<void>(
                context,
                closeLabel: texts.close,
                builder: (_) => ReachDialog(chatId: chatId),
              ),
            ),
          )
        else if (again != null)
          AppButton(
            label: texts.retry,
            kind: AppButtonKind.primary,
            onPressed: () {
              Navigator.pop(context);
              unawaited(again());
            },
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            change != null
                ? texts.whyNotChanged(report, service)
                : message.content is RedactedContent
                ? report.answer == ServiceAnswer.unsure
                      ? texts.whyKeptUnsure(service)
                      : texts.whyKept(service)
                : texts.whyNotThere(report, service),
            style: style,
          ),
          if (report.words case final words?) ...[
            const SizedBox(height: 18),
            AppSectionLabel(texts.technical),
            AppFact(label: service, value: words),
          ],
        ],
      ),
    );
  }
}
