// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/chat_toast.dart';
import '../home/kept_entries.dart';
import '../media/avatar_store.dart' show listedAvatar;
import '../people/same_person_dialog.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'mail_avatar.dart';
import 'mail_join_dialog.dart';
import 'mail_providers.dart';
import 'mail_rename_dialog.dart';
import 'mail_selection.dart';
import 'mail_texts.dart';
import 'mail_unsubscribe.dart';

/// What can be done with a conversation by mail as a whole.
List<AppContextMenuEntry> mailTalkEntries(
  BuildContext context,
  AppLocalizations texts,
  WidgetRef ref,
  MailTalk talk,
) {
  final toasts = ref.read(mailToastProvider.notifier);
  return [
    if (talk.unread > 0)
      AppContextMenuEntry(
        texts.menuMarkRead,
        AppIcons.check,
        () => unawaited(toasts.markRead(talk)),
      )
    else if (!talk.newest.isOwn || talk.count > 1)
      AppContextMenuEntry(
        texts.menuMarkUnread,
        AppIcons.unread,
        () => unawaited(toasts.markUnread(talk)),
      ),
    ?unsubscribeEntry(texts, ref, talk, talk.subscription),
    ...keptEntries(texts, ref, talk.id, now: talk.kept),
    AppContextMenuEntry(
      texts.mailArchive,
      AppIcons.archive,
      () => unawaited(toasts.putAway(talk, MailShelf.archive)),
    ),
    AppContextMenuEntry(
      texts.mailTrash,
      AppIcons.trash,
      () => unawaited(toasts.putAway(talk, MailShelf.trash)),
    ),
    if (talk.kind != ConversationKind.self)
      AppContextMenuEntry(
        texts.mailSpam,
        AppIcons.spam,
        () => unawaited(toasts.putAway(talk, MailShelf.spam)),
      ),
    AppContextMenuEntry(
      texts.mailSelect,
      AppIcons.checks,
      () => ref.read(mailSelectionProvider.notifier).start(talk.id),
    ),
    if (canJoinMailWithChat(ref, talk))
      AppContextMenuEntry(
        texts.samePerson,
        AppIcons.person,
        () => unawaited(openSamePersonOfMail(context, ref, talk)),
      ),
    if (canJoinMail(talk)) ...[
      AppContextMenuEntry(
        texts.mailRename,
        AppIcons.edit,
        () => unawaited(openMailRename(context, talk)),
      ),
      AppContextMenuEntry(
        texts.mailJoin,
        AppIcons.link,
        () => unawaited(openMailJoin(context, talk)),
      ),
      if (talk.addresses.length > 1)
        AppContextMenuEntry(
          texts.separatePerson,
          AppIcons.person,
          () => unawaited(toasts.separate(talk)),
        ),
    ],
  ];
}

/// Opens the menu of a conversation by mail beside [place].
void openMailTalkMenu(
  BuildContext context,
  WidgetRef ref,
  MailTalk talk,
  Rect place, {
  VoidCallback? onSearch,
}) {
  final texts = AppLocalizations.of(context);
  unawaited(
    showAppContextMenu(
      context,
      place: place,
      label: texts.mailTalkName(talk),
      closeLabel: texts.close,
      entries: [
        if (onSearch != null)
          AppContextMenuEntry(
            texts.actionSearchChat,
            AppIcons.search,
            onSearch,
          ),
        ...mailTalkEntries(context, texts, ref, talk),
      ],
    ),
  );
}

/// A conversation by mail between the chats.
class MailTile extends ConsumerStatefulWidget {
  const MailTile({
    super.key,
    required this.talk,
    required this.isNarrow,
    required this.now,
    this.nodes,
  }) : isRow = true;

  /// Only the picture and the name, for what is kept at the top and at the end.
  const MailTile.kept({
    super.key,
    required this.talk,
    required this.isNarrow,
    required this.now,
    required this.nodes,
  }) : isRow = false;

  final bool isRow;

  /// See [ChatTile.nodes].
  final Map<String, FocusNode>? nodes;
  final MailTalk talk;
  final bool isNarrow;
  final DateTime now;

  @override
  ConsumerState<MailTile> createState() => _MailTileState();
}

class _MailTileState extends ConsumerState<MailTile> {
  late final FocusedChat _focused = ref.read(focusedChatProvider.notifier);
  final _node = FocusNode();
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    widget.nodes?[widget.talk.id] = _node;
  }

  @override
  void dispose() {
    // The other tile of the same conversation may be there already.
    if (widget.nodes?[widget.talk.id] == _node) {
      widget.nodes!.remove(widget.talk.id);
    }
    _node.dispose();
    if (_hasFocus) {
      final (focused, id) = (_focused, widget.talk.id);
      // Nothing may change while widgets go.
      scheduleMicrotask(() => focused.leave(id));
    }
    super.dispose();
  }

  void _onFocus(bool hasFocus) {
    _hasFocus = hasFocus;
    hasFocus ? _focused.focus(widget.talk.id) : _focused.leave(widget.talk.id);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final colors = AppTheme.of(context).colors;
    final MailTile(:talk, :isNarrow, :now) = widget;
    final isOpen = ref.watch(openChatProvider.select((id) => id == talk.id));
    final telling = ref.watch(
      mailNamesakesProvider.select((all) => all[talk.id]),
    );
    final entries = mailTalkEntries(context, texts, ref, talk);
    final draft = isOpen
        ? ''
        : (ref.read(localStoreProvider)[mailDraftName(talk.id)] ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
    final toasts = ref.read(mailToastProvider.notifier);
    final name = texts.mailTalkName(talk);
    final preview = draft.isEmpty
        ? texts.mailPreview(talk)
        : texts.previewDraft(draft);
    final timeLabel = texts.listTimeSpoken(talk.newest.time, now);
    final spokenActions = {
      for (final entry in entries) entry.label: entry.onPressed,
    };
    final keptSize = AppPinnedGrid.avatarSize(touch: isNarrow);
    // While several are selected a press checks a row, and nothing else happens.
    final isChosen = ref.watch(
      mailSelectionProvider.select((ids) => ids?.contains(talk.id)),
    );
    void open() => isChosen == null
        ? ref.read(openChatProvider.notifier).open(talk.id)
        : ref.read(mailSelectionProvider.notifier).toggle(talk.id);
    void openMenu(Rect place) => openMailTalkMenu(context, ref, talk, place);
    final found = ref.watch(
      foundMailProvider.select((one) => one?.id == talk.id ? one : null),
    );
    final service = talk.addresses.length > 1
        ? '${texts.mailService}, ${texts.mailAddresses(talk.addresses.length)}'
        : texts.mailService;
    final tile = AppConversationTile(
      avatar: MailAvatar(
        talk,
        size: listedAvatar(isNarrow: isNarrow),
        isInList: true,
      ),
      name: name,
      address: telling == null ? null : shownAddress(telling),
      service: service,
      preview: preview,
      time: texts.listTime(context, talk.newest.time, now),
      timeLabel: timeLabel,
      unread: talk.unread,
      unreadLabel: texts.unread(talk.unread),
      selected: !isNarrow && isOpen,
      isChosen: isChosen,
      focusNode: _node,
      onPressed: open,
      menuHint: texts.messageMenu,
      spokenActions: spokenActions,
      onMenu: isChosen == null ? openMenu : null,
    );
    return AppLightUp(
      shows: found?.times,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: _onFocus,
        child: !widget.isRow
            ? AppPinnedTile(
                avatar: MailAvatar(talk, size: keptSize, isInList: true),
                avatarSize: keptSize,
                name: name,
                unread: talk.unread,
                hasDraft: draft.isNotEmpty,
                spoken: [
                  service,
                  if (talk.unread > 0) texts.unread(talk.unread),
                  preview,
                  ?timeLabel,
                ],
                selected: !isNarrow && isOpen,
                focusNode: _node,
                onPressed: open,
                onMenu: openMenu,
                menuHint: texts.messageMenu,
                spokenActions: spokenActions,
              )
            : isChosen != null
            ? tile
            : AppSwipeActions(
                towardsEnd: talk.unread == 0
                    ? AppSwipeAction(
                        texts.swipeUnread,
                        AppIcons.unread,
                        () => unawaited(toasts.markUnread(talk)),
                      )
                    : AppSwipeAction(
                        texts.swipeRead,
                        AppIcons.check,
                        () => unawaited(toasts.markRead(talk)),
                      ),
                furtherTowardsEnd: topSwipe(
                  texts,
                  ref,
                  talk.id,
                  now: talk.kept,
                ),
                towardsStart: [
                  AppSwipeAction(
                    texts.mailArchive,
                    AppIcons.archive,
                    () => unawaited(toasts.putAway(talk, MailShelf.archive)),
                    ground: colors.swipeMute,
                  ),
                  AppSwipeAction(
                    texts.mailTrashShort,
                    AppIcons.trash,
                    () => unawaited(toasts.putAway(talk, MailShelf.trash)),
                    ground: colors.swipeAway,
                    takesAway: true,
                  ),
                ],
                child: tile,
              ),
      ),
    );
  }
}

/// Loads older conversations by mail once the end of the list is near, or after
/// a press if something is kept below them: that would otherwise go further
/// away whenever somebody comes near, and could not be reached among many mails.
class MoreMail extends ConsumerStatefulWidget {
  const MoreMail({super.key, required this.waits});

  /// For a press.
  final bool waits;

  @override
  ConsumerState<MoreMail> createState() => _MoreMailState();
}

class _MoreMailState extends ConsumerState<MoreMail> {
  bool _isLoading = false;

  Future<void> _load() async {
    if (_isLoading || !mounted) return;
    _isLoading = true;
    try {
      await ref.read(mailDeskProvider)?.loadMoreTalks();
    } on MailException {
      // The next look at the end of the list tries again.
    } finally {
      _isLoading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasMore = ref.watch(mailNowProvider.select((now) => now.hasMore));
    if (widget.waits) {
      return SliverToBoxAdapter(
        child: !hasMore
            ? const SizedBox()
            : Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: AppRow(
                  icon: AppIcons.mail,
                  title: AppLocalizations.of(context).mailOlder,
                  leads: false,
                  onPressed: () => unawaited(_load()),
                ),
              ),
      );
    }
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        if (hasMore && constraints.remainingCacheExtent > 0) {
          scheduleMicrotask(_load);
        }
        return const SliverToBoxAdapter(child: SizedBox());
      },
    );
  }
}

/// What was just done with a chat or with mails, and the way back.
class ListToast extends ConsumerWidget {
  const ListToast({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(mailToastProvider);
    if (toast == null) return const ChatToastView();
    if (toast.unsubscribed case final talk?) {
      return UnsubscribedToast(talk, toast.step, key: ValueKey(toast));
    }
    final texts = AppLocalizations.of(context);
    final toasts = ref.read(mailToastProvider.notifier);
    final canUndo = toast.undo != null;
    void undo() => unawaited(toasts.undo());
    // Somebody else has chosen it.
    String shortName(MailTalk talk) =>
        cleanName(texts.mailTalkName(talk), longest: 40);
    return AppActions(
      key: ValueKey(toast),
      handlers: {if (canUndo) AppAction.undo: undo},
      child: AppToast(
        text: switch (toast) {
          MailToast(:final failure?) => texts.mailFailure(failure),
          MailToast(:final joined?, :final isOwnName?) =>
            isOwnName
                ? texts.mailRenamed(shortName(joined))
                : texts.mailRenamedBack(shortName(joined)),
          MailToast(:final joined?) =>
            toast.count > 0
                ? texts.toastJoined(shortName(joined))
                : texts.mailSeparated(shortName(joined)),
          MailToast(shelf: MailShelf.archive) => texts.mailArchived(
            toast.count,
          ),
          MailToast(shelf: MailShelf.spam) => texts.mailMovedToSpam(
            toast.count,
          ),
          MailToast(shelf: MailShelf.back) => texts.mailMovedBack(toast.count),
          _ => texts.mailTrashed(toast.count),
        },
        actionLabel: !canUndo ? texts.close : texts.undo,
        shortcut: isTouchPlatform || !canUndo
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: !canUndo ? toasts.close : undo,
      ),
    );
  }
}
