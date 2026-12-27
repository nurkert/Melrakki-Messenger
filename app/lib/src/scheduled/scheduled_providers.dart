// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import 'schedule_times.dart';

/// What goes out later in all chats, the next one first.
final scheduledProvider = NotifierProvider<_Scheduled, List<ScheduledMessage>>(
  _Scheduled.new,
);

final class _Scheduled extends Notifier<List<ScheduledMessage>> {
  @override
  List<ScheduledMessage> build() {
    final scheduled = ref.watch(accountProvider).scheduled;
    final updates = scheduled.updates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return scheduled.all;
  }
}

/// The clock of the server, as far as it is known: it decides when a message
/// goes out. Every word about that time goes by it, or a device whose clock is
/// wrong would say "today" in one place and "tomorrow" in another.
final serverClockProvider = Provider<DateTime Function()>((ref) {
  final scheduled = ref.watch(accountProvider).scheduled;
  final clock = ref.watch(clockProvider);
  return () => clock().add(scheduled.clockError ?? Duration.zero);
});

/// Those that are being taken back while the server does not answer, by their
/// ID. Most often that takes a moment and is worth no word.
final scheduledUnsureProvider = NotifierProvider<_Unsure, Set<String>>(
  _Unsure.new,
);

final class _Unsure extends Notifier<Set<String>> {
  final _timers = <String, Timer>{};

  @override
  Set<String> build() {
    ref.watch(userIdProvider);
    ref.onDispose(() {
      for (final timer in _timers.values) {
        timer.cancel();
      }
      _timers.clear();
    });
    ref.listen(scheduledProvider, (_, all) => _look(_idsIn(all)));
    // They are from before the app was locked.
    return _idsIn(ref.read(scheduledProvider));
  }

  static Set<String> _idsIn(List<ScheduledMessage> all) => {
    for (final message in all)
      if (message.state == ScheduleState.cancelling) message.id,
  };

  void _look(Set<String> ids) {
    _timers.removeWhere((id, timer) {
      if (ids.contains(id)) return false;
      timer.cancel();
      return true;
    });
    if (state.any((id) => !ids.contains(id))) state = state.intersection(ids);
    for (final id in ids.difference(state)) {
      _timers[id] ??= Timer(AppDurations.linger, () {
        _timers.remove(id);
        state = {...state, id};
      });
    }
  }
}

/// What the server allows. Null while nothing can be scheduled, and then no
/// screen offers it.
final scheduleLimitsProvider = NotifierProvider<_Limits, ScheduleLimits?>(
  _Limits.new,
);

final class _Limits extends Notifier<ScheduleLimits?> {
  @override
  ScheduleLimits? build() {
    final scheduled = ref.watch(accountProvider).scheduled;
    final updates = scheduled.updates.listen(
      (_) => state = _usable(scheduled.limits),
    );
    ref.onDispose(updates.cancel);
    return _usable(scheduled.limits);
  }

  static ScheduleLimits? _usable(ScheduleLimits? limits) =>
      limits == null || limits.longest < leastSupport ? null : limits;
}

/// Whether there is a list to look at. What waits is shown also if the server
/// takes nothing more.
final hasScheduledProvider = Provider<bool>(
  (ref) =>
      ref.watch(scheduleLimitsProvider) != null ||
      ref.watch(scheduledProvider).isNotEmpty,
);

/// New words for scheduled messages that were typed and not saved, by the ID of
/// the message, as long as the app is unlocked.
final scheduledEditsProvider = Provider<Map<String, String>>((ref) {
  ref.watch(userIdProvider);
  return {};
});

/// Those that wait for a decision of the user.
final scheduledTroubleProvider = Provider<List<ScheduledMessage>>(
  (ref) => [
    for (final message in ref.watch(scheduledProvider))
      if (message.state.needsUser) message,
  ],
);

/// Those that wait unencrypted although their chat is encrypted by now.
final scheduledPlainProvider = Provider<List<ScheduledMessage>>(
  (ref) => [
    for (final message in ref.watch(scheduledProvider))
      if (message.isStillPlain && !message.state.needsUser) message,
  ],
);

/// Whether the note about scheduled messages stands above the chats. There is
/// one note at a time: a changed identity comes before it, all else after it.
final hasScheduledNoteProvider = Provider<bool>(
  (ref) =>
      (ref.watch(scheduledTroubleProvider).isNotEmpty ||
          ref.watch(scheduledPlainProvider).isNotEmpty) &&
      ref.watch(identityStatusProvider).state != IdentityState.changed,
);
