// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'timeline_controller.dart';
import 'timeline_rows.dart';

/// What somebody has written in one of the ways in which they are reached.
typedef WayView = ({Chat chat, TimelineView view});

/// A row among those of other ways to the same person.
final class WayRow {
  const WayRow(this.row, {this.way, this.startsWay = false});

  final MessageRow row;

  /// Null for the chat that is open, which is the one that is written to.
  final WayView? way;

  /// Another way goes on here than in the row above.
  final bool startsWay;
}

/// The rows of one conversation with somebody over several ways, newest first.
///
/// What belongs to the open chat is always there. Of the others only what lies
/// in the time that the open one has loaded: what is further up would stand
/// beside a gap that nobody sees. In each way the order stays as it is there,
/// whatever the clocks of the services say.
List<WayRow> mergeWays(
  List<MessageRow> own,
  Iterable<WayView> others, {
  required bool hasOlder,
}) {
  final end = hasOlder ? own.lastOrNull?.message.time : null;
  final ways = <(WayView?, List<MessageRow>)>[
    (null, own),
    for (final way in others)
      (
        way,
        [
          for (final row in way.view.rows.rows)
            if (end == null || !row.message.time.isBefore(end)) row,
        ],
      ),
  ];
  final at = List.filled(ways.length, 0);
  final found = <(WayView?, MessageRow)>[];
  while (true) {
    int? newest;
    for (final (i, (_, rows)) in ways.indexed) {
      if (at[i] == rows.length) continue;
      if (newest == null ||
          rows[at[i]].newest.time.isAfter(
            ways[newest].$2[at[newest]].newest.time,
          )) {
        newest = i;
      }
    }
    if (newest == null) break;
    found.add((ways[newest].$1, ways[newest].$2[at[newest]++]));
  }
  return [
    for (final (i, (way, row)) in found.indexed)
      _between(
        way,
        row,
        newer: i == 0 ? null : found[i - 1],
        older: found.elementAtOrNull(i + 1),
      ),
  ];
}

WayRow _between(
  WayView? way,
  MessageRow row, {
  required (WayView?, MessageRow)? newer,
  required (WayView?, MessageRow)? older,
}) {
  bool isSame((WayView?, MessageRow) other) =>
      identical(other.$1?.view, way?.view) && other.$1?.chat.id == way?.chat.id;
  final startsWay = older == null || !isSame(older);
  final endsWay = newer != null && !isSame(newer);
  return WayRow(
    row.among(
      startsDay: older == null || !isSameDay(older.$2.message, row.message),
      startsBlock: startsWay,
      endsBlock: endsWay,
    ),
    way: way,
    startsWay: startsWay,
  );
}

/// Whether more of [other] has to be loaded, so that nothing is missing beside
/// what [own] shows.
bool isBehind(TimelineView own, TimelineView other) {
  if (!other.isOpen ||
      !other.hasOlder ||
      other.isLoadingOlder ||
      other.loadFailure != null) {
    return false;
  }
  final end = own.messages.lastOrNull?.time;
  final last = other.messages.lastOrNull?.time;
  return last == null || end != null && last.isAfter(end);
}
