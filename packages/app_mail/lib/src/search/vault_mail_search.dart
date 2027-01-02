// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import '../desk/failures.dart';
import '../desk/talk_items.dart';
import '../desk/vault_mail_desk.dart' show HeldAccount;
import '../store/mail_news.dart';
import '../store/mail_values.dart';
import '../store/mail_words.dart';
import '../talks/conversation_values.dart';
import 'found_at_servers.dart';
import 'found_words.dart';
import 'word_feed.dart';

typedef _Line = ({int position, FiledMail filed, MailFound found});
typedef _Lines = ({List<_Line> lines, int? next});

/// Finds mails in the accounts of an open vault.
final class VaultMailSearch implements MailSearch {
  VaultMailSearch(
    this._held, {
    required this._isClosed,
    required this._talks,
    required this._world,
    required this._times,
  });

  final Map<String, HeldAccount> _held;

  /// The conversations that the list has loaded.
  final List<MailTalk> Function() _talks;
  final WordWorld _world;
  final WordTimes _times;
  final bool Function() _isClosed;
  final _feeds = <String, WordFeed>{};
  final _statuses = StreamController<SearchStatus>.broadcast();
  final _atServers = <FoundAtServers>{};

  /// Hits that are counted in one conversation.
  static const _most = 1000;

  /// Numbers that the index is asked for at once where not all of them count.
  static const _portion = 500;

  /// Not endlessly, if nearly nothing of what is found counts.
  static const _rounds = 20;

  /// Before everything that there is.
  static const _start = 1 << 62;

  @override
  SearchStatus status = const SearchStatus(SearchReadiness.ready);

  @override
  Stream<SearchStatus> get statuses => _statuses.stream;

  /// The words of [held] can be found from now on.
  void begin(HeldAccount held, Future<SearchIndex> Function() open) {
    _feeds[held.account.id] = WordFeed(held.box, open, _tell, _world, _times)
      ..start();
    _tell();
  }

  /// Lines of conversations that the list has not loaded. Each takes a few
  /// milliseconds, and whoever types on finds most of them again.
  final _older = <String, Map<int, MailTalk>>{};

  void hear(MailChange change) {
    if (change.hasNewSettings || change.hasNewFolders) {
      _older.remove(change.accountId);
      for (final found in [..._atServers]) {
        found.dropFormer();
      }
    } else {
      // Another one, so that whoever is filling it does not put an old line back.
      if (_older[change.accountId] case final older?) {
        _older[change.accountId] = {
          for (final MapEntry(:key, :value) in older.entries)
            if (!change.conversations.contains(key)) key: value,
        };
      }
    }
    if (change.mails.isNotEmpty) _feeds[change.accountId]?.wake();
  }

  /// The one that is furthest from being ready counts.
  void _tell() {
    var readiness = SearchReadiness.ready;
    var waiting = 0;
    const order = [
      SearchReadiness.ready, SearchReadiness.behind, //
      SearchReadiness.preparing, SearchReadiness.unavailable,
    ];
    for (final feed in _feeds.values) {
      waiting += feed.status.waiting;
      if (order.indexOf(feed.status.readiness) > order.indexOf(readiness)) {
        readiness = feed.status.readiness;
      }
    }
    final next = SearchStatus(readiness, waiting: waiting);
    if (next == status || _statuses.isClosed) return;
    status = next;
    _statuses.add(next);
  }

  /// Nothing of the account is used any more when this completes.
  Future<void> end(String accountId) async {
    _older.remove(accountId);
    await _feeds.remove(accountId)?.close();
    _tell();
  }

  /// See [WordFeed.forgetGone].
  Future<void> forgetGone() async {
    for (final feed in [..._feeds.values]) {
      await feed.forgetGone();
    }
  }

  Future<void> close() async {
    for (final found in [..._atServers]) {
      await found.close();
    }
    await Future.wait([
      for (final feed in _feeds.values) feed.close(isHurried: true),
    ]);
    _feeds.clear();
    await _statuses.close();
  }

  Future<T> _guard<T>(Future<T> Function() work) => asMailFailure(() async {
    if (_isClosed()) throw const MailException(MailFailure.closed);
    try {
      return await _first(work);
    } on SearchIndexException {
      throw const MailException(MailFailure.unexpected);
    }
  }, isClosed: _isClosed);

  /// The loops that fill the indexes wait for [work].
  Future<T> _first<T>(Future<T> Function() work) => _feeds.values.fold(
    work,
    (inner, feed) =>
        () => feed.whileWaiting(inner),
  )();

  /// Runs [ask] with the index of [accountId]. Without one nothing is found.
  Future<T> _with<T>(
    String accountId,
    T nothing,
    Future<T> Function(SearchIndex index) ask,
  ) async {
    final feed = _feeds[accountId];
    final index = feed?.index;
    if (index == null) return nothing;
    try {
      return await ask(index);
    } on SearchIndexException catch (error) {
      if (error.failure == SearchIndexFailure.damaged) feed!.repair();
      if (error.failure == SearchIndexFailure.failed) rethrow;
      return nothing;
    }
  }

  static int _idOf(SearchMatch match) => int.parse(match.item);

  @override
  Future<MailHitPage> find(
    SearchQuery query, {
    MailSearchCursor? after,
    int limit = 30,
  }) => _guard(() async {
    if (query.isEmpty || limit <= 0) return MailHitPage(const []);
    final held = {
      for (final MapEntry(key: id, value: account) in _held.entries)
        if (after == null || after.positions.containsKey(id)) id: account,
    };
    final pages = {
      for (final MapEntry(key: id, value: account) in held.entries)
        id: await _linesOf(
          account,
          query,
          before: after?.positions[id] ?? _start,
          limit: limit,
        ),
    };
    final all = [
      for (final MapEntry(key: id, value: page) in pages.entries)
        for (final line in page.lines) (id, line),
    ]..sort((a, b) => b.$2.position.compareTo(a.$2.position));
    // What lies behind the last one of an account that has more is not known.
    final ends = [for (final page in pages.values) ?page.next];
    final shown = all
        .where((one) => ends.every((end) => one.$2.position >= end))
        .take(limit)
        .toList();
    final next = <String, int>{};
    for (final MapEntry(key: id, value: page) in pages.entries) {
      final mine = [
        for (final (of, line) in shown)
          if (of == id) line,
      ];
      if (mine.length < page.lines.length) {
        next[id] = mine.lastOrNull?.position ?? after?.positions[id] ?? _start;
      } else if (page.next case final end?) {
        next[id] = end;
      }
    }
    return MailHitPage(
      await _hitsOf(shown),
      next: next.isEmpty ? null : MailSearchCursor(next),
    );
  });

  /// At least one, unless there is none or too much was looked through.
  Future<_Lines> _linesOf(
    HeldAccount held,
    SearchQuery query, {
    required int before,
    required int limit,
  }) => _with(held.account.id, (lines: const [], next: null), (index) async {
    final lines = <_Line>[];
    var end = before;
    for (var round = 0; round < _rounds && lines.length < limit; round++) {
      final wanted = limit - lines.length;
      final matches = await index.find(query, before: end, limit: wanted);
      if (matches.isEmpty) return (lines: lines, next: null);
      end = matches.last.position;
      final words = held.box.words;
      final ids = [for (final match in matches) _idOf(match)];
      final shown = await words.shownIn(ids);
      final said = await words.said(shown);
      final found = await foundIn(query, said.values);
      final filed = await held.box.conversations.mailsWith(found.keys);
      for (final match in matches) {
        if ((filed[_idOf(match)], found[_idOf(match)]) case (
          final filed?,
          final line?,
        )) {
          lines.add((position: match.position, filed: filed, found: line));
        }
      }
      if (matches.length < wanted) return (lines: lines, next: null);
    }
    return (lines: lines, next: end);
  });

  Future<List<MailHit>> _hitsOf(List<(String, _Line)> lines) async {
    final hits = <String, MailHit>{};
    final known = {for (final talk in _talks()) talk.id: talk};
    for (final MapEntry(key: accountId, value: held)
        in _held.entries.toList()) {
      final mine = [
        for (final (id, line) in lines)
          if (id == accountId) line,
      ];
      if (mine.isEmpty) continue;
      final items = await held.items.items([for (final one in mine) one.filed]);
      final talks = <int, MailTalk?>{...?_older[accountId]};
      // What changes from here on goes, see [hear].
      _older[accountId] ??= {};
      for (final (i, line) in mine.indexed) {
        final number = line.filed.conversationId;
        if (!talks.containsKey(number)) {
          if (known[TalkItems.talkId(accountId, number)] case final talk?) {
            talks[number] = talk;
          }
        }
        if (!talks.containsKey(number)) {
          final older = _older[accountId];
          final talk = await held.box.conversations.conversation(number);
          talks[number] = talk == null
              ? null
              : await held.items.talk(talk, sends: const {});
          if (talks[number] case final talk?) older?[number] = talk;
        }
        if (talks[number] case final talk?) {
          hits['$accountId:${items[i].id}'] = MailHit(
            talk: talk,
            mail: items[i],
            found: line.found,
          );
        }
      }
    }
    return [for (final (id, line) in lines) ?hits['$id:${line.filed.mail.id}']];
  }

  @override
  Future<TalkHits> findIn(String talkId, SearchQuery query) => _guard(() async {
    const nothing = (mails: <({String id, DateTime time})>[], hasMore: false);
    final (accountId, talk) =
        TalkItems.partsOf(talkId) ??
        (throw const MailException(MailFailure.gone));
    final held = _held[accountId];
    if (held == null) throw const MailException(MailFailure.gone);
    if (query.isEmpty) return nothing;
    return _with(accountId, nothing, (index) async {
      final words = held.box.words;
      final (:matches, :shown) = await _matchesIn(index, held, talk, query);
      final ids = [for (final match in matches.take(_most)) _idOf(match)];
      // Of the others the index is right: it has seen them since they changed.
      final due = await words.dueAmong(ids);
      final right = due.isEmpty
          ? const <int, MailFound>{}
          : await foundIn(query, (await words.said(due)).values);
      return (
        mails: [
          for (final id in ids)
            if (shown[id] case final time?
                when !due.contains(id) || right.containsKey(id))
              (id: '$id', time: time),
        ],
        hasMore: matches.length > _most,
      );
    });
  });

  /// So many addresses of one conversation are asked for one by one. Of more it
  /// is faster to look through all that is found.
  static const _mostPlaces = 8;

  /// What the index finds in a conversation, the newest first and at most one
  /// more than [_most], and when the mails of it came that show there.
  Future<({List<SearchMatch> matches, Map<int, DateTime> shown})> _matchesIn(
    SearchIndex index,
    HeldAccount held,
    int talk,
    SearchQuery query,
  ) async {
    final words = held.box.words;
    final places = await words.placesOf(talk);
    if (places.length <= _mostPlaces) {
      final matches = <SearchMatch>[
        for (final place in places)
          ...await index.find(
            query,
            senderId: MailWords.placeOf(place),
            limit: _most + 1,
          ),
      ]..sort((a, b) => b.position.compareTo(a.position));
      return (
        matches: matches,
        shown: await words.shownInTalk(talk, matches.take(_most).map(_idOf)),
      );
    }
    final matches = <SearchMatch>[];
    final shown = <int, DateTime>{};
    var end = _start;
    while (matches.length <= _most && !_isClosed()) {
      final some = await index.find(query, before: end, limit: _portion);
      if (some.isEmpty) break;
      final here = await words.shownInTalk(talk, some.map(_idOf));
      shown.addAll(here);
      matches.addAll(some.where((one) => here.containsKey(_idOf(one))));
      end = some.last.position;
      if (some.length < _portion) break;
    }
    return (matches: matches, shown: shown);
  }

  @override
  Future<ChatReach> reachOf(String talkId) => _guard(() async {
    final (accountId, talk) =
        TalkItems.partsOf(talkId) ??
        (throw const MailException(MailFailure.gone));
    final held = _held[accountId];
    if (held == null) throw const MailException(MailFailure.gone);
    return ChatReach(
      since: await held.box.conversations.oldestIn(talk),
      isComplete: !await held.line.mayHaveOlder,
    );
  });

  /// Mails in the folder [folderId] of an account, the newest first, at least
  /// [limit] if there are so many.
  Future<({Map<StoredMail, (MailFlags, MailFound)> mails, bool hasMore})>
  findInFolder(
    HeldAccount held,
    int folderId,
    SearchQuery query, {
    required int limit,
  }) async {
    try {
      return await _first(
        () => _with(held.account.id, (mails: const {}, hasMore: false), (
          index,
        ) async {
          final mails = <StoredMail, (MailFlags, MailFound)>{};
          var end = _start;
          while (mails.length < limit && !_isClosed()) {
            final matches = await index.find(
              query,
              before: end,
              limit: _portion,
            );
            if (matches.isEmpty) return (mails: mails, hasMore: false);
            final ids = [for (final match in matches) _idOf(match)];
            final here = await held.box.words.inFolder(folderId, ids);
            final said = await held.box.words.said(here.keys);
            final found = await foundIn(query, said.values);
            for (final id in ids) {
              if ((here[id], said[id], found[id]) case (
                final flags?,
                (:final mail, files: _, words: _, isRead: _, conversationId: _),
                final line?,
              )) {
                mails[mail] = (flags, line);
              }
            }
            end = matches.last.position;
            if (matches.length < _portion) {
              return (mails: mails, hasMore: false);
            }
          }
          return (mails: mails, hasMore: true);
        }),
      );
    } on SearchIndexException {
      throw const AccountException(AccountFailure.unexpected);
    }
  }

  @override
  Future<List<String>> accountsWithOlder() => _guard(
    () async => [
      for (final MapEntry(key: id, value: held) in _held.entries.toList())
        if (held.line.state == MailAccountState.online &&
            held.line.keepsAll &&
            (await held.line.mayHaveOlder || await _hasAll(held)))
          id,
    ],
  );

  /// Mails that lie only there are never read by themselves.
  static Future<bool> _hasAll(HeldAccount held) async =>
      FoundAtServers.foldersIn(await held.box.folders())
          .any((folder) => folder.role == FolderRole.all);

  @override
  MailsAtServer findAtServers(SearchQuery query, Iterable<String> accounts) {
    final found = FoundAtServers(
      [for (final id in accounts) ?_held[id]],
      query,
      _isClosed,
    );
    _atServers.add(found);
    return found;
  }
}
