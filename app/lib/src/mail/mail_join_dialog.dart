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

/// The place to say that several conversations by mail are one, and to take that
/// back. Only those of the same account are offered: no other can be joined.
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

  /// Those that are checked, also while the search does not show them.
  final _chosen = <String, MailTalk>{};
  bool _showsAll = false;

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
      if (_found == null && found != null) _choose(found.likely);
      _found = found ?? _found;
      _problem = problem;
    });
  }

  /// Those with the same name are checked already. A domain alone is not enough:
  /// several can write from it.
  void _choose(List<MailTalk> likely) {
    final name = _talk?.name;
    if (name == null) return;
    for (final other in likely) {
      if (other.name != null &&
          SearchText.fold(other.name!) == SearchText.fold(name)) {
        _chosen[other.id] = other;
      }
    }
  }

  MailTalk? get _talk => ref
      .read(mailTalksProvider)
      .where((one) => one.id == widget.talkId)
      .firstOrNull;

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
    final addresses = _showsAll
        ? talk.addresses
        : talk.addresses.take(_mostAddresses).toList();
    final hidden = talk.addresses.length - addresses.length;
    final count = _chosen.length + 1;
    // Scrolls with the list: a service can have many addresses.
    final about = <Widget>[
      if (_problem case final problem?)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.mailFailure(problem),
          ),
        ),
      if (!isOne)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            texts.mailJoinText(texts.mailTalkName(talk)),
            style: quiet,
          ),
        )
      else ...[
        AppSectionLabel(texts.mailJoinedNow),
        for (final address in addresses)
          AppPersonRow(
            key: ValueKey('is in it: $address'),
            title: readableAddress(address),
            end: AppIconButton(
              icon: AppIcon(AppIcons.minus),
              label: texts.mailTakeOut(readableAddress(address)),
              touch: isTouchPlatform,
              onPressed: _isBusy
                  ? null
                  : () => unawaited(
                      _run(() => toasts.separate(talk, address: address)),
                    ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (hidden > 0)
              AppButton(
                label: texts.mailMoreAddresses(hidden),
                kind: AppButtonKind.quiet,
                onPressed: () => setState(() => _showsAll = true),
              ),
            AppButton(
              label: texts.mailSeparateAll,
              kind: AppButtonKind.quiet,
              onPressed: _isBusy
                  ? null
                  : () => unawaited(_run(() => toasts.separate(talk))),
            ),
          ],
        ),
      ],
      if (found != null && all.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
          child: Semantics(
            liveRegion: true,
            child: Text(texts.forwardNothing, style: quiet),
          ),
        )
      else if (isOne)
        AppSectionLabel(texts.mailJoin),
    ];
    return AppDialogPage(
      key: const ValueKey('join'),
      title: isOne ? texts.mailTalkName(talk) : texts.mailJoin,
      isList: true,
      actions: [
        AppButton(
          label: texts.mailJoinCount(count),
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: _chosen.isEmpty
              ? null
              : () => unawaited(
                  _run(() => toasts.join(talk, [..._chosen.values])),
                ),
        ),
      ],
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
              padding: const EdgeInsets.only(top: 8, bottom: 8),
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
            isChosen: _chosen.containsKey(other.id),
            onPressed: _isBusy
                ? null
                : () => setState(
                    () => _chosen.containsKey(other.id)
                        ? _chosen.remove(other.id)
                        : _chosen[other.id] = other,
                  ),
          );
        },
      ),
    );
  }
}
