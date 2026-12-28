// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

/// Whether chats from other services look like chats with the people there. What
/// the user of this account has chosen on this device, for all bridges.
final hidesBotsProvider = NotifierProvider<HidesBots, bool>(HidesBots.new);

final class HidesBots extends Notifier<bool> {
  static const _name = 'bridge_bots';
  static const _shown = 'shown';

  @override
  bool build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name] != _shown;
  }

  void set({required bool hides}) {
    state = hides;
    // Only what differs from the start is kept.
    ref.read(localStoreProvider)[_name] = hides ? null : _shown;
  }
}
