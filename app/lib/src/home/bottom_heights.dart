// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How high what floats at the bottom of conversations was. It is measured only
/// once it was drawn, so the first frame needs a guess, and with a wrong one all
/// messages would move in the next.
final bottomHeightsProvider = Provider((ref) => BottomHeights());

final class BottomHeights {
  static const _most = 200;

  /// By the ID of the conversation, the last one at the end.
  final _heights = <String, double>{};

  /// What [id] will most likely have: what it had, or what the last one of its
  /// kind had, which [others] tells by their ID.
  double of(
    String id, {
    required double usual,
    required bool Function(String id) others,
  }) =>
      _heights[id] ??
      [
        for (final MapEntry(key: other, value: height) in _heights.entries)
          if (others(other)) height,
      ].lastOrNull ??
      usual;

  void note(String id, double height) {
    _heights
      ..remove(id)
      ..[id] = height;
    if (_heights.length > _most) _heights.remove(_heights.keys.first);
  }
}
