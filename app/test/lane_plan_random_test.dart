// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What is drawn of the lanes in random chats: messages that arrive, go, get
// their final ID or are loaded later, more threads than columns, threads that
// begin in threads, at albums and at messages that are not here.
//
// Two models that share no code with the plan look at every pixel: one at what
// each row says, and one only at the messages themselves.
import 'dart:math';

import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/lanes/lane_lines.dart';
import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:app_ui/src/lanes/lane_plan.dart';
import 'package:flutter_test/flutter_test.dart';

const _reach = 29.0;
final _start = DateTime.utc(2026, 3);

/// An invented chat. The oldest message first.
final class _Chat {
  _Chat(int seed) : random = Random(seed) {
    for (var i = 0; i < 20 + random.nextInt(40); i++) {
      _add();
    }
    from = random.nextInt(15);
    openedAt = _start.add(
      Duration(hours: hours.ceil() + const [0, 1, 73][random.nextInt(3)]),
    );
  }

  final Random random;
  final all = <Message>[];
  late final DateTime openedAt;
  var hours = 0.0;
  var next = 0;

  /// The oldest one that is loaded.
  late int from;

  Message _message({
    String? id,
    String? thread,
    Delivery? delivery,
    String? key,
  }) {
    final number = next++;
    return Message(
      id: id ?? 'm$number',
      key: key,
      senderId: '@${random.nextInt(2)}:example.test',
      senderName: 'A',
      time: _start.add(Duration(seconds: (hours * 3600).round())),
      content: switch (random.nextInt(6)) {
        0 => const RedactedContent(),
        1 || 2 || 3 => AttachmentContent(
          kind: AttachmentKind.picture,
          name: 'a.jpg',
          width: 10,
          height: 10,
        ),
        _ => const TextContent('text'),
      },
      protection: Protection.confirmed,
      delivery: delivery,
      threadId: thread,
    );
  }

  String? _thread() {
    final threads = {for (final m in all) ?m.threadId}.toList();
    return switch (random.nextInt(9)) {
      0 when all.isNotEmpty =>
        all[max(0, all.length - 1 - random.nextInt(9))].id,
      < 5 when threads.isNotEmpty =>
        threads[max(0, threads.length - 1 - random.nextInt(5))],
      5 when random.nextInt(4) == 0 => 'unknown${random.nextInt(2)}',
      _ => null,
    };
  }

  void _add() {
    hours += switch (random.nextInt(12)) {
      0 => 74,
      1 => 9,
      _ => random.nextInt(4) / 100,
    };
    all.add(_message(thread: _thread()));
  }

  void step() {
    switch (random.nextInt(8)) {
      case 0 || 1 || 2:
        _add();
      case 3:
        // An own message, first with an ID of this device.
        final id = 'own$next';
        all.add(
          _message(
            id: id,
            key: id,
            thread: _thread(),
            delivery: Delivery.sending,
          ),
        );
      case 4:
        final i = all.indexWhere((m) => m.delivery == Delivery.sending);
        if (i < 0) return;
        final old = all[i];
        final id = 'm${next++}';
        Message sent(Message m, {String? id, String? thread, Delivery? to}) =>
            Message(
              id: id ?? m.id,
              key: m.key,
              senderId: m.senderId,
              senderName: m.senderName,
              time: m.time,
              content: m.content,
              protection: m.protection,
              delivery: to ?? m.delivery,
              threadId: thread ?? m.threadId,
            );
        all[i] = sent(old, id: id, to: Delivery.sent);
        for (final (at, m) in all.indexed) {
          if (m.threadId == old.id) all[at] = sent(m, thread: id);
        }
      case 5:
        from = max(0, from - random.nextInt(12));
      case 6 when all.length - from > 5:
        all.removeAt(from + random.nextInt(all.length - from));
      default:
        // It comes late, in between.
        final at = from + random.nextInt(all.length - from);
        final now = hours;
        hours = all[at].time.difference(_start).inSeconds / 3600;
        all.insert(at, _message(thread: _thread()));
        hours = now;
    }
  }

  TimelineState get state => TimelineState(
    messages: all.sublist(from).reversed.toList(),
    hasOlder: from > 0,
    issues: const [],
  );
}

void main() {
  test('random chats look like two simple models of them', () {
    const source = ThreadSource('!a:example.test');
    var points = 0, bends = 0, dashes = 0, alone = 0, albums = 0;
    for (var seed = 0; seed < 400; seed++) {
      final chat = _Chat(seed);
      final random = Random(seed);
      final lanes = Lanes(
        source: source,
        maxColumns: 2 + seed % 3,
        openedAt: chat.openedAt,
      );
      var rows = TimelineRows(const []);
      for (var step = 0; step < 12; step++) {
        final timeline = chat.state;
        final threads = {for (final m in timeline.messages) ?m.threadId};
        final state = lanes.next(
          timeline,
          const LaneFilter.all(),
          held: {
            if (step > 6 && threads.isNotEmpty) source.laneFrom(threads.first),
          },
        );
        rows = TimelineRows(timeline.messages);
        chat.step();
        if (state.columns.isEmpty) continue;
        // Whoever reads further up has no room for the newest ones yet.
        final isWide = random.nextInt(4) > 0;
        final columns = isWide
            ? state.columns
            : state.columns.sublist(
                0,
                1 + random.nextInt(state.columns.length),
              );
        final why = 'seed $seed, step $step';
        final shapes = <LaneRowShape>[];
        final shown = <(MessageRow, RowGraph, LaneRowShape)>[];
        var y = 0.0;
        // Only some of them are built.
        for (final row in rows.rows.reversed.skip(random.nextInt(4))) {
          final graph = RowLanes.of(row, state.graphOf, columns).graph!;
          final silence = row.silence == null ? 0 : 24 + random.nextInt(20);
          final node = y + silence + 14 + random.nextInt(8);
          // The least there is below a node, in a block of short texts.
          final bottom = node + 17 + random.nextInt(60);
          final shape = LaneRowShape(
            top: y,
            bottom: bottom,
            node: node,
            graph: graph,
            hasNode: row.isFirst,
            silence: row.silence == null ? null : (y, y + silence),
          );
          shapes.add(shape);
          shown.add((row, graph, shape));
          if (row.album.isNotEmpty) albums++;
          y = bottom;
        }
        final plan = LanePlan(
          shapes,
          columns: columns,
          top: -40,
          bottom: y + 40,
          reach: _reach,
        );
        for (final (place, column) in columns.indexed) {
          // Down to here a bend is on its way into this column.
          var bend = double.negativeInfinity;
          for (final (_, graph, shape) in shown) {
            final lane = graph.lanes
                .where((l) => l.column == column)
                .firstOrNull;
            final forks =
                lane?.forkFrom != column && columns.contains(lane?.forkFrom);
            if (forks) bends++;
            for (
              var at = shape.top.ceil() + 0.25;
              at < shape.bottom;
              at += 1.5
            ) {
              points++;
              if (forks && !lane!.above && at > shape.node) {
                bend = shape.node + _reach;
              }
              final runs =
                  lane != null &&
                  at >= bend &&
                  (at < shape.node ? lane.above : lane.below);
              final line = plan.passing(place, at);
              if ((line != null) != runs) {
                fail('$why: at $at in $column, wanted $runs: $line, $graph');
              }
              if (line == null) continue;
              expect(line.lane.lane, lane!.lane, reason: why);
              final silence = shape.silence;
              final isSilent =
                  silence != null && at >= silence.$1 && at < silence.$2;
              expect(line.isDashed, isSilent, reason: '$why at $at');
              if (isSilent) dashes++;
            }
          }
        }
        if (!isWide) continue;
        _compareWithMessages(
          plan,
          shown,
          columns,
          timeline.messages,
          why,
          () => alone++,
        );
      }
    }
    // All of it has happened, and not once or twice.
    expect(points, greaterThan(1000000));
    for (final often in [bends, dashes, alone, albums]) {
      expect(often, greaterThan(100));
    }
  });
}

/// What can be said about the picture from the messages alone.
void _compareWithMessages(
  LanePlan plan,
  List<(MessageRow, RowGraph, LaneRowShape)> shown,
  List<int> columns,
  List<Message> messages,
  String why,
  void Function() foundAlone,
) {
  LaneNode? nodeAt(double y) => plan.nodes
      .where((n) => n.at == y && !(n.isStart && !n.lane.isNode))
      .firstOrNull;
  final ids = {
    for (final (row, _, _) in shown) ...row.messages.map((m) => m.id),
  };
  // The rows of each thread, the oldest first.
  final threads = <String, List<(MessageRow, RowGraph, LaneRowShape)>>{};
  for (final entry in shown) {
    if (entry.$1.message.threadId case final id?) {
      (threads[id] ??= []).add(entry);
    }
    // One node for each block, and it is in a column that is there.
    final node = nodeAt(entry.$3.node);
    if (entry.$1.isFirst) expect(node, isNotNull, reason: why);
    if (node != null) expect(node.place, inInclusiveRange(0, columns.length));
  }
  for (final node in plan.nodes) {
    if (!node.isStart || node.lane.isNode) continue;
    foundAlone();
    // Nothing leads to it from above.
    expect(plan.passing(node.place, node.at - 1), isNull, reason: why);
  }
  for (final MapEntry(key: root, value: rows) in threads.entries) {
    int placeOf((MessageRow, RowGraph, LaneRowShape) entry) => columns.indexOf(
      entry.$2.lanes.firstWhere((lane) => lane.isNode).column,
    );
    for (var i = 1; i < rows.length; i++) {
      final (a, b) = (rows[i - 1], rows[i]);
      final (from, to) = (placeOf(a), placeOf(b));
      // Rows that were there before it was a lane stay in the main one.
      if (from == 0 || to == 0) continue;
      bool runs(double y) => plan.passing(from, y) != null;
      // One line from one message to the next, whatever is in between.
      final (top, bottom) = (a.$3.node, b.$3.node);
      var y = top + 0.5;
      while (y < bottom && runs(y)) {
        y++;
      }
      if (y >= bottom && from == to) continue;
      // Or it was over in between: then it says so at both.
      expect(
        [
          ...plan.bends.where((bend) => bend.isEnd),
          ...plan.loose,
        ].map((end) => end is LaneBend ? end.node : (end as LaneNode).at),
        contains(top),
        reason: '$why: $root is torn at $y',
      );
      // One that leaves another of the shared place goes straight on there.
      if (b.$2.lanes.any((l) => l.isNode && l.lane == null)) continue;
      expect(
        [
          for (final bend in plan.bends)
            if (!bend.isEnd && bend.to == to) bend.node,
          for (final node in plan.nodes)
            if (node.isStart && node.place == to) node.at,
        ].where((at) => at > top && at <= bottom),
        isNotEmpty,
        reason: '$why: $root goes on from nowhere',
      );
    }
    // It leaves the message that it answers, if that one is here.
    // An answer that came before it is odd, and then nothing branches off.
    final isOdd =
        messages.lastIndexWhere((m) => m.threadId == root) >
        messages.indexWhere((m) => m.id == root);
    if (!isOdd && ids.contains(root) && placeOf(rows.first) != 0) {
      final begins = shown.firstWhere(
        (entry) => entry.$1.messages.any((m) => m.id == root),
      );
      // Two lanes that share a place are one line.
      if (placeOf(begins) == placeOf(rows.first)) continue;
      expect(
        [
          for (final bend in plan.bends)
            if (!bend.isEnd) bend.node,
          for (final node in plan.nodes)
            if (node.isStart) node.at,
        ],
        // At the message, or later if it was over in between.
        contains(inInclusiveRange(begins.$3.node, rows.first.$3.node)),
        reason: '$why: $root begins nowhere',
      );
    }
  }
}
