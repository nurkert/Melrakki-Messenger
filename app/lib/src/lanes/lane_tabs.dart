// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import 'lane_lines.dart';
import 'lane_texts.dart';
import 'lanes_controller.dart';

/// What the tabs above the field can ask for.
abstract interface class LaneActions {
  /// The field writes to this lane from now on.
  void chooseLane(LaneTab tab);
  void openLaneMenu(LaneTab tab, Rect place);

  /// The pointer is on this tab, or a finger [isHeld] there. Null when it has
  /// left.
  void lookAtLane(LaneTab? tab, {required bool isHeld});
  void showAllLanes();

  /// The lanes that share one place.
  void openOtherLanes(List<LaneTab> tabs, Rect place);
}

/// The tabs of [lanes]. The lanes that share a place stand behind one button,
/// except for the chosen one, which is always there.
AppLaneTabs laneTabs(
  BuildContext context,
  LanesView lanes,
  LaneActions actions, {
  Key? key,
  AppLaneTabsLink? link,
}) {
  final texts = AppLocalizations.of(context);
  final theme = AppTheme.of(context);
  final selected = lanes.selected;
  bool isBehind(LaneTab tab) =>
      tab.column == null && tab.lane != selected?.lane;
  final behind = lanes.tabs.where(isBehind).toList();
  final byKey = {for (final tab in lanes.tabs) tab.key: tab};
  return AppLaneTabs(
    key: key,
    link: link,
    label: texts.lanesLabel,
    isStill: lanes.isFirst,
    tabs: [
      for (final tab in lanes.tabs)
        if (!isBehind(tab))
          AppLaneTab(
            id: tab.key,
            name: texts.laneName(lanes, tab.threadId),
            label: texts.laneSpoken(context, lanes, tab),
            color: theme.laneColor(tab.column),
            icon: tab.threadId == null ? AppIcons.chat : AppIcons.thread,
            letter: switch (tab.threadId) {
              null => null,
              final threadId => texts.laneLetter(lanes, threadId),
            },
            count: tab.unread,
            isHidden: !tab.isShown,
            sign: _signOf([tab]),
          ),
    ],
    selected: lanes.tabs.isEmpty ? null : selected?.key,
    // A finger can still be on a tab that is on its way out.
    onSelected: (id) {
      if (byKey[id] case final tab?) actions.chooseLane(tab);
    },
    onMenu: (id, place) {
      if (byKey[id] case final tab?) actions.openLaneMenu(tab, place);
    },
    menuLabel: texts.actionLaneMenu,
    onLook: (id) => actions.lookAtLane(byKey[id], isHeld: false),
    onHold: (id) => actions.lookAtLane(byKey[id], isHeld: true),
    rest: behind.isEmpty
        ? null
        : AppLaneRest(
            text: '+${behind.length}',
            count: behind.fold(0, (sum, tab) => sum + tab.unread),
            isHidden: behind.every((tab) => !tab.isShown),
            sign: _signOf(behind),
            label: [
              texts.laneMore(behind.length),
              if (behind.every((tab) => !tab.isShown)) texts.laneHidden,
              ...texts.laneNews(behind),
            ].join(', '),
            onPressed: (place) => actions.openOtherLanes(behind, place),
          ),
  );
}

AppLaneSign? _signOf(List<LaneTab> tabs) => tabs.any((t) => t.refused != null)
    ? AppLaneSign.problem
    : tabs.any((t) => t.mention != null)
    ? AppLaneSign.mention
    : null;

/// What the lane of a message looks like above it.
typedef MessageLane = ({String text, Color color, VoidCallback onPressed});

/// Null for a message of the main lane. The colour is that of the line
/// [beside] it, if it has one.
MessageLane? laneOf(
  BuildContext context,
  LanesView lanes,
  Message message, {
  required RowLanes beside,
  required ValueChanged<String> onPressed,
}) {
  final threadId = message.threadId;
  if (threadId == null) return null;
  final theme = AppTheme.of(context);
  return (
    text: AppLocalizations.of(context).threadLine(lanes, threadId),
    color: theme.laneText(
      theme.laneColor(
        // A single answer stands in the main lane.
        (beside.own?.lane?.isMain ?? true) ? null : beside.column,
      ),
    ),
    onPressed: () => onPressed(threadId),
  );
}
