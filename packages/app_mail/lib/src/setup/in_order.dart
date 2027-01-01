// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

/// The first of [ranked] that has something. All of them run side by side. Once
/// one has something, those before it get [patience] to come first after all.
/// Null when all have ended without anything. An error counts as nothing.
Future<T?> firstInOrder<T extends Object>(
  List<Future<T?>> ranked, {
  required Duration patience,
}) {
  final result = Completer<T?>();
  final found = List<T?>.filled(ranked.length, null);
  final isOver = List.filled(ranked.length, false);
  Timer? clock;
  void end(T? value) {
    clock?.cancel();
    if (!result.isCompleted) result.complete(value);
  }

  void look() {
    if (result.isCompleted) return;
    final best = found.indexWhere((one) => one != null);
    if (best < 0) {
      if (!isOver.contains(false)) end(null);
    } else if (!isOver.take(best).contains(false)) {
      end(found[best]);
    } else {
      clock ??= Timer(patience, () => end(found.nonNulls.first));
    }
  }

  for (final (i, one) in ranked.indexed) {
    unawaited(
      one.then<T?>((value) => value, onError: (Object _) => null).then((value) {
        found[i] = value;
        isOver[i] = true;
        look();
      }),
    );
  }
  look();
  return result.future;
}
