// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'timeline_controller.dart';
import 'timeline_rows.dart';

/// What somebody has written in one of the ways in which they are reached.
typedef WayView = ({Chat chat, TimelineView view});

/// A row among those of other ways to the same person.
final class WayRow {
  const WayRow(
    this.row, {
    this.way,
    this.startsWay = false,
    this.lacksOlder = false,
  });

  final MessageRow row;

  /// Null for the chat that is open, which is the one that is written to.
  final WayView? way;

  /// Another way goes on here than in the row above.
  final bool startsWay;

  /// Further up stand messages of other ways, and those of this one that belong
  /// between them are not loaded. It has to be said here.
  final bool lacksOlder;
}

/// The rows of one conversation with somebody over several ways, newest first.
///
/// All that is loaded of each way is there, whichever is open, so nothing moves
/// when another one is chosen. Where one is loaded less far than the others,
/// [WayRow.lacksOlder] says so. In each way the order stays as it is there,
/// whatever the clocks of the services say.
List<WayRow> mergeWays(
  List<MessageRow> own,
  Iterable<WayView> others, {
  required bool hasOlder,
}) {
  final ways = <(WayView?, List<MessageRow>, bool)>[
    (null, own, hasOlder),
    for (final way in others) (way, way.view.rows.rows, way.view.hasOlder),
  ];
  final at = List.filled(ways.length, 0);
  final found = <(WayView?, MessageRow, bool)>[];
  while (true) {
    int? newest;
    for (final (i, (_, rows, _)) in ways.indexed) {
      if (at[i] == rows.length) continue;
      if (newest == null ||
          _isNewer(
            rows[at[i]].newest,
            ways[newest].$2[at[newest]].newest,
          )) {
        newest = i;
      }
    }
    if (newest == null) break;
    final (way, rows, hasOlder) = ways[newest];
    final row = rows[at[newest]++];
    found.add((way, row, hasOlder && at[newest] == rows.length));
  }
  return [
    for (final (i, (way, row, isLast)) in found.indexed)
      _between(
        way,
        row,
        newer: i == 0 ? null : found[i - 1],
        older: found.elementAtOrNull(i + 1),
        lacksOlder: isLast && i < found.length - 1,
      ),
  ];
}

/// Of two that were written in the same moment the name decides, so that the
/// order does not change with the way that is open.
bool _isNewer(Message one, Message other) =>
    switch (one.time.compareTo(other.time)) {
      0 => one.key.compareTo(other.key) > 0,
      final by => by > 0,
    };

WayRow _between(
  WayView? way,
  MessageRow row, {
  required (WayView?, MessageRow, bool)? newer,
  required (WayView?, MessageRow, bool)? older,
  required bool lacksOlder,
}) {
  bool isSame((WayView?, MessageRow, bool) other) =>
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
    lacksOlder: lacksOlder,
  );
}
