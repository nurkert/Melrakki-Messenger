// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_rows.dart';
import 'lane_texts.dart';
import 'lanes_controller.dart';

/// Which columns stand beside the messages now.
///
/// They push the messages aside, so they come and go only while somebody looks
/// at the end of the chat. Whoever reads further up keeps the ones that were
/// there: what does not fit is said by the line above the message until then.
final class LaneRoom {
  List<int>? _columns;

  /// Empty as long as nothing is known.
  List<int> get columns => _columns ?? const [];

  /// Takes what is there when the chat opens. Nobody has read anything yet.
  void begin(LanesView lanes) {
    if (lanes.isReady) _columns ??= lanes.columns;
  }

  /// Whether other columns are wanted, and may come now.
  bool isNew(LanesView lanes, {required bool isAtEnd}) =>
      isAtEnd && _columns != null && !listEquals(_columns, lanes.columns);

  void take(LanesView lanes) => _columns = lanes.columns;
}

/// Whether the messages have to wait for the lanes. They would only jump aside
/// a moment later.
bool waitsForLanes(LanesView lanes, TimelineState state) =>
    !lanes.isReady &&
    (state.unreadOf.keys.any((thread) => thread != null) ||
        state.messages.any((message) => message.threadId != null));

/// What the lanes say about one row of the conversation.
@immutable
final class RowLanes {
  const RowLanes(this.graph, {required this.own, required this.isDrawn});

  /// All pictures of an album stand in one lane, but each can begin a thread.
  factory RowLanes.of(
    MessageRow row,
    RowGraph? Function(String messageId) graphOf,
    List<int> columns,
  ) {
    final graph = row.album.isEmpty
        ? graphOf(row.message.id)
        : _joined([for (final message in row.album) ?graphOf(message.id)]);
    final own = graph?.lanes.where((lane) => lane.isNode).firstOrNull;
    return RowLanes(
      graph,
      own: own,
      isDrawn: own != null && columns.contains(own.column),
    );
  }

  final RowGraph? graph;
  final RowLane? own;

  /// Whether the line of its lane can be seen beside it.
  final bool isDrawn;

  /// Its colour follows from this. Null for a lane that shares its place.
  int? get column => own?.lane == null ? null : own!.column;

  /// Whether a thread branches off here.
  bool get startsThread =>
      graph?.lanes.any((lane) => lane.forkFrom != null) ?? false;

  bool get endsThread => (own?.isEnd ?? false) && !(own?.lane?.isMain ?? false);

  /// The oldest first.
  static RowGraph? _joined(List<RowGraph> graphs) {
    if (graphs.length < 2) return graphs.firstOrNull;
    RowLane? find(RowGraph graph, int column) =>
        graph.lanes.where((lane) => lane.column == column).firstOrNull;
    final columns = {
      for (final graph in graphs)
        for (final lane in graph.lanes) lane.column,
    }.toList()..sort();
    return RowGraph([
      for (final column in columns)
        () {
          final all = [for (final graph in graphs) ?find(graph, column)];
          final last = find(graphs.last, column);
          return RowLane(
            lane: all.last.lane,
            column: column,
            above: find(graphs.first, column)?.above ?? false,
            below: last?.below ?? false,
            isNode: all.any((lane) => lane.isNode),
            isStart: all.any((lane) => lane.isStart),
            isEnd: all.any((lane) => lane.isEnd),
            forkFrom: all.map((lane) => lane.forkFrom).nonNulls.firstOrNull,
            mergeInto: all.map((lane) => lane.mergeInto).nonNulls.firstOrNull,
          );
        }(),
    ], own: graphs.last.own);
  }
}

/// Everything that the view of the messages needs to draw the lanes. Null
/// without any.
AppLaneLines? laneLines(
  BuildContext context,
  LanesView lanes,
  LanesController controller, {
  required List<int> columns,
  required AppLaneRow Function(int index) rowAt,
  required AppLaneTabsLink tabs,
  required double edge,
  required double side,
  required double top,
  required ValueChanged<String> onRoot,
  required AppLaneLook look,
  required AppLaneMotion motion,
  required void Function(LaneTab tab, Rect place) onMenu,
}) {
  if (columns.isEmpty) return null;
  final texts = AppLocalizations.of(context);
  final selected = lanes.selected;
  final gap = AppLaneLines.gapOf(context);
  final start = edge + AppLaneTabs.firstSymbol(context);
  final shared = lanes.tabs.where((tab) => tab.column == null);
  return AppLaneLines(
    columns: columns,
    rowAt: rowAt,
    start: start,
    gap: gap,
    inset:
        start +
        gap * (columns.length - 1) +
        AppLaneLines.roomOf(context) -
        side,
    symbolOf: (lane) => switch (lane == null ? null : controller.rootOf(lane)) {
      _ when lane == null => AppLaneSymbol(AppIcons.thread, letter: '+'),
      null => AppLaneSymbol(AppIcons.chat),
      final root => AppLaneSymbol(
        AppIcons.thread,
        letter: texts.laneLetter(lanes, root),
      ),
    },
    isSelected: (lane) => selected == null
        ? lane.lane?.isMain ?? false
        : lane.lane == null
        ? selected.column == null
        : lane.lane == selected.lane,
    tabOf: {
      for (final tab in lanes.tabs)
        if (tab.column != null) tab.lane: tab.key,
      if (shared.isNotEmpty)
        null: selected != null && selected.column == null
            ? selected.key
            : AppLaneTabs.restId,
    },
    tabs: tabs,
    top: top,
    onPin: (lane) {
      final root = controller.rootOf(lane);
      if (root != null) onRoot(root);
    },
    look: look,
    motion: motion,
    onMenu: (lane, place) {
      final tab = lanes.tabs.where((tab) => tab.lane == lane).firstOrNull;
      if (tab != null) onMenu(tab, place);
    },
  );
}

/// The lanes that bend on their way to a tab: all but the first one, if that is
/// the one of the first tab.
int bendsOf(LanesView lanes, List<int> columns) => {
  for (final tab in lanes.tabs)
    if (tab.column != 0 && tab.isShown) tab.column,
}.length.clamp(0, columns.where((column) => column != 0).length);

extension SilenceTexts on AppLocalizations {
  String silence(Duration silence) => silence.inDays == 0
      ? silenceHours(silence.inHours)
      : silenceDays(silence.inDays);
}
