// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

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

/// Those that wait for a decision of the user.
final scheduledTroubleProvider = Provider<List<ScheduledMessage>>(
  (ref) => [
    for (final message in ref.watch(scheduledProvider))
      if (message.state.needsUser) message,
  ],
);
