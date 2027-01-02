// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../mail/mail_providers.dart';

/// A message or a mail in the conversation that is searched: in which chat or
/// conversation by mail it stands, its ID there, and its time.
typedef FinderHit = ({String wayId, String id, DateTime time});

/// The search in the open conversation, which can have several ways: a chat, and
/// the mails of the same person.
@immutable
final class FinderView {
  const FinderView({
    required this.chatId,
    this.text = '',
    this.hits = const [],
    this.hasMore = false,
    this.at = -1,
    this.reach,
    this.readiness = SearchReadiness.ready,
    this.isWaiting = false,
    this.hasFailed = false,
    this.isFar = false,
    this.isLoading = false,
  });

  final String chatId;
  final String text;

  /// What matches, newest first, and whether there are even more.
  final List<FinderHit> hits;
  final bool hasMore;

  /// Which of [hits] is shown, or -1.
  final int at;

  /// Null where nobody knows, as in a chat the user is out of.
  final ChatReach? reach;

  /// Until it is [SearchReadiness.ready], there can be more hits.
  final SearchReadiness readiness;

  /// The answer to what is typed now is not here yet.
  final bool isWaiting;
  final bool hasFailed;

  /// This device has the message, but not in one piece with what is loaded.
  /// Only a deliberate step asks the server for the way there.
  final bool isFar;

  /// Older messages are being loaded.
  final bool isLoading;

  SearchQuery get query => SearchQuery(text);
  FinderHit? get hit => at < 0 ? null : hits[at];

  /// Whether the one that is shown is this message or mail.
  bool isAt(String wayId, String id) => hit?.wayId == wayId && hit?.id == id;
  bool get hasOlder => at + 1 < hits.length;
  bool get hasNewer => at > 0;

  FinderView copyWith({
    String? text,
    List<FinderHit>? hits,
    bool? hasMore,
    int? at,
    ChatReach? Function()? reach,
    SearchReadiness? readiness,
    bool? isWaiting,
    bool? hasFailed,
    bool? isFar,
    bool? isLoading,
  }) => FinderView(
    chatId: chatId,
    text: text ?? this.text,
    hits: hits ?? this.hits,
    hasMore: hasMore ?? this.hasMore,
    at: at ?? this.at,
    reach: reach == null ? this.reach : reach(),
    readiness: readiness ?? this.readiness,
    isWaiting: isWaiting ?? this.isWaiting,
    hasFailed: hasFailed ?? this.hasFailed,
    isFar: isFar ?? this.isFar,
    isLoading: isLoading ?? this.isLoading,
  );
}

/// Null while nobody searches in a chat. Another chat closes it.
final chatFinderProvider = NotifierProvider<ChatFinder, FinderView?>(
  ChatFinder.new,
);

/// A hit to go to. [byHand]: somebody asked for it, so the server may be asked
/// for the way there.
typedef FinderGoal = ({FinderHit hit, bool byHand});

final class ChatFinder extends Notifier<FinderView?> {
  /// About 300 messages: the server sees each request.
  static const _pages = 10;

  Timer? _timer;
  int _asked = 0;
  int _loading = 0;
  final _goals = StreamController<FinderGoal>.broadcast();

  /// Where the view should go.
  Stream<FinderGoal> get goals => _goals.stream;

  @override
  FinderView? build() {
    void onStatus(SearchStatus _) {
      final view = state;
      if (view == null) return;
      final next = _readinessOf(view.chatId);
      if (view.readiness == next) return;
      state = view.copyWith(readiness: next);
      // More can be found now.
      if (next == SearchReadiness.ready) refresh();
    }

    final updates = [
      ref.watch(accountProvider).search.statuses.listen(onStatus),
      ?ref.watch(mailDeskProvider)?.search.statuses.listen(onStatus),
    ];
    ref
      ..onDispose(() {
        for (final one in updates) {
          unawaited(one.cancel());
        }
      })
      ..watch(userIdProvider)
      ..onDispose(_stop)
      ..listen(openChatProvider, (_, next) {
        if (state != null && state!.chatId != next) close();
      });
    return null;
  }

  void _stop() {
    _asked++;
    _loading++;
    _timer?.cancel();
  }

  void open(String chatId) {
    if (state?.chatId == chatId) return;
    _stop();
    state = FinderView(chatId: chatId, readiness: _readinessOf(chatId));
  }

  /// The conversations by mail that are searched with the one that is open: that
  /// one itself, or those of the same person.
  List<String> _mailsOf(String chatId) => MailTalk.isIdOf(chatId)
      ? [chatId]
      : [for (final talk in ref.read(mailsBesideProvider(chatId))) talk.id];

  /// The one that is furthest from being ready counts.
  SearchReadiness _readinessOf(String chatId) {
    final all = [
      if (!MailTalk.isIdOf(chatId))
        ref.read(accountProvider).search.status.readiness,
      if (_mailsOf(chatId).isNotEmpty)
        ?ref.read(mailDeskProvider)?.search.status.readiness,
    ];
    // One of several ways that does not work does not keep the others from it.
    if (all.every((one) => one == SearchReadiness.unavailable)) {
      return SearchReadiness.unavailable;
    }
    if (all.contains(SearchReadiness.unavailable)) {
      return SearchReadiness.behind;
    }
    for (final one in const [
      SearchReadiness.preparing,
      SearchReadiness.behind,
    ]) {
      if (all.contains(one)) return one;
    }
    return SearchReadiness.ready;
  }

  void close() {
    _stop();
    state = null;
  }

  void search(String text) {
    final view = state;
    if (view == null || view.text == text) return;
    _stop();
    final isTooShort = SearchQuery(text).isTooShort;
    state = isTooShort
        ? FinderView(
            chatId: view.chatId,
            text: text,
            readiness: _readinessOf(view.chatId),
          )
        // The old hits stay until the new ones are here.
        : view.copyWith(text: text, isWaiting: true, isLoading: false);
    if (isTooShort) return;
    _timer = Timer(AppDurations.typing, () => unawaited(_ask(isNew: true)));
  }

  /// Messages came, went or were changed. The index follows a moment later.
  void refresh() {
    final view = state;
    if (view == null || view.query.isTooShort) return;
    if (_timer?.isActive ?? false) return;
    _timer = Timer(AppDurations.hint, () => unawaited(_ask(isNew: false)));
  }

  /// Hits in a chat that has ended: the index has left it, what is loaded is
  /// still there.
  List<({String id, DateTime time})>? _loaded(FinderView view) {
    final timeline = ref.read(timelineProvider(view.chatId));
    if (!timeline.isOpen || timeline.state.isMember) return null;
    final query = view.query;
    return [
      for (final message in timeline.messages)
        if (searchTextOf(message.content) case final text?
            when query.matches(text))
          (id: message.id, time: message.time),
    ];
  }

  Future<void> _ask({required bool isNew}) async {
    final view = state;
    if (view == null) return;
    final asked = ++_asked;
    final isChat = !MailTalk.isIdOf(view.chatId);
    final found = <FinderHit>[];
    final reaches = <ChatReach?>[];
    var hasMore = false, hasFailed = false;
    try {
      if (isChat) {
        final search = ref.read(accountProvider).search;
        final loaded = _loaded(view);
        final hits = loaded != null
            ? (messages: loaded, hasMore: false)
            : await search.findIn(view.chatId, view.query);
        reaches.add(loaded != null ? null : await search.reachOf(view.chatId));
        hasMore |= hits.hasMore;
        found.addAll([
          for (final (:id, :time) in hits.messages)
            (wayId: view.chatId, id: id, time: time),
        ]);
      }
      final search = ref.read(mailDeskProvider)?.search;
      for (final talkId in _mailsOf(view.chatId)) {
        if (search == null) break;
        final TalkHits hits;
        try {
          hits = await search.findIn(talkId, view.query);
          reaches.add(await search.reachOf(talkId));
        } on MailException catch (error) {
          // All of its mails were put away.
          if (error.failure == MailFailure.gone) continue;
          rethrow;
        }
        hasMore |= hits.hasMore;
        found.addAll([
          for (final (:id, :time) in hits.mails)
            (wayId: talkId, id: id, time: time),
        ]);
      }
    } on Object {
      // Said in the bar.
      hasFailed = true;
    }
    if (!ref.mounted || asked != _asked) return;
    final now = state!;
    final gone = isChat
        ? ref.read(timelineProvider(view.chatId)).gone
        : const <String>{};
    final ids = hasFailed
        ? <FinderHit>[]
        : [
            for (final hit in found)
              if (hit.wayId != view.chatId || !gone.contains(hit.id)) hit,
          ];
    // Each way has its own in the right order already, also those of one moment.
    if (reaches.length > 1) {
      mergeSort(ids, compare: (a, b) => b.time.compareTo(a.time));
    }
    final last = now.hit;
    final kept = isNew || last == null
        ? -1
        : ids.indexWhere((one) => one.wayId == last.wayId && one.id == last.id);
    // The one that was shown can be deleted: the next older one took its
    // place, and nobody is moved.
    final at = ids.isEmpty
        ? -1
        : isNew || now.at < 0
        ? 0
        : kept >= 0
        ? kept
        : now.at.clamp(0, ids.length - 1);
    state = now.copyWith(
      hits: ids,
      hasMore: hasMore,
      at: at,
      reach: () => _together(reaches),
      readiness: _readinessOf(view.chatId),
      isWaiting: false,
      hasFailed:
          hasFailed || _readinessOf(view.chatId) == SearchReadiness.unavailable,
      isFar: !isNew && kept >= 0 && now.isFar,
    );
    // Nobody is taken anywhere without having typed or asked for more.
    if (at >= 0 && (isNew || now.at < 0)) _go(byHand: false);
  }

  /// How far back all ways of a conversation were searched: as far as the one
  /// that ends first.
  static ChatReach? _together(List<ChatReach?> all) {
    if (all.isEmpty || all.contains(null)) return null;
    final open = [
      for (final one in all)
        if (!one!.isComplete) ?one.since,
    ]..sort();
    final ends = [for (final one in all) ?one!.since]..sort();
    return ChatReach(
      since: open.lastOrNull ?? ends.firstOrNull,
      isComplete: all.every((one) => one!.isComplete),
      hasGap: all.any((one) => one!.hasGap),
      unreadable: all.fold(0, (sum, one) => sum + one!.unreadable),
    );
  }

  void _go({required bool byHand}) {
    state = state!.copyWith(isFar: false);
    _goals.add((hit: state!.hit!, byHand: byHand));
  }

  void older() {
    if (!(state?.hasOlder ?? false)) return;
    state = state!.copyWith(at: state!.at + 1);
    _go(byHand: true);
  }

  void newer() {
    if (!(state?.hasNewer ?? false)) return;
    state = state!.copyWith(at: state!.at - 1);
    _go(byHand: true);
  }

  /// The way to a hit that is far away.
  void goThere() {
    if (state?.hit != null) _go(byHand: true);
  }

  void setFar(FinderHit hit) {
    if (state?.hit == hit) state = state!.copyWith(isFar: true);
  }

  /// There is no way to this one: somebody has deleted it.
  void skip(FinderHit hit) {
    final view = state;
    if (view?.hit != hit) return;
    final ids = [...view!.hits]..remove(hit);
    state = view.copyWith(
      hits: ids,
      at: ids.isEmpty ? -1 : view.at.clamp(0, ids.length - 1),
    );
    if (ids.isNotEmpty) _go(byHand: false);
  }

  /// Loads older messages from the server and looks into them. Never by
  /// itself, and it can be stopped.
  Future<void> loadOlder() async {
    final view = state;
    if (view == null || view.isLoading) return;
    final loading = ++_loading;
    state = view.copyWith(isLoading: true);
    bool goesOn() => ref.mounted && loading == _loading;
    await [
      if (!MailTalk.isIdOf(view.chatId)) _loadMessages(view, goesOn),
      for (final talkId in _mailsOf(view.chatId)) _loadMails(talkId, goesOn),
    ].wait;
    if (!goesOn()) return;
    state = state!.copyWith(isLoading: false);
    refresh();
  }

  Future<void> _loadMessages(FinderView view, bool Function() goesOn) async {
    final provider = timelineProvider(view.chatId);
    final since = view.reach?.since;
    var pages = 0;
    while (goesOn() && pages < _pages && ref.read(provider).hasOlder) {
      if (ref.read(provider).isLoadingOlder) {
        // The page that somebody scrolled to comes first.
        await Future<void>.delayed(AppDurations.fast);
        continue;
      }
      await ref.read(provider.notifier).loadOlder();
      // The state with the new messages comes a moment later.
      await Future<void>.delayed(Duration.zero);
      if (!goesOn() || ref.read(provider).loadFailure != null) break;
      // What this device had was searched before.
      final oldest = ref.read(provider).messages.lastOrNull?.time;
      if (since == null || oldest == null || oldest.isBefore(since)) pages++;
    }
  }

  /// The whole folders have to be read for it, because a gap in them would never
  /// be filled: an older mail of somebody else brings this one nearer.
  Future<void> _loadMails(String talkId, bool Function() goesOn) async {
    final desk = ref.read(mailDeskProvider);
    OpenMailTalk? open;
    try {
      open = await desk?.openTalk(talkId);
      final reach = await desk?.search.reachOf(talkId);
      var pages = 0;
      while (open != null && goesOn() && pages < _pages && open.hasOlder) {
        await open.loadOlder();
        final oldest = open.mails.lastOrNull?.time;
        final since = reach?.since;
        if (since == null || oldest == null || !oldest.isAfter(since)) pages++;
      }
    } on MailException {
      // What is here was searched, and the bar says how far that goes.
    } finally {
      await open?.close();
    }
  }

  void stopLoading() {
    _loading++;
    if (state != null) state = state!.copyWith(isLoading: false);
    refresh();
  }
}
