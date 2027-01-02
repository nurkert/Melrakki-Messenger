// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../home/chat_tile.dart';
import '../mail/mail_at_servers.dart';
import '../mail/mail_hit.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_tile.dart';
import '../shared/apart.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import 'hit_text.dart';
import 'search_controller.dart';

/// What fits to the text above the list: chats by their name at once, and
/// messages a moment later.
class SearchResultsView extends ConsumerStatefulWidget {
  const SearchResultsView({
    super.key,
    required this.isNarrow,
    required this.scroll,
    required this.results,
    required this.covered,
    required this.onLeave,
    required this.onType,
  });

  final bool isNarrow;
  final ScrollController scroll;

  /// Around the results. The arrow keys go through what is in it.
  final FocusNode results;

  /// By what floats above the results at the top and at the bottom.
  final EdgeInsets covered;

  /// The keyboard goes back to the field.
  final VoidCallback onLeave;

  /// Somebody types on: the character goes to the field. Null for Backspace.
  final ValueChanged<String?> onType;

  /// Moves the keyboard by one result. Without one it goes to the first.
  static bool moveIn(FocusNode results, int by) {
    // Children are attached in the order they were built, not as they lie.
    final all = results.traversalDescendants.toList()
      ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    final at = all.indexWhere((node) => node.hasPrimaryFocus);
    final next = at < 0 ? 0 : at + by;
    if (next < 0 || next >= all.length) return false;
    all[next].requestFocus();
    unawaited(
      Scrollable.ensureVisible(
        all[next].context!,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ),
    );
    return true;
  }

  @override
  ConsumerState<SearchResultsView> createState() => _SearchResultsViewState();
}

class _SearchResultsViewState extends ConsumerState<SearchResultsView> {
  static const _mostChats = 5;

  /// For this text only.
  String? _showsAllFor;

  /// Keys that write nothing also come as characters.
  static final _control = RegExp(r'^[\x00-\x1F\x7F]*$');

  /// Then it is a shortcut.
  static bool get _isHeld {
    final keys = HardwareKeyboard.instance;
    return keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        SearchResultsView.moveIn(node, 1);
      case LogicalKeyboardKey.arrowUp:
        if (!SearchResultsView.moveIn(node, -1)) widget.onLeave();
      case LogicalKeyboardKey.escape:
        widget.onLeave();
      case LogicalKeyboardKey.backspace when !_isHeld:
        widget.onType(null);
      default:
        final character = event.character;
        if (_isHeld || character == null || _control.hasMatch(character)) {
          return KeyEventResult.ignored;
        }
        widget.onType(character);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final typed = ref.watch(chatSearchProvider);
    final chats = ref.watch(shownChatsProvider);
    final mails = ref.watch(shownMailProvider);
    final view = ref.watch(searchResultsProvider);
    final openId = ref.watch(openChatProvider);
    // Deleted for the eye, while that can still be undone.
    final gone = openId == null
        ? const <String>{}
        : ref.watch(timelineProvider(openId).select((v) => v.gone));
    final hits = [
      for (final hit in view.hits)
        if (hit is! MessageResult ||
            hit.hit.chatId != openId ||
            !gone.contains(hit.hit.messageId))
          hit,
    ];
    final hasMail = ref.watch(
      mailNowProvider.select((now) => now.accounts.isNotEmpty),
    );
    final now = clockTime();
    final isLong = !SearchQuery(typed).isTooShort;
    final shown = _showsAllFor == typed
        ? chats.length
        : math.min(chats.length, _mostChats);
    final isEmpty =
        chats.isEmpty &&
        mails.isEmpty &&
        hits.isEmpty &&
        !view.isWaiting &&
        !view.hasMore &&
        !view.isUnavailable &&
        !view.isMailUnavailable;
    bool isSomewhere(SearchReadiness readiness) =>
        view.readiness == readiness || view.mailReadiness == readiness;

    Widget line(String text, {Widget? action}) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
          ?action,
        ],
      ),
    );

    // Built one by one while scrolling.
    final items = <(Object, Widget Function())>[
      if (chats.isNotEmpty) ...[
        ('chats', () => AppSectionLabel(texts.chats)),
        for (final chat in chats.take(shown))
          (
            chat.id,
            () => ChatTile(chat: chat, isNarrow: widget.isNarrow, now: now),
          ),
        if (shown < chats.length)
          (
            'all',
            () => Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                label: texts.searchAllChats(chats.length),
                kind: AppButtonKind.quiet,
                onPressed: () => setState(() => _showsAllFor = typed),
              ),
            ),
          ),
      ],
      if (mails.isNotEmpty) ...[
        ('mails', () => AppSectionLabel(texts.mailService)),
        for (final talk in mails.take(
          _showsAllFor == typed ? mails.length : _mostChats,
        ))
          (
            talk.id,
            () => MailTile(talk: talk, isNarrow: widget.isNarrow, now: now),
          ),
        if (mails.length > _mostChats && _showsAllFor != typed)
          (
            'all mails',
            () => Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                label: texts.mailSearchAll(mails.length),
                kind: AppButtonKind.quiet,
                onPressed: () => setState(() => _showsAllFor = typed),
              ),
            ),
          ),
      ],
      if (hits.isNotEmpty) ...[
        (
          'messages',
          () => AppSectionLabel(
            hasMail ? texts.searchMessagesAndMails : texts.searchMessages,
          ),
        ),
        for (final item in hits)
          (
            item.key,
            () => switch (item) {
              MessageResult() => _hit(texts, item, view, now),
              MailResult(:final hit) => MailHitTile(
                hit: hit,
                isNarrow: widget.isNarrow,
                now: now,
                isOpen:
                    !widget.isNarrow &&
                    view.openKey == item.key &&
                    openId != null &&
                    (openId == hit.talk.id ||
                        ref
                                .read(linesOfMailProvider)[hit.talk.id]
                                ?.holds(openId) ==
                            true),
                onPressed: () =>
                    ref.read(searchResultsProvider.notifier).open(item),
              ),
            },
          ),
      ],
      if (isEmpty)
        (
          'nothing',
          () => Semantics(
            liveRegion: true,
            child: line(isLong ? texts.searchNothing : texts.searchTooShort),
          ),
        ),
      if (view.isUnavailable)
        ('unavailable', () => line(texts.searchUnavailable)),
      if (view.isMailUnavailable)
        ('no mails', () => line(texts.mailSearchUnavailable)),
      if (!view.isUnavailable || !view.isMailUnavailable)
        if (isSomewhere(SearchReadiness.preparing))
          (
            'preparing',
            () => line(
              hasMail ? texts.searchPreparingMail : texts.searchPreparing,
            ),
          )
        else if (isSomewhere(SearchReadiness.behind))
          (
            'behind',
            () => line(hasMail ? texts.searchBehindMail : texts.searchBehind),
          )
        else if (isLong &&
            !view.isUnavailable &&
            (!view.isWaiting || hits.isNotEmpty))
          (
            'reach',
            () => line(hasMail ? texts.searchLocalMail : texts.searchLocal),
          ),
      if (hasMail && isLong && !view.isWaiting && !view.hasMore)
        ('older mails', () => const MailsAtServersRow()),
    ];
    // Clear of the layer behind the head.
    final covered =
        widget.covered + const EdgeInsets.only(top: AppTopEdge.clear);
    return Focus(
      focusNode: widget.results,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: texts.search,
        child: NotificationListener<Notification>(
          onNotification: (event) {
            final metrics = switch (event) {
              ScrollUpdateNotification(:final metrics) => metrics,
              // Also where all of them fit, so that nobody can scroll.
              ScrollMetricsNotification(:final metrics) => metrics,
              _ => null,
            };
            if (metrics != null &&
                metrics.extentAfter < metrics.viewportDimension) {
              unawaited(ref.read(searchResultsProvider.notifier).loadMore());
            }
            return false;
          },
          child: AppCoveredList(
            controller: widget.scroll,
            covered: covered,
            padding: EdgeInsets.fromLTRB(
              8,
              covered.top,
              8,
              covered.bottom + 12,
            ),
            itemCount: items.length,
            findItemIndexCallback: (key) {
              final i = items.indexWhere((item) => ValueKey(item.$1) == key);
              return i < 0 ? null : i;
            },
            separatorBuilder: (_, _) => const SizedBox(height: 2),
            itemBuilder: (context, i) =>
                KeyedSubtree(key: ValueKey(items[i].$1), child: items[i].$2()),
          ),
        ),
      ),
    );
  }

  Widget _hit(
    AppLocalizations texts,
    MessageResult item,
    SearchView view,
    DateTime now,
  ) {
    final hit = item.hit;
    final chat = ref
        .read(chatsProvider)
        .where((c) => c.id == hit.chatId)
        .firstOrNull;
    final name = texts.chatName(chat);
    final sender =
        hit.isMine || (chat?.bridge?.own.contains(hit.senderId) ?? false)
        ? texts.you
        : texts.personName(hit.sender, isShared: hit.isNameShared);
    // In a chat with one person only the own ones need a word about it.
    final names =
        hit.isMine ||
        chat == null ||
        // Such as the bot of a bridge.
        chat.namesPerson(hit.senderId);
    final isInThread = hit.threadId != null;
    final from = isInThread && names
        ? texts.hitInThread(sender)
        : isInThread
        ? texts.threadCaption
        : sender;
    final (text: words, found: marks) = hitText(hit.text, view.query!);
    final (text, start) = texts.hit(hit.content, words);
    final found = [
      for (final mark in marks)
        TextRange(start: mark.start + start, end: mark.end + start),
    ];
    final address = texts.apart(
      ref.watch(namesakesProvider.select((n) => n[hit.chatId])),
    );
    return AppSearchHit(
      avatar: ChatAvatar(
        chat: chat,
        id: hit.chatId,
        size: widget.isNarrow ? 52 : 40,
      ),
      name: name,
      // As in the list of chats: the sign at the picture says the service.
      address: chat != null && signSaysService(chat) ? null : address,
      time: texts.listTime(context, hit.time, now),
      sender: names || isInThread ? texts.previewFrom(from, '') : '',
      text: text,
      found: found,
      selected:
          !widget.isNarrow &&
          view.openKey == item.key &&
          ref.watch(openChatProvider) == hit.chatId,
      label: texts.searchHitSpoken(
        [name, ?address].join(', '),
        isInThread ? texts.hitInThread(sender) : sender,
        texts.listTimeSpoken(hit.time, now) ??
            texts.moment(context, hit.time, now),
        text,
      ),
      onPressed: () => ref.read(searchResultsProvider.notifier).open(item),
    );
  }
}
