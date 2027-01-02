// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/chosen_files.dart';
import '../shared/failure_text.dart' show foreignName;
import 'mail_accounts_dialog.dart';
import 'mail_copies.dart';
import 'mail_draft.dart';
import 'mail_files.dart';
import 'mail_forward.dart' show Forwarded, NothingToForward;
import 'mail_providers.dart';
import 'mail_texts.dart';

/// Writes to [address], or first adds an account if there is none yet. With [to]
/// to whomever that conversation is with, and from where the user writes to him.
///
/// What was typed is kept as [slot], otherwise where a mail to this person was
/// begun. If nothing is there, [begin] says what the mail begins with, such as
/// one that it passes on.
Future<void> writeMail(
  BuildContext context,
  WidgetRef ref, {
  String address = '',
  MailTalk? to,
  String? slot,
  Future<Forwarded> Function()? begin,
}) async {
  final desk = ref.read(mailDeskProvider);
  if (desk == null) return;
  if (desk.accounts.isEmpty) {
    await openMailAccounts(context);
    if (!context.mounted || desk.accounts.isEmpty) return;
  }
  final waiting = ref.read(waitingFilesProvider);
  final store = ref.read(localStoreProvider);
  final person = to?.address ?? address;
  final place = slot ?? mailSlotFor(store, person, to?.accountId);
  final input = NewMailInput(store, place);
  if (input.typed.isEmpty && person.isNotEmpty) {
    input.keep(
      TypedMail(
        accountId: to?.accountId ?? '',
        from: to?.newest.answersFrom ?? '',
        to: person,
      ),
    );
  }
  // Files for an answer make room, and come back.
  final others = waiting.value?.chatId == place ? null : waiting.value;
  TypedMail? first;
  await showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => MailWriteDialog(
      slot: place,
      begin: begin == null
          ? null
          : () async {
              final begun = await begin();
              first = begun.mail;
              return begun;
            },
    ),
  );
  // Somebody has closed it. When a phone covers the app this never comes, and
  // the files bring the dialog back.
  // The page is still on its way out, and would note that its files have gone.
  final typed = input.typed;
  if (waiting.value?.chatId == place) waiting.clear();
  input.keep(typed);
  if (others != null && waiting.value == null) waiting.change(others);
  // Nobody has written anything, so it begins anew the next time.
  if (first != null && typed == first || typed.isOnlyTo(person)) {
    input.keep(const TypedMail());
  }
}

/// Asks beside [place] from which of his [addresses] the user writes.
Future<void> chooseMailFrom(
  BuildContext context,
  Rect place,
  List<String> addresses,
  ValueChanged<int> onChosen,
) {
  final texts = AppLocalizations.of(context);
  return showAppContextMenu(
    context,
    place: place,
    label: texts.mailFromChoose,
    closeLabel: texts.close,
    entries: [
      for (final (i, address) in addresses.indexed)
        AppContextMenuEntry(
          shownAddress(address),
          AppIcons.mail,
          () => onChosen(i),
        ),
    ],
  );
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
        // Somebody the user knows is written to from the same account again.
        final known = address == null
            ? null
            : ref
                  .read(mailTalksProvider)
                  .where(
                    (talk) =>
                        talk.kind == ConversationKind.person &&
                        mailContact(talk.address) == mailContact(address),
                  )
                  .firstOrNull;
        await writeMail(context, ref, address: address ?? '', to: known);
        if (context.mounted && ref.read(openChatProvider) != before) onDone();
      },
    );
  }
}

class MailWriteDialog extends ConsumerStatefulWidget {
  const MailWriteDialog({super.key, this.slot = newMailSlot, this.begin});

  /// See [NewMailInput.slot].
  final String slot;

  /// What it begins with. Asked once more if files are missing that belonged to
  /// what was typed.
  final Future<Forwarded> Function()? begin;

  @override
  ConsumerState<MailWriteDialog> createState() => _MailWriteDialogState();
}

class _MailWriteDialogState extends ConsumerState<MailWriteDialog>
    with MailFiles {
  @override
  String get filesFor => widget.slot;

  late final _input = NewMailInput(ref.read(localStoreProvider), widget.slot);
  late TypedMail _kept = _input.typed;
  late final _to = TextEditingController(text: _kept.to);
  late final _cc = TextEditingController(text: _kept.cc);
  late final _bcc = TextEditingController(text: _kept.bcc);
  late final _subject = TextEditingController(text: _kept.subject);

  /// The fields for copies stay away until somebody wants them.
  late bool _hasCopies = '${_kept.cc}${_kept.bcc}'.isNotEmpty;
  late final _text = TextEditingController(text: _kept.text);

  /// What somebody else has written has a field of its own.
  late final _passedOn = TextEditingController(text: _kept.passedOn);

  /// The account and its address from which it goes out.
  late (String, String) _from = _firstFrom();

  (String, String) _firstFrom() {
    final accounts = ref.read(mailDeskProvider)!.accounts;
    final account = accounts
        .where((one) => one.id == _kept.accountId)
        .firstOrNull;
    final isThere = account?.addresses.contains(_kept.from) ?? false;
    final hasBegun = '${_kept.subject}${_kept.text}'.isNotEmpty;
    _lostFrom = isThere
        ? null
        : _kept.from.isNotEmpty
        ? _kept.from
        // An older version did not say from where it was to go.
        : hasBegun && accounts.expand((one) => one.addresses).length > 1
        ? ''
        : null;
    final from = account ?? accounts.first;
    return (from.id, isThere ? _kept.from : from.address);
  }

  /// From where it was begun, if the user cannot write from there any more or
  /// nobody knows it. Nothing goes out before he has chosen.
  String? _lostFrom;

  /// The names of the files that belong to it, also of those that are gone.
  late List<String> _files = [..._kept.files];

  List<String> get _missing {
    final missing = [..._files];
    for (final file in chosen?.files ?? const <ChosenFile>[]) {
      missing.remove(file.name);
    }
    return missing;
  }

  @override
  void onFilesChanged(List<String> names, {String? removed}) {
    final rest = [..._files]..remove(removed);
    names.forEach(rest.remove);
    _files = [...names, ...rest];
  }

  final _subjectFocus = FocusNode(), _copiesFocus = FocusNode();
  bool _isChecked = false;
  bool _isBusy = false;

  /// "No subject" was said, so the next press means it.
  bool _wasTold = false;
  MailFailure? _failure;

  /// What it begins with is still being read, or cannot be had.
  bool _isBeginning = false;
  String Function(AppLocalizations texts)? _cannotBegin;

  bool get _isForward => forwardedWith(widget.slot) != null;

  @override
  void initState() {
    super.initState();
    // Said from the first frame on.
    _from;
    if (chosen case final now?) {
      onFilesChanged([for (final file in now.files) file.name]);
    }
    for (final one in [_to, _cc, _bcc, _subject, _text, _passedOn]) {
      one.addListener(_keep);
    }
    waiting.addListener(_keep);
    final isThere = !_kept.isEmpty && (_kept.files.isEmpty || chosen != null);
    if (widget.begin != null && !isThere) unawaited(_begin());
  }

  Future<void> _begin() async {
    setState(() {
      _isBeginning = true;
      _cannotBegin = null;
    });
    String Function(AppLocalizations texts)? cannot;
    try {
      final (:mail, :files) = await widget.begin!();
      if (!mounted) return;
      final isNew = _kept.isEmpty;
      if (isNew) _kept = mail;
      _files = [..._kept.files];
      _isBeginning = false;
      // Without those that were taken out before.
      final names = [..._kept.files];
      final all = [
        for (final file in files)
          if (names.remove(file.name)) file,
      ];
      final userId = ref.read(userIdProvider);
      if (all.isNotEmpty && userId != null) {
        waiting.put(userId, widget.slot, PickedFiles(all));
      }
      if (isNew) {
        _from = _firstFrom();
        _subject.text = mail.subject;
        _text.text = mail.text;
        _passedOn.value = TextEditingValue(
          text: mail.passedOn,
          // Its beginning is in sight.
          selection: const TextSelection.collapsed(offset: 0),
        );
      }
    } on NothingToForward {
      cannot = (texts) => texts.mailForwardNot;
    } on MailException catch (e) {
      cannot = (texts) => texts.mailFailure(e.failure);
    }
    if (!mounted) return;
    setState(() {
      _isBeginning = false;
      _cannotBegin = cannot;
    });
  }

  @override
  void dispose() {
    waiting.removeListener(_keep);
    for (final one in [_to, _cc, _bcc, _subject, _text, _passedOn]) {
      one.dispose();
    }
    _subjectFocus.dispose();
    _copiesFocus.dispose();
    super.dispose();
  }

  void _keep() {
    if (_isBeginning || _cannotBegin != null) return;
    _input.keep(_typedNow);
  }

  TypedMail get _typedNow => TypedMail(
    accountId: _from.$1,
    from: _from.$2,
    to: _to.text,
    cc: _cc.text,
    bcc: _bcc.text,
    subject: _subject.text,
    text: _text.text,
    passedOn: _passedOn.text,
    isCut: _kept.isCut,
    files: _files,
  );

  void _typed() {
    if (_isChecked || _failure != null) {
      setState(() {
        _isChecked = false;
        _failure = null;
      });
    }
  }

  bool get _hasNoText =>
      _text.text.trim().isEmpty && _passedOn.text.trim().isEmpty;

  Future<void> _send() async {
    final to = mailAddressesIn(_to.text);
    final cc = mailAddressesIn(_cc.text), bcc = mailAddressesIn(_bcc.text);
    if (_isBusy || areFilesTooLarge) return;
    if (_lostFrom != null || _missing.isNotEmpty) return;
    if (to.good.isEmpty ||
        [...to.bad, ...cc.bad, ...bcc.bad].isNotEmpty ||
        _hasNoText) {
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
      final own = chosen;
      final typed = _typedNow;
      final files = await preparedFiles();
      if (!mounted) return;
      final desk = ref.read(mailDeskProvider)!;
      final forwarded = forwardedWith(widget.slot);
      final id = await desk.write(
        accountId: _from.$1,
        from: _from.$2,
        to: to.good,
        cc: cc.good,
        bcc: bcc.good,
        subject: _subject.text.trim(),
        text: _text.text.trim(),
        passedOn: _passedOn.text.trim(),
        // Of another account nobody can mark it there.
        forwards: forwarded?.accountId == _from.$1 ? forwarded?.mailId : null,
        files: files,
      );
      if (!mounted) {
        // Closed while it was stored. It must not wait there once more.
        if (_input.typed == typed) _input.keep(const TypedMail());
        if (own != null && identical(waiting.value, own)) waiting.clear();
        return;
      }
      if (desk.talks.where((talk) => talk.id == id).firstOrNull case final talk?
          when talk.newest.isOwn) {
        ref.read(sentNewMailsProvider)[(talk.accountId, talk.newest.id)] = (
          slot: widget.slot,
          files: own,
        );
      }
      // Before the files go, or it would be kept once more.
      waiting.removeListener(_keep);
      _input.keep(const TypedMail());
      if (own != null && identical(waiting.value, own)) waiting.clear();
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
    final writers = [
      for (final one in accounts)
        for (final address in one.addresses) (one.id, address),
    ];
    return AppDialog(
      title: _isForward ? texts.mailForwardTitle : texts.mailNewTitle,
      closeLabel: texts.close,
      actions: [
        if (_cannotBegin == null)
          AppButton(
            label: texts.mailSendNow,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: _isBeginning || _lostFrom != null || _missing.isNotEmpty
                ? null
                : () => unawaited(_send()),
          ),
      ],
      child: _isBeginning
          ? const SizedBox(height: 240, child: Center(child: AppLateSpinner()))
          : _cannotBegin != null
          ? AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: _cannotBegin!(texts),
              actions: [
                AppButton(
                  label: texts.tryAgain,
                  onPressed: () => unawaited(_begin()),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (writers.length > 1) ...[
                  Builder(
                    builder: (row) => AppRow(
                      icon: AppIcons.mail,
                      title: texts.mailFromField,
                      value: shownAddress(_from.$2),
                      onPressed: _isBusy
                          ? null
                          : () {
                              final box = row.findRenderObject()! as RenderBox;
                              unawaited(
                                chooseMailFrom(
                                  context,
                                  box.localToGlobal(Offset.zero) & box.size,
                                  [for (final (_, address) in writers) address],
                                  (i) {
                                    setState(() {
                                      _from = writers[i];
                                      _lostFrom = null;
                                    });
                                    _keep();
                                  },
                                ),
                              );
                            },
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_lostFrom case final lost?) ...[
                  AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: lost.isEmpty
                        ? texts.mailFromUnclear
                        : texts.mailFromGone(shownAddress(lost)),
                    actions: [
                      AppButton(
                        label: texts.mailAgreeFrom(shownAddress(_from.$2)),
                        onPressed: () {
                          setState(() => _lostFrom = null);
                          _keep();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                AppTextField(
                  label: texts.mailToField,
                  controller: _to,
                  placeholder: 'ben@example.org',
                  error: !_isChecked
                      ? null
                      : _to.text.trim().isEmpty
                      ? texts.mailToMissing
                      : addressesProblem(texts, _to.text),
                  autofocus: _to.text.isEmpty,
                  enabled: !_isBusy,
                  keyboardType: TextInputType.emailAddress,
                  onChanged: (_) => _typed(),
                ),
                if (_hasCopies) ...[
                  const SizedBox(height: 16),
                  MailCopyFields(
                    cc: _cc,
                    bcc: _bcc,
                    isChecked: _isChecked,
                    isEnabled: !_isBusy,
                    focusNode: _copiesFocus,
                    onChanged: (_) => _typed(),
                  ),
                ] else
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: AppButton(
                      label: texts.mailCopiesAdd,
                      icon: AppIcon(AppIcons.plus),
                      kind: AppButtonKind.quiet,
                      onPressed: _isBusy
                          ? null
                          : () {
                              setState(() => _hasCopies = true);
                              // It is there with the next frame.
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _copiesFocus.requestFocus();
                              });
                            },
                    ),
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
                  hint: texts.mailTextHint,
                  error: _isChecked && _hasNoText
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
                if (_isForward || _kept.passedOn.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  AppTextField(
                    label: texts.mailForwardLine,
                    controller: _passedOn,
                    enabled: !_isBusy,
                    maxLines: 8,
                    keyboardType: TextInputType.multiline,
                    action: TextInputAction.newline,
                    onChanged: (_) => _typed(),
                  ),
                ],
                const SizedBox(height: 10),
                for (final row in fileRows(texts))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: row,
                  ),
                if (_missing case final missing when missing.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AppNotice(
                      icon: AppIcon(AppIcons.warning),
                      tone: AppNoticeTone.warning,
                      text: texts.mailFilesGone(
                        missing.map(foreignName).join(', '),
                      ),
                      actions: [
                        AppButton(
                          label: texts.mailSendWithout,
                          onPressed: () {
                            setState(() => missing.forEach(_files.remove));
                            _keep();
                          },
                        ),
                      ],
                    ),
                  ),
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
                              final box =
                                  button.findRenderObject()! as RenderBox;
                              attach(box.localToGlobal(Offset.zero) & box.size);
                            },
                    ),
                  ),
                ),
                if (_kept.isCut) ...[
                  const SizedBox(height: 8),
                  AppNotice(
                    icon: AppIcon(AppIcons.info),
                    text: texts.mailForwardCut,
                  ),
                ],
                if (chosen?.hadMore ?? false) ...[
                  const SizedBox(height: 8),
                  AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: texts.attachMost(ChosenFiles.most),
                  ),
                ],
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
