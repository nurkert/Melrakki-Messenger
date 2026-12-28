// SPDX-License-Identifier: AGPL-3.0-or-later
import 'account.dart';
import 'message.dart';
import 'values.dart';

/// How much of a thread is here.
enum ThreadReach {
  /// The server is being asked.
  loading,

  /// All of it, as far as the server says or this device has it in one piece.
  whole,

  /// There can be more, and only somebody who asks for it gets it.
  more,

  /// Only what this device has, because the server could not be asked. It is
  /// asked by itself once that helps.
  stored,

  /// Older ones may not be on this device, see `ChatAccount.keptChats`.
  kept,

  /// More are never shown at once.
  tooLong,
}

/// A thread, read on its own because the chat is not loaded that far.
final class ThreadHistory {
  ThreadHistory({
    required this.rootId,
    required this.root,
    required List<Message> messages,
    required this.hasOlder,
    ThreadReach? reach,
    this.hasAllChanges = true,
    this.failure,
  }) : messages = List.unmodifiable(messages),
       reach = reach ?? (hasOlder ? ThreadReach.more : ThreadReach.whole);

  final String rootId;

  /// Null if it is gone, or the user may not see it.
  final Message? root;

  /// Newest first, without the [root].
  final List<Message> messages;

  /// Whether messages can be missing.
  final bool hasOlder;
  final ThreadReach reach;

  /// Whether the server has named all reactions and earlier versions of these
  /// messages. Some servers cannot.
  final bool hasAllChanges;

  /// Why the server could not be asked, with [ThreadReach.stored].
  final AccountFailure? failure;

  /// Newest first, with the [root] at the end.
  late final List<Message> all = root == null
      ? messages
      : List.unmodifiable([...messages, root!]);

  @override
  bool operator ==(Object other) =>
      other is ThreadHistory &&
      other.rootId == rootId &&
      other.root == root &&
      other.hasOlder == hasOlder &&
      other.reach == reach &&
      other.hasAllChanges == hasAllChanges &&
      other.failure == failure &&
      sameItems(other.messages, messages);

  @override
  int get hashCode => Object.hash(rootId, root, reach, messages.length);
}

/// One thread in the list of a chat.
final class ThreadSummary {
  ThreadSummary({
    required this.rootId,
    this.root,
    this.last,
    this.answers,
    List<Person> people = const [],
    this.hasMorePeople = false,
  }) : people = List.unmodifiable(people);

  final String rootId;

  /// Null if it cannot be shown.
  final Message? root;
  final Message? last;

  /// How many answers there are, as the server says. Null where it does not:
  /// nothing here is counted in its place.
  final int? answers;

  /// Those who are known to have written in it, whoever began it first.
  final List<Person> people;

  /// Whether others can have written in it as well.
  final bool hasMorePeople;

  @override
  bool operator ==(Object other) =>
      other is ThreadSummary &&
      other.rootId == rootId &&
      other.root == root &&
      other.last == last &&
      other.answers == answers &&
      other.hasMorePeople == hasMorePeople &&
      sameItems(other.people, people);

  @override
  int get hashCode => Object.hash(rootId, root, last, answers);
}

/// Newest answer first.
final class ThreadPage {
  ThreadPage(
    List<ThreadSummary> threads, {
    this.next,
    this.isStored = false,
    this.failure,
  }) : threads = List.unmodifiable(threads);

  final List<ThreadSummary> threads;

  /// Where the list goes on. Null at its end.
  final String? next;

  /// These are only the threads that this device knows, because the server could
  /// not be asked, for this [failure].
  final bool isStored;
  final AccountFailure? failure;
}
