// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'mail_avatar.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// Whether another conversation can be one with [talk]. Nobody knows whose the
/// unclear ones are, and nobody else belongs to what the user wrote to himself.
bool canJoinMail(MailTalk talk) =>
    talk.kind == ConversationKind.person || talk.kind == ConversationKind.list;

Future<void> openMailJoin(BuildContext context, MailTalk talk) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => MailJoinDialog(talkId: talk.id),
    );

/// The place to say that two conversations by mail are one, and to take that
/// back.
class MailJoinDialog extends ConsumerStatefulWidget {
  const MailJoinDialog({super.key, required this.talkId});

  final String talkId;

  @override
  ConsumerState<MailJoinDialog> createState() => _MailJoinDialogState();
}

class _MailJoinDialogState extends ConsumerState<MailJoinDialog> {
  final _search = TextEditingController();

  /// Null until they were read for the first time.
  MailCandidates? _found;
  MailFailure? _problem;
  bool _isBusy = false;

  /// What was typed since counts, not the answer that comes last.
  var _asked = 0;

  /// So many addresses are named. A service can have any number of them.
  static const _mostAddresses = 4;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final asked = ++_asked;
    MailCandidates? found;
    MailFailure? problem;
    try {
      found = await ref
          .read(mailDeskProvider)
          ?.candidatesFor(widget.talkId, query: _search.text);
    } on MailException catch (e) {
      problem = e.failure;
    }
    if (!mounted || asked != _asked) return;
    setState(() {
      _found = found ?? _found;
      _problem = problem;
    });
  }

  Future<void> _run(Future<bool> Function() action) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    // The list below says it in a toast, also what went wrong.
    final isDone = await action();
    if (!mounted) return;
    if (isDone) return Navigator.pop(context);
    setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final talk = ref.watch(
      mailTalksProvider.select(
        (talks) => talks.where((one) => one.id == widget.talkId).firstOrNull,
      ),
    );
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: null,
        pages: [
          if (talk == null || !canJoinMail(talk))
            AppDialogPage(
              key: const ValueKey('none'),
              title: texts.mailJoin,
              child: AppNotice(
                icon: AppIcon(AppIcons.info),
                text: texts.mailTalkGone,
              ),
            )
          else
            _page(texts, talk),
        ],
      ),
    );
  }

  AppDialogPage _page(AppLocalizations texts, MailTalk talk) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final toasts = ref.read(mailToastProvider.notifier);
    final found = _found;
    final all = [...?found?.likely, ...?found?.others];
    final likely = found?.likely.length ?? 0;
    final isOne = talk.addresses.length > 1;
    // Scrolls with the list: a service can have many addresses.
    final about = [
      if (_problem case final problem?)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.mailFailure(problem),
          ),
        ),
      Text(
        isOne
            ? [
                for (final address in talk.addresses.take(_mostAddresses))
                  readableAddress(address),
                if (talk.addresses.length > _mostAddresses)
                  texts.mailMoreAddresses(
                    talk.addresses.length - _mostAddresses,
                  ),
              ].join('\n')
            : texts.mailJoinText(texts.mailTalkName(talk)),
        style: quiet,
      ),
      if (isOne)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: AppButton(
            label: texts.separatePerson,
            onPressed: _isBusy
                ? null
                : () => unawaited(_run(() => toasts.separate(talk))),
          ),
        ),
      if (found != null && all.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Semantics(
            liveRegion: true,
            child: Text(texts.forwardNothing, style: quiet),
          ),
        ),
    ];
    return AppDialogPage(
      key: const ValueKey('join'),
      title: isOne ? texts.mailTalkName(talk) : texts.mailJoin,
      isList: true,
      head: Padding(
        padding: const EdgeInsets.fromLTRB(26, 0, 26, 4),
        child: AppSearchField(
          controller: _search,
          label: texts.mailJoinSearch,
          clearLabel: texts.searchClear,
          touch: isTouchPlatform,
          onChanged: (_) => unawaited(_read()),
        ),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        itemCount: all.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: about,
              ),
            );
          }
          final other = all[i - 1];
          return AppPersonRow(
            key: ValueKey(other.id),
            avatar: MailAvatar(other, size: 32),
            title: texts.mailTalkName(other),
            text: [
              if (other.address.isNotEmpty) readableAddress(other.address),
              if (i <= likely) texts.mailJoinAlike,
            ].join('\n'),
            isWhole: true,
            onPressed: _isBusy
                ? null
                : () => unawaited(_run(() => toasts.join(talk, other))),
          );
        },
      ),
    );
  }
}
