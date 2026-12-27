// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart';
import '../media/avatar_store.dart';
import '../media/sound_views.dart';
import '../notices/notices_dialog.dart';
import '../people/requests.dart';
import '../scheduled/scheduled_note.dart';
import '../search/search_controller.dart';
import '../search/search_results.dart';
import '../shared/action_button.dart';
import '../shared/avatars.dart';
import '../shared/clock.dart';
import '../sign_in/browser_sign_in_controller.dart';
import '../sign_in/browser_steps.dart';
import '../workplace/kept_chats.dart';
import 'account_dialog.dart';
import 'chat_tile.dart';
import 'chat_toast.dart';

class ChatList extends ConsumerStatefulWidget {
  const ChatList({super.key, required this.searchFocus});

  final FocusNode searchFocus;

  @override
  ConsumerState<ChatList> createState() => _ChatListState();
}

class _ChatListState extends ConsumerState<ChatList> {
  late final _search = TextEditingController(
    text: ref.read(chatSearchProvider),
  );
  final _scroll = ScrollController();

  /// Another list, so that the first one is where it was after a search.
  final _searchScroll = ScrollController();
  final _results = FocusNode();
  late Timer _midnight;

  @override
  void initState() {
    super.initState();
    _waitForMidnight();
  }

  /// "Today" becomes "Yesterday" without anything else happening.
  void _waitForMidnight() {
    final now = clockTime();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1, 0, 0, 1).difference(now),
      () => setState(_waitForMidnight),
    );
  }

  @override
  void dispose() {
    _midnight.cancel();
    _search.dispose();
    _scroll.dispose();
    _searchScroll.dispose();
    _results.dispose();
    super.dispose();
  }

  void _toTop() {
    final scroll = _isSearching ? _searchScroll : _scroll;
    if (!scroll.hasClients) return;
    final duration = AppTheme.of(context).duration(AppDurations.slow);
    if (duration == Duration.zero) return scroll.jumpTo(0);
    unawaited(
      scroll.animateTo(0, duration: duration, curve: Curves.easeOutCubic),
    );
  }

  bool get _isSearching => ref.read(chatSearchProvider).trim().isNotEmpty;

  Future<void> _openFirst() async {
    final first = ref.read(shownChatsProvider).firstOrNull;
    if (first != null) {
      ref.read(openChatProvider.notifier).open(first.id);
      return _toComposer();
    }
    // Messages come a moment after the last key.
    final typed = ref.read(chatSearchProvider);
    final results = ref.read(searchResultsProvider.notifier);
    final hit = (await results.current()).firstOrNull;
    if (!mounted || hit == null || ref.read(chatSearchProvider) != typed) {
      return;
    }
    results.open(hit);
  }

  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    final composing = _search.value.composing;
    return event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowDown &&
            (!composing.isValid || composing.isCollapsed) &&
            _isSearching &&
            SearchResultsView.moveIn(_results, 1)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// The keyboard was at a result.
  void _typeOn(String? character) {
    final text = character == null
        ? _search.text.characters.skipLast(1).string
        : '${_search.text}$character';
    widget.searchFocus.requestFocus();
    // At once: a field that gets the keyboard marks all of its text, and the
    // next key would take its place.
    FocusManager.instance.applyFocusChangesIfNeeded();
    _search.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    ref.read(chatSearchProvider.notifier).search(text);
  }

  /// If the chat was open already, nothing else takes the keyboard there.
  void _toComposer() {
    if (isTouchPlatform) return;
    final registry = ActionScope.registryOf(context);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => registry.run(AppAction.focusComposer))
      ..scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final isNarrow = AppSplit.isNarrow(context);
    final safe = MediaQuery.paddingOf(context);
    ref.listen(chatSearchProvider, (_, next) {
      if (_search.text != next) _search.text = next;
      // Other results are read from the top.
      if (_searchScroll.hasClients) _searchScroll.jumpTo(0);
    });
    final isSearching = ref.watch(
      chatSearchProvider.select((s) => s.trim().isNotEmpty),
    );
    final isDark = theme.isDark;
    final search = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onFieldKey,
      child: AppSearchField(
        controller: _search,
        focusNode: widget.searchFocus,
        label: texts.search,
        clearLabel: texts.searchClear,
        touch: isNarrow,
        trailing: isTouchPlatform
            ? null
            : ExcludeSemantics(
                child: AppKeyCaps(shortcutOf(context, AppAction.searchList)),
              ),
        onChanged: ref.read(chatSearchProvider.notifier).search,
        onSubmitted: (_) => unawaited(_openFirst()),
        onCancel: isTouchPlatform ? null : _toComposer,
      ),
    );
    return AppActions(
      handlers: {AppAction.scrollToTop: _toTop},
      child: Padding(
        padding: EdgeInsets.fromLTRB(safe.left, safe.top, safe.right, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 66),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          Brand.shortName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.text(
                            isNarrow
                                ? AppTextSizes.display
                                : AppTextSizes.heading,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const _AccountButton(),
                    ActionButton(
                      action: AppAction.toggleBrightness,
                      icon: isDark ? AppIcons.sun : AppIcons.moon,
                      label: isDark ? texts.toLight : texts.toDark,
                    ),
                    ActionButton(action: AppAction.lock, icon: AppIcons.lock),
                    ActionButton(
                      action: AppAction.newConversation,
                      icon: AppIcons.edit,
                    ),
                  ],
                ),
              ),
            ),
            if (!isNarrow)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: search,
              ),
            const _ConnectionNote(),
            if (!isSearching) const ScheduledNote(),
            if (!isSearching) const IdentityNote(),
            if (!isSearching) const NoticesNote(),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Kept, so that it is where it was after a search.
                  Offstage(
                    offstage: isSearching,
                    child: ExcludeFocus(
                      excluding: isSearching,
                      child: _Chats(isNarrow: isNarrow, scroll: _scroll),
                    ),
                  ),
                  if (isSearching)
                    SearchResultsView(
                      isNarrow: isNarrow,
                      scroll: _searchScroll,
                      results: _results,
                      onLeave: widget.searchFocus.requestFocus,
                      onType: _typeOn,
                    ),
                  if (isNarrow)
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: AppScrollEdge(atTop: false),
                    ),
                  // On a phone an open chat lies above this and says it.
                  if (!isNarrow || ref.watch(openChatProvider) == null)
                    const Positioned(
                      left: 10,
                      right: 10,
                      bottom: 12,
                      child: Center(child: ChatToastView()),
                    ),
                ],
              ),
            ),
            // Below the chats, so that none moves when it comes or goes.
            if (!isNarrow)
              const PlayingBar(padding: EdgeInsets.fromLTRB(12, 8, 12, 12)),
            // An open chat lies above this and has its own.
            if (isNarrow && ref.watch(openChatProvider) == null)
              const PlayingBar(
                slot: PlayingBar.inList,
                padding: EdgeInsets.fromLTRB(14, 8, 14, 0),
              ),
            if (isNarrow)
              // Near the thumb.
              Padding(
                padding: EdgeInsets.fromLTRB(
                  14,
                  8,
                  14,
                  12 + safe.bottom + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: search,
              ),
          ],
        ),
      ),
    );
  }
}

class _Chats extends ConsumerStatefulWidget {
  const _Chats({required this.isNarrow, required this.scroll});

  final bool isNarrow;
  final ScrollController scroll;

  @override
  ConsumerState<_Chats> createState() => _ChatsState();
}

class _ChatsState extends ConsumerState<_Chats> {
  final _nodes = <String, FocusNode>{};

  /// A chat that has the keyboard keeps it, whether it goes to the top, leaves
  /// it or moves there, and the list goes along.
  void _follow(List<Chat>? last, List<Chat> next) {
    final id = ref.read(focusedChatProvider);
    if (id == null || last == null) return;
    int? placeIn(List<Chat> chats) =>
        chats.where((chat) => chat.id == id).firstOrNull?.pinOrder;
    if (placeIn(last) == placeIn(next)) return;
    unawaited(_reveal(id));
  }

  Future<void> _reveal(String id) async {
    for (var tries = 0; tries < 4; tries++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !widget.scroll.hasClients) return;
      if (_nodes[id] case final node? when node.context != null) {
        node.requestFocus();
        return _bringIntoView(node);
      }
      // Rows are only built near the screen.
      final chats = ref.read(listedChatsProvider);
      final at = chats.indexWhere((chat) => chat.id == id);
      if (at < 0) return;
      final position = widget.scroll.position;
      final all = position.maxScrollExtent + position.viewportDimension;
      widget.scroll.jumpTo(
        (all * (at + 0.5) / chats.length - position.viewportDimension / 2)
            .clamp(0, position.maxScrollExtent),
      );
    }
  }

  void _bringIntoView(FocusNode node) {
    final list = context.findRenderObject()! as RenderBox;
    final top = list.globalToLocal(node.rect.topLeft).dy;
    final bottom = list.globalToLocal(node.rect.bottomLeft).dy;
    if (top >= 0 && bottom <= list.size.height) return;
    unawaited(
      Scrollable.ensureVisible(
        node.context!,
        duration: AppTheme.of(context).duration(AppDurations.base),
        curve: Curves.easeOutCubic,
        alignmentPolicy: top < 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final isNarrow = widget.isNarrow;
    ref.listen(listedChatsProvider, _follow);
    final chats = ref.watch(listedChatsProvider);
    final pinned = [
      for (final chat in chats)
        if (chat.isPinned) chat,
    ];
    final rows = chats.sublist(pinned.length);
    final now = clockTime();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: texts.chats,
      child: _ListOfChats(
        controller: widget.scroll,
        slivers: [
          // What waits for an answer is the first one.
          const SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverToBoxAdapter(child: Requests()),
          ),
          if (chats.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              sliver: SliverToBoxAdapter(child: _NoChats(isNarrow: isNarrow)),
            ),
          if (pinned.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
              sliver: SliverToBoxAdapter(
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  label: texts.pinnedChats,
                  child: AppPinnedGrid(
                    touch: isNarrow,
                    onMove: (id, {required after}) => unawaited(
                      ref
                          .read(chatToastProvider.notifier)
                          .placePin(id, after: after),
                    ),
                    items: [
                      for (final chat in pinned)
                        AppPinnedItem(
                          chat.id,
                          onMenu: (place) =>
                              openChatMenu(context, ref, chat, place),
                          child: ChatTile.pinned(
                            chat: chat,
                            isNarrow: isNarrow,
                            now: now,
                            nodes: _nodes,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, isNarrow ? 28 : 12),
            sliver: SliverKeepPlace(
              ids: [for (final chat in rows) chat.id],
              sliver: SliverList.builder(
                itemCount: rows.length,
                findChildIndexCallback: (key) {
                  final i = rows.indexWhere((c) => ValueKey(c.id) == key);
                  return i < 0 ? null : i;
                },
                itemBuilder: (context, i) => Padding(
                  key: ValueKey(rows[i].id),
                  padding: const EdgeInsets.only(top: 2),
                  child: ChatTile(
                    chat: rows[i],
                    isNarrow: isNarrow,
                    now: now,
                    nodes: _nodes,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A type of its own: beside it, an open chat scrolls its messages.
class _ListOfChats extends CustomScrollView {
  const _ListOfChats({super.controller, super.slivers});
}

class _NoChats extends ConsumerWidget {
  const _NoChats({required this.isNarrow});

  final bool isNarrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final isWorkplace = ref.watch(keptChatsProvider) != null;
    // Where it is wide, the page beside it has the button.
    if (isNarrow && isWorkplace) {
      return Column(
        children: [
          Text(
            texts.keptNoneTitle,
            textAlign: TextAlign.center,
            style: theme.text(AppTextSizes.title, weight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            texts.keptNoneText,
            textAlign: TextAlign.center,
            style: theme.text(AppTextSizes.body, color: theme.colors.textMuted),
          ),
          const SizedBox(height: 18),
          AppButton(
            label: texts.actionOpenWorkplaceChats,
            kind: AppButtonKind.primary,
            onPressed: () =>
                ActionScope.registryOf(context)
                    .run(AppAction.openWorkplaceChats),
          ),
        ],
      );
    }
    return Text(
      isWorkplace ? texts.keptNoneTitle : texts.listEmpty,
      textAlign: TextAlign.center,
      style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
    );
  }
}

/// Shows the own picture, and the symbol for the account while there is none.
class _AccountButton extends ConsumerWidget {
  const _AccountButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    return ActionButton(
      action: AppAction.openAccount,
      icon: AppIcons.person,
      face: me?.pictureId == null
          ? null
          : PersonAvatar(me!, chatId: null, size: isTouchPlatform ? 30 : 24),
    );
  }
}

/// Silent while everything works.
class _ConnectionNote extends ConsumerWidget {
  const _ConnectionNote();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final state = ref.watch(accountStateProvider);
    if (state == AccountState.passwordNeeded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: AppNotice(
          icon: AppIcon(AppIcons.lock),
          text:
              browserProblem(texts, ref.watch(browserSignInProvider)) ??
              texts.renewNotice,
          actions: [
            AppButton(
              label: texts.renewButton,
              onPressed: () => unawaited(
                showAppDialog<void>(
                  context,
                  closeLabel: texts.close,
                  builder: (_) => const RenewDialog(),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final text = switch (state) {
      AccountState.connecting => texts.stateConnecting,
      AccountState.offline => texts.stateOffline,
      _ => null,
    };
    if (text == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Semantics(
        liveRegion: true,
        child: Text(
          text,
          style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
        ),
      ),
    );
  }
}
