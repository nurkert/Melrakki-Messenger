// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/composer_bars.dart';

/// Another device wrote something else into the same chat. It stays until
/// somebody swaps or deletes: no time, no sending and no lock takes it away.
/// [field] is what is written now; without a text there is nothing to swap.
ComposerBar? otherDraftBar(
  WidgetRef ref,
  String chatId, {
  required TextEditingController field,
  required VoidCallback onSwapped,
}) {
  final drafts = ref.read(draftsProvider);
  final other = drafts.otherOf(chatId);
  if (other == null) return null;
  final texts = AppLocalizations.of(ref.context);
  void swap() {
    drafts.swap(chatId);
    onSwapped();
  }

  void show(BuildContext context) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (_) => OtherDraftDialog(chatId: chatId, onSwap: swap),
    ),
  );
  return (
    rank: BarRank.otherDraft,
    bar: AppComposerBar(
      id: 'other draft',
      name: texts.draftOther,
      room: 116,
      build: (context, {required isTight}) => isTight
          ? AppNoticeLine(
              icon: AppIcon(AppIcons.devices),
              text: texts.draftOtherLine,
              isTight: true,
              onPressed: () => show(context),
            )
          : AppNotice(
              icon: AppIcon(AppIcons.devices),
              title: texts.draftOther,
              text: _textOf(other).replaceAll(RegExp(r'\s+'), ' ').trim(),
              textLines: 2,
              actions: [
                ListenableBuilder(
                  listenable: field,
                  builder: (_, _) => AppButton(
                    label: field.text.trim().isEmpty
                        ? texts.draftTake
                        : texts.draftSwap,
                    onPressed: swap,
                  ),
                ),
                AppButton(
                  label: texts.menuDelete,
                  onPressed: () => show(context),
                ),
              ],
            ),
    ),
  );
}

/// With what waits behind an edit: that goes and comes along.
String _textOf(Draft draft) => [
  draft.text,
  ?draft.behind?.text,
].where((text) => text.trim().isNotEmpty).join('\n\n');

/// All of the other version, before it is taken or deleted for good.
class OtherDraftDialog extends ConsumerStatefulWidget {
  const OtherDraftDialog({
    super.key,
    required this.chatId,
    required this.onSwap,
  });

  final String chatId;
  final VoidCallback onSwap;

  @override
  ConsumerState<OtherDraftDialog> createState() => _OtherDraftDialogState();
}

class _OtherDraftDialogState extends ConsumerState<OtherDraftDialog> {
  /// Held, because news can come in the moment after a lock, when the providers
  /// are gone and no frame has taken this away yet.
  late final _drafts = ref.read(draftsProvider);
  late final StreamSubscription<String> _changes;
  late Draft? _shown = _other;

  Draft? get _other => _drafts.otherOf(widget.chatId);

  @override
  void initState() {
    super.initState();
    _changes = _drafts.changes.listen((chatId) {
      if (chatId != widget.chatId || !mounted) return;
      final other = _other;
      if (other != null) return setState(() => _shown = other);
      // Decided elsewhere, or the chat has gone.
      if (ModalRoute.of(context) case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  void _decide(VoidCallback action) {
    // Only about the text that somebody has seen.
    if (_other != _shown) return setState(() => _shown = _other);
    Navigator.pop(context);
    action();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final draft = _shown ?? const Draft('');
    final hasText = _drafts.of(widget.chatId).trim().isNotEmpty;
    final about = [
      if (hasText) texts.draftOtherWhy,
      if (draft.editOf != null)
        texts.draftOtherEdit
      else if (draft.replyTo != null)
        texts.draftOtherReply,
      if ((draft.threadId ?? draft.behind?.threadId) != null)
        texts.draftOtherThread,
    ].join(' ');
    return AppDialog(
      title: texts.draftOtherTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.menuDelete,
          kind: AppButtonKind.danger,
          onPressed: () => _decide(() => _drafts.dropOther(widget.chatId)),
        ),
        AppButton(
          label: hasText ? texts.draftSwap : texts.draftTake,
          autofocus: true,
          onPressed: () => _decide(widget.onSwap),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (about.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
              child: Text(
                about,
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(_textOf(draft), style: theme.text(AppTextSizes.body)),
          ),
        ],
      ),
    );
  }
}
