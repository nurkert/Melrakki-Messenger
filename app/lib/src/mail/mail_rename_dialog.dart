// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

Future<void> openMailRename(BuildContext context, MailTalk talk) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => MailRenameDialog(talk),
    );

/// What the user calls a conversation by mail. What its senders call themselves
/// and their addresses stand below, so that no name hides who really writes.
class MailRenameDialog extends ConsumerStatefulWidget {
  const MailRenameDialog(this.talk, {super.key});

  final MailTalk talk;

  @override
  ConsumerState<MailRenameDialog> createState() => _MailRenameDialogState();
}

class _MailRenameDialogState extends ConsumerState<MailRenameDialog> {
  late final _name = TextEditingController(text: widget.talk.ownName ?? '');
  bool _isBusy = false;

  /// So many addresses stand below.
  static const _mostAddresses = 4;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    final name = cleanName(_name.text, longest: 100).trim();
    final isDone = await ref
        .read(mailToastProvider.notifier)
        .rename(widget.talk, name.isEmpty ? null : name);
    if (!mounted) return;
    if (isDone) return Navigator.pop(context);
    setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final talk = widget.talk;
    final claimed = texts.mailClaimedName(talk);
    final hidden = talk.addresses.length - _mostAddresses;
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: null,
        pages: [
          AppDialogPage(
            key: const ValueKey('rename'),
            title: texts.mailRename,
            actions: [
              AppButton(
                label: texts.save,
                kind: AppButtonKind.primary,
                busy: _isBusy,
                onPressed: () => unawaited(_save()),
              ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTextField(
                  label: texts.groupName,
                  controller: _name,
                  placeholder: claimed,
                  hint: texts.mailRenameHint,
                  autofocus: true,
                  capitalization: TextCapitalization.sentences,
                  action: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_save()),
                ),
                AppSectionLabel(texts.mailRenameReal, inset: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    [
                      ?talk.claimedName == null ? null : claimed,
                      for (final address in talk.addresses.take(_mostAddresses))
                        readableAddress(address),
                      if (hidden > 0) texts.mailMoreAddresses(hidden),
                    ].join('\n'),
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
