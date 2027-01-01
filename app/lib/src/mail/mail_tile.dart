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
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// The letters of whoever a conversation by mail is with, and the sign for mail.
class MailAvatar extends StatelessWidget {
  const MailAvatar(this.talk, {super.key, this.size = 40, this.isEnd = false});

  final MailTalk talk;
  final double size;
  final bool isEnd;

  @override
  Widget build(BuildContext context) => AppAvatar(
    id: talk.address.isEmpty ? talk.kind.name : talk.address.toLowerCase(),
    name: (talk.name ?? '').trim().isEmpty ? talk.address : talk.name!,
    service: ServiceLook.mail,
    size: size,
    isEnd: isEnd,
    icon: switch (talk.kind) {
      ConversationKind.person => null,
      ConversationKind.list => AppIcons.group,
      ConversationKind.self => AppIcons.edit,
      ConversationKind.unclear => AppIcons.warning,
    },
  );
}

/// What can be done with a conversation by mail as a whole.
List<AppContextMenuEntry> mailTalkEntries(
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
  ];
}

/// Opens the menu of a conversation by mail beside [place].
void openMailTalkMenu(
  BuildContext context,
  WidgetRef ref,
  MailTalk talk,
  Rect place,
) {
  final texts = AppLocalizations.of(context);
  unawaited(
    showAppContextMenu(
      context,
      place: place,
      label: texts.mailTalkName(talk),
      closeLabel: texts.close,
      entries: mailTalkEntries(texts, ref, talk),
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
    final entries = mailTalkEntries(texts, ref, talk);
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
    void open() => ref.read(openChatProvider.notifier).open(talk.id);
    void openMenu(Rect place) => openMailTalkMenu(context, ref, talk, place);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: !widget.isRow
          ? AppPinnedTile(
              avatar: MailAvatar(talk, size: keptSize),
              avatarSize: keptSize,
              name: name,
              unread: talk.unread,
              hasDraft: draft.isNotEmpty,
              spoken: [
                texts.mailService,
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
              furtherTowardsEnd: topSwipe(texts, ref, talk.id, now: talk.kept),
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
              child: AppConversationTile(
                avatar: MailAvatar(
                  talk,
                  size: listedAvatar(isNarrow: isNarrow),
                ),
                name: name,
                service: texts.mailService,
                preview: preview,
                time: texts.listTime(context, talk.newest.time, now),
                timeLabel: timeLabel,
                unread: talk.unread,
                unreadLabel: texts.unread(talk.unread),
                selected: !isNarrow && isOpen,
                focusNode: _node,
                onPressed: open,
                menuHint: texts.messageMenu,
                spokenActions: spokenActions,
                onMenu: openMenu,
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
    final texts = AppLocalizations.of(context);
    final toasts = ref.read(mailToastProvider.notifier);
    final step = toast.step;
    void undo() => unawaited(toasts.undo());
    return AppActions(
      key: ValueKey(toast),
      handlers: {if (step != null) AppAction.undo: undo},
      child: AppToast(
        text: switch (toast) {
          MailToast(:final failure?) => texts.mailFailure(failure),
          MailToast(shelf: MailShelf.archive) => texts.mailArchived(
            step!.count,
          ),
          _ => texts.mailTrashed(step!.count),
        },
        actionLabel: step == null ? texts.close : texts.undo,
        shortcut: isTouchPlatform || step == null
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: step == null ? toasts.close : undo,
      ),
    );
  }
}
