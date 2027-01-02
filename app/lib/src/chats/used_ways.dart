// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mail/mail_providers.dart' show mailDraftName;
import '../shared/clock.dart';
import 'session_providers.dart';

/// In which order somebody is reached in several ways, the one that was used
/// most lately first: the IDs of their contacts, by the ID of the person.
///
/// Worked out at most once a day, or when a way comes or goes, from what this
/// device has. In between nothing moves.
final usedWaysProvider = NotifierProvider<UsedWays, Map<String, List<String>>>(
  UsedWays.new,
);

final class UsedWays extends Notifier<Map<String, List<String>>> {
  static const _name = 'used_ways';

  /// With the day on which each was worked out.
  Map<String, (int, List<String>)> _known = const {};

  /// What could not be worked out is not tried again on the same day.
  final _tried = <String, (int, Set<String>)>{};
  bool _isLooking = false;

  @override
  Map<String, List<String>> build() {
    ref
      ..watch(userIdProvider)
      ..listen(joinedPeopleProvider, (_, _) => _look())
      ..listen(chatsProvider, (_, _) => _look());
    _known = _read(ref.watch(localStoreProvider)[_name]);
    _tried.clear();
    scheduleMicrotask(_look);
    return _shown;
  }

  Map<String, List<String>> get _shown => {
    for (final MapEntry(:key, :value) in _known.entries) key: value.$2,
  };

  static Map<String, (int, List<String>)> _read(String? text) {
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(text ?? '{}') as Map<String, Object?>).entries)
          if (value case [final int day, ...final List<Object?> contacts])
            key: (day, [...contacts.whereType<String>()]),
      };
    } on Object {
      return const {};
    }
  }

  static int _today() {
    final DateTime(:year, :month, :day) = clockTime();
    return DateTime.utc(year, month, day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
  }

  /// The chats of each way to [person], by contact, as the list has them.
  Map<String, List<Chat>> _waysOf(JoinedPerson person, List<Chat> chats) {
    final ways = <String, List<Chat>>{};
    for (final chat in chats) {
      final contact = chat.personId;
      if (contact != null &&
          chat.looksDirect &&
          person.contacts.contains(contact)) {
        (ways[contact] ??= []).add(chat);
      }
    }
    return ways;
  }

  Future<void> _look() async {
    if (_isLooking || !ref.mounted) return;
    final people = ref.read(joinedPeopleProvider).all;
    if (people.isEmpty && _known.isEmpty) return;
    final chats = ref.read(chatsProvider);
    final today = _today();
    final due = <JoinedPerson, Map<String, List<Chat>>>{};
    for (final person in people) {
      final ways = _waysOf(person, chats);
      if (ways.length < 2) continue;
      bool isDone((int, Iterable<String>)? last) =>
          last != null &&
          last.$1 == today &&
          last.$2.length == ways.length &&
          last.$2.every(ways.containsKey);
      if (isDone(_known[person.id]) || isDone(_tried[person.id])) continue;
      due[person] = ways;
      _tried[person.id] = (today, {...ways.keys});
    }
    final ids = {for (final person in people) person.id};
    final isLess = _known.keys.any((id) => !ids.contains(id));
    if (due.isEmpty && !isLess) return;
    _isLooking = true;
    try {
      final next = {
        for (final MapEntry(:key, :value) in _known.entries)
          if (ids.contains(key)) key: value,
      };
      if (due.isNotEmpty) {
        final use = await ref.read(accountProvider).useOf([
          for (final ways in due.values)
            for (final chats in ways.values)
              for (final chat in chats) chat.id,
        ], since: clockTime().subtract(usedLately));
        if (!ref.mounted) return;
        for (final MapEntry(key: person, value: ways) in due.entries) {
          final before = [
            for (final contact in _known[person.id]?.$2 ?? const <String>[])
              if (ways.containsKey(contact)) contact,
          ];
          next[person.id] = (
            today,
            orderByUse(
              // A new one begins behind the others, by what was written last.
              [
                ...before,
                for (final contact in ways.keys)
                  if (!before.contains(contact)) contact,
              ],
              {
                for (final MapEntry(key: contact, value: chats) in ways.entries)
                  contact: chats.fold(0, (sum, c) => sum + (use[c.id] ?? 0)),
              },
            ),
          );
        }
      }
      _known = next;
      ref.read(localStoreProvider)[_name] = next.isEmpty
          ? null
          : jsonEncode({
              for (final MapEntry(:key, :value) in next.entries)
                key: [value.$1, ...value.$2],
            });
      state = _shown;
    } on AccountException {
      // The order of before stays.
    } finally {
      _isLooking = false;
    }
    // Somebody may have been joined meanwhile.
    if (ref.mounted) unawaited(_look());
  }

  /// [ways] to one person, the one that is used most first.
  List<Chat> sorted(Iterable<Chat> ways) {
    final all = [...ways];
    final person = ref.read(joinedPeopleProvider).of(all.firstOrNull?.personId);
    final order = state[person?.id];
    if (order == null) return all;
    int placeOf(Chat chat) {
      final at = order.indexOf(chat.personId ?? '');
      return at < 0 ? order.length : at;
    }

    final places = {for (final (i, chat) in all.indexed) chat: i};
    return all..sort((a, b) {
      final byUse = placeOf(a) - placeOf(b);
      return byUse != 0 ? byUse : places[a]! - places[b]!;
    });
  }

  /// The chat to write to when somebody opens [line]: where something was begun,
  /// else where the newest message waits to be read, else the way that is used
  /// most. A conversation that is open stays as it is. An unread mail alone
  /// chooses nothing: nobody writes a mail without having asked for it.
  String toOpen(Chat line) {
    if (line.joined.isEmpty) return line.id;
    final open = ref.read(openChatProvider);
    if (line.holds(open)) return ref.read(mailWayProvider) ?? open!;
    final drafts = ref.read(draftsProvider);
    final ways = sorted(line.joined);
    final begun = ways.where((way) => drafts.hasNew(way.id)).firstOrNull;
    if (begun != null) return begun.id;
    final store = ref.read(localStoreProvider);
    for (final talk in line.mails) {
      if ((store[mailDraftName(talk.id)] ?? '').trim().isNotEmpty) {
        return talk.id;
      }
    }
    final newest = line.joined.firstWhere(
      (way) => way.id == line.id,
      orElse: () => line.joined.first,
    );
    return newest.unread > 0 ? newest.id : ways.first.id;
  }
}
