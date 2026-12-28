// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../shared/clock.dart';

/// What waits for the user besides chats: a [ChatEnding], a [JoinRequest] or an
/// [Invitation], in the order in which they count. Strangers are the last, so
/// that they hide nothing.
final waitingEntriesProvider = Provider<List<Object>>((ref) {
  final entries = ref.watch(entriesProvider);
  // The open chat says it itself.
  final openId = ref.watch(openChatProvider);
  final strangers = ref.watch(strangersProvider).toSet();
  return [
    ...entries.endings.where((e) => e.chatId != openId),
    ...entries.requests,
    ...ref.watch(requestsProvider).where((i) => !strangers.contains(i)),
    ...strangers,
  ];
});

/// Invitations from people the user has no chat with. The answer to an own
/// request is none of them.
final strangersProvider = Provider<List<Invitation>>((ref) {
  final contacts = ref.watch(contactsProvider);
  return [
    for (final invitation in ref.watch(requestsProvider))
      if (!invitation.wasAskedFor &&
          !contacts.containsKey(invitation.inviter.id))
        invitation,
  ];
});

String entryId(Object entry) => switch (entry) {
  Invitation(:final chatId) ||
  JoinRequest(:final chatId) ||
  ChatEnding(:final chatId) => chatId,
  _ => throw ArgumentError.value(entry),
};

/// When each request was seen first on this device, by the ID of its chat, and
/// the one that has just come by itself. The server gives an invitation no
/// time, and whoever sends it could choose any.
typedef Arrivals = ({Map<String, DateTime> times, String? arriving});

final arrivalsProvider = NotifierProvider<RequestArrivals, Arrivals>(
  RequestArrivals.new,
);

final class RequestArrivals extends Notifier<Arrivals> {
  static const _since = 'request_since:';

  static final _ids = Provider<Set<String>>(
    (ref) => {
      for (final Invitation(:chatId) in ref.watch(requestsProvider)) chatId,
      for (final JoinRequest(:chatId) in ref.watch(
        entriesProvider.select((e) => e.requests),
      ))
        chatId,
    },
  );

  /// Of the user below. Null until something was asked for.
  Map<String, DateTime>? _times;
  String? _user;

  @override
  Arrivals build() {
    final user = ref.watch(userIdProvider);
    final ids = ref.watch(_ids);
    if (user != _user) _times = null;
    _user = user;
    final before = _times;
    final store = ref.read(localStoreProvider);
    // Not right after a start, when the account does not know all of them yet.
    if (before != null &&
        ref.read(accountStateProvider) == AccountState.online) {
      for (final name in store.namesWith(_since)) {
        if (!ids.contains(name.substring(_since.length))) store[name] = null;
      }
    }
    final times = <String, DateTime>{};
    final news = <String>[];
    // One moment for all that come together.
    final now = clockTime();
    for (final id in ids) {
      final since = before?[id] ?? DateTime.tryParse(store['$_since$id'] ?? '');
      if (since == null) {
        news.add(id);
        store['$_since$id'] = now.toUtc().toIso8601String();
      }
      times[id] = since ?? now;
    }
    _times = times;
    return (
      times: times,
      arriving: switch (news) {
        // Nothing turns for what was there when the app was opened.
        _ when before == null => null,
        // Several at once are no show.
        [final id] => id,
        [] => ids.contains(stateOrNull?.arriving) ? state.arriving : null,
        _ => null,
      },
    );
  }

  /// Its ring has turned.
  void settle(String chatId) {
    if (ref.mounted && state.arriving == chatId) {
      state = (times: state.times, arriving: null);
    }
  }
}

/// An invitation that the user has said yes to in the list. [isIn] once the
/// server has too: then its row becomes that of the chat.
@immutable
final class Joining {
  const Joining(this.invitation, this.time, {this.isIn = false});

  final Invitation invitation;
  final DateTime time;
  final bool isIn;
}

/// By the ID of the chat. The row stays that of the request until the ring has
/// closed, whichever of the server's answer and the chat comes first.
final joiningProvider = NotifierProvider<JoiningChats, Map<String, Joining>>(
  JoiningChats.new,
);

final class JoiningChats extends Notifier<Map<String, Joining>> {
  final _timers = <Timer>{};

  @override
  Map<String, Joining> build() {
    ref
      ..watch(userIdProvider)
      ..onDispose(() {
        for (final timer in _timers) {
          timer.cancel();
        }
      });
    return const {};
  }

  Future<void> accept(Invitation invitation) async {
    final id = invitation.chatId;
    if (state.containsKey(id)) return;
    final time = ref.read(arrivalsProvider).times[id] ?? clockTime();
    state = {...state, id: Joining(invitation, time)};
    final answers = ref.read(answersProvider.notifier);
    final isDone = await answers.accept(invitation, opens: false);
    if (!ref.mounted) return;
    if (!isDone) {
      state = {...state}..remove(id);
      // Without its row nobody would see why.
      final problem = answers.of(id).problem;
      if (problem != null &&
          !ref.read(requestsProvider).any((i) => i.chatId == id)) {
        ref
            .read(chatToastProvider.notifier)
            .show(ChatToast(ChatNote.failed, problem: problem));
      }
      return;
    }
    state = {...state, id: Joining(invitation, time, isIn: true)};
    late final Timer timer;
    timer = Timer(AppDurations.joined, () {
      _timers.remove(timer);
      state = {...state}..remove(id);
    });
    _timers.add(timer);
  }
}

/// A row of the list that is no chat.
@immutable
final class WaitingRow {
  const WaitingRow(this.entry, this.time, {this.isIn = false}) : folded = 0;

  /// So many others, behind one press.
  const WaitingRow.folded(this.folded, this.time) : entry = null, isIn = false;

  final Object? entry;
  final DateTime time;

  /// See [Joining.isIn].
  final bool isIn;
  final int folded;

  static const foldedId = 'requests';
  String get id => entry == null ? foldedId : entryId(entry!);
}

/// So many stand in the list by themselves. More would push the chats off the
/// screen, which a stranger could do.
const fewRequests = 3;

/// Of strangers even fewer.
const fewStrangers = 2;

/// What stands between the chats, the newest first. People the user knows and
/// what ended stand by themselves before any stranger does, and all that is too
/// much is one row.
final waitingRowsProvider = Provider<List<WaitingRow>>((ref) {
  final times = ref.watch(arrivalsProvider).times;
  final joining = ref.watch(joiningProvider);
  final strangers = ref.watch(strangersProvider).toSet();
  DateTime timeOf(Object entry) => switch (entry) {
    ChatEnding(:final time) => time,
    _ => times[entryId(entry)] ?? clockTime(),
  };
  final known = <Object>[], unknown = <Object>[];
  for (final entry in ref.watch(waitingEntriesProvider)) {
    if (joining.containsKey(entryId(entry))) continue;
    (strangers.contains(entry) ? unknown : known).add(entry);
  }
  final shown = known.take(fewRequests).toList();
  final folded = known.skip(fewRequests).toList();
  final hasRoom =
      unknown.length <= fewStrangers &&
      shown.length + unknown.length <= fewRequests;
  (hasRoom ? shown : folded).addAll(unknown);
  // One row for one is no gain.
  if (folded.length == 1) shown.add(folded.removeLast());
  final rows = [
    for (final entry in shown) WaitingRow(entry, timeOf(entry)),
    for (final Joining(:invitation, :time, :isIn) in joining.values)
      WaitingRow(invitation, time, isIn: isIn),
    if (folded.isNotEmpty)
      WaitingRow.folded(
        folded.length,
        folded.map(timeOf).reduce((a, b) => a.isAfter(b) ? a : b),
      ),
  ];
  // The order does not depend on what the server names first.
  return rows..sort((a, b) {
    final byTime = b.time.compareTo(a.time);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
});

/// [chats] and [waiting] in one order, by when something happened last. A chat
/// of which nothing is known stays behind the one before it.
List<Object> mixRows(List<Chat> chats, List<WaitingRow> waiting) {
  final rows = <Object>[];
  var next = 0;
  for (final chat in chats) {
    if (chat.lastMessage?.time case final time?) {
      while (next < waiting.length && !waiting[next].time.isBefore(time)) {
        rows.add(waiting[next++]);
      }
    }
    rows.add(chat);
  }
  return rows..addAll(waiting.skip(next));
}
