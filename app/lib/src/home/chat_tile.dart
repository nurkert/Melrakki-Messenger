// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/partings.dart';
import '../chats/session_providers.dart';
import '../chats/used_ways.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_texts.dart';
import '../media/attachment_texts.dart';
import '../media/avatar_store.dart';
import '../media/recording.dart';
import '../people/chat_dialog.dart';
import '../people/chat_rename_dialog.dart';
import '../people/same_person_dialog.dart';
import '../services/services_providers.dart';
import '../shared/apart.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import 'full_swipe.dart';
import 'kept_entries.dart';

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
    ...keptEntries(texts, ref, chat.id, now: chat.kept),
    // What is kept at the end stands out of the way already.
    if (!chat.isAtEnd && (chat.isQuiet || chat.goesOnIn == null))
      AppContextMenuEntry(
        chat.isQuiet ? texts.menuNotQuiet : texts.menuQuiet,
        AppIcons.archive,
        () => unawaited(actions.toggleQuiet(chat)),
      ),
    // Nobody means all of the ways with one press.
    if (chat.joined.isEmpty) _goodbye(texts, ref, chat),
    if (canRename(ref, chat))
      AppContextMenuEntry(
        texts.mailRename,
        AppIcons.edit,
        () => unawaited(openChatRename(context, chat.id)),
      ),
    if (canJoin(ref, chat)) _same(context, texts, chat),
    for (final talk in chat.mails)
      AppContextMenuEntry(
        texts.mailWith(readableAddress(talk.address)),
        AppIcons.mail,
        () => ref.read(openChatProvider.notifier).open(talk.id),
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

AppContextMenuEntry _same(
  BuildContext context,
  AppLocalizations texts,
  Chat chat,
) => AppContextMenuEntry(
  texts.samePerson,
  AppIcons.person,
  () => unawaited(openSamePerson(context, chat.id)),
);

/// Its last way out: a chat with one person is deleted, a group is left, and one
/// that comes through a bridge is only hidden.
AppContextMenuEntry _goodbye(AppLocalizations texts, WidgetRef ref, Chat chat) {
  void leave() => unawaited(ref.read(partingsProvider.notifier).leave(chat));
  return onlyHides(chat, ref.read(isFromBridgeProvider(chat.id)))
      ? AppContextMenuEntry(texts.menuHideChat, AppIcons.eyeOff, leave)
      : chat.isDirect
      ? AppContextMenuEntry(texts.swipeDelete, AppIcons.trash, leave)
      : AppContextMenuEntry(texts.leave, AppIcons.leave, leave);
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
    this.isAway = false,
  }) : isRow = true;

  /// Only the picture and the name, for the chats at the top and at the end.
  const ChatTile.kept({
    super.key,
    required this.chat,
    required this.isNarrow,
    required this.now,
    required this.nodes,
  }) : isRow = false,
       isAway = false;

  final bool isRow;

  /// It is out of the list, and its gap closes.
  final bool isAway;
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
    final last = chat.lastTime;
    final watched = ref.watch(
      watchedChatProvider.select(
        (now) => chat.all.any((one) => one.id == now?.id) ? now : null,
      ),
    );
    final isOpen = ref.watch(openChatProvider.select(chat.holds));
    // What is recorded and not sent is said before what is typed.
    final typed = [
      ref.watch(draftPreviewProvider(chat.id)),
      if (!isOpen)
        for (final talk in chat.mails)
          (ref.read(localStoreProvider)[mailDraftName(talk.id)] ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim(),
    ].firstWhere((text) => text.isNotEmpty, orElse: () => '');
    final voice = ref.watch(
      recordingProvider.select((view) => view.kept[chat.id]?.duration),
    );
    final draft = voice != null && !isOpen
        ? [
            '${texts.attachmentVoice} · ${texts.length(voice)}',
            if (typed.isNotEmpty) typed,
          ].join(' · ')
        : typed;
    final apart = ref.watch(lineNamesakesProvider.select((n) => n[chat.id]));
    final address = texts.apart(apart);
    // The sign at the picture says the service, so the row does not say it
    // again. The head of the chat and a screen reader still tell two of the same
    // name apart.
    final shownAddress = chat.all.any(signSaysService) ? null : address;
    final actions = ref.read(chatToastProvider.notifier);
    final unread = WatchedChat.unreadIn(chat, watched) + chat.unreadMails;
    final isUnread = actions.isUnread(chat);
    final isMarked = chat.isMarkedUnread && watched == null;
    final isMuted = chat.notices == ChatNotices.none;
    final entries = _entriesFor(context, ref, chat);
    final spokenActions = {
      for (final entry in entries) entry.label: entry.onPressed,
    };
    // Of somebody who is reached in several ways.
    final services = {
      for (final way in chat.joined) way.bridge?.name ?? texts.wayMatrix,
      if (chat.mails.isNotEmpty) texts.mailService,
    };
    final isOut = switch (chat.bridge) {
      null => false,
      final bridge => ref.watch(
        servicesProvider.select((now) => now.isOut(bridge)),
      ),
    };
    final preview = draft.isEmpty
        ? [
            if (isOut) texts.serviceNotConnectedRow,
            chat.isNewestMail
                ? [
                    // Below the name of a person it would look like their words.
                    ?texts.mailMark(chat.newestMail!.newest.mark),
                    texts.mailPreview(chat.newestMail!),
                  ].join(' · ')
                : texts.preview(chat),
          ].join(' · ')
        : texts.previewDraft(draft);
    final timeLabel = last == null
        ? null
        : texts.listTimeSpoken(last, widget.now);
    final pinnedSize = AppPinnedGrid.avatarSize(touch: isNarrow);
    final colors = AppTheme.of(context).colors;
    // The words on the button say what will happen.
    final hides = onlyHides(chat, ref.watch(isFromBridgeProvider(chat.id)));
    void open() => ref
        .read(openChatProvider.notifier)
        .open(ref.read(usedWaysProvider.notifier).toOpen(chat));
    void openMenu(Rect place) => openChatMenu(context, ref, chat, place);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: !widget.isRow
          ? AppPinnedTile(
              avatar: ChatAvatar(chat: chat, size: pinnedSize),
              avatarSize: pinnedSize,
              name: texts.chatRowName(chat),
              address: shownAddress,
              unread: unread,
              isMarked: isMarked,
              muted: isMuted,
              hasDraft: draft.isNotEmpty,
              spoken: [
                if (shownAddress == null) ?address,
                if (chat.joined.isNotEmpty)
                  ...services
                else if (apart is! ApartByService)
                  ?chat.bridge?.name,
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
              furtherTowardsEnd: topSwipe(texts, ref, chat.id, now: chat.kept),
              towardsStart: [
                AppSwipeAction(
                  isMuted ? texts.swipeUnmute : texts.swipeMute,
                  isMuted ? AppIcons.bell : AppIcons.bellOff,
                  () => unawaited(actions.toggleMute(chat)),
                  ground: colors.swipeMute,
                ),
                // Nobody means all of the ways with one finger.
                if (chat.joined.isEmpty)
                  AppSwipeAction(
                    hides
                        ? texts.swipeHide
                        : chat.isDirect
                        ? texts.swipeDelete
                        : texts.swipeLeave,
                    _goodbye(texts, ref, chat).icon,
                    _goodbye(texts, ref, chat).onPressed,
                    ground: hides ? colors.swipeMute : colors.swipeAway,
                    takesAway: true,
                  ),
              ],
              full: switch (ref.watch(fullSwipeProvider)) {
                FullSwipe.mute => 0,
                FullSwipe.leave => chat.joined.isEmpty ? 1 : null,
                FullSwipe.nothing => null,
              },
              isAway: widget.isAway,
              child: AppConversationTile(
                avatar: ChatAvatar(
                  chat: chat,
                  size: listedAvatar(isNarrow: isNarrow),
                ),
                name: texts.chatRowName(chat),
                address: shownAddress,
                service: [
                  if (shownAddress == null) ?address,
                  if (chat.joined.isNotEmpty)
                    ...services
                  else if (apart is! ApartByService)
                    ?chat.bridge?.name,
                ].join(', '),
                preview: preview,
                time: last == null
                    ? ''
                    : texts.listTime(context, last, widget.now),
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
