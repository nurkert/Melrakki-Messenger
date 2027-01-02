// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../scheduled/scheduled_providers.dart' show hasScheduledNoteProvider;
import '../services/services_providers.dart' show servicesNoteProvider;
import 'mail_avatar.dart';
import 'mail_checker.dart';
import 'mail_providers.dart';
import 'mail_spam_note.dart' show knownInSpamProvider;
import 'mail_texts.dart';

Future<void> openMailTidy(BuildContext context) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => const MailTidyDialog(),
);

/// What the user has just said of a group, and the way back.
typedef _Said = ({bool isJoined, Future<void> Function() back});

/// Conversations by mail that probably belong together, to be joined or kept
/// apart in one go.
class MailTidyDialog extends ConsumerStatefulWidget {
  const MailTidyDialog({super.key});

  @override
  ConsumerState<MailTidyDialog> createState() => _MailTidyDialogState();
}

class _MailTidyDialogState extends ConsumerState<MailTidyDialog> {
  /// As they were when this was opened, so that no card moves under a finger.
  List<MailGroup>? _groups;
  final _said = <MailGroup, _Said>{};

  /// Names that the user has typed.
  final _names = <MailGroup, String>{};
  MailGroup? _naming;
  final _name = TextEditingController();
  MailFailure? _problem;
  bool _isBusy = false;

  /// So many addresses stand on a card.
  static const _mostAddresses = 3;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _read() => _run(() async {
    _groups = await ref.read(mailDeskProvider)?.groupsToTidy() ?? const [];
  });

  /// One after the other. What went wrong stands above the cards.
  Future<void> _run(Future<void> Function() work) async {
    if (_isBusy) return;
    _isBusy = true;
    if (mounted && _groups != null) setState(() => _problem = null);
    try {
      await work();
    } on MailException catch (e) {
      _problem = e.failure;
    }
    _isBusy = false;
    if (mounted) setState(() {});
  }

  /// That of the conversation with the most mails, unless the user has typed
  /// another one.
  MailTalk _main(MailGroup group) => group.talks.reduce(
    (a, b) =>
        (b.ownName != null && a.ownName == null) || b.count > a.count ? b : a,
  );

  Future<void> _join(MailGroup group) async {
    final main = _main(group);
    final typed = _names[group];
    _said[group] = (
      isJoined: true,
      back: await ref
          .read(mailToastProvider.notifier)
          .joinAll(main, group.talks, name: typed),
    );
  }

  Future<void> _joinAll() => _run(() async {
    for (final group in _open) {
      await _join(group);
      if (mounted) setState(() {});
    }
  });

  Future<void> _keepApart(MailGroup group) => _run(() async {
    _said[group] = (
      isJoined: false,
      back: await ref.read(mailDeskProvider)!.keepApart(group),
    );
  });

  Future<void> _undo(MailGroup group) => _run(() async {
    await _said[group]!.back();
    _said.remove(group);
  });

  List<MailGroup> get _open => [
    for (final group in _groups ?? const <MailGroup>[])
      if (!_said.containsKey(group)) group,
  ];

  void _nameOf(AppLocalizations texts, MailGroup? group) => setState(() {
    if (_naming case final before?) {
      final typed = cleanName(_name.text, longest: 100).trim();
      typed.isEmpty || typed == texts.mailTalkName(_main(before))
          ? _names.remove(before)
          : _names[before] = typed;
    }
    _naming = group;
    if (group != null) {
      _name.text = _names[group] ?? texts.mailTalkName(_main(group));
    }
  });

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final naming = _naming;
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: naming == null ? null : () => _nameOf(texts, null),
        pages: [
          _list(texts),
          if (naming != null)
            AppDialogPage(
              key: const ValueKey('name'),
              title: texts.mailRename,
              actions: [
                AppButton(
                  label: texts.save,
                  kind: AppButtonKind.primary,
                  onPressed: () => _nameOf(texts, null),
                ),
              ],
              child: AppTextField(
                label: texts.groupName,
                controller: _name,
                hint: texts.mailRenameHint,
                autofocus: true,
                capitalization: TextCapitalization.sentences,
                action: TextInputAction.done,
                onSubmitted: (_) => _nameOf(texts, null),
              ),
            ),
        ],
      ),
    );
  }

  AppDialogPage _list(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final groups = _groups;
    final open = _open.length;
    return AppDialogPage(
      key: const ValueKey('tidy'),
      title: texts.mailTidy,
      isList: true,
      actions: [
        if (open > 1)
          AppButton(
            label: texts.mailTidyAll(open),
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => unawaited(_joinAll()),
          ),
      ],
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        itemCount: 1 + (groups?.length ?? 0),
        itemBuilder: (context, i) {
          if (i > 0) return _card(texts, groups![i - 1]);
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_problem case final problem?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: AppNotice(
                      icon: AppIcon(AppIcons.warning),
                      tone: AppNoticeTone.warning,
                      text: texts.mailFailure(problem),
                    ),
                  ),
                if (groups != null)
                  Semantics(
                    liveRegion: groups.isEmpty,
                    child: Text(
                      groups.isEmpty ? texts.mailTidyNone : texts.mailTidyText,
                      style: quiet,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _card(AppLocalizations texts, MailGroup group) {
    final main = _main(group);
    final name = _names[group] ?? texts.mailTalkName(main);
    final said = _said[group];
    final addresses = [for (final talk in group.talks) ...talk.addresses];
    final hidden = addresses.length - _mostAddresses;
    final mails = group.talks.fold(0, (all, talk) => all + talk.count);
    VoidCallback? does(Future<void> Function() work) =>
        _isBusy ? null : () => unawaited(work());
    return Padding(
      key: ValueKey(group.talks.first.id),
      padding: const EdgeInsets.only(bottom: 10),
      child: AppPersonRow(
        avatar: MailAvatar(main, size: 32),
        title: name,
        text: said != null
            ? (said.isJoined ? texts.mailTidyJoined : texts.mailTidyApart)
            : [
                texts.mailTidyCount(group.talks.length, mails),
                for (final address in addresses.take(_mostAddresses))
                  readableAddress(address),
                if (hidden > 0) texts.mailMoreAddresses(hidden),
              ].join('\n'),
        isWhole: true,
        actions: said != null
            ? [
                AppButton(
                  label: texts.undo,
                  onPressed: does(() => _undo(group)),
                ),
              ]
            : [
                AppButton(
                  label: texts.joinPerson,
                  onPressed: does(() => _run(() => _join(group))),
                ),
                AppButton(
                  label: texts.mailKeepApart,
                  kind: AppButtonKind.quiet,
                  onPressed: does(() => _keepApart(group)),
                ),
              ],
        end: said != null
            ? null
            : AppIconButton(
                icon: AppIcon(AppIcons.edit),
                label: texts.mailRename,
                touch: isTouchPlatform,
                onPressed: _isBusy ? null : () => _nameOf(texts, group),
              ),
      ),
    );
  }
}

/// How many groups could be tidied up. Read when the vault is opened and after
/// the first mails have come, not with every mail.
final mailGroupCountProvider = FutureProvider<int>((ref) async {
  final desk = ref.watch(mailDeskProvider);
  final isReady = ref.watch(
    mailNowProvider.select(
      (now) =>
          now.talks.isNotEmpty && !now.accounts.any((one) => one.isFirstSync),
    ),
  );
  if (desk == null || !isReady) return 0;
  try {
    return (await desk.groupsToTidy()).length;
  } on MailException {
    return 0;
  }
});

/// Whether the user has closed [MailTidyNote]. It never comes back.
final mailTidyClosedProvider = NotifierProvider<MailTidyClosed, bool>(
  MailTidyClosed.new,
);

final class MailTidyClosed extends Notifier<bool> {
  static const _name = 'mail_tidy_closed';

  @override
  bool build() => ref.watch(localStoreProvider)[_name] != null;

  void close() {
    ref.read(localStoreProvider)[_name] = 'yes';
    state = true;
  }
}

/// Above the list, if several groups of mail could be tidied up at once.
class MailTidyNote extends ConsumerWidget {
  const MailTidyNote({super.key});

  /// For fewer nobody is asked. The page of the accounts leads there too.
  static const _fewest = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(mailTidyClosedProvider) ||
        // One thing after the other.
        (ref.watch(knownInSpamProvider).value?.isNotEmpty ?? false) ||
        ref.watch(askedCheckerProvider) != null ||
        ref.watch(hasScheduledNoteProvider) ||
        ref.watch(servicesNoteProvider) != null) {
      return const SizedBox();
    }
    final count = ref.watch(mailGroupCountProvider).value ?? 0;
    if (count < _fewest) return const SizedBox();
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: AppNotice(
        icon: AppIcon(AppIcons.link),
        text: texts.mailTidyNote(count),
        actions: [
          AppButton(
            label: texts.mailTidyGo,
            onPressed: () async {
              await openMailTidy(context);
              if (context.mounted) ref.invalidate(mailGroupCountProvider);
            },
          ),
          AppButton(
            label: texts.mailTidyNever,
            kind: AppButtonKind.quiet,
            onPressed: ref.read(mailTidyClosedProvider.notifier).close,
          ),
        ],
      ),
    );
  }
}

/// The way to it from the page of the mail accounts.
class MailTidyRow extends StatelessWidget {
  const MailTidyRow({super.key});

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.link,
      title: texts.mailTidy,
      text: texts.mailTidyHint,
      onPressed: () => unawaited(openMailTidy(context)),
    );
  }
}
