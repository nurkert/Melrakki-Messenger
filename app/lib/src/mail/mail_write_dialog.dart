// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../start/local_store.dart';
import 'mail_accounts_dialog.dart';
import 'mail_files.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// Writes to [address], or first adds an account if there is none yet.
Future<void> writeMail(
  BuildContext context,
  WidgetRef ref, {
  String address = '',
}) async {
  final desk = ref.read(mailDeskProvider);
  if (desk == null) return;
  if (desk.accounts.isEmpty) {
    await openMailAccounts(context);
    if (!context.mounted || desk.accounts.isEmpty) return;
  }
  final waiting = ref.read(waitingFilesProvider);
  await showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => MailWriteDialog(address: address),
  );
  // Somebody has closed it. When a phone covers the app this never comes, and
  // the files bring the dialog back.
  if (waiting.value?.chatId == newMailFiles) waiting.clear();
}

/// In the dialog for a new chat, once a mail address is typed: the way to write
/// a mail to it. Nothing where the app has no mail.
class MailWish extends ConsumerWidget {
  const MailWish(this.typed, {super.key, required this.onDone});

  final String typed;

  /// A mail was written, and its conversation is open.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final address = mailAddressIn(typed);
    if (address == null && typed.trim().isNotEmpty ||
        ref.watch(mailDeskProvider) == null ||
        address == null &&
            ref.watch(mailNowProvider.select((now) => now.accounts.isEmpty))) {
      return const SizedBox();
    }
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.mail,
      title: address == null
          ? texts.mailWrite
          : texts.mailWriteTo(shownAddress(address)),
      onPressed: () async {
        final before = ref.read(openChatProvider);
        await writeMail(context, ref, address: address ?? '');
        if (context.mounted && ref.read(openChatProvider) != before) onDone();
      },
    );
  }
}

/// What was typed for a new mail that nobody has sent yet. It is in the vault:
/// a phone closes everything when somebody looks something up elsewhere.
final class NewMailInput {
  NewMailInput(this._store);

  final LocalStore _store;
  static final _name = mailDraftName('new');

  (String to, String subject, String text) get typed {
    final lines = (_store[_name] ?? '').split('\n');
    return lines.length < 3
        ? ('', '', '')
        : (lines[0], lines[1], lines.skip(2).join('\n'));
  }

  void keep(String to, String subject, String text) => _store[_name] =
      '$to$subject$text'.isEmpty ? null : '$to\n$subject\n$text';
}

class MailWriteDialog extends ConsumerStatefulWidget {
  const MailWriteDialog({super.key, this.address = ''});

  final String address;

  @override
  ConsumerState<MailWriteDialog> createState() => _MailWriteDialogState();
}

class _MailWriteDialogState extends ConsumerState<MailWriteDialog>
    with MailFiles {
  @override
  String get filesFor => newMailFiles;

  late final _input = NewMailInput(ref.read(localStoreProvider));
  late final _kept = _input.typed;
  late final _to = TextEditingController(
    text: widget.address.isEmpty ? _kept.$1 : widget.address,
  );
  late final _subject = TextEditingController(text: _kept.$2);
  late final _text = TextEditingController(text: _kept.$3);
  late String _account = ref.read(mailDeskProvider)!.accounts.first.id;
  final _subjectFocus = FocusNode();
  bool _isChecked = false;
  bool _isBusy = false;

  /// "No subject" was said, so the next press means it.
  bool _wasTold = false;
  MailFailure? _failure;

  @override
  void initState() {
    super.initState();
    for (final one in [_to, _subject, _text]) {
      one.addListener(_keep);
    }
  }

  @override
  void dispose() {
    for (final one in [_to, _subject, _text]) {
      one.dispose();
    }
    _subjectFocus.dispose();
    super.dispose();
  }

  void _keep() => _input.keep(_to.text, _subject.text, _text.text);

  void _typed() {
    if (_isChecked || _failure != null) {
      setState(() {
        _isChecked = false;
        _failure = null;
      });
    }
  }

  Future<void> _send() async {
    final to = mailAddressIn(_to.text);
    if (_isBusy || areFilesTooLarge) return;
    if (to == null || _text.text.trim().isEmpty) {
      return setState(() => _isChecked = true);
    }
    if (_subject.text.trim().isEmpty && !_wasTold) {
      _subjectFocus.requestFocus();
      return setState(() => _wasTold = true);
    }
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    try {
      final files = await preparedFiles();
      if (!mounted) return;
      final id = await ref
          .read(mailDeskProvider)!
          .write(
            accountId: _account,
            to: to,
            subject: _subject.text.trim(),
            text: _text.text.trim(),
            files: files,
          );
      if (!mounted) return;
      _input.keep('', '', '');
      if (files.isNotEmpty) waiting.clear();
      ref.read(openChatProvider.notifier).open(id);
      Navigator.pop(context);
    } on FileUnready {
      if (mounted) setState(() => _isBusy = false);
    } on MailException catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _failure = e.failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final accounts = ref.watch(mailNowProvider.select((now) => now.accounts));
    return AppDialog(
      title: texts.mailNewTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.mailSendNow,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(_send()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (accounts.length > 1) ...[
            AppSectionLabel(texts.mailFromField),
            AppChoices<String>(
              label: texts.mailFromField,
              value: _account,
              choices: [
                for (final one in accounts)
                  (value: one.id, title: shownAddress(one.address), text: null),
              ],
              onChanged: _isBusy ? null : (id) => setState(() => _account = id),
            ),
            const SizedBox(height: 12),
          ],
          AppTextField(
            label: texts.mailToField,
            controller: _to,
            placeholder: 'ben@example.org',
            error: _isChecked && mailAddressIn(_to.text) == null
                ? texts.mailToMissing
                : null,
            autofocus: _to.text.isEmpty,
            enabled: !_isBusy,
            keyboardType: TextInputType.emailAddress,
            onChanged: (_) => _typed(),
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: texts.mailSubjectField,
            controller: _subject,
            focusNode: _subjectFocus,
            hint: _wasTold && _subject.text.trim().isEmpty
                ? texts.mailSubjectMissing
                : null,
            autofocus: _to.text.isNotEmpty,
            enabled: !_isBusy,
            isProse: true,
            capitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: texts.mailTextField,
            controller: _text,
            error: _isChecked && _text.text.trim().isEmpty
                ? texts.mailTextMissing
                : null,
            enabled: !_isBusy,
            isProse: true,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            action: TextInputAction.newline,
            capitalization: TextCapitalization.sentences,
            onChanged: (_) => _typed(),
          ),
          const SizedBox(height: 10),
          for (final row in fileRows(texts))
            Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 8), child: row),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Builder(
              builder: (button) => AppButton(
                label: texts.attachButton,
                icon: AppIcon(AppIcons.clip),
                kind: AppButtonKind.quiet,
                onPressed: _isBusy
                    ? null
                    : () {
                        final box = button.findRenderObject()! as RenderBox;
                        attach(box.localToGlobal(Offset.zero) & box.size);
                      },
              ),
            ),
          ),
          if (fileProblem(texts) case final problem?) ...[
            const SizedBox(height: 8),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: problem,
            ),
          ],
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.mailFailure(failure),
            ),
          ],
        ],
      ),
    );
  }
}
