// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import '../commands/shortcuts.dart';

/// Carries the shortcuts between the vault, where they belong to the person,
/// and what the devices of the account share, while there is such an account.
/// It looks at both each time, so it does not matter where the program ended.
final class SharedShortcuts {
  SharedShortcuts(this._account, this._shortcuts) {
    _states = _account.states.listen((_) => _follow());
    _chosen = _shortcuts.chosen.listen((_) => _meet());
    _follow();
  }

  final ChatAccount _account;
  final AppShortcuts _shortcuts;
  late final StreamSubscription<void> _states;
  late final StreamSubscription<void> _chosen;
  StreamSubscription<void>? _changes;
  StreamSubscription<void>? _statuses;
  StateSharing? _sharing;

  /// It begins and ends with the session.
  void _follow() {
    final sharing = _account.sharing;
    if (identical(sharing, _sharing)) return;
    _forget();
    _sharing = sharing;
    if (sharing == null) return;
    _changes = sharing.changes
        .where((change) => change.kind == SharedKind.shortcuts)
        .listen((_) => _meet());
    _statuses = sharing.statuses.listen((_) => _meet());
    _meet();
  }

  void _meet() {
    final sharing = _sharing;
    if (sharing == null || !_shortcuts.isOpen) return;
    final shared = sharing.recordsOf(SharedKind.shortcuts);
    final (:news, :toTell) = _shortcuts.choices.meet(shared);
    _shortcuts.receive(
      news,
      isForeign: news.any((choice) => _isForeign(choice, sharing.device)),
    );
    if (!_hasRead(sharing.status)) return;
    for (final choice in toTell) {
      // It stays in the vault, and is told the next time if this fails.
      sharing
          .setValue(
            SharedKind.shortcuts,
            _shortcuts.choices.keyOf(choice.action),
            choice.value,
            at: DateTime.fromMillisecondsSinceEpoch(choice.stamp.time),
          )
          .ignore();
    }
  }

  /// Also what was made on this [device] and is gone meanwhile: that has the
  /// time of what was made.
  bool _isForeign(KeyChoice choice, String device) {
    final mine = _shortcuts.choices[choice.action];
    return choice.stamp.device != device ||
        mine?.stamp.time == choice.stamp.time &&
            mine?.isFirst != choice.isFirst;
  }

  /// Whether it is known what the server has, see [KeyChoices.meet].
  static bool _hasRead(SharingStatus status) =>
      status.state == SharingState.active &&
      status.lastDone != null &&
      !status.newer.contains(SharedKind.shortcuts) &&
      !status.unreadable.contains(SharedKind.shortcuts);

  void _forget() {
    unawaited(_changes?.cancel());
    unawaited(_statuses?.cancel());
    _changes = _statuses = null;
  }

  void close() {
    _forget();
    _sharing = null;
    unawaited(_states.cancel());
    unawaited(_chosen.cancel());
  }
}
