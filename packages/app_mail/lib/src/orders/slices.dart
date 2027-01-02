// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

/// Cuts long work on the isolate of the screen into short pieces. Whoever goes
/// through many things calls [rest] after each: it lets the screen have its turn
/// once a piece has taken long enough.
final class Slices {
  /// A screen with 120 pictures a second has 8 ms for each, and this is not all
  /// that has to be done in them.
  static const longest = Duration(milliseconds: 2);

  final _watch = Stopwatch()..start();

  /// After something that was waited for, which was a pause by itself.
  void begin() => _watch.reset();

  FutureOr<void> rest() {
    if (_watch.elapsed < longest) return null;
    // Of no length, but behind everything that waits already.
    return Future<void>.delayed(Duration.zero).then((_) => begin());
  }
}
