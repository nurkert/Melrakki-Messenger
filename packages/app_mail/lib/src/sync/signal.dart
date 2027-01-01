// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

/// Wakes the one who waits for it. Given while nobody waits, it is kept for the
/// next time.
final class Signal {
  var _isGiven = false;
  Completer<void>? _waiting;

  void give() {
    final waiting = _waiting;
    _waiting = null;
    waiting == null ? _isGiven = true : waiting.complete();
  }

  /// Lets the one who waits go on. Without one it does nothing.
  void release() {
    _waiting?.complete();
    _waiting = null;
  }

  /// Completes with the next [give], or after [longest]. One waits at a time.
  Future<void> wait([Duration? longest]) async {
    if (_isGiven) {
      _isGiven = false;
      return;
    }
    final waiting = _waiting = Completer<void>();
    final timer = longest == null ? null : Timer(longest, release);
    await waiting.future;
    timer?.cancel();
  }
}
