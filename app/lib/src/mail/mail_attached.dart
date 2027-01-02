// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import 'mail_item_view.dart' show MailFileRow;
import 'mail_providers.dart';
import 'mail_reading.dart';
import 'mail_texts.dart';

/// Opens a mail that is attached to another one in the reading view. [raw] are
/// its bytes, and [depth] is how many mails were opened to get here. [onSave]
/// hands it out as a file.
Future<void> openAttachedMail(
  BuildContext context,
  Uint8List raw, {
  required int depth,
  required bool isSpam,
  required VoidCallback onSave,
}) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) =>
      AttachedMail(raw: raw, depth: depth, isSpam: isSpam, onSave: onSave),
);

/// A mail within a mail. Whoever attached it could have written anything into
/// it, and nobody looks who sent it, so its sender always has a word beside it.
class AttachedMail extends ConsumerStatefulWidget {
  const AttachedMail({
    super.key,
    required this.raw,
    required this.depth,
    required this.isSpam,
    required this.onSave,
  });

  final Uint8List raw;
  final int depth;
  final bool isSpam;
  final VoidCallback onSave;

  @override
  ConsumerState<AttachedMail> createState() => _AttachedMailState();
}

class _AttachedMailState extends ConsumerState<AttachedMail> {
  ViewedMail? _viewed;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    setState(() => _viewed = null);
    final known = ref.read(mailDeskProvider)?.knownDomains ?? const <String>[];
    final viewed = await ref.read(readsMailProvider)(widget.raw, known);
    if (mounted) setState(() => _viewed = viewed);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final viewed = _viewed;
    final content = switch (viewed?.mail) {
      final MailContent content => content,
      _ => null,
    };
    final from = content?.head.author;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: null,
      pages: [
        AppDialogPage(
          key: const ValueKey('attached'),
          title: texts.mailSubject(content?.head.subject ?? ''),
          isList: true,
          actions: [AppButton(label: texts.mailSave, onPressed: widget.onSave)],
          child: viewed == null
              ? const SizedBox(
                  height: 240,
                  child: Center(child: AppLateSpinner()),
                )
              : MailReading(
                  viewed: viewed,
                  raw: widget.raw,
                  isSpam: widget.isSpam,
                  loadPicture: ref.read(loadMailPictureProvider),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  onAgain: () => unawaited(_read()),
                  above: [
                    if (from != null)
                      Text(
                        texts.mailSender(MailContact(from.address, from.name)),
                        style: theme.text(AppTextSizes.body),
                      ),
                    if (content?.head.date case final date?)
                      Text(
                        texts.moment(context, date.toLocal(), clockTime()),
                        style: theme.text(
                          AppTextSizes.small,
                          color: theme.colors.textMuted,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: AppNotice(
                        icon: AppIcon(AppIcons.info),
                        text: texts.mailAttachedText,
                      ),
                    ),
                  ],
                  below: [
                    for (final file in content?.files ?? const <MailFile>[])
                      if (file.place == FilePlace.attached)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: MailFileRow(
                            file,
                            raw: widget.raw,
                            depth: widget.depth + 1,
                            isSpam: widget.isSpam,
                          ),
                        ),
                  ],
                ),
        ),
      ],
    );
  }
}
