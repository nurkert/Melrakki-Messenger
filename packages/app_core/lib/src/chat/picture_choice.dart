// SPDX-License-Identifier: AGPL-3.0-or-later

/// Where a picture of a person comes from, the one that counts most first.
enum PictureSource {
  /// The user has chosen it for this person. Nothing offers that yet.
  chosen,

  /// The address book of the device, if the user has allowed it. Nothing reads
  /// it yet.
  addressBook,

  /// A service over which the user writes with this person.
  service,

  /// Any other, such as the picture of the room that a chat is in.
  other,
}

/// One picture that could stand for a person.
final class PictureCandidate {
  const PictureCandidate(
    this.source,
    this.pictureId, {
    this.service,
    this.uses = 0,
    this.since,
  }) : assert(source != PictureSource.service || service != null);

  final PictureSource source;

  /// Null for a service at which the person has none: it can still be the one
  /// that is used most.
  final String? pictureId;

  /// Which one it is, with [PictureSource.service]. It stays the same when the
  /// picture changes.
  final String? service;

  /// How many messages went both ways over [service] within [useSpan], counted
  /// on this device.
  final int uses;

  /// When it was set, if that is known.
  final DateTime? since;

  static const useSpan = Duration(days: 90);
}

/// Chooses the picture of a person among all that there are:
///
/// 1. the one that the user has chosen,
/// 2. the one of the address book,
/// 3. the one of the service that is used most,
/// 4. any other, the newest first,
/// 5. none: the initials stand there.
///
/// Whoever writes over two services about equally would see the picture change
/// back and forth. So [leader], the service of the last choice, stays until
/// another one has a third more. The result names the next one to remember.
({String? pictureId, String? leader}) choosePicture(
  List<PictureCandidate> candidates, {
  String? leader,
}) {
  final leading = _leading(candidates, leader);
  PictureCandidate? best;
  var bestRank = 0;
  for (final candidate in candidates) {
    if (candidate.pictureId == null) continue;
    final rank = switch (candidate.source) {
      PictureSource.chosen => 0,
      PictureSource.addressBook => 1,
      PictureSource.service when candidate.service == leading => 2,
      _ => 3,
    };
    if (best == null ||
        rank < bestRank ||
        rank == bestRank && _isNewer(candidate, best)) {
      best = candidate;
      bestRank = rank;
    }
  }
  return (pictureId: best?.pictureId, leader: leading);
}

/// Null as long as no service was used.
String? _leading(List<PictureCandidate> candidates, String? leader) {
  final uses = <String, int>{};
  for (final PictureCandidate(:source, :service, uses: count) in candidates) {
    if (source != PictureSource.service) continue;
    uses[service!] = (uses[service] ?? 0) + count;
  }
  String? most;
  // By name, so that all orders of the list give the same.
  for (final service in uses.keys.toList()..sort()) {
    if (uses[service]! > (uses[most] ?? 0)) most = service;
  }
  final now = uses[leader];
  // A service that is not used any more, or gone, leads nothing.
  if (now == null || now == 0 || most == null) return most;
  return uses[most]! * 3 >= now * 4 ? most : leader;
}

/// One whose time nobody knows comes last. Otherwise the order must not depend
/// on that of the list.
bool _isNewer(PictureCandidate a, PictureCandidate b) {
  final (first, second) = (a.since, b.since);
  if (first != second) {
    return second == null || first != null && first.isAfter(second);
  }
  return a.pictureId!.compareTo(b.pictureId!) < 0;
}
