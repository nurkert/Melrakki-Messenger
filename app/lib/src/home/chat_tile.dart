// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../media/attachment_texts.dart';
import '../media/avatar_store.dart';
import '../media/recording.dart';
import '../people/chat_dialog.dart';
import '../shared/apart.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';

/// What can be done with a chat in the list, by its menu, by a screen reader
/// and in part by a swipe.
List<AppContextMenuEntry> _entriesFor(
  BuildContext context,
  WidgetRef ref,
  Chat chat,
) {
  final texts = AppLocalizations.of(context);
  final actions = ref.read(chatToastProvider.notifier);
  final isUnread = actions.isUnread(chat);
  final isMuted = chat.notices == ChatNotices.none;
  return [
    AppContextMenuEntry(
      isUnread ? texts.menuMarkRead : texts.menuMarkUnread,
      isUnread ? AppIcons.check : AppIcons.unread,
      () => unawaited(actions.toggleRead(chat)),
    ),
    AppContextMenuEntry(
      isMuted ? texts.menuUnmute : texts.menuMute,
      isMuted ? AppIcons.bell : AppIcons.bellOff,
      () => unawaited(actions.toggleMute(chat)),
    ),
    AppContextMenuEntry(
      chat.isPinned ? texts.menuUnpinChat : texts.menuPinChat,
      AppIcons.top,
      () => unawaited(actions.setPinned(chat.id, isPinned: !chat.isPinned)),
    ),
    for (final (label, icon, by) in [
      (texts.menuPinForward, AppIcons.above, -1),
      (texts.menuPinBack, AppIcons.below, 1),
    ])
      if (actions.canMovePin(chat.id, by))
        AppContextMenuEntry(
          label,
          icon,
          () => unawaited(actions.movePin(chat.id, by)),
        ),
    AppContextMenuEntry(
      texts.actionChatDetails,
      AppIcons.info,
      () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => ChatDialog(chatId: chat.id),
        ),
      ),
    ),
  ];
}

/// Opens the menu of a chat of the list beside [place].
void openChatMenu(BuildContext context, WidgetRef ref, Chat chat, Rect place) {
  final texts = AppLocalizations.of(context);
  unawaited(
    showAppContextMenu(
      context,
      place: place,
      label: texts.chatName(chat),
      closeLabel: texts.close,
      // The row can go while the menu is open, to the top or altogether.
      entries: _entriesFor(Navigator.of(context).context, ref, chat),
    ),
  );
}

/// One chat in the list, with all that can be done with it there.
class ChatTile extends ConsumerStatefulWidget {
  /// A row with the newest message.
  const ChatTile({
    super.key,
    required this.chat,
    required this.isNarrow,
    required this.now,
    this.nodes,
  }) : isRow = true;

  /// Only the picture and the name, for the chats at the top.
  const ChatTile.pinned({
    super.key,
    required this.chat,
    required this.isNarrow,
    required this.now,
    required this.nodes,
  }) : isRow = false;

  final bool isRow;
  final Chat chat;
  final bool isNarrow;
  final DateTime now;

  /// Holds the one of this tile, by the ID of the chat, so that the keyboard
  /// can follow a chat from a row to the top and back.
  final Map<String, FocusNode>? nodes;

  @override
  ConsumerState<ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends ConsumerState<ChatTile> {
  late final FocusedChat _focused;
  final _node = FocusNode();
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    widget.nodes?[widget.chat.id] = _node;
    _focused = ref.read(focusedChatProvider.notifier);
  }

  @override
  void dispose() {
    final focused = _focused;
    final id = widget.chat.id;
    // Nothing may change while widgets go.
    if (_hasFocus) {
      scheduleMicrotask(() => focused.leave(id));
    }
    // The other tile of the same chat may be there already.
    if (widget.nodes?[id] == _node) widget.nodes!.remove(id);
    _node.dispose();
    super.dispose();
  }

  void _onFocus(bool hasFocus) {
    _hasFocus = hasFocus;
    hasFocus ? _focused.focus(widget.chat.id) : _focused.leave(widget.chat.id);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final chat = widget.chat;
    final isNarrow = widget.isNarrow;
    final last = chat.lastMessage;
    final watched = ref.watch(
      watchedChatProvider.select((now) => now?.id == chat.id ? now : null),
    );
    final isOpen = ref.watch(openChatProvider.select((id) => id == chat.id));
    // What is recorded and not sent is said before what is typed.
    final typed = ref.watch(draftPreviewProvider(chat.id));
    final voice = ref.watch(
      recordingProvider.select((view) => view.kept[chat.id]?.duration),
    );
    final draft = voice != null && !isOpen
        ? [
            '${texts.attachmentVoice} · ${texts.length(voice)}',
            if (typed.isNotEmpty) typed,
          ].join(' · ')
        : typed;
    final apart = ref.watch(namesakesProvider.select((n) => n[chat.id]));
    final address = texts.apart(apart);
    final actions = ref.read(chatToastProvider.notifier);
    final unread = WatchedChat.unreadIn(chat, watched);
    final isUnread = actions.isUnread(chat);
    final isMarked = chat.isMarkedUnread && watched == null;
    final isMuted = chat.notices == ChatNotices.none;
    final entries = _entriesFor(context, ref, chat);
    final spokenActions = {
      for (final entry in entries) entry.label: entry.onPressed,
    };
    final preview = draft.isEmpty
        ? texts.preview(chat)
        : texts.previewDraft(draft);
    final timeLabel = last == null
        ? null
        : texts.listTimeSpoken(last.time, widget.now);
    final pinnedSize = AppPinnedGrid.avatarSize(touch: isNarrow);
    void open() => ref.read(openChatProvider.notifier).open(chat.id);
    void openMenu(Rect place) => openChatMenu(context, ref, chat, place);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: !widget.isRow
          ? AppPinnedTile(
              avatar: ChatAvatar(chat: chat, size: pinnedSize),
              avatarSize: pinnedSize,
              name: texts.chatName(chat),
              address: address,
              unread: unread,
              isMarked: isMarked,
              muted: isMuted,
              hasDraft: draft.isNotEmpty,
              spoken: [
                if (apart is! ApartByService) ?chat.bridge?.name,
                if (isMuted) texts.noticesNone,
                if (unread > 0)
                  texts.unread(unread)
                else if (isMarked)
                  texts.markedUnread,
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
              towardsEnd: AppSwipeAction(
                isUnread ? texts.swipeRead : texts.swipeUnread,
                isUnread ? AppIcons.check : AppIcons.unread,
                () => unawaited(actions.toggleRead(chat)),
              ),
              furtherTowardsEnd: AppSwipeAction(
                chat.isPinned ? texts.swipeUnpinChat : texts.swipePinChat,
                AppIcons.top,
                () => unawaited(actions.togglePin(chat.id)),
              ),
              towardsStart: AppSwipeAction(
                isMuted ? texts.swipeUnmute : texts.swipeMute,
                isMuted ? AppIcons.bell : AppIcons.bellOff,
                () => unawaited(actions.toggleMute(chat)),
              ),
              child: AppConversationTile(
                avatar: ChatAvatar(
                  chat: chat,
                  size: listedAvatar(isNarrow: isNarrow),
                ),
                name: texts.chatName(chat),
                address: address,
                service: chat.bridge?.name,
                preview: preview,
                time: last == null
                    ? ''
                    : texts.listTime(context, last.time, widget.now),
                timeLabel: timeLabel,
                unread: unread,
                unreadLabel: texts.unread(unread),
                isMarked: isMarked,
                markedLabel: texts.markedUnread,
                muted: isMuted,
                mutedLabel: texts.noticesNone,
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
