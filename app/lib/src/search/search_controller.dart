// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../mail/mail_providers.dart';

/// A message or a mail that was found.
sealed class SearchResult {
  const SearchResult();

  /// In all that was found.
  Object get key;
  DateTime get time;
}

final class MessageResult extends SearchResult {
  const MessageResult(this.hit);

  final SearchHit hit;

  @override
  Object get key => (hit.chatId, hit.messageId);
  @override
  DateTime get time => hit.time;
}

final class MailResult extends SearchResult {
  const MailResult(this.hit);

  final MailHit hit;

  @override
  Object get key => (hit.talk.accountId, hit.mail.id);
  @override
  DateTime get time => hit.mail.time;
}

/// What the search above the list found in messages and mails.
@immutable
final class SearchView {
  SearchView({
    this.query,
    this.messages = const [],
    this.next,
    this.mails = const [],
    this.nextMails,
    this.isWaiting = false,
    this.hasFailed = false,
    this.hasFailedForMail = false,
    this.readiness = SearchReadiness.ready,
    this.mailReadiness = SearchReadiness.ready,
    this.openKey,
  });

  /// What [hits] belong to. While somebody types they are of the text before,
  /// so that nothing flickers. Null without a text that can be looked for.
  final SearchQuery? query;
  final List<SearchHit> messages;
  final SearchCursor? next;
  final List<MailHit> mails;
  final MailSearchCursor? nextMails;

  /// The answer to what is typed now is not here yet.
  final bool isWaiting;
  final bool hasFailed, hasFailedForMail;
  final SearchReadiness readiness, mailReadiness;

  /// What was opened last from here, see [SearchResult.key].
  final Object? openKey;

  /// Messages and mails by their time, the newest first. What is older than the
  /// last one of a kind that has more waits until those are here: otherwise
  /// they would come in above it, under somebody's finger.
  late final List<SearchResult> hits = () {
    final ends = [
      if (next != null) messages.lastOrNull?.time,
      if (nextMails != null) mails.lastOrNull?.mail.time,
    ];
    if (ends.contains(null)) return const <SearchResult>[];
    bool isKnown(DateTime time) => ends.every((end) => !time.isBefore(end!));
    final ofMail = [
      for (final hit in mails)
        if (isKnown(hit.mail.time)) MailResult(hit),
    ];
    final all = <SearchResult>[];
    var at = 0;
    // Each kind keeps its own order, also within one moment.
    for (final hit in messages) {
      if (!isKnown(hit.time)) continue;
      while (at < ofMail.length && ofMail[at].time.isAfter(hit.time)) {
        all.add(ofMail[at++]);
      }
      all.add(MessageResult(hit));
    }
    return List<SearchResult>.unmodifiable(all..addAll(ofMail.skip(at)));
  }();

  bool get hasMore => next != null || nextMails != null;

  bool get isUnavailable =>
      hasFailed || readiness == SearchReadiness.unavailable;
  bool get isMailUnavailable =>
      hasFailedForMail || mailReadiness == SearchReadiness.unavailable;

  /// Everything that there is can be found.
  bool get isReady =>
      !isUnavailable &&
      !isMailUnavailable &&
      readiness == SearchReadiness.ready &&
      mailReadiness == SearchReadiness.ready;

  SearchView copyWith({
    bool? isWaiting,
    SearchReadiness? readiness,
    SearchReadiness? mailReadiness,
    Object? openKey,
  }) => SearchView(
    query: query,
    messages: messages,
    next: next,
    mails: mails,
    nextMails: nextMails,
    isWaiting: isWaiting ?? this.isWaiting,
    hasFailed: hasFailed,
    hasFailedForMail: hasFailedForMail,
    readiness: readiness ?? this.readiness,
    mailReadiness: mailReadiness ?? this.mailReadiness,
    openKey: openKey ?? this.openKey,
  );
}

final searchResultsProvider = NotifierProvider<SearchResults, SearchView>(
  SearchResults.new,
);

final class SearchResults extends Notifier<SearchView> {
  static const _page = 30;

  Timer? _timer;

  /// Counts up, so that a late answer to an older question is dropped.
  int _asked = 0;

  MessageSearch get _search => ref.read(accountProvider).search;
  MailSearch? get _mailSearch => ref.read(mailDeskProvider)?.search;

  @override
  SearchView build() {
    final search = ref.watch(accountProvider).search;
    final mailSearch = ref.watch(mailDeskProvider)?.search;
    ref.watch(userIdProvider);
    void onStatus(SearchReadiness last, SearchReadiness next, SearchView now) {
      final isReady =
          next == SearchReadiness.ready && last != SearchReadiness.ready;
      final isTooShort = SearchQuery(ref.read(chatSearchProvider)).isTooShort;
      // More can be found now, so what is there is not the answer yet.
      state = now.copyWith(isWaiting: isReady && !isTooShort ? true : null);
      if (isReady) _askAgain(Duration.zero);
    }

    final updates = [
      search.statuses.listen(
        (next) => onStatus(
          state.readiness,
          next.readiness,
          state.copyWith(readiness: next.readiness),
        ),
      ),
      ?mailSearch?.statuses.listen(
        (next) => onStatus(
          state.mailReadiness,
          next.readiness,
          state.copyWith(mailReadiness: next.readiness),
        ),
      ),
    ];
    ref
      ..onDispose(() {
        _asked++;
        _timer?.cancel();
        for (final one in updates) {
          unawaited(one.cancel());
        }
      })
      ..listen(chatSearchProvider, (_, next) => _onText(next))
      // Something was written, changed or deleted. The index follows a moment
      // later.
      ..listen(chatsProvider, (_, _) => _askAgain(AppDurations.hint))
      ..listen(mailNowProvider, (_, _) => _askAgain(AppDurations.hint));
    final text = ref.read(chatSearchProvider);
    if (text.isNotEmpty) scheduleMicrotask(() => _onText(text));
    return _empty();
  }

  SearchView _empty() => SearchView(
    readiness: _search.status.readiness,
    mailReadiness: _mailSearch?.status.readiness ?? SearchReadiness.ready,
  );

  void _onText(String text) {
    if (!ref.mounted) return;
    _asked++;
    _timer?.cancel();
    if (SearchQuery(text).isTooShort) {
      state = _empty();
      return;
    }
    state = state.copyWith(isWaiting: true);
    _timer = Timer(AppDurations.typing, () => unawaited(_ask()));
  }

  void _askAgain(Duration delay) {
    // The next one takes everything with it.
    if (_timer?.isActive ?? false) return;
    if (SearchQuery(ref.read(chatSearchProvider)).isTooShort) return;
    _timer = Timer(delay, () => unawaited(_ask()));
  }

  /// At least [limit] hits, if there are so many: a page can be empty although
  /// there are more behind it. Null if it failed.
  Future<(List<H>, C?)?> _find<H, C extends Object>(
    Future<(List<H>, C?)> Function(C? after, int limit) find, {
    C? after,
    required int limit,
    required int asked,
  }) async {
    final hits = <H>[];
    var next = after;
    try {
      do {
        final (some, more) = await find(next, limit - hits.length);
        hits.addAll(some);
        next = more;
      } while (next != null &&
          hits.length < limit &&
          ref.mounted &&
          asked == _asked);
      return (hits, next);
    } on Object {
      // Said below the chats, which are not affected.
      return null;
    }
  }

  Future<(List<SearchHit>, SearchCursor?)?> _findMessages(
    SearchQuery query, {
    SearchCursor? after,
    required int limit,
    required int asked,
  }) => _find(
    (after, limit) async {
      final page = await _search.find(query, after: after, limit: limit);
      return (page.hits, page.next);
    },
    after: after,
    limit: limit,
    asked: asked,
  );

  Future<(List<MailHit>, MailSearchCursor?)?> _findMails(
    SearchQuery query, {
    MailSearchCursor? after,
    required int limit,
    required int asked,
  }) async {
    final search = _mailSearch;
    if (search == null) return (const <MailHit>[], null);
    return _find(
      (after, limit) async {
        final page = await search.find(query, after: after, limit: limit);
        return (page.hits, page.next);
      },
      after: after,
      limit: limit,
      asked: asked,
    );
  }

  Future<void> _ask() async {
    final asked = ++_asked;
    final query = SearchQuery(ref.read(chatSearchProvider));
    // As it is now: what the index learns meanwhile is not in the answer.
    final readiness = _search.status.readiness;
    final mailReadiness = _mailSearch?.status.readiness;
    // Whoever has scrolled keeps what is there.
    final isSame = state.query == query;
    int atLeast(int count) => !isSame || count < _page ? _page : count;
    final (messages, mails) = await (
      _findMessages(query, limit: atLeast(state.messages.length), asked: asked),
      _findMails(query, limit: atLeast(state.mails.length), asked: asked),
    ).wait;
    if (!ref.mounted || asked != _asked) return;
    state = SearchView(
      query: query,
      messages: messages?.$1 ?? const [],
      next: messages?.$2,
      mails: mails?.$1 ?? const [],
      nextMails: mails?.$2,
      hasFailed: messages == null,
      hasFailedForMail: mails == null,
      readiness: readiness,
      mailReadiness: mailReadiness ?? SearchReadiness.ready,
      openKey: state.openKey,
    );
  }

  Future<void> loadMore() async {
    final now = state;
    final query = now.query;
    if (query == null || !now.hasMore || now.isWaiting) return;
    final asked = ++_asked;
    state = now.copyWith(isWaiting: true);
    // Only the kind that ends first keeps the other one waiting.
    final end = now.messages.lastOrNull?.time;
    final mailEnd = now.mails.lastOrNull?.mail.time;
    final next = now.next, nextMails = now.nextMails;
    final asksMessages =
        next != null &&
        (nextMails == null ||
            end == null ||
            mailEnd != null && !end.isBefore(mailEnd));
    final asksMails =
        nextMails != null &&
        (next == null ||
            mailEnd == null ||
            end != null && !mailEnd.isBefore(end));
    final (messages, mails) = await (
      asksMessages
          ? _findMessages(query, after: next, limit: _page, asked: asked)
          : Future.value((const <SearchHit>[], next)),
      asksMails
          ? _findMails(query, after: nextMails, limit: _page, asked: asked)
          : Future.value((const <MailHit>[], nextMails)),
    ).wait;
    if (!ref.mounted || asked != _asked) return;
    // What is there stays, also if it failed.
    final known = {for (final hit in now.messages) MessageResult(hit).key};
    final knownMails = {for (final hit in now.mails) MailResult(hit).key};
    state = SearchView(
      query: query,
      messages: [
        ...now.messages,
        for (final hit in messages?.$1 ?? const <SearchHit>[])
          if (known.add(MessageResult(hit).key)) hit,
      ],
      next: messages?.$2,
      mails: [
        ...now.mails,
        for (final hit in mails?.$1 ?? const <MailHit>[])
          if (knownMails.add(MailResult(hit).key)) hit,
      ],
      nextMails: mails?.$2,
      readiness: state.readiness,
      mailReadiness: state.mailReadiness,
      openKey: state.openKey,
    );
  }

  /// Goes to a hit. The search stays, so that the next one is a step away.
  void open(SearchResult item) {
    final (chatId, messageId) = switch (item) {
      MessageResult(:final hit) => (hit.chatId, hit.messageId),
      MailResult(:final hit) => (hit.talk.id, hit.mail.id),
    };
    ref
        .read(jumpProvider.notifier)
        .open(chatId, messageId: messageId, keepsSearch: true);
    state = state.copyWith(openKey: item.key);
  }
}
