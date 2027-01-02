// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_mail.dart';

/// Finds in the mails of a [FakeMailDesk] what matches, by the rule of the real
/// search.
final class FakeMailSearch implements MailSearch {
  FakeMailSearch(this._desk);

  final FakeMailDesk _desk;
  final _statuses = StreamController<SearchStatus>.broadcast();
  SearchStatus _status = const SearchStatus(SearchReadiness.ready);

  /// What the next calls fail with.
  MailFailure? failure;

  /// Calls wait for it.
  Future<void>? delay;

  /// Accounts whose servers have older mails, with what these find.
  Map<String, List<FakeMailItem>> atServers = {};

  /// What a server answers instead.
  final serverFailures = <String, MailFailure>{};
  Completer<void>? serversAnswer;

  @override
  SearchStatus get status => _status;
  set status(SearchStatus value) => _statuses.add(_status = value);

  @override
  Stream<SearchStatus> get statuses => _statuses.stream;

  Future<void> _call(String what) async {
    _desk.said.add(what);
    await delay;
    if (failure case final failure?) throw MailException(failure);
  }

  static MailFound? foundIn(SearchQuery query, MailItem mail, String words) {
    final all = '${mail.subject}\n${mail.from?.name}\n$words';
    if (!query.matches(all)) return null;
    final text = words.replaceAll(RegExp(r'\s+'), ' ');
    return MailFound(
      place: MailFoundPlace.words,
      text: text.length > 300 ? text.substring(0, 300) : text,
      marks: query.marksIn(text),
      subjectMarks: query.marksIn(mail.subject),
    );
  }

  List<MailHit> _hits(SearchQuery query, {String? talkId}) => [
    for (final talk in _desk.stored)
      if (talkId == null || talk.id == talkId)
        for (final mail in talk.mails)
          if (_desk.itemOf(talk, mail) case final item)
            if (foundIn(query, item, mail.text) case final found?)
              MailHit(talk: _desk.talkOf(talk)!, mail: item, found: found),
  ]..sort((a, b) => b.mail.time.compareTo(a.mail.time));

  @override
  Future<MailHitPage> find(
    SearchQuery query, {
    MailSearchCursor? after,
    int limit = 30,
  }) async {
    final all = [
      for (final hit in _hits(query))
        if (hit.mail.mark != SenderMark.isFalse) hit,
    ];
    await _call('find ${query.text}');
    final start = after?.positions['one'] ?? 0;
    return MailHitPage(
      all.skip(start).take(limit).toList(),
      next: start + limit < all.length
          ? MailSearchCursor({'one': start + limit})
          : null,
    );
  }

  @override
  Future<TalkHits> findIn(String talkId, SearchQuery query) async {
    final all = _hits(query, talkId: talkId);
    await _call('find in $talkId ${query.text}');
    return (
      mails: [for (final hit in all) (id: hit.mail.id, time: hit.mail.time)],
      hasMore: false,
    );
  }

  @override
  Future<ChatReach> reachOf(String talkId) async {
    final talk = _desk.stored.firstWhere((talk) => talk.id == talkId);
    return ChatReach(
      since: talk.mails.lastOrNull?.time,
      isComplete: talk.older.isEmpty && talk.endless == null,
    );
  }

  @override
  Future<List<String>> accountsWithOlder() async => [...atServers.keys];

  @override
  MailsAtServer findAtServers(SearchQuery query, Iterable<String> accounts) {
    _desk.said.add('ask ${accounts.join(' and ')} for ${query.text}');
    return FakeMailsAtServer._(this, [...accounts]);
  }
}

final class FakeMailsAtServer implements MailsAtServer {
  FakeMailsAtServer._(this._search, this._accounts) {
    unawaited(_begin());
  }

  final FakeMailSearch _search;
  final List<String> _accounts;
  final _updates = StreamController<void>.broadcast();
  final _mails = <String, (String, FakeMailItem)>{};
  var isClosed = false;

  Future<void> _begin() async {
    await _search.serversAnswer?.future;
    for (final account in _accounts) {
      if (_search.serverFailures[account] case final failure?) {
        failures[account] = failure;
        continue;
      }
      for (final (i, mail) in _search.atServers[account]!.indexed) {
        _mails['$account:1:$i'] = (account, mail);
      }
    }
    isReading = false;
    if (!_updates.isClosed) _updates.add(null);
  }

  @override
  final failures = <String, MailFailure>{};

  @override
  bool isReading = true;

  @override
  bool hasOlder = false;

  @override
  Stream<void> get updates => _updates.stream;

  @override
  List<MailItem> get mails => [
    for (final MapEntry(key: id, value: (_, mail)) in _mails.entries)
      MailItem(
        id: id,
        laneId: id,
        subject: mail.subject,
        time: mail.time,
        size: mail.raw.length,
        from: mail.from,
        to: mail.to,
        peopleCount: 1,
        isOwn: false,
        mark: SenderMark.notChecked,
      ),
  ]..sort((a, b) => b.time.compareTo(a.time));

  @override
  String accountOf(String mailId) => _mails[mailId]!.$1;

  @override
  Future<Uint8List> source(String mailId) async {
    _search._desk.said.add('source at the server');
    return _mails[mailId]!.$2.raw;
  }

  @override
  Future<void> checkSender(String mailId) =>
      Future.error(const MailException(MailFailure.refused));

  @override
  Future<void> loadOlder() async {}

  @override
  Future<void> close() async {
    isClosed = true;
    await _updates.close();
  }
}
