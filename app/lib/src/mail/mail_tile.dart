// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/chat_toast.dart';
import '../media/avatar_store.dart' show listedAvatar;
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'mail_join_dialog.dart';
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
    name: (talk.name ?? '').trim().isEmpty
        ? readableAddress(talk.address)
        : talk.name!,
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
    if (canJoinMail(talk)) ...[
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
  Rect place,
) {
  final texts = AppLocalizations.of(context);
  unawaited(
    showAppContextMenu(
      context,
      place: place,
      label: texts.mailTalkName(talk),
      closeLabel: texts.close,
      entries: mailTalkEntries(context, texts, ref, talk),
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
  });

  final MailTalk talk;
  final bool isNarrow;
  final DateTime now;

  @override
  ConsumerState<MailTile> createState() => _MailTileState();
}

class _MailTileState extends ConsumerState<MailTile> {
  late final FocusedChat _focused = ref.read(focusedChatProvider.notifier);
  bool _hasFocus = false;

  @override
  void dispose() {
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
    final isNamesake = ref.watch(
      mailNamesakesProvider.select((ids) => ids.contains(talk.id)),
    );
    final entries = mailTalkEntries(context, texts, ref, talk);
    final draft = isOpen
        ? ''
        : (ref.read(localStoreProvider)[mailDraftName(talk.id)] ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
    final toasts = ref.read(mailToastProvider.notifier);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: AppSwipeActions(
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
          avatar: MailAvatar(talk, size: listedAvatar(isNarrow: isNarrow)),
          name: texts.mailTalkName(talk),
          address: isNamesake ? readableAddress(talk.address) : null,
          service: texts.mailService,
          preview: draft.isEmpty
              ? texts.mailPreview(talk)
              : texts.previewDraft(draft),
          time: texts.listTime(context, talk.newest.time, now),
          timeLabel: texts.listTimeSpoken(talk.newest.time, now),
          unread: talk.unread,
          unreadLabel: texts.unread(talk.unread),
          selected: !isNarrow && isOpen,
          onPressed: () => ref.read(openChatProvider.notifier).open(talk.id),
          menuHint: texts.messageMenu,
          spokenActions: {
            for (final entry in entries) entry.label: entry.onPressed,
          },
          onMenu: (place) => openMailTalkMenu(context, ref, talk, place),
        ),
      ),
    );
  }
}

/// Loads older conversations by mail once the end of the list is near.
class MoreMail extends ConsumerStatefulWidget {
  const MoreMail({super.key});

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
          MailToast(:final joined?) =>
            toast.count > 0
                ? texts.toastJoined(shortName(joined))
                : texts.mailSeparated(shortName(joined)),
          MailToast(shelf: MailShelf.archive) => texts.mailArchived(
            toast.count,
          ),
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
