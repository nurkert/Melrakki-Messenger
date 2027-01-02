// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

/// Whether the lines of the services stand beside the conversation with somebody
/// who is reached in several ways, in all of these conversations and on this
/// device. Off until somebody wants them: then it looks like one chat, and a
/// light at the edge of each message says through what it came.
final laneGraphProvider = NotifierProvider<LaneGraph, bool>(LaneGraph.new);

final class LaneGraph extends Notifier<bool> {
  static const _name = 'lane_graph';
  static const _on = 'on';

  @override
  bool build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name] == _on;
  }

  void set({required bool isOn}) {
    state = isOn;
    ref.read(localStoreProvider)[_name] = isOn ? _on : null;
  }
}
