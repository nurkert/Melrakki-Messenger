// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';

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

  /// A server that keeps messages only for some minutes means it for calls.
  static ScheduleLimits? _usable(ScheduleLimits? limits) =>
      limits == null || limits.longest < const Duration(hours: 1)
      ? null
      : limits;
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
