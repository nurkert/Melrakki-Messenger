// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

const mainLane = LaneId.main();
LaneId thread(int number) => LaneId(LaneKind.thread, 'thread$number');

/// One row of an invented talk.
final class TalkRow {
  TalkRow(this.id, this.graph, this.text, {this.isMine = false});

  final String id;
  final RowGraph graph;
  final String text;
  final bool isMine;
}

/// So many rows in which threads begin, go on and end at random, the newest
/// first. Column [shared] has all lanes that found no other place.
List<TalkRow> randomTalk(int count, {int seed = 1, int shared = 3}) {
  final random = Random(seed);
  final rows = <TalkRow>[];
  // By column, how many lanes run there.
  final open = {for (var c = 1; c <= shared; c++) c: 0};
  final names = <int, LaneId>{};
  var next = 0;
  for (var i = 0; i < count; i++) {
    final before = {...open};
    final running = [
      for (final MapEntry(:key, :value) in open.entries)
        if (value > 0) key,
    ];
    int? begins, ends;
    var own = 0;
    if (running.isNotEmpty && random.nextInt(3) > 0) {
      own = running[random.nextInt(running.length)];
      if (random.nextInt(6) == 0) {
        ends = own;
        open[own] = open[own]! - 1;
      }
    } else if (random.nextInt(3) == 0) {
      begins = [
        for (var c = 1; c < shared; c++)
          if (open[c] == 0) c,
        shared,
      ].first;
      open[begins] = open[begins]! + 1;
      if (begins != shared) names[begins] = thread(next++);
    }
    rows.add(
      TalkRow(
        'r$i',
        RowGraph([
          RowLane(
            lane: mainLane,
            column: 0,
            above: i > 0,
            below: true,
            isNode: own == 0,
            isStart: i == 0,
          ),
          for (var c = 1; c <= shared; c++)
            if (before[c]! > 0 || begins == c)
              RowLane(
                lane: c == shared ? null : names[c],
                column: c,
                above: before[c]! > 0,
                below: open[c]! > 0,
                isNode: own == c,
                isEnd: ends == c,
                forkFrom: begins == c ? 0 : null,
                mergeInto: ends == c ? 0 : null,
              ),
        ], own: own == 0 ? mainLane : names[own] ?? thread(-1)),
        [
          for (var w = 1 + random.nextInt(8); w > 0; w--)
            'word' * (1 + random.nextInt(2)),
        ].join(' '),
        isMine: random.nextBool(),
      ),
    );
  }
  return rows.reversed.toList();
}

/// The view with its lanes, as the conversation shows it.
class LaneTalk extends StatelessWidget {
  const LaneTalk({
    super.key,
    required this.rows,
    required this.columns,
    this.controller,
    this.selected = mainLane,
    this.direction = TextDirection.ltr,
    this.brightness = Brightness.light,
    this.hasNode,
    this.silentBefore,
    this.onPin,
    this.above,
    this.below,
    this.bottom = 40,
    this.gap = AppSizes.laneGapNarrow,
    this.motion,
    this.onBuild,
    this.isStill = false,
  });

  final List<TalkRow> rows;
  final List<int> columns;
  final AppTimelineController? controller;
  final LaneId? selected;
  final TextDirection direction;
  final Brightness brightness;
  final bool Function(int index)? hasNode;

  /// The row above which it says that nobody wrote.
  final String? silentBefore;
  final ValueChanged<LaneId>? onPin;

  /// Something above and below the message of a row.
  final Widget? Function(int index)? above, below;
  final double bottom, gap;
  final AppLaneMotion? motion;

  /// Called whenever a row is built.
  final VoidCallback? onBuild;
  final bool isStill;

  static const start = 31.0, side = 20.0;

  @override
  Widget build(BuildContext context) => WidgetsApp(
    color: AppColors.light.accent,
    debugShowCheckedModeBanner: false,
    builder: (_, _) => Directionality(
      textDirection: direction,
      child: AppTheme(
        settings: AppearanceSettings(
          brightness: brightness,
          reduceMotion: isStill,
        ),
        child: Builder(
          builder: (context) => ColoredBox(
            color: AppTheme.of(context).colors.window,
            child: AppTimelineView(
              ids: [for (final row in rows) row.id],
              controller: controller,
              toNewestLabel: (_) => 'Newest',
              topPadding: 40,
              bottomPadding: bottom,
              lanes: columns.isEmpty
                  ? null
                  : AppLaneLines(
                      columns: columns,
                      rowAt: (i) => AppLaneRow(
                        rows[i].graph,
                        hasNode: hasNode?.call(i) ?? true,
                      ),
                      start: start,
                      gap: gap,
                      inset: start + gap * (columns.length - 1) + 16 - side,
                      symbolOf: (lane) => AppLaneSymbol(AppIcons.chat),
                      isSelected: (lane) => lane.lane == selected,
                      onPin: onPin,
                      motion: motion,
                    ),
              itemBuilder: (_, i) {
                onBuild?.call();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(side, 6, side, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (rows[i].id == silentBefore)
                        const AppDayLabel('No messages', isSilence: true),
                      ?above?.call(i),
                      AppBubble(
                        text: rows[i].text,
                        isMine: rows[i].isMine,
                        semanticLabel: rows[i].text,
                      ),
                      ?below?.call(i),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}
