// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';

/// Where one row of the conversation stands, and what it says about the lanes.
@immutable
final class LaneRowShape {
  const LaneRowShape({
    required this.top,
    required this.bottom,
    required this.node,
    required this.graph,
    this.hasNode = true,
    this.edge,
    this.silence,
    this.id,
  });

  /// Names the row.
  final String? id;

  final double top, bottom;

  /// The height at which its message is tied to its lane.
  final double node;
  final RowGraph? graph;

  /// Only the first message of a block has a node. Where a lane begins, ends or
  /// branches off there is always one.
  final bool hasNode;

  /// The side of the message that looks at the lanes.
  final double? edge;

  /// Where the row says that nobody wrote for hours.
  final (double from, double to)? silence;
}

/// A straight piece of a lane.
@immutable
final class LaneLine {
  const LaneLine(
    this.place,
    this.lane,
    this.from,
    this.to, {
    this.isDashed = false,
  });

  /// The place on the screen, counted from the first lane.
  final int place;
  final RowLane lane;
  final double from, to;
  final bool isDashed;
}

/// A lane that leaves another one or goes back into it, just below [node].
@immutable
final class LaneBend {
  const LaneBend(
    this.from,
    this.to,
    this.lane,
    this.node, {
    this.isEnd = false,
  });

  final int from, to;
  final RowLane lane;
  final double node;

  /// The lane goes back here, and nothing of it follows.
  final bool isEnd;
}

@immutable
final class LaneNode {
  const LaneNode(
    this.place,
    this.lane,
    this.at, {
    this.edge,
    this.isStart = false,
    this.row,
  });

  final int place;
  final RowLane lane;
  final double at;

  /// The side of its message, if a line leads there.
  final double? edge;

  /// The lane begins here with its symbol.
  final bool isStart;

  /// The row of its message.
  final LaneRowShape? row;
}

/// Everything there is to draw between the first and the last of some rows.
///
/// A lane is one line across all rows it passes, so there is nothing between
/// two rows that could show the ground.
final class LanePlan {
  LanePlan._(this.lines, this.bends, this.nodes, this.loose);

  /// [rows] stand below each other, the oldest first. [columns] has the column
  /// for each place. What goes on beyond the rows is drawn to [top] and
  /// [bottom]. A bend is over [reach] below its node.
  factory LanePlan(
    List<LaneRowShape> rows, {
    required List<int> columns,
    required double top,
    required double bottom,
    required double reach,
  }) {
    final lines = <LaneLine>[];
    final bends = <LaneBend>[];
    final nodes = <LaneNode>[];
    final loose = <LaneNode>[];
    // Of each place where its line begins that has not ended yet.
    final open = List<(double, RowLane)?>.filled(columns.length, null);
    void close(int place, double at, {bool isDashed = false}) {
      final now = open[place];
      open[place] = null;
      if (now == null || at <= now.$1) return;
      lines.add(LaneLine(place, now.$2, now.$1, at, isDashed: isDashed));
    }

    for (final (i, row) in rows.indexed) {
      final graph = row.graph;
      final own = graph == null ? -1 : _placeOf(graph, columns);
      var isMarked = row.hasNode;
      for (var place = 0; place < columns.length; place++) {
        final lane = _laneIn(graph, columns[place]);
        if (lane == null) {
          close(place, row.top);
          continue;
        }
        if (!lane.above) {
          close(place, row.top);
        } else {
          open[place] ??= (i == 0 && top < row.top ? top : row.top, lane);
          if (row.silence case (final from, final to)?) {
            // A bend can reach into it.
            final begun = open[place]!.$1;
            close(place, from);
            open[place] = (math.max(from, begun), lane);
            close(place, to, isDashed: true);
            open[place] = (math.max(to, begun), lane);
          }
        }
        final from = lane.forkFrom == null
            ? -1
            : columns.indexOf(lane.forkFrom!);
        if (from == place) {
          // Out of a lane that shares the column: it goes straight on.
          isMarked = true;
          open[place] ??= (row.node, lane);
        } else if (from >= 0) {
          isMarked = true;
          bends.add(LaneBend(from, place, lane, row.node));
          // In the shared column another lane can run here already.
          if (lane.below) open[place] ??= (row.node + reach, lane);
        } else if (lane.isStart || lane.forkFrom != null) {
          isMarked = true;
          // Also beside the message of another lane, as when a draft opens it
          // again: it would begin in the air.
          if (!lane.above && !lane.isNode) {
            nodes.add(LaneNode(place, lane, row.node, isStart: true));
          }
          open[place] ??= (row.node, lane);
        }
        final into = lane.mergeInto == null
            ? -1
            : columns.indexOf(lane.mergeInto!);
        if (lane.isEnd) {
          isMarked = isMarked || place == own;
          if (into >= 0) {
            bends.add(LaneBend(place, into, lane, row.node, isEnd: true));
          }
        }
        if (lane.below) {
          // The newest names are the right ones: a first message that was sent
          // just now gave its lane another one.
          open[place] = (open[place]?.$1 ?? row.node, lane);
        } else {
          close(place, row.node);
          if (!lane.isEnd) loose.add(LaneNode(place, lane, row.node));
        }
      }
      if (own < 0 || !isMarked) continue;
      final lane = _laneIn(graph, columns[own])!;
      nodes.add(
        LaneNode(
          own,
          lane,
          row.node,
          edge: row.hasNode ? row.edge : null,
          isStart: lane.isStart && lane.isNode,
          row: row,
        ),
      );
    }
    for (var place = 0; place < columns.length; place++) {
      close(place, bottom);
    }
    return LanePlan._(lines, bends, nodes, loose);
  }

  final List<LaneLine> lines;
  final List<LaneBend> bends;
  final List<LaneNode> nodes;

  /// Lanes that were found in older messages only: they may go on, but nobody
  /// knows yet.
  final List<LaneNode> loose;

  /// The same while a [lane] curves back: its line goes on below its last node
  /// for a while and bends there. [share] is how far it has come from [bottom]
  /// up to that node, and with [goesOn] it is on its way down again. Null if
  /// there is nothing of it to see.
  ({LanePlan plan, LaneBend bend})? curvingBack(
    RowLane lane, {
    required List<int> columns,
    required double top,
    required double bottom,
    required double share,
    required bool goesOn,
  }) {
    final place = columns.indexOf(lane.column);
    if (place < 0) return null;
    bool isIt(RowLane other) => other.lane == lane.lane;
    final end = bends.where((b) => b.isEnd && isIt(b.lane)).lastOrNull;
    final into = end?.to ?? columns.indexOf(lane.mergeInto ?? 0);
    if (into < 0 || into == place) return null;
    final open = lines
        .where((l) => l.place == place && isIt(l.lane) && l.to >= bottom)
        .lastOrNull;
    // It ends further down, or not at all any more.
    if ((open != null) != goesOn) return null;
    // Its last node, or beyond the upper edge.
    final node =
        end?.node ??
        nodes
            .where((n) => n.place == place && isIt(n.lane))
            .map((n) => n.at)
            .lastOrNull ??
        top;
    final at = math.max(node, bottom + (node - bottom) * share);
    // Another lane has its place already.
    final isTaken = lines.any(
      (l) => l.place == place && !isIt(l.lane) && l.to > node && l.from < at,
    );
    if (isTaken) return null;
    final bend = LaneBend(place, into, lane, at, isEnd: true);
    return (
      bend: bend,
      plan: LanePlan._(
        [
          for (final line in lines)
            if (line != open) line,
          if (open != null && open.from < at)
            LaneLine(place, open.lane, open.from, at)
          else if (open == null && node < at)
            LaneLine(place, lane, node, at),
        ],
        [
          for (final other in bends)
            if (other != end) other,
          bend,
        ],
        nodes,
        loose,
      ),
    );
  }

  /// The line that passes [place] at the height [at].
  LaneLine? passing(int place, double at) => lines
      .where((l) => l.place == place && l.from <= at && at < l.to)
      .firstOrNull;

  static RowLane? _laneIn(RowGraph? graph, int column) {
    if (graph == null) return null;
    for (final lane in graph.lanes) {
      if (lane.column == column) return lane;
    }
    return null;
  }

  static int _placeOf(RowGraph graph, List<int> columns) {
    for (final lane in graph.lanes) {
      if (lane.isNode) return columns.indexOf(lane.column);
    }
    return -1;
  }
}
