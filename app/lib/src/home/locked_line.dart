// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_controller.dart';
import '../shared/chat_texts.dart';

/// Whether all of [messages] are older than this device.
bool _areBefore(List<Message> messages) => messages.every(
  (m) => switch (m.content) {
    UndecryptableContent(:final isBeforeDevice) => isBeforeDevice,
    _ => false,
  },
);

/// Stands for a run of messages that cannot be read here. Says why if that is
/// known, and otherwise who wrote them and when the last one came.
class LockedLine extends StatelessWidget {
  const LockedLine({
    super.key,
    required this.chatId,
    required this.messages,
    required this.sharedNames,
    required this.now,
  });

  final String chatId;

  /// The oldest first.
  final List<Message> messages;
  final Set<String> sharedNames;
  final DateTime now;

  static const _mostNames = 3;

  String _writers(AppLocalizations texts) {
    final writers = {
      for (final m in messages)
        m.senderId: m.isMine
            ? texts.you
            : texts.personName(m.sender, shared: sharedNames),
    }.values;
    final names = writers.take(_mostNames).join(', ');
    final more = writers.length - _mostNames;
    return more > 0 ? texts.issueNamesMore(more, names) : names;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: theme.space(8)),
      child: Column(
        children: [
          Text(
            [
              texts.lockedRun(messages.length),
              _areBefore(messages)
                  ? texts.lockedBefore
                  : '${_writers(texts)} · '
                        '${texts.moment(context, messages.last.time, now)}',
            ].join('\n'),
            textAlign: TextAlign.center,
            style: theme.text(
              AppTextSizes.caption,
              color: theme.colors.textMuted,
            ),
          ),
          AppTextLink(
            label: texts.lockedMore,
            onPressed: () => showLockedDialog(context, chatId, messages),
          ),
        ],
      ),
    );
  }
}

void showLockedDialog(
  BuildContext context,
  String chatId,
  List<Message> messages,
) => unawaited(
  showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) =>
        LockedDialog(chatId: chatId, isBefore: _areBefore(messages)),
  ),
);

/// Why messages cannot be read here, and what can bring their keys.
class LockedDialog extends ConsumerWidget {
  const LockedDialog({super.key, required this.chatId, required this.isBefore});

  final String chatId;
  final bool isBefore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final isRefused = ref.watch(
      timelineProvider(chatId)
          .select((view) => view.state.bridge?.refusesOldKeys ?? false),
    );
    Widget words(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: AppTheme.of(context).text(AppTextSizes.body)),
    );
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: null,
      pages: [
        AppDialogPage(
          key: const ValueKey('locked'),
          title: texts.lockedTitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              words(isBefore ? texts.lockedWhyBefore : texts.lockedWhy),
              AppSectionLabel(texts.lockedOther, inset: 4),
              words(texts.lockedOtherText),
              if (isRefused) ...[
                AppSectionLabel(texts.lockedBridge, inset: 4),
                words(texts.lockedBridgeText),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
