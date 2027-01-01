// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// A lane that never ends or rests, as a service or an address has one, between
/// two of the shown rows. Row 0 is the newest.
final class LaneRun {
  const LaneRun(
    this.lane,
    this.column, {
    this.isShared = false,
    this.start,
    this.fork,
    this.end,
  });

  final LaneId lane;
  final int column;

  /// Whether [column] is the one of all lanes that found no other place.
  final bool isShared;

  /// Its oldest row. Null while there can be older ones: the line runs up to the
  /// oldest row of all, so these change none that is there.
  final int? start;

  /// Where it branches off the main lane, further up than [start].
  final int? fork;

  /// Null for one that leads on to its tab.
  final int? end;

  RowLane? _at(
    int row,
    int oldest, {
    required bool isNode,
    required bool goesOn,
  }) {
    final from = fork ?? start;
    if (from != null && row > from || end != null && row < end!) return null;
    final above = from == null ? row < oldest || goesOn : row < from;
    return RowLane(
      lane: lane,
      column: column,
      above: above,
      below: end == null || row > end!,
      isNode: isNode,
      isStart: !above && fork == null,
      forkFrom: row == fork ? 0 : null,
    );
  }
}

/// What the row [row] of [count] draws of [runs], which come by column. Its own
/// lane is [own]. With [hasOlder] the lines without a start go on above the
/// oldest row.
RowGraph graphOfRuns(
  List<LaneRun> runs,
  int row, {
  required int count,
  required LaneId own,
  required bool hasOlder,
}) {
  final lanes = <RowLane>[];
  final shared = <RowLane>[];
  for (final run in runs) {
    final lane = run._at(
      row,
      count - 1,
      isNode: run.lane == own,
      goesOn: hasOlder,
    );
    if (lane != null) (run.isShared ? shared : lanes).add(lane);
  }
  return RowGraph([
    ...lanes,
    if (shared.isNotEmpty)
      RowLane(
        lane: null,
        column: shared.first.column,
        above: shared.any((lane) => lane.above),
        below: shared.any((lane) => lane.below),
        isNode: shared.any((lane) => lane.isNode),
        isStart: shared.any((lane) => lane.isStart),
        forkFrom: shared.map((lane) => lane.forkFrom).nonNulls.firstOrNull,
      ),
  ], own: own);
}
