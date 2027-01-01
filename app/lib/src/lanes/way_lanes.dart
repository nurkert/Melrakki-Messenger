// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../people/same_person_dialog.dart' show WayTexts;
import 'lane_texts.dart';
import 'lanes_controller.dart';

/// One way to a person, as a lane in the conversation with them.
@immutable
final class WayLane {
  const WayLane(
    this.chat, {
    required this.name,
    required this.column,
    required this.isShared,
  });

  final Chat chat;

  /// Such as "WhatsApp", with a number if there are two of it.
  final String name;
  final int column;

  /// Whether [column] is that of all ways that found no other place.
  final bool isShared;

  LaneId get lane => idOf(chat.id);
  ServiceLook get look => lookOfWay(chat);

  static LaneId idOf(String chatId) => LaneId(LaneKind.service, chatId);

  Color colorIn(AppThemeData theme) =>
      isShared ? theme.laneColor(null) : look.color(theme.colors);
}

ServiceLook lookOfWay(Chat chat) => switch (chat.bridge) {
  null => ServiceLook.matrix,
  final bridge => ServiceLook.named(bridge.service),
};

/// The ways to one person beside their messages: one lane for each service, in
/// its colour and with its sign. They never end, and their order is the one in
/// which the user has joined them, whichever is open.
///
/// Threads of a way have no lane here. They keep the line above their messages,
/// and lanes where only their way is shown.
final class WayLanes {
  WayLanes._(
    this.ways, {
    required this.openId,
    required this.alone,
    required this._standing,
    required this._runs,
    required this._hasOlder,
  }) : columns = {for (final run in _runs) run.column}.toList()..sort();

  /// [rows] are the shown ones, the newest first: the ID of a message and of the
  /// chat it stands in. [hasOlder] has the chats of which older ones can come.
  /// With [alone] only that one is shown.
  factory WayLanes(
    List<Chat> chats,
    AppLocalizations texts, {
    required String openId,
    required String? alone,
    required Iterable<(String key, String chatId)> rows,
    required Set<String> hasOlder,
  }) {
    final own = chats.length > places ? places - 1 : places;
    final names = texts.wayNames(chats);
    final ways = [
      for (final (i, chat) in chats.indexed)
        WayLane(
          chat,
          name: names[i],
          column: i < own ? i : own,
          isShared: i >= own,
        ),
    ];
    final standing = <String, (int, LaneId)>{};
    final oldest = <String, int>{};
    for (final (i, (key, chatId)) in rows.indexed) {
      standing[key] = (i, WayLane.idOf(chatId));
      oldest[chatId] = i;
    }
    return WayLanes._(
      ways,
      openId: openId,
      alone: alone,
      standing: standing,
      hasOlder: hasOlder.isNotEmpty,
      runs: [
        for (final way in ways)
          if (alone == null || alone == way.chat.id)
            if (hasOlder.contains(way.chat.id))
              LaneRun(way.lane, way.column, isShared: way.isShared)
            else if (oldest[way.chat.id] case final start?)
              LaneRun(
                way.lane,
                way.column,
                isShared: way.isShared,
                start: start,
              ),
      ],
    );
  }

  /// More share the last one.
  static const places = 4;

  final List<WayLane> ways;

  /// The chat that the field writes to.
  final String openId;

  /// The only one that is shown, or null.
  final String? alone;
  final List<int> columns;
  final Map<String, (int, LaneId)> _standing;
  final List<LaneRun> _runs;
  final bool _hasOlder;

  WayLane get open => ways.firstWhere((way) => way.chat.id == openId);
  WayLane? ofLane(LaneId? lane) =>
      ways.where((way) => way.lane == lane).firstOrNull;
  WayLane? of(String chatId) => ofLane(WayLane.idOf(chatId));

  bool isShown(WayLane way) => alone == null || way.chat.id == alone;

  int unreadIn(WayLane way) => way.chat.id == openId ? 0 : way.chat.unread;

  RowGraph? graphOf(String key) => switch (_standing[key]) {
    null => null,
    (final row, final own) => graphOfRuns(
      _runs,
      row,
      count: _standing.length,
      own: own,
      hasOlder: _hasOlder,
    ),
  };

  /// The lanes that bend on their way to a tab.
  int get bends => columns.where((column) => column != 0).length;

  Color _colorOf(AppThemeData theme, RowLane lane) =>
      ofLane(lane.lane)?.colorIn(theme) ?? theme.laneColor(null);

  /// Null where nothing stands beside the messages.
  AppLaneLines? lines(
    BuildContext context, {
    required AppLaneRow Function(int index) rowAt,
    required AppLaneTabsLink? tabs,
    required double edge,
    required double side,
    required double top,
    required AppLaneLook look,
    required AppLaneMotion motion,
    required ValueChanged<WayLane> onFirst,
    required void Function(WayLane way, Rect place) onMenu,
    required void Function(WayLane way, Offset? place) onChosen,
  }) {
    if (columns.isEmpty) return null;
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final gap = AppLaneLines.gapOf(context);
    final start =
        edge +
        (tabs == null
            ? AppLaneLines.freeStart
            : AppLaneTabs.firstSymbol(context));
    final shared = ways.where((way) => way.isShared);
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
      colorOf: (lane) => _colorOf(theme, lane),
      symbolOf: (lane) => switch (ofLane(lane)) {
        null => AppLaneSymbol(AppIcons.chat, letter: '+'),
        final way => AppLaneSymbol(way.look.icon),
      },
      isSelected: (lane) =>
          lane.lane == null ? open.isShared : lane.lane == open.lane,
      tabOf: {
        for (final way in ways)
          if (!way.isShared) way.lane: way.chat.id,
        if (shared.isNotEmpty)
          null: open.isShared ? openId : AppLaneTabs.restId,
      },
      tabs: tabs,
      top: top,
      onPin: (lane) {
        if (ofLane(lane) case final way?) onFirst(way);
      },
      onLine: tabs != null
          ? null
          : (lane, place) {
              if (ofLane(lane) case final way?) onChosen(way, place);
            },
      spoken: [
        if (tabs == null)
          for (final way in ways)
            if (!way.isShared && columns.contains(way.column))
              (
                lane: way.lane,
                label: spoken(texts, way),
                isSelected: way.chat.id == openId,
                onPressed: () => onChosen(way, null),
              ),
      ],
      look: look,
      motion: motion,
      onMenu: (lane, place) {
        if (ofLane(lane) case final way?) onMenu(way, place);
      },
    );
  }

  /// One tab for each way. Behind that of the open one stands its thread, if the
  /// field writes to one: that is the way out of it.
  AppLaneTabs tabs(
    BuildContext context,
    LanesView threads, {
    required bool isStill,
    required Key key,
    required AppLaneTabsLink link,
    required ValueChanged<WayLane> onPressed,
    required void Function(WayLane way, Rect place) onMenu,
    required void Function(WayLane? way, {required bool isHeld}) onLook,
    required ValueChanged<LaneTab> onThread,
    required void Function(LaneTab tab, Rect place) onThreadMenu,
    required void Function(List<WayLane> ways, Rect place) onRest,
  }) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final thread = threads.selected?.threadId == null ? null : threads.selected;
    final behind = [
      for (final way in ways)
        if (way.isShared && way.chat.id != openId) way,
    ];
    final unread = behind.fold(0, (sum, way) => sum + unreadIn(way));
    return AppLaneTabs(
      key: key,
      link: link,
      label: texts.waysLabel,
      isStill: isStill,
      tabs: [
        for (final way in ways)
          if (!behind.contains(way)) ...[
            AppLaneTab(
              id: way.chat.id,
              name: way.name,
              label: spoken(texts, way),
              color: way.colorIn(theme),
              icon: way.look.icon,
              count: unreadIn(way),
              isHidden: !isShown(way),
            ),
            if (thread != null && way.chat.id == openId)
              AppLaneTab(
                id: thread,
                name: texts.laneName(threads, thread.threadId),
                label: texts.laneSpoken(context, threads, thread),
                color: theme.laneColor(null),
                icon: AppIcons.thread,
                letter: texts.laneLetter(threads, thread.threadId!),
              ),
          ],
      ],
      selected: thread ?? openId,
      onSelected: (id) =>
          id is LaneTab ? onThread(id) : onPressed(of(id as String)!),
      onMenu: (id, place) => id is LaneTab
          ? onThreadMenu(id, place)
          : onMenu(of(id as String)!, place),
      menuLabel: texts.wayMenu,
      onLook: (id) => onLook(id is String ? of(id) : null, isHeld: false),
      onHold: (id) => onLook(id is String ? of(id) : null, isHeld: true),
      rest: behind.isEmpty
          ? null
          : AppLaneRest(
              text: '+${behind.length}',
              count: unread,
              isHidden: alone != null,
              label: behind.map((way) => spoken(texts, way)).join('; '),
              onPressed: (place) => onRest(behind, place),
            ),
    );
  }

  /// All that a tab says.
  String spoken(AppLocalizations texts, WayLane way) => [
    way.name,
    if (!isShown(way)) texts.laneHidden,
    if (unreadIn(way) case final count when count > 0) texts.unread(count),
  ].join(', ');

  /// What is new in the ways that are hidden, or null.
  String? hiddenNews(AppLocalizations texts) => switch (ways.fold(
    0,
    (sum, way) => isShown(way) ? sum : sum + unreadIn(way),
  )) {
    0 => null,
    final count => texts.laneUnread(count),
  };
}
