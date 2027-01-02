// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show realName;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import 'mail_item_view.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// The accounts whose providers may have older mails than this device. Asked
/// again with every change of the accounts.
final _accountsWithOlderProvider = FutureProvider.autoDispose<List<String>>((
  ref,
) async {
  ref.watch(mailNowProvider.select((now) => now.accounts));
  try {
    return await ref.watch(mailDeskProvider)?.search.accountsWithOlder() ??
        const [];
  } on MailException {
    return const [];
  }
});

/// The way to mails that this device does not have, at the end of what was
/// found. Nobody is asked before the press, and it says who learns what.
class MailsAtServersRow extends ConsumerWidget {
  const MailsAtServersRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts =
        ref.watch(_accountsWithOlderProvider).value ?? const <String>[];
    if (accounts.isEmpty) return const SizedBox();
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppButton(
            label: texts.mailsOlderAsk,
            onPressed: () => unawaited(
              showAppDialog<void>(
                context,
                closeLabel: texts.close,
                builder: (_) => MailsAtServersDialog(
                  query: SearchQuery(ref.read(chatSearchProvider)),
                  accounts: accounts,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            texts.mailsOlderHint,
            style: theme.text(
              AppTextSizes.caption,
              color: theme.colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

/// What the providers have found, and one of these mails. Nothing of it stays
/// when this closes.
class MailsAtServersDialog extends ConsumerStatefulWidget {
  const MailsAtServersDialog({
    super.key,
    required this.query,
    required this.accounts,
  });

  final SearchQuery query;
  final List<String> accounts;

  @override
  ConsumerState<MailsAtServersDialog> createState() =>
      _MailsAtServersDialogState();
}

class _MailsAtServersDialogState extends ConsumerState<MailsAtServersDialog> {
  late final MailDesk _desk = ref.read(mailDeskProvider)!;
  late MailsAtServer _found;
  late MailsRead _read;
  StreamSubscription<void>? _updates;
  MailItem? _mail;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  void _ask() {
    _found = _desk.search.findAtServers(widget.query, widget.accounts);
    _read = MailsRead(
      _found,
      ref.read(readsMailProvider),
      () => _desk.knownDomains,
    );
    _updates = _found.updates.listen((_) {
      if (mounted) setState(() {});
    });
  }

  void _leave() {
    unawaited(_updates?.cancel());
    unawaited(_found.close());
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  void _again() => setState(() {
    _leave();
    _ask();
  });

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final mail = _mail;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: mail == null ? null : () => setState(() => _mail = null),
      pages: [
        AppDialogPage(
          key: const ValueKey('found'),
          title: texts.mailsOlderTitle,
          isList: true,
          child: _list(texts),
        ),
        if (mail != null)
          mailDialogPage(texts, mail, _read, hasBack: true, onCheck: () {}),
      ],
    );
  }

  Widget _list(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final mails = _found.mails;
    final now = clockTime();
    final accounts = ref.read(mailNowProvider).accounts;
    String addressOf(String id) => shownAddress(
      accounts.where((one) => one.id == id).firstOrNull?.address ?? '',
    );
    final muted = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final above = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Text(
          texts.mailsOlderText('\u2068${widget.query.text.trim()}\u2069'),
          style: muted,
        ),
      ),
      if (!_found.isReading)
        for (final MapEntry(key: id, value: failure) in _found.failures.entries)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: AppNotice(
              icon: AppIcon(AppIcons.info),
              text: widget.accounts.length == 1
                  ? texts.mailFailure(failure)
                  : texts.mailsOlderFailed(
                      addressOf(id),
                      texts.mailFailure(failure),
                    ),
              actions: [AppButton(label: texts.tryAgain, onPressed: _again)],
            ),
          ),
      if (!_found.isReading && mails.isEmpty && _found.failures.isEmpty)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              texts.mailsOlderNone,
              style: theme.text(AppTextSizes.body),
            ),
          ),
        ),
    ];
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
      itemCount: above.length + mails.length + 1,
      itemBuilder: (context, index) {
        if (index < above.length) return above[index];
        final i = index - above.length;
        if (i < mails.length) {
          return _row(
            texts,
            mails[i],
            now,
            widget.accounts.length == 1
                ? null
                : addressOf(_found.accountOf(mails[i].id)),
          );
        }
        if (!_found.isReading && !_found.hasOlder) return const SizedBox();
        if (!_found.isReading) scheduleMicrotask(_found.loadOlder);
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: AppLateSpinner()),
        );
      },
    );
  }

  Widget _row(
    AppLocalizations texts,
    MailItem mail,
    DateTime now,
    String? account,
  ) {
    final person = mail.isOwn ? mail.to.firstOrNull : mail.from;
    final name = person == null
        ? mail.isOwn
              ? texts.mailOwn
              : texts.mailUnclear
        : mail.isOwn
        ? texts.mailTo(texts.mailPerson(person))
        : texts.mailPerson(person);
    // Nobody has looked at who sent it, so its address says it.
    final address = person == null ? null : readableAddress(person.address);
    final line = texts.mailLine(mail, sender: person?.name ?? '');
    return AppConversationTile(
      key: ValueKey(mail.id),
      avatar: AppAvatar(
        id: (person?.address ?? '').toLowerCase(),
        name: person == null
            ? name
            : realName(person.name) ?? readableAddress(person.address),
        icon: person == null ? AppIcons.warning : null,
      ),
      name: name,
      address: address == name ? null : address,
      preview: account == null ? line : '$line · $account',
      time: texts.listTime(context, mail.time, now),
      timeLabel: texts.listTimeSpoken(mail.time, now),
      onPressed: () => setState(() => _mail = mail),
    );
  }
}
