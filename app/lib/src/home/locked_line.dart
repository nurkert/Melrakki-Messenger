// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show BridgeSettings;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import 'bridge_compare.dart';

/// Whether all of [messages] are older than this device.
bool _areBefore(List<Message> messages) => messages.every(
  (m) => switch (m.content) {
    UndecryptableContent(:final isBeforeDevice) => isBeforeDevice,
    _ => false,
  },
);

/// Stands for a run of messages that cannot be read here, and says why if that
/// is known.
class LockedLine extends StatelessWidget {
  const LockedLine({super.key, required this.chatId, required this.messages});

  final String chatId;
  final List<Message> messages;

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
              if (_areBefore(messages)) texts.lockedBefore,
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
    final setting = isRefused
        ? BridgeSettings.sharesOldKeys(
            ref.read(accountProvider).identity?.userId ?? '',
          )
        : null;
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
              if (setting != null) ...[
                AppSectionLabel(texts.lockedBridge, inset: 4),
                words(texts.lockedBridgeText),
                const SizedBox(height: 10),
                AppFact(label: texts.unreachedSetting, value: setting),
                const SizedBox(height: 10),
                CopyButton(label: texts.unreachedCopySetting, text: setting),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
