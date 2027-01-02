// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

import '../icons/icon_data.dart';
import '../layers/app_split.dart';
import '../tokens.g.dart';
import 'app_lane_look.dart';
import 'app_lane_motion.dart';
import 'app_lane_tabs.dart';
import 'lane_geometry.dart';

/// The sign of a lane, the same as in its tab.
@immutable
final class AppLaneSymbol {
  const AppLaneSymbol(this.icon, {this.letter});

  final AppIconData icon;

  /// Takes the place of [icon].
  final String? letter;

  @override
  bool operator ==(Object other) =>
      other is AppLaneSymbol && other.icon == icon && other.letter == letter;

  @override
  int get hashCode => Object.hash(icon, letter);
}

/// A lane that a screen reader can choose.
typedef AppLaneSpoken = ({
  LaneId lane,
  String label,
  bool isSelected,
  VoidCallback onPressed,
});

/// What the row of a message says about the lanes.
@immutable
final class AppLaneRow {
  const AppLaneRow(this.graph, {this.hasNode = true});

  final RowGraph? graph;

  /// Whether a block of messages begins here: only its first one is tied to the
  /// lane.
  final bool hasNode;
}

/// The lanes beside the messages of an `AppTimelineView`.
@immutable
final class AppLaneLines {
  const AppLaneLines({
    required this.columns,
    required this.rowAt,
    required this.start,
    required this.gap,
    required this.inset,
    required this.symbolOf,
    required this.isSelected,
    this.colorOf,
    this.tabOf = const {},
    this.tabs,
    this.top = 0,
    this.onPin,
    this.onLine,
    this.spoken = const [],
    this.look,
    this.onMenu,
    this.motion,
    this.isAway = false,
  });

  /// The columns that are shown, one beside the other. The colour of a lane
  /// follows from its column, its place from the index in this list.
  final List<int> columns;

  /// For an item of the view.
  final AppLaneRow Function(int index) rowAt;

  /// From the edge to the middle of the first lane: it stands exactly above the
  /// symbol of the first tab.
  final double start;

  /// Between two lanes.
  final double gap;

  /// How far the lanes push the messages away from the edge.
  final double inset;

  /// Null is the column that many lanes share.
  final AppLaneSymbol Function(LaneId? lane) symbolOf;

  /// Whether the field writes to this lane.
  final bool Function(RowLane lane) isSelected;

  /// The colour of a lane that has one of its own, such as a service. Otherwise
  /// it follows from the column.
  final Color Function(RowLane lane)? colorOf;

  /// The [AppLaneTab.id] of each lane that has one: it runs there. Null is the
  /// column that many lanes share.
  final Map<LaneId?, Object> tabOf;
  final AppLaneTabsLink? tabs;

  /// What floats above covers so much, if that is more than the messages leave
  /// free.
  final double top;

  /// Somebody presses the symbol of a lane whose start has scrolled away.
  final ValueChanged<LaneId>? onPin;

  /// Somebody presses a line, or its symbol at the upper edge, at this place on
  /// the screen. Where that chooses a lane there need not be any tabs. A finger
  /// is wider than a line, so the nearest one counts, over the whole room that
  /// the lanes have beside the messages.
  final void Function(LaneId lane, Offset place)? onLine;

  /// The same for a screen reader: what each of [columns] says, in their order.
  final List<AppLaneSpoken> spoken;

  /// A pointer that rests on a line looks at its lane. Null where only one is
  /// shown.
  final AppLaneLook? look;

  /// What moves in the lines. Without it they are always at their end.
  final AppLaneMotion? motion;

  /// The other mouse button on a line, with the place on the screen.
  final void Function(LaneId lane, Rect place)? onMenu;

  /// Somebody does not want to see them now: nothing is drawn, nothing can be
  /// pressed, and the messages have all of the room. The rows stay the same, so
  /// that no message is built from the beginning when the lines come back.
  final bool isAway;

  /// How much of the width of a row belongs to the lanes.
  double get room => isAway ? 0 : inset;

  /// Whether [lane] has no line of its own.
  bool isShared(LaneId lane) => !tabOf.containsKey(lane);

  /// Of [start], from the edge, where no tab says it.
  static const freeStart = 12.0;

  static double gapOf(BuildContext context) =>
      AppSplit.isNarrow(context) ? AppSizes.laneGapNarrow : AppSizes.laneGap;

  /// Between the last lane and the messages.
  static double roomOf(BuildContext context) =>
      AppSplit.isNarrow(context) ? 16 : 24;

  /// The room that the bends of so many lanes need above the tabs, with the
  /// edge at which the messages fade out.
  static double turnOf(int bends) => LaneGeometry.turn(bends) + fade - corner;

  /// The messages fade out so far above the first bend.
  static const fade = 20.0;
  static const corner = 6.0;
}

/// Tells the lanes where their tabs are, in every frame in which those move.
final class AppLaneTabsLink extends ChangeNotifier {
  AppLaneTabsState? _tabs;

  /// Called by the tabs themselves.
  void attach(AppLaneTabsState tabs) => _tabs = tabs;
  void detach(AppLaneTabsState tabs) {
    if (_tabs == tabs) _tabs = null;
  }

  /// For whatever moves the tabs without changing them.
  void moved() => notifyListeners();

  AppLaneTabsState? get tabs => _tabs;
}
