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
import '../chats/partings.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart';
import '../mail/mail_checker.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_selection.dart';
import '../mail/mail_spam_note.dart';
import '../mail/mail_tidy_dialog.dart';
import '../mail/mail_tile.dart';
import '../media/avatar_store.dart';
import '../media/sound_views.dart';
import '../notices/notices_dialog.dart';
import '../people/request_rows.dart';
import '../people/requests.dart';
import '../protection/protect_notes.dart';
import '../scheduled/scheduled_note.dart';
import '../search/search_controller.dart';
import '../search/search_results.dart';
import '../services/services_note.dart';
import '../shared/action_button.dart';
import '../shared/avatars.dart';
import '../shared/clock.dart';
import '../sign_in/browser_sign_in_controller.dart';
import '../sign_in/browser_steps.dart';
import '../start/system_power.dart';
import '../workplace/kept_chats.dart';
import 'account_dialog.dart';
import 'chat_tile.dart';
import 'list_lights.dart';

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
    widget.searchFocus.addListener(_onSearchFocus);
  }

  bool _hasSearchFocus = false;

  void _onSearchFocus() {
    if (_hasSearchFocus == widget.searchFocus.hasFocus) return;
    setState(() => _hasSearchFocus = !_hasSearchFocus);
  }

  /// Everything at once, whatever was typed: one press leads out, always.
  void _closeSearch() {
    _hideKeyboard();
    ref.read(chatSearchProvider.notifier).search('');
  }

  void _hideKeyboard() => widget.searchFocus.unfocus();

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
    widget.searchFocus.removeListener(_onSearchFocus);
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

  /// The confirm button of the keyboard, or Enter in the field. A row that is
  /// marked has the keyboard, and takes Enter itself.
  void _onSubmitted() {
    if (_openOnly()) return;
    // Now there is room to go through what was found.
    if (isTouchPlatform) _hideKeyboard();
  }

  /// Opens what was found if there is no doubt about it: one thing in all, and
  /// nothing more can come.
  bool _openOnly() {
    final typed = ref.read(chatSearchProvider);
    if (typed.trim().isEmpty) return false;
    final view = ref.read(searchResultsProvider);
    final query = SearchQuery(typed);
    final isSettled =
        query.isTooShort ||
        // The keyboard can send a word and the confirming at once.
        view.query == query && view.isReady && !view.isWaiting && !view.hasMore;
    final chats = ref.read(shownChatsProvider);
    final mails = ref.read(shownMailProvider);
    if (!isSettled || chats.length + mails.length + view.hits.length != 1) {
      return false;
    }
    if (chats.firstOrNull?.id ?? mails.firstOrNull?.id case final id?) {
      ref.read(openChatProvider.notifier).openLine(id);
      _toComposer();
    } else {
      ref.read(searchResultsProvider.notifier).open(view.hits.single);
    }
    return true;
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
    // With the keyboard of a phone up, the way out must not lead into a chat.
    final isPhone = isNarrow && isTouchPlatform;
    final isLeaving = isPhone && _hasSearchFocus && !isSearching;
    final canClose = isPhone && (_hasSearchFocus || isSearching);
    final isSelecting = ref.watch(
      mailSelectionProvider.select((ids) => ids != null),
    );
    final ground = isNarrow ? theme.colors.window : theme.colors.pane;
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
        place: isNarrow ? AppFieldPlace.floating : AppFieldPlace.onEdge,
        trailing:
            // In very large text they would take the room of the word.
            isTouchPlatform || MediaQuery.textScalerOf(context).scale(1) > 1.5
            ? null
            : ExcludeSemantics(
                child: AppKeyCaps(shortcutOf(context, AppAction.searchList)),
              ),
        onChanged: ref.read(chatSearchProvider.notifier).search,
        onSubmitted: (_) => _onSubmitted(),
        onCancel: isPhone
            ? _closeSearch
            : isTouchPlatform
            ? null
            : _toComposer,
        closeLabel: canClose ? texts.searchClose : null,
        onClose: canClose ? _closeSearch : null,
      ),
    );
    // The ground goes to the edge of the screen, the words do not.
    final sides = EdgeInsets.only(left: safe.left, right: safe.right);
    final top = Padding(
      padding: sides.copyWith(top: safe.top),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Head(isNarrow: isNarrow),
          if (!isNarrow)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 0),
              child: search,
            ),
          const _ConnectionNote(),
          if (!isSearching) const ScheduledNote(),
          if (!isSearching) const IdentityNote(),
          if (!isSearching) const ServicesNote(),
          if (!isSearching) const ProtectNotes(),
          if (!isSearching) const NoticesNote(),
          if (!isSearching && !isSelecting) const MailSpamNote(),
          if (!isSearching && !isSelecting) const MailCheckerNote(),
          if (!isSearching && !isSelecting) const MailTidyNote(),
        ],
      ),
    );
    final bottom = Padding(
      padding: sides,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // At the bottom, so that no chat moves when it comes or goes.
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
              child: isSelecting ? const MailSelectionBar() : search,
            )
          else if (isSelecting)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: MailSelectionBar(),
            ),
        ],
      ),
    );
    final hasLights = ref.watch(listLightsProvider);
    final list = AppActions(
      handlers: {AppAction.scrollToTop: _toTop},
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasLights)
            AppNorthernLights(mayMove: ref.watch(mayWanderProvider)),
          AppOverLights(
            key: const ValueKey('on the ground'),
            isOn: hasLights,
            child: AppFloating(
              top: top,
              bottom: bottom,
              builder: (context, covered) => Stack(
                fit: StackFit.expand,
                children: [
                  // Kept, so that it is where it was after a search.
                  Padding(
                    padding: sides,
                    child: Offstage(
                      offstage: isSearching,
                      child: ExcludeFocus(
                        excluding: isSearching,
                        child: AnimatedOpacity(
                          opacity: isLeaving ? 0.45 : 1,
                          duration: theme.duration(AppDurations.fast),
                          child: _Chats(
                            isNarrow: isNarrow,
                            scroll: _scroll,
                            covered: covered,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Takes every finger, whatever it wants from the list. A
                  // screen reader still gets to the chats.
                  if (isLeaving)
                    GestureDetector(
                      key: const ValueKey('leaves the search'),
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: _closeSearch,
                      onPanStart: (_) => _closeSearch(),
                    ),
                  if (isSearching)
                    Padding(
                      padding: sides,
                      child: _HidesKeyboard(
                        onHide: isPhone ? _hideKeyboard : null,
                        child: SearchResultsView(
                          isNarrow: isNarrow,
                          scroll: _searchScroll,
                          results: _results,
                          covered: covered,
                          onLeave: widget.searchFocus.requestFocus,
                          onType: _typeOn,
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: AppTopEdge(covered: covered.top, ground: ground),
                  ),
                  // On a phone an open chat lies above this and says it.
                  if (!isNarrow || ref.watch(openChatProvider) == null)
                    Positioned(
                      left: safe.left + 10,
                      right: safe.right + 10,
                      bottom: covered.bottom + (isNarrow ? 4 : 12),
                      child: const Center(child: ListToast()),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return PopScope(
      // An open chat lies above this and goes first.
      canPop: !canClose && !isSelecting || ref.watch(openChatProvider) != null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || ref.read(openChatProvider) != null) return;
        if (isSelecting) return ref.read(mailSelectionProvider.notifier).end();
        if (canClose) _closeSearch();
      },
      child: list,
    );
  }
}

/// Lets go of the keyboard when a finger pulls the results, or presses where
/// none is.
class _HidesKeyboard extends StatelessWidget {
  const _HidesKeyboard({required this.onHide, required this.child});

  final VoidCallback? onHide;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollStartNotification>(
        onNotification: (start) {
          if (start.dragDetails != null) onHide?.call();
          return false;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onHide,
          // Few results do not scroll.
          onVerticalDragStart: onHide == null ? null : (_) => onHide!(),
          child: child,
        ),
      );
}

/// The fox, the name of the app, and what can be done from every place.
class _Head extends StatelessWidget {
  const _Head({required this.isNarrow});

  final bool isNarrow;

  static const _fox = 44.0;

  /// With less room for the name than this the fox gives way.
  static const _least = 88.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final size = AppFloat.roundOf(context);
    final gap = isNarrow ? 8.0 : 6.0;
    return Padding(
      // Nothing below it: there the layer behind it begins to run out.
      padding: EdgeInsetsDirectional.fromSTEB(
        isNarrow ? 16 : 14,
        11,
        isNarrow ? 14 : 12,
        0,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final room = box.maxWidth - 3 * size - 3 * gap;
          return Row(
            children: [
              if (room - _fox - 8 >= _least * (isNarrow ? 1 : 0.7)) ...[
                const AppCurledFox(size: _fox),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Semantics(
                  header: true,
                  child: FittedBox(
                    // Smaller rather than cut: it is one short word.
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      Brand.shortName,
                      maxLines: 1,
                      style: theme.text(
                        isNarrow ? AppTextSizes.display : AppTextSizes.heading,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              for (final button in [
                LockPlace(size: size),
                ActionButton.floating(
                  action: AppAction.newConversation,
                  icon: AppIcons.edit,
                  size: size,
                ),
                _AccountButton(size: size),
              ]) ...[SizedBox(width: gap), button],
            ],
          );
        },
      ),
    );
  }
}

class _Chats extends ConsumerStatefulWidget {
  const _Chats({
    required this.isNarrow,
    required this.scroll,
    required this.covered,
  });

  final bool isNarrow;
  final ScrollController scroll;

  /// By what floats above the list at the top and at the bottom.
  final EdgeInsets covered;

  @override
  ConsumerState<_Chats> createState() => _ChatsState();
}

class _ChatsState extends ConsumerState<_Chats> {
  final _nodes = <String, FocusNode>{};

  /// The line at the top, which begins with the newest whenever somebody comes
  /// back to the app.
  final _top = ScrollController();
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onShow: () {
        if (_top.hasClients) _top.jumpTo(0);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _top.dispose();
    super.dispose();
  }

  /// The rows of the last time, and those of them that close their gap now, by
  /// their ID.
  var _rows = <Object>[];
  final _going = <String>{};

  /// The request that the keyboard is at.
  String? _asked;

  /// The line that somebody was led to, until its light is out, and how often
  /// there was one.
  String? _lit;
  int _lights = 0;

  /// Goes to the line of the chat that is sought, as soon as the list can be
  /// seen: what was joined can stand somewhere else now, and be called
  /// otherwise. It lights up once, like a message that somebody went to.
  Future<void> _seek() async {
    final id = ref.read(soughtChatProvider);
    if (id == null || widget.isNarrow && ref.read(openChatProvider) != null) {
      return;
    }
    Chat? line;
    // The news of the joining comes a moment after the answer.
    for (var tries = 0; tries < 30 && line == null; tries++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || ref.read(soughtChatProvider) != id) return;
      line =
          [
                for (final kept in ref.read(keptRowsProvider(KeptPlace.top)))
                  kept.row,
                ...ref.read(listedChatsProvider),
                ...ref.read(quietChatsProvider),
              ]
              .whereType<Chat>()
              .where((chat) => chat.joined.isNotEmpty && chat.holds(id))
              .firstOrNull;
      if (line == null) WidgetsBinding.instance.scheduleFrame();
    }
    ref.read(soughtChatProvider.notifier).found();
    if (line == null) return;
    if (line.isFolded && !ref.read(quietOpenProvider)) {
      ref.read(quietOpenProvider.notifier).toggle();
    }
    await _reveal(line.id);
    if (!mounted) return;
    setState(() {
      _lit = line!.id;
      _lights++;
    });
  }

  Widget _light(String id, Widget tile) => AppLightUp(
    shows: id == _lit ? _lights : null,
    onDone: () {
      if (_lit != id) return;
      // It can end while the line goes.
      scheduleMicrotask(() {
        if (mounted && _lit == id) setState(() => _lit = null);
      });
    },
    child: AppLit(
      corners: AlwaysStoppedAnimation(AppTheme.of(context).radius(AppRadii.l)),
      child: tile,
    ),
  );

  static String _idOf(Object row) => switch (row) {
    Chat(:final id) => id,
    WaitingRow(:final id) => id,
    MailTalk(:final id) => id,
    _ => throw ArgumentError.value(row),
  };

  /// The rows to show: [next], and between them what has just gone. Only the
  /// rows that nobody finds at another place go in sight.
  List<Object> _withGoing(List<Object> next, Set<String> elsewhere) {
    final ids = {for (final row in next) _idOf(row)};
    if (AppTheme.of(context).reduceMotion) _going.clear();
    _going.removeAll(ids);
    final result = [...next];
    for (final (i, row) in _rows.indexed) {
      final id = _idOf(row);
      if (ids.contains(id) || elsewhere.contains(id)) continue;
      final isNew = !_going.contains(id);
      if (isNew && (AppTheme.of(context).reduceMotion || !_goesInSight(row))) {
        continue;
      }
      _going.add(id);
      // Behind the one that it was behind.
      final before = _rows.take(i).toList().reversed.map(_idOf);
      final at = before
          .map((id) => result.indexWhere((row) => _idOf(row) == id))
          .firstWhere((at) => at >= 0, orElse: () => -1);
      result.insert(at + 1, row);
    }
    return _rows = result;
  }

  /// Whatever the user has just answered or put away. What another device does
  /// simply changes.
  bool _goesInSight(Object row) => switch (row) {
    Chat(:final id) => ref.read(awayChatsProvider).contains(id),
    // Said by a toast, with the way back.
    MailTalk() => false,
    _ => true,
  };

  void _onGone(String id) {
    if (!mounted) return;
    setState(() {
      _going.remove(id);
      _rows = [
        for (final row in _rows)
          if (_idOf(row) != id) row,
      ];
    });
  }

  /// The rows between what floats, clear of the layer behind the head.
  EdgeInsets get _covered =>
      widget.covered + const EdgeInsets.only(top: AppTopEdge.clear);

  /// A conversation that has the keyboard keeps it, whether it goes to the top
  /// or the end, leaves it or moves there, and the list goes along.
  void _follow(_Places? last, _Places next) {
    final id = ref.read(focusedChatProvider);
    if (id == null || last == null) return;
    if (!next.ids.contains(id)) {
      // It has gone: the keyboard stays at its place in the list.
      final at = last.ids.indexOf(id);
      if (at >= 0 && next.ids.isNotEmpty) {
        unawaited(_reveal(next.ids[at.clamp(0, next.ids.length - 1)]));
      }
      return;
    }
    if (last.kept[id] == next.kept[id]) return;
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
      final ids = ref.read(listedIdsProvider);
      final at = ids.indexOf(id);
      if (at < 0) return;
      final position = widget.scroll.position;
      final all = position.maxScrollExtent + position.viewportDimension;
      widget.scroll.jumpTo(
        (all * (at + 0.5) / ids.length - position.viewportDimension / 2).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
    }
  }

  void _bringIntoView(FocusNode node) {
    final list = context.findRenderObject()! as RenderBox;
    final duration = AppTheme.of(context).duration(AppDurations.base);
    // A line that scrolls sideways first.
    final line = Scrollable.of(node.context!);
    if (axisDirectionToAxis(line.axisDirection) == Axis.horizontal) {
      final start = list.globalToLocal(node.rect.topLeft).dx;
      final end = list.globalToLocal(node.rect.bottomRight).dx;
      if (start < 0 || end > list.size.width) {
        unawaited(
          line.position.ensureVisible(
            node.context!.findRenderObject()!,
            duration: duration,
            curve: Curves.easeOutCubic,
            alignmentPolicy:
                (start < 0) == (line.axisDirection == AxisDirection.right)
                ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
                : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ),
        );
      }
    }
    final top = list.globalToLocal(node.rect.topLeft).dy;
    final bottom = list.globalToLocal(node.rect.bottomLeft).dy;
    final EdgeInsets(top: least, bottom: below) = _covered;
    if (top >= least && bottom <= list.size.height - below) return;
    unawaited(
      Scrollable.ensureVisible(
        node.context!,
        duration: duration,
        curve: Curves.easeOutCubic,
        alignmentPolicy: top < least
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ),
    );
  }

  /// What stands behind the ordinary chats, part by part in this order. The
  /// list leaves the room below the last of them.
  List<Widget> _endOfList(
    List<Chat> quiet,
    List<Chat> shown,
    List<KeptRow> kept,
    DateTime now,
  ) => [
    if (quiet.isNotEmpty)
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
        sliver: SliverToBoxAdapter(child: _QuietRow(quiet)),
      ),
    SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      sliver: SliverList.builder(
        itemCount: shown.length,
        itemBuilder: (context, i) => Padding(
          key: ValueKey(shown[i].id),
          padding: const EdgeInsets.only(top: 2),
          child: _light(
            shown[i].id,
            _Aside(
              child: ChatTile(
                chat: shown[i],
                isNarrow: widget.isNarrow,
                now: now,
                nodes: _nodes,
              ),
            ),
          ),
        ),
      ),
    ),
    MoreMail(waits: kept.isNotEmpty),
    if (kept.isNotEmpty) _kept(KeptPlace.end, kept, now),
  ];

  /// What the user keeps at [place], as tiles.
  Widget _kept(KeptPlace place, List<KeptRow> rows, DateTime now) {
    final texts = AppLocalizations.of(context);
    final isNarrow = widget.isNarrow;
    void move(String id, {required String? after}) => unawaited(
      ref.read(chatToastProvider.notifier).placePin(id, after: after),
    );
    final items = [
      for (final KeptRow(:row, :id) in rows)
        AppPinnedItem(
          id,
          onMenu: (at) => switch (row) {
            final MailTalk talk => openMailTalkMenu(context, ref, talk, at),
            _ => openChatMenu(context, ref, row as Chat, at),
          },
          child: switch (row) {
            final MailTalk talk => MailTile.kept(
              talk: talk,
              isNarrow: isNarrow,
              now: now,
              nodes: _nodes,
            ),
            _ => _light(
              id,
              _Aside(
                child: ChatTile.kept(
                  chat: row as Chat,
                  isNarrow: isNarrow,
                  now: now,
                  nodes: _nodes,
                ),
              ),
            ),
          },
        ),
    ];
    return SliverPadding(
      // A line goes to the edges, so that it is seen that there is more.
      padding: place == KeptPlace.top
          ? const EdgeInsets.only(top: 2, bottom: 8)
          : const EdgeInsets.only(top: 12),
      sliver: SliverToBoxAdapter(
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: switch (place) {
            KeptPlace.top => texts.pinnedChats,
            KeptPlace.end => texts.endChats,
          },
          child: AppPinnedRow(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            // At the top the newest message decides.
            onMove: place == KeptPlace.end ? move : null,
            controller: place == KeptPlace.top ? _top : null,
            items: items,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final isNarrow = widget.isNarrow;
    ref
      ..listen(_placesProvider, _follow)
      ..listen(soughtChatProvider, (_, id) {
        if (id != null) unawaited(_seek());
      })
      ..listen(openChatProvider, (_, open) {
        if (open == null) unawaited(_seek());
      })
      // What was joined stands at the place of its newest mail, which can be
      // somewhere else.
      ..listen(foundMailProvider, (_, next) {
        if (next != null) unawaited(_reveal(next.id));
      });
    // A request that was accepted is still that row for a moment.
    ref.listen(joiningProvider, (last, next) {
      final id = _asked;
      if (id != null && last?[id] != null && next[id] == null) {
        unawaited(_reveal(id));
      }
    });
    final joining = ref.watch(joiningProvider);
    final listed = ref.watch(listedChatsProvider);
    final chats = [
      for (final chat in listed)
        if (!chat.isFolded &&
            chat.kept == null &&
            !joining.containsKey(chat.id))
          chat,
    ];
    final quiet = ref.watch(quietChatsProvider);
    final shownQuiet = [
      for (final chat in listed)
        if (chat.isFolded) chat,
    ];
    // The news of a chat and the end of its request need not come together.
    final here = {
      for (final chat in listed)
        if (!chat.isFolded && !joining.containsKey(chat.id)) chat.id,
    };
    final waiting = [
      for (final row in ref.watch(waitingRowsProvider))
        if (!here.contains(row.id)) row,
    ];
    List<KeptRow> keptAt(KeptPlace place) => [
      for (final row in ref.watch(keptRowsProvider(place)))
        if (!joining.containsKey(row.id)) row,
    ];
    final atTop = keptAt(KeptPlace.top);
    final atEnd = keptAt(KeptPlace.end);
    final talks = ref.watch(listedMailProvider);
    final rows = _withGoing(
      mixMail(
        mixRows(chats, waiting),
        talks,
        (row) => switch (row) {
          Chat(:final lastTime) => lastTime,
          WaitingRow(:final time) => time,
          _ => null,
        },
      ),
      {
        for (final row in [...atTop, ...atEnd]) row.id,
        for (final chat in quiet) chat.id,
      },
    );
    final now = clockTime();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: texts.chats,
      child: AppPull(
        onPull:
            !isTouchPlatform ||
                ref.watch(mailNowProvider.select((m) => m.accounts.isEmpty))
            ? null
            : () => ref
                  .read(mailDeskProvider)!
                  .refresh()
                  .timeout(AppDurations.wait),
        top: _covered.top,
        releaseText: texts.pullRelease,
        lookingText: texts.pullLooks,
        doneText: texts.pullDone,
        builder: (context, room) => _ListOfChats(
          controller: widget.scroll,
          covered: _covered,
          physics: isTouchPlatform ? AppPull.physics : null,
          slivers: [
            SliverToBoxAdapter(child: SizedBox(height: _covered.top + room)),
            if (rows.isEmpty && atTop.isEmpty && atEnd.isEmpty && quiet.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 20,
                ),
                sliver: SliverToBoxAdapter(child: _NoChats(isNarrow: isNarrow)),
              ),
            if (atTop.isNotEmpty) _kept(KeptPlace.top, atTop, now),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              sliver: SliverKeepPlace(
                covered: widget.covered.top,
                ids: [for (final row in rows) _idOf(row)],
                sliver: SliverList.builder(
                  itemCount: rows.length,
                  findChildIndexCallback: (key) {
                    final i = rows.indexWhere((r) => ValueKey(_idOf(r)) == key);
                    return i < 0 ? null : i;
                  },
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    final id = _idOf(row);
                    return AppCollapse(
                      key: ValueKey(id),
                      isGone: _going.contains(id),
                      onGone: () => _onGone(id),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: switch (row) {
                          final Chat chat => _light(
                            id,
                            _Aside(
                              child: ChatTile(
                                isAway: _going.contains(id),
                                chat: chat,
                                isNarrow: isNarrow,
                                now: now,
                                nodes: _nodes,
                              ),
                            ),
                          ),
                          final MailTalk talk => MailTile(
                            talk: talk,
                            isNarrow: isNarrow,
                            now: now,
                            nodes: _nodes,
                          ),
                          final WaitingRow row => Focus(
                            canRequestFocus: false,
                            skipTraversal: true,
                            onFocusChange: (hasFocus) => _asked = hasFocus
                                ? id
                                : _asked == id
                                ? null
                                : _asked,
                            child: WaitingTile(
                              row,
                              avatarSize: listedAvatar(isNarrow: isNarrow),
                            ),
                          ),
                          _ => const SizedBox(),
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
            ..._endOfList(quiet, shownQuiet, atEnd, now),
            SliverToBoxAdapter(
              child: SizedBox(height: widget.covered.bottom + 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// A chat steps back while conversations by mail are selected: what can be done
/// with those cannot be done with it.
class _Aside extends ConsumerWidget {
  const _Aside({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAside = ref.watch(
      mailSelectionProvider.select((ids) => ids != null),
    );
    return ExcludeFocus(
      excluding: isAside,
      child: ExcludeSemantics(
        excluding: isAside,
        child: IgnorePointer(
          ignoring: isAside,
          child: AnimatedOpacity(
            opacity: isAside ? 0.45 : 1,
            duration: AppTheme.of(context).duration(AppDurations.fast),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Unfolds and folds what was put aside.
class _QuietRow extends ConsumerWidget {
  const _QuietRow(this.chats);

  final List<Chat> chats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final unread = chats
        .where((chat) => chat.unread > 0 || chat.isMarkedUnread)
        .length;
    final isOpen = ref.watch(quietOpenProvider);
    return MergeSemantics(
      child: Semantics(
        expanded: isOpen,
        child: AppRow(
          icon: isOpen ? AppIcons.chevronDown : AppIcons.archive,
          title: texts.quietChats,
          value: unread == 0
              ? '${chats.length}'
              : texts.quietUnread(chats.length, unread),
          leads: false,
          onPressed: ref.read(quietOpenProvider.notifier).toggle,
        ),
      ),
    );
  }
}

/// The conversations of the list in their order, and where some are kept.
typedef _Places = ({
  List<String> ids,
  Map<String, (KeptPlace place, int number)> kept,
});

final _placesProvider = Provider<_Places>(
  (ref) => (
    ids: ref.watch(listedIdsProvider),
    kept: {
      for (final place in KeptPlace.values)
        for (final row in ref.watch(keptRowsProvider(place)))
          row.id: (place, row.number),
    },
  ),
);

/// A type of its own: beside it, an open chat scrolls its messages.
class _ListOfChats extends AppCoveredScroll {
  const _ListOfChats({
    super.controller,
    super.slivers,
    super.physics,
    required super.covered,
  });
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
  const _AccountButton({required this.size});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    return ActionButton.floating(
      action: AppAction.openAccount,
      icon: AppIcons.person,
      size: size,
      face: me?.pictureId == null
          ? null
          : PersonAvatar(me!, chatId: null, size: size),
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
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: AppNotice(
          icon: AppIcon(AppIcons.lock),
          text:
              browserProblem(texts, ref.watch(browserSignInProvider)) ??
              texts.renewNotice,
          actions: [
            AppButton(
              label: texts.renewButton,
              onPressed: () => unawaited(openRenewal(context, ref)),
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
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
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
