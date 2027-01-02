// SPDX-License-Identifier: AGPL-3.0-or-later
import '../search/message_search.dart';
import '../search/search_query.dart';
import 'mail_desk.dart';

/// What of a mail holds the words that were looked for.
enum MailFoundPlace {
  /// What its sender wrote, without what is quoted.
  words,

  /// The name of a file.
  file,

  /// The name or the address of whoever wrote it.
  sender,
}

/// What to show of a mail that was found. The sender wrote all of it, and chose
/// its own name.
final class MailFound {
  const MailFound({
    required this.place,
    required this.text,
    this.marks = const [],
    this.subjectMarks = const [],
  });

  final MailFoundPlace place;

  /// On one line, beginning a little before the first of [marks]. The beginning
  /// of the mail if only the subject has the words.
  final String text;
  final List<TextMark> marks;
  final List<TextMark> subjectMarks;
}

/// A mail that was found, and the conversation in which it stands.
final class MailHit {
  const MailHit({required this.talk, required this.mail, required this.found});

  final MailTalk talk;
  final MailItem mail;
  final MailFound found;
}

/// Where a search goes on, in each account that has more.
final class MailSearchCursor {
  const MailSearchCursor(this.positions);

  final Map<String, int> positions;
}

/// Newest first.
final class MailHitPage {
  MailHitPage(List<MailHit> hits, {this.next}) : hits = List.unmodifiable(hits);

  final List<MailHit> hits;

  /// Null if there are no more. Otherwise there may be, also after a page
  /// without a hit.
  final MailSearchCursor? next;
}

/// Mails of one conversation, the newest first.
typedef TalkHits = ({List<({String id, DateTime time})> mails, bool hasMore});

/// Mails that only the servers have. They are shown and not stored: in a folder
/// or a conversation nobody could see that others between them are missing.
abstract interface class MailsAtServer implements OpenMails {
  /// The servers are being asked.
  bool get isReading;

  /// By the IDs of the accounts. What others have found stays.
  Map<String, MailFailure> get failures;

  /// The account of a mail of [mails].
  String accountOf(String mailId);
}

/// Finds the mails that are on this device: by their subject, their sender, what
/// the sender wrote, and the names of their files. No server is asked, but for
/// [findAtServers].
///
/// Every hit was read again before it is returned. Its methods throw only
/// [MailException]; while the search is [SearchReadiness.unavailable] they find
/// nothing. Mails in a folder are found with `OpenMailFolder.find`.
abstract interface class MailSearch {
  /// Of all accounts together: the one that has the longest way to go counts.
  SearchStatus get status;
  Stream<SearchStatus> get statuses;

  /// In all conversations, and nothing of what is in spam, in the trash, or
  /// known to have a false sender.
  Future<MailHitPage> find(
    SearchQuery query, {
    MailSearchCursor? after,
    int limit = 30,
  });

  /// All hits in one conversation, at most 1,000.
  Future<TalkHits> findIn(String talkId, SearchQuery query);

  /// How far back this device has the mails of a conversation. What its reach
  /// says of messages without a key is always 0.
  Future<ChatReach> reachOf(String talkId);

  /// The accounts whose servers may have older mails than this device.
  Future<List<String>> accountsWithOlder();

  /// Asks the servers of [accounts] for mails with the words of [query] that are
  /// older than those that are here. Only after a press: each of them learns what
  /// was looked for. [OpenMails.updates] says when something has come.
  MailsAtServer findAtServers(SearchQuery query, Iterable<String> accounts);
}
