// SPDX-License-Identifier: AGPL-3.0-or-later

/// How much somebody used each of several ways lately, and in which order they
/// stand for that.
///
/// The order is there to be known by heart, so it does not follow every
/// message: another one comes before only if it is clearly ahead.
List<String> orderByUse(List<String> before, Map<String, num> use) {
  final order = [...before];
  for (var isMoved = true; isMoved;) {
    isMoved = false;
    for (var i = 1; i < order.length; i++) {
      final (ahead, behind) = (use[order[i - 1]] ?? 0, use[order[i]] ?? 0);
      if (behind * 3 <= ahead * 4) continue;
      final next = order[i];
      order[i] = order[i - 1];
      order[i - 1] = next;
      isMoved = true;
    }
  }
  return order;
}

/// So far back the messages count.
const usedLately = Duration(days: 60);

/// Messages of the user say more about how they write with somebody.
const ownCountsAs = 2;
