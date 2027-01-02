// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show realName;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';
import 'mail_hit.dart';
import 'mail_item_view.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_tile.dart';

/// The folders of all mail accounts. With [folderId] that one is open, and with
/// [mailId] this mail in it.
Future<void> openMailFolders(
  BuildContext context, {
  String? folderId,
  String? mailId,
}) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => MailFoldersDialog(folderId: folderId, mailId: mailId),
);

/// The way to them, in the dialog for the own account and on the page of the
/// mail accounts. Not there without one.
class MailFoldersRow extends ConsumerWidget {
  const MailFoldersRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(mailNowProvider.select((now) => now.accounts.isEmpty))) {
      return const SizedBox();
    }
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.folder,
      title: texts.mailFolders,
      text: texts.mailFoldersHint,
      onPressed: () => unawaited(openMailFolders(context)),
    );
  }
}

/// The folders as they are known here. Read again with every change.
final mailFoldersProvider = FutureProvider<List<MailFolderInfo>>((ref) async {
  ref.watch(mailNowProvider);
  try {
    return await ref.watch(mailDeskProvider)?.folders() ?? const [];
  } on MailException {
    return const [];
  }
});

/// What the server keeps beside the conversations: a list of folders, the mails
/// of one, and one of these.
class MailFoldersDialog extends ConsumerStatefulWidget {
  const MailFoldersDialog({super.key, this.folderId, this.mailId});

  final String? folderId;
  final String? mailId;

  @override
  ConsumerState<MailFoldersDialog> createState() => _MailFoldersDialogState();
}

class _MailFoldersDialogState extends ConsumerState<MailFoldersDialog> {
  late final MailDesk _desk = ref.read(mailDeskProvider)!;

  /// The ID of the folder whose page is open, and what was known of it last.
  late String? _opened = widget.folderId;
  MailFolderInfo? _folder;
  OpenMailFolder? _open;
  StreamSubscription<void>? _updates;
  MailsRead? _read;
  MailFailure? _failure;

  /// The account of which the folder for spam is chosen.
  String? _choosing;

  /// The mail whose page is open.
  MailItem? _mail;
  bool _isLoadingOlder = false;
  MailFailure? _olderFailure;

  @override
  void initState() {
    super.initState();
    unawaited(_begin());
  }

  @override
  void dispose() {
    _leave();
    _searched.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    if (widget.folderId case final id?) await _enter(id, mailId: widget.mailId);
    try {
      await _desk.lookForFolders();
    } on MailException {
      // The page of the accounts says which one has no connection. What is known
      // here stays.
    }
  }

  /// What is looked for in the open folder.
  final _searched = TextEditingController();
  Timer? _typing;

  bool get _isSearching => !SearchQuery(_searched.text).isTooShort;

  void _search(String text) {
    _typing?.cancel();
    _typing = Timer(AppDurations.typing, () async {
      try {
        await _open?.find(SearchQuery(text));
      } on MailException catch (error) {
        if (mounted) setState(() => _olderFailure = error.failure);
      }
    });
    setState(() => _olderFailure = null);
  }

  void _leave() {
    _typing?.cancel();
    _searched.clear();
    unawaited(_updates?.cancel());
    unawaited(_open?.close());
    _updates = null;
    _open = null;
    _read = null;
  }

  Future<void> _enter(
    String id, {
    MailFolderInfo? known,
    String? mailId,
  }) async {
    setState(() {
      _leave();
      _opened = id;
      _folder = known;
      _mail = null;
      _failure = _olderFailure = null;
      _isLoadingOlder = false;
    });
    OpenMailFolder? open;
    MailFailure? failure;
    try {
      open = await _desk.openFolder(id);
    } on MailException catch (error) {
      failure = error.failure;
    }
    // Somebody was faster.
    if (!mounted || _opened != id || _open != null) {
      return unawaited(open?.close());
    }
    setState(() {
      _failure = failure;
      _open = open;
      if (open == null) return;
      _folder = open.folder ?? known;
      _read = MailsRead(
        open,
        ref.read(readsMailProvider),
        () => _desk.knownDomains,
      );
      _mail = open.mails.where((mail) => mail.id == mailId).firstOrNull;
    });
    _updates = open?.updates.listen((_) {
      if (!mounted) return;
      setState(() {
        _folder = open!.folder ?? _folder;
        final id = _mail?.id;
        _mail = open.mails.where((mail) => mail.id == id).firstOrNull ?? _mail;
      });
    });
  }

  void _back() => setState(() {
    if (_choosing != null) {
      _choosing = null;
      return;
    }
    if (_mail != null) {
      _mail = null;
      return;
    }
    _leave();
    _opened = _folder = null;
  });

  Future<void> _try(Future<void> Function() work) async {
    try {
      await work();
    } on MailException catch (error) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(error.failure);
    }
  }

  Future<void> _move(MailItem mail, MailShelf shelf) => _try(() async {
    final step = await _open!.move(mail.id, shelf);
    if (!mounted) return;
    if (_mail?.id == mail.id) setState(() => _mail = null);
    ref.read(mailToastProvider.notifier).moved(shelf, step);
  });

  Future<void> _loadOlder() async {
    final open = _open;
    if (_isLoadingOlder || open == null || !mounted) return;
    setState(() {
      _isLoadingOlder = true;
      _olderFailure = null;
    });
    MailFailure? failure;
    try {
      await open.loadOlder();
    } on MailException catch (error) {
      failure = error.failure;
    }
    if (!mounted || open != _open) return;
    setState(() {
      _isLoadingOlder = false;
      _olderFailure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final folder = _folder;
    final mail = _mail;
    final isOpen = _opened != null;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: isOpen || _choosing != null ? _back : null,
      pages: [
        _foldersPage(texts),
        if (_choosing case final accountId?) _spamPage(texts, accountId),
        if (isOpen) _folderPage(texts, folder),
        if (mail != null && folder != null)
          mailDialogPage(
            texts,
            mail,
            _read!,
            hasBack: true,
            onCheck: () => unawaited(_try(() => _open!.checkSender(mail.id))),
            onRead: () {
              if (mail.isUnread) {
                unawaited(_try(() => _open!.mark(mail.id, isRead: true)));
              }
            },
            // What one comes here for. Everything else is in the menu of a row.
            actions: [
              if (folder.kind == MailFolderKind.spam ||
                  folder.kind == MailFolderKind.trash)
                for (final shelf in _open!.shelvesFor(mail.id).reversed)
                  AppButton(
                    label: texts.mailShelfFrom(folder.kind, shelf),
                    onPressed: () => unawaited(_move(mail, shelf)),
                  ),
            ],
          ),
      ],
    );
  }

  static AppIconData _iconOf(MailFolderKind kind) => switch (kind) {
    MailFolderKind.spam => AppIcons.spam,
    MailFolderKind.trash => AppIcons.trash,
    MailFolderKind.archive || MailFolderKind.all => AppIcons.archive,
    MailFolderKind.sent => AppIcons.send,
    MailFolderKind.drafts => AppIcons.edit,
    MailFolderKind.flagged => AppIcons.flag,
    MailFolderKind.own => AppIcons.folder,
  };

  AppDialogPage _foldersPage(AppLocalizations texts) {
    final folders = ref.watch(mailFoldersProvider).value;
    final accounts = ref.watch(mailNowProvider.select((now) => now.accounts));
    Widget row(MailFolderInfo folder) => AppRow(
      key: ValueKey(folder.id),
      icon: _iconOf(folder.kind),
      title: texts.mailFolderName(folder),
      text: folder.kind != MailFolderKind.own || folder.above.isEmpty
          ? null
          : folder.above.map(foreignName).join(' / '),
      value: folder.unread == 0 ? null : texts.mailFolderUnread(folder.unread),
      onPressed: () => unawaited(_enter(folder.id, known: folder)),
    );
    final theme = AppTheme.of(context);
    return AppDialogPage(
      key: const ValueKey('folders'),
      title: texts.mailFolders,
      child: folders == null
          ? const SizedBox(height: 240)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (folders.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      texts.mailFoldersNone,
                      style: theme.text(AppTextSizes.body),
                    ),
                  ),
                for (final account in accounts)
                  if (folders.where((one) => one.accountId == account.id)
                      case final some when some.isNotEmpty) ...[
                    if (accounts.length > 1)
                      AppSectionLabel(shownAddress(account.address)),
                    for (final folder in some)
                      if (folder.kind != MailFolderKind.own) row(folder),
                    if (_canChooseSpam(some))
                      AppRow(
                        icon: AppIcons.spam,
                        title: texts.mailSpamFolder,
                        value: switch (_chosenSpam(some)) {
                          null => texts.mailSpamFolderNone,
                          final folder => foreignName(folder.name),
                        },
                        onPressed: () => setState(() => _choosing = account.id),
                      ),
                    if (accounts.length == 1 &&
                        some.last.kind == MailFolderKind.own)
                      AppSectionLabel(texts.mailFolderOwn),
                    for (final folder in some)
                      if (folder.kind == MailFolderKind.own) row(folder),
                  ],
              ],
            ),
    );
  }

  static MailFolderInfo? _chosenSpam(Iterable<MailFolderInfo> folders) =>
      folders
          .where((one) => one.kind == MailFolderKind.spam && one.isChosen)
          .firstOrNull;

  /// Only where the server does not say it, and there is something to choose.
  static bool _canChooseSpam(Iterable<MailFolderInfo> folders) {
    final spam = folders
        .where((one) => one.kind == MailFolderKind.spam)
        .firstOrNull;
    return spam == null
        ? folders.any((one) => one.kind == MailFolderKind.own)
        : spam.isChosen;
  }

  AppDialogPage _spamPage(AppLocalizations texts, String accountId) {
    final folders = [
      for (final one
          in ref.watch(mailFoldersProvider).value ?? const <MailFolderInfo>[])
        if (one.accountId == accountId &&
            (one.kind == MailFolderKind.own ||
                one.kind == MailFolderKind.spam && one.isChosen))
          one,
    ];
    return AppDialogPage(
      key: const ValueKey('spam folder'),
      title: texts.mailSpamFolder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(
              texts.mailSpamFolderText,
              style: AppTheme.of(context).text(AppTextSizes.body),
            ),
          ),
          AppChoices<String>(
            label: texts.mailSpamFolder,
            // No folder has an empty one.
            value: _chosenSpam(folders)?.id ?? '',
            choices: [
              (value: '', title: texts.mailSpamFolderNone, text: null),
              for (final folder in folders)
                (
                  value: folder.id,
                  title: [
                    ...folder.above,
                    folder.name,
                  ].map(foreignName).join(' / '),
                  text: null,
                ),
            ],
            onChanged: (id) => unawaited(
              _try(() => _desk.chooseSpam(accountId, id.isEmpty ? null : id)),
            ),
          ),
        ],
      ),
    );
  }

  AppDialogPage _folderPage(AppLocalizations texts, MailFolderInfo? folder) {
    final theme = AppTheme.of(context);
    final accounts = ref.watch(mailNowProvider.select((now) => now.accounts));
    final address = accounts.length < 2
        ? null
        : accounts
              .where((one) => one.id == folder?.accountId)
              .firstOrNull
              ?.address;
    return AppDialogPage(
      key: const ValueKey('folder'),
      title: folder == null ? texts.mailFolders : texts.mailFolderName(folder),
      isList: true,
      // Which one it is, where several have the same folders.
      head: address == null
          ? null
          : Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(26, 2, 26, 4),
              child: Text(
                shownAddress(address),
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_open != null && (_open!.mails.isNotEmpty || _isSearching))
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                  child: AppSearchField(
                    controller: _searched,
                    label: texts.mailFolderSearch,
                    clearLabel: texts.searchClear,
                    touch: isTouchPlatform,
                    onChanged: _search,
                  ),
                ),
              Expanded(child: _mails(texts, folder)),
            ],
          ),
          // The list behind this says it too, but nobody sees that now.
          const Positioned(
            left: 14,
            right: 14,
            bottom: 14,
            child: Center(child: ListToast()),
          ),
        ],
      ),
    );
  }

  Widget _mails(AppLocalizations texts, MailFolderInfo? folder) {
    final theme = AppTheme.of(context);
    final open = _open;
    Widget notice(MailFailure failure, VoidCallback again) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: AppNotice(
        icon: AppIcon(AppIcons.info),
        text: texts.mailFailure(failure),
        actions: [AppButton(label: texts.tryAgain, onPressed: again)],
      ),
    );
    Widget alone(Widget child) => ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      children: [child],
    );
    Widget spinner() => const Padding(
      padding: EdgeInsets.all(24),
      child: Center(child: AppLateSpinner()),
    );
    if (_failure case final failure?) {
      return alone(
        notice(failure, () {
          if (folder != null) unawaited(_enter(folder.id, known: folder));
        }),
      );
    }
    if (open == null || folder == null) return alone(spinner());
    final mails = open.mails;
    if (mails.isEmpty) {
      return alone(
        open.problem != null
            ? notice(open.problem!, () => unawaited(open.read()))
            : open.isReading && !_isSearching ||
                  open.hasOlder && !_isSearching && _olderFailure == null
            ? spinner()
            : Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Text(
                  _isSearching
                      ? texts.mailFolderNothing
                      : texts.mailFolderEmpty,
                  style: theme.text(
                    AppTextSizes.body,
                    color: theme.colors.textMuted,
                  ),
                ),
              ),
      );
    }
    final hasNotice = open.problem != null;
    final now = clockTime();
    return ListView.builder(
      // The toast covers nothing at the end.
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 76),
      itemCount: mails.length + 1 + (hasNotice ? 1 : 0),
      itemBuilder: (context, index) {
        final i = hasNotice ? index - 1 : index;
        if (i < 0) return notice(open.problem!, () => unawaited(open.read()));
        if (i < mails.length) {
          return _row(texts, folder, mails[i], now);
        }
        if (_olderFailure case final failure?) {
          return notice(failure, () => unawaited(_loadOlder()));
        }
        // What only the server has is not looked through by itself.
        if (_isSearching && !open.hasOlder) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              texts.mailFolderLocal,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          );
        }
        if (!open.hasOlder || hasNotice) return const SizedBox();
        scheduleMicrotask(_loadOlder);
        return spinner();
      },
    );
  }

  Widget _row(
    AppLocalizations texts,
    MailFolderInfo folder,
    MailItem mail,
    DateTime now,
  ) {
    // Of an own mail it matters to whom it went.
    final person = mail.isOwn ? mail.to.firstOrNull : mail.from;
    final name = person == null
        ? mail.isOwn
              ? texts.mailOwn
              : texts.mailUnclear
        : mail.isOwn
        ? texts.mailTo(texts.mailPerson(person))
        : texts.mailPerson(person);
    // Nobody is called anything there without the address beside it.
    final address = mail.isSpam && person != null
        ? shownAddress(person.address)
        : null;
    final entries = [
      AppContextMenuEntry(
        texts.mailOpen,
        AppIcons.open,
        () => setState(() => _mail = mail),
      ),
      if (!mail.isOwn)
        AppContextMenuEntry(
          mail.isUnread ? texts.menuMarkRead : texts.menuMarkUnread,
          mail.isUnread ? AppIcons.check : AppIcons.unread,
          () => unawaited(
            _try(() => _open!.mark(mail.id, isRead: mail.isUnread)),
          ),
        ),
      for (final shelf in _open!.shelvesFor(mail.id))
        AppContextMenuEntry(
          texts.mailShelfFrom(folder.kind, shelf),
          switch (shelf) {
            MailShelf.archive => AppIcons.archive,
            MailShelf.trash => AppIcons.trash,
            MailShelf.spam => AppIcons.spam,
            MailShelf.back => AppIcons.inbox,
          },
          () => unawaited(_move(mail, shelf)),
        ),
    ];
    final avatar = AppAvatar(
      id: (person?.address ?? '').toLowerCase(),
      // Without the signs around a name, which are no letters.
      name: person == null
          ? name
          : realName(person.name) ?? readableAddress(person.address),
      icon: person == null ? AppIcons.warning : null,
    );
    if (_open!.foundIn(mail.id) case final hit?) {
      final (:subject, :inSubject, :text, :found) = mailHitLine(
        texts,
        mail,
        hit,
      );
      return AppSearchHit(
        key: ValueKey(mail.id),
        avatar: avatar,
        name: name,
        address: address == name ? null : address,
        time: texts.listTime(context, mail.time, now),
        title: subject,
        titleFound: inSubject,
        text: text,
        found: found,
        label: texts.searchHitSpoken(
          name,
          address ?? texts.mailService,
          texts.listTimeSpoken(mail.time, now) ??
              texts.moment(context, mail.time, now),
          [subject, text].join('. '),
        ),
        onPressed: () => setState(() => _mail = mail),
      );
    }
    return AppConversationTile(
      key: ValueKey(mail.id),
      avatar: avatar,
      name: name,
      address: address == name ? null : address,
      preview: texts.mailLine(mail, sender: person?.name ?? ''),
      time: texts.listTime(context, mail.time, now),
      timeLabel: texts.listTimeSpoken(mail.time, now),
      isMarked: mail.isUnread,
      calls: !mail.isSpam,
      markedLabel: texts.mailFolderUnread(1),
      onPressed: () => setState(() => _mail = mail),
      menuHint: texts.messageMenu,
      spokenActions: {
        for (final entry in entries) entry.label: entry.onPressed,
      },
      onMenu: (place) => unawaited(
        showAppContextMenu(
          context,
          place: place,
          label: texts.mailFrom(name),
          closeLabel: texts.close,
          entries: entries,
        ),
      ),
    );
  }
}
