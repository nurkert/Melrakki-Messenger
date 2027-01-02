// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/chats/way_rows.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account.dart';

/// One conversation out of several ways to the same person.
void main() {
  final start = DateTime(2026, 1, 8, 12);
  Message at(int minute, {String sender = '@lena:example.test'}) => message(
    '$minute',
    sender: sender,
    time: start.add(Duration(minutes: minute)),
  );
  TimelineView viewOf(List<Message> messages, {bool hasOlder = false}) =>
      TimelineView.closed().copyWith(
        state: TimelineState(
          messages: messages,
          hasOlder: hasOlder,
          issues: const [],
        ),
        rows: TimelineRows(messages),
      );
  WayView way(String id, List<Message> messages, {bool hasOlder = false}) =>
      (chat: chat(id), view: viewOf(messages, hasOlder: hasOlder));
  List<String> said(List<WayRow> rows) => [
    for (final one in rows)
      '${one.way?.chat.id ?? 'own'} ${(one.row.message.content as TextContent).text}',
  ];

  test('stands in the order of time, and each change of way is named', () {
    final rows = mergeWays(TimelineRows([at(30), at(10), at(9)]).rows, [
      way('signal', [at(20), at(8)]),
    ], hasOlder: false);
    expect(said(rows), ['own 30', 'signal 20', 'own 10', 'own 9', 'signal 8']);
    expect(rows.map((r) => r.startsWay), [true, true, false, true, true]);
    // Two bubbles of one person are one shape only side by side.
    expect(rows[2].row.isFirst, isFalse);
    expect(rows[3].row.isFirst, isTrue);
    expect(rows.map((r) => r.row.startsDay), [
      false,
      false,
      false,
      false,
      true,
    ]);
  });

  test('two of one moment stay as they are, whichever way is open', () {
    final ways = {
      for (final id in ['signal', 'matrix', 'telegram'])
        id: way(id, [
          message(id, time: start),
          message(
            'before $id',
            time: start.subtract(const Duration(minutes: 1)),
          ),
        ]),
    };
    List<String> withOpen(String open) => [
      for (final one in mergeWays(ways[open]!.view.rows.rows, [
        for (final id in ['signal', 'matrix', 'telegram'])
          if (id != open) ways[id]!,
      ], hasOlder: false))
        (one.row.message.content as TextContent).text,
    ];
    final order = withOpen('signal');
    expect(withOpen('matrix'), order);
    expect(withOpen('telegram'), order);
  });

  test('two that wrote at once in two ways are no block', () {
    final rows = mergeWays(TimelineRows([at(3), at(1)]).rows, [
      way('signal', [at(2)]),
    ], hasOlder: false);
    for (final WayRow(:row) in rows) {
      expect((row.isFirst, row.isLast), (true, true));
      expect((row.joinsOlder, row.joinsNewer), (false, false));
    }
  });

  test('a gap in one way is said where it is', () {
    List<String> gaps(List<WayRow> rows) => [
      for (final one in rows)
        if (one.lacksOlder) one.way?.chat.id ?? 'own',
    ];
    final own = TimelineRows([at(10)]).rows;
    final whole = mergeWays(own, [
      way('signal', [at(20), at(5)]),
    ], hasOlder: false);
    expect(said(whole), ['signal 20', 'own 10', 'signal 5']);
    expect(gaps(whole), isEmpty);
    // Below messages of the other way, those of this one may be missing.
    final less = mergeWays(own, [
      way('signal', [at(20), at(5)], hasOlder: true),
    ], hasOlder: true);
    expect(said(less), said(whole));
    expect(gaps(less), ['own']);
    expect(less[1].lacksOlder, isTrue);
    expect(
      gaps(
        mergeWays(TimelineRows([at(10), at(5)]).rows, [
          way('signal', [at(20)], hasOlder: true),
        ], hasOlder: true),
      ),
      ['signal'],
    );
  });

  test('the same is there whichever way is open', () {
    final random = Random(20270102);
    for (var round = 0; round < 200; round++) {
      List<Message> talk() => [
        for (var i = 0, time = 900; i < random.nextInt(9); i++)
          at(time -= 1 + random.nextInt(90)),
      ];
      final a = talk();
      final b = talk().where((m) => a.every((o) => o.time != m.time)).toList();
      final (isA, isB) = (random.nextBool(), random.nextBool());
      List<String> look(List<WayRow> rows, String own) => [
        for (final one in rows)
          '${one.way?.chat.id ?? own} ${one.row.message.key} ${one.lacksOlder}',
      ];
      expect(
        look(
          mergeWays(TimelineRows(a).rows, [
            way('b', b, hasOlder: isB),
          ], hasOlder: isA),
          'a',
        ),
        look(
          mergeWays(TimelineRows(b).rows, [
            way('a', a, hasOlder: isA),
          ], hasOlder: isB),
          'b',
        ),
      );
    }
  });

  test('each way keeps its order, whatever its clock says', () {
    final random = Random(20270101);
    for (var round = 0; round < 300; round++) {
      List<Message> talk() => [
        for (var i = 0; i < random.nextInt(8); i++) at(random.nextInt(600)),
      ];
      final own = talk();
      final others = [way('a', talk()), way('b', talk())];
      final rows = mergeWays(TimelineRows(own).rows, others, hasOlder: false);
      List<String> of(String? id) => [
        for (final one in rows)
          if (one.way?.chat.id == id)
            for (final m in one.row.messages.reversed) m.key,
      ];
      expect(of(null), [for (final m in own) m.key]);
      for (final one in others) {
        expect(of(one.chat.id), [for (final m in one.view.messages) m.key]);
      }
      for (final (i, one) in rows.indexed) {
        final older = rows.elementAtOrNull(i + 1);
        expect(
          one.startsWay,
          older?.way?.chat.id != one.way?.chat.id || older == null,
        );
      }
    }
  });
}
