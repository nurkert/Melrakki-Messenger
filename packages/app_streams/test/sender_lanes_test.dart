// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:test/test.dart';

const _all = LaneFilter.all();
const _mainLane = LaneId.main();
LaneId _lane(String sender) => LaneId(LaneKind.sender, sender);

/// 'nsn' are three mails, the newest first, from `n`, `s` and `n`. A capital is
/// unread. The IDs count from the oldest, so that [older] ones are below zero.
List<SenderRow> _rows(String newestFirst, {int older = 0}) => [
  for (final (i, letter) in newestFirst.split('').indexed)
    (
      id: '${newestFirst.length - older - 1 - i}',
      sender: letter == '-' ? null : letter.toLowerCase(),
      isUnread: letter != letter.toLowerCase(),
    ),
];

String _look(SenderLanesState state) => [
  for (final id in state.ids)
    state
        .graphOf(id)!
        .lanes
        .map(
          (lane) =>
              '${lane.column}${lane.lane == null ? '*' : ''}'
              '${lane.above ? '^' : ''}${lane.below ? 'v' : ''}'
              '${lane.isNode ? 'o' : ''}${lane.isStart ? 's' : ''}'
              '${lane.forkFrom == null ? '' : 'f'}',
        )
        .join(' '),
].join(' | ');

void main() {
  SenderLanes lanes({int places = 4}) => SenderLanes(places: places);

  test('with one address there is nothing of all this', () {
    final state = lanes().next(_rows('nnn'), _all, hasOlder: true);
    expect(state.tabs, isEmpty);
    expect(state.columns, isEmpty);
    expect(state.graphOf('1'), isNull);
    expect(state.ids, ['2', '1', '0']);
    expect(lanes().next(const [], _all, hasOlder: false).sender, isNull);
  });

  test('an address that wrote once stands in the main lane', () {
    final state = lanes().next(_rows('nsnn'), _all, hasOlder: false);
    expect(state.tabs, isEmpty);
    final more = lanes().next(_rows('nsnnbb'), _all, hasOlder: false);
    expect(more.tabs.map((tab) => tab.sender), ['n', 'b']);
    expect(more.laneOf('4'), _mainLane);
  });

  test('the main lane has the most of the newest mails', () {
    final old = 's' * 60;
    final state = lanes().next(_rows('nnsnn$old'), _all, hasOlder: false);
    expect(state.sender, 's');
    final now = lanes().next(_rows('${'n' * 20}$old'), _all, hasOlder: false);
    expect(now.sender, 'n');
    // As many of both: who wrote last.
    expect(lanes().next(_rows('snns'), _all, hasOlder: false).sender, 's');
  });

  test('a lane branches off at the mail before its first one', () {
    final state = lanes().next(_rows('nsnsn'), _all, hasOlder: false);
    expect(
      _look(state),
      '0^vo 1^v | 0^v 1^vo | 0^vo 1^v | 0^v 1^vo | 0vos 1vf',
    );
    // Nothing of the main lane is before it.
    final first = lanes().next(_rows('nnss'), _all, hasOlder: false);
    expect(_look(first), '0^vo 1^v | 0^vo 1^v | 0^v 1^vo | 0vs 1vos');
  });

  test('while older mails can come, every line runs up to the oldest', () {
    final state = lanes().next(_rows('nsns'), _all, hasOlder: true);
    expect(_look(state), '0^vo 1^v | 0^v 1^vo | 0^vo 1^v | 0^v 1^vo');
  });

  test('a lane that is found in older mails moves none that is there', () {
    final all = lanes();
    final before = all.next(_rows('nsnbb'), _all, hasOlder: true);
    final graphs = {for (final id in before.ids) id: before.graphOf(id)};
    final rows = _rows('nsnbbsns', older: 3);
    final after = all.next(rows, _all, hasOlder: true);
    for (final MapEntry(:key, :value) in graphs.entries) {
      expect(after.graphOf(key), value, reason: key);
    }
    expect(after.tabs.map((tab) => tab.sender), ['n', 'b', 's']);
    expect(after.laneOf('3'), _mainLane);
    expect(after.laneOf('-1'), _lane('s'));
    final line = after.graphOf('-1')!.lanes.last;
    expect((line.below, line.isEnd), (false, false));
    // Its next mail takes them all along.
    final next = all.next(
      [(id: '5', sender: 's', isUnread: false), ...rows],
      _all,
      hasOlder: true,
    );
    expect(next.laneOf('3'), _lane('s'));
    expect(next.graphOf('0')!.lanes, hasLength(3));
  });

  test('looking at one lane takes its mails along too', () {
    final all = lanes()..next(_rows('nsnbb'), _all, hasOlder: true);
    final rows = _rows('nsnbbsns', older: 3);
    all.next(rows, _all, hasOlder: true);
    final only = all.next(rows, LaneFilter.only(_lane('s')), hasOlder: true);
    expect(only.ids, ['3', '-1', '-3']);
    expect(only.single!.sender, 's');
    expect(only.columns, [2]);
    expect(only.tabs, hasLength(3));
  });

  test('the main lane and the columns stay, whatever arrives', () {
    final all = lanes()..next(_rows('nsns'), _all, hasOlder: false);
    final state = all.next(_rows('${'s' * 40}bbnsns'), _all, hasOlder: false);
    expect(state.sender, 'n');
    expect(state.tabs.map((tab) => (tab.sender, tab.column)), [
      ('n', 0),
      ('s', 1),
      ('b', 2),
    ]);
    // Without any mail it cannot be the main lane.
    expect(
      all.next(_rows('ssbb', older: -99), _all, hasOlder: false).sender,
      's',
    );
  });

  test('more lanes than places share the last one', () {
    SenderLanesState of(int places) =>
        lanes(places: places).next(_rows('nnnnaaabbcc'), _all, hasOlder: false);
    expect(of(4).tabs.map((tab) => tab.isShared), everyElement(isFalse));
    final three = of(3);
    expect(three.columns, [0, 1, 2]);
    expect(
      {for (final tab in three.tabs) tab.sender: tab.isShared},
      {'n': false, 'a': false, 'b': true, 'c': true},
    );
    // One line for both.
    expect(three.graphOf('10')!.lanes.map((lane) => lane.column), [0, 1, 2]);
    expect(three.graphOf('10')!.lanes.last.lane, isNull);
  });

  test('a lane that begins later stands further inside', () {
    final state = lanes().next(_rows('nnnbbnaan'), _all, hasOlder: false);
    expect(state.tabs.map((tab) => tab.sender), ['n', 'b', 'a']);
  });

  test('an own mail stays where it stood when its answer is known later', () {
    final all = lanes();
    final now = all.next(_rows('-nnss'), _all, hasOlder: true);
    expect(now.laneOf('4'), _mainLane);
    // An older page has the mail that it answers.
    final later = all.next(
      [(id: '4', sender: 's', isUnread: false), ..._rows('nnss')],
      _all,
      hasOlder: true,
    );
    expect(later.laneOf('4'), _mainLane);
  });

  test('the tabs have every unread mail, also of who has none', () {
    final state = lanes().next(_rows('NsSX-Nn'), _all, hasOlder: false);
    expect(
      {for (final tab in state.tabs) tab.sender: tab.unread},
      {'n': 3, 's': 1},
    );
  });

  test('a lane that is gone shows all others again', () {
    final all = lanes()..next(_rows('nnss'), _all, hasOlder: false);
    final only = LaneFilter.only(_lane('s'));
    expect(all.next(_rows('nnss'), only, hasOlder: false).ids, ['1', '0']);
    final rows = _rows('nnss').take(2).toList();
    final state = all.next(rows, only, hasOlder: false);
    expect(state.filter.isAll, isTrue);
    expect(state.ids, hasLength(2));
  });

  test('random histories are as in a simple model', () {
    for (var seed = 0; seed < 2000; seed++) {
      _run(seed);
    }
  });
}

/// Says for each mail in which lane it stands, mail by mail, and nothing else.
final class _Model {
  _Model(List<SenderRow> rows) {
    for (final row in rows) {
      if (row.sender case final sender?) (mails[sender] ??= {}).add(row.id);
    }
    lanes = {
      for (final MapEntry(:key, :value) in mails.entries)
        if (value.length > 1) key,
    };
  }

  final mails = <String, Set<String>>{};
  late Set<String> lanes;

  /// Mails that stay in the main lane though their address has one.
  final left = <String>{};

  void arrive(SenderRow row) {
    final own = mails[row.sender!] ??= {};
    own.add(row.id);
    if (own.length > 1) lanes.add(row.sender!);
    left.removeAll(own);
  }

  void page(List<SenderRow> rows) {
    final before = {
      for (final MapEntry(:key, :value) in mails.entries) key: {...value},
    };
    for (final row in rows) {
      (mails[row.sender!] ??= {}).add(row.id);
    }
    for (final MapEntry(:key, :value) in mails.entries) {
      if (value.length > 1 && lanes.add(key)) left.addAll(before[key] ?? {});
    }
  }

  void remove(SenderRow row) => mails[row.sender!]!.remove(row.id);

  LaneId of(SenderRow row, String main) =>
      row.sender == main || !lanes.contains(row.sender) || left.contains(row.id)
      ? _mainLane
      : _lane(row.sender!);
}

void _run(int seed) {
  final random = Random(seed);
  var newest = 0, oldest = 0;
  final names = 'nsbaxy'.substring(0, 2 + random.nextInt(5)).split('');
  String who() => names[min(random.nextInt(8), names.length - 1)];
  SenderRow mail(int id) =>
      (id: '$id', sender: who(), isUnread: random.nextBool());
  var rows = [for (var i = random.nextInt(12); i >= 0; i--) mail(newest++)]
      .reversed
      .toList();
  final model = _Model(rows);
  final places = 2 + random.nextInt(3);
  final lanes = SenderLanes(places: places);
  var hasOlder = true;
  var filter = _all;
  var state = lanes.next(rows, filter, hasOlder: hasOlder);
  final main = state.sender!;
  final columns = <String, int>{};

  for (var step = 0; step < 30; step++) {
    final reason = 'seed $seed, step $step';
    final before = {for (final id in state.ids) id: state.graphOf(id)};
    var isPage = false;
    switch (random.nextInt(6)) {
      case 0 || 1:
        final row = mail(newest++);
        rows = [row, ...rows];
        model.arrive(row);
      case 2 when hasOlder:
        final page = [
          for (var i = random.nextInt(6); i >= 0; i--) mail(--oldest),
        ];
        rows = [...rows, ...page];
        model.page(page);
        isPage = true;
      case 3 when random.nextInt(4) == 0:
        hasOlder = false;
      case 4:
        final row = rows[random.nextInt(rows.length)];
        // Without one it begins anew, which a test of its own looks at.
        if (row.sender == main && model.mails[main]!.length == 1) continue;
        rows = [...rows]..remove(row);
        model.remove(row);
      case 5 when state.tabs.isNotEmpty:
        filter = state.filter.isAll
            ? LaneFilter.only(
                state.tabs[random.nextInt(state.tabs.length)].lane,
              )
            : _all;
        model.left.clear();
      default:
        continue;
    }
    state = lanes.next(rows, filter, hasOlder: hasOlder);
    if (state.filter != filter) {
      // The only one that was shown is gone.
      expect(state.filter.isAll, isTrue, reason: reason);
      filter = state.filter;
    }
    expect(state.sender, main, reason: reason);
    final open = {
      for (final name in model.lanes)
        if (name != main && model.mails[name]!.isNotEmpty) name,
    };
    expect(
      {for (final tab in state.tabs.skip(1)) tab.sender},
      open,
      reason: reason,
    );
    if (open.isEmpty) {
      expect(state.ids, [for (final row in rows) row.id], reason: reason);
      continue;
    }
    for (final tab in state.tabs) {
      expect(columns[tab.sender] ??= tab.column, tab.column, reason: reason);
      expect(
        tab.isShared ||
            state.tabs.where((one) => one.column == tab.column).length == 1,
        isTrue,
        reason: reason,
      );
    }
    expect(
      state.tabs.fold(0, (sum, tab) => sum + tab.unread),
      rows.where((row) => row.isUnread).length,
      reason: reason,
    );
    // Where each mail stands, and which of them are shown.
    final shown = [
      for (final row in rows)
        if (filter.shows(model.of(row, main))) row,
    ];
    expect(state.ids, [for (final row in shown) row.id], reason: reason);
    RowGraph? newer;
    for (final row in shown) {
      final graph = state.graphOf(row.id)!;
      expect(graph.own, model.of(row, main), reason: reason);
      expect(
        graph.lanes.where((lane) => lane.isNode),
        hasLength(1),
        reason: reason,
      );
      expect(
        graph.lanes.every((lane) => state.columns.contains(lane.column)),
        isTrue,
        reason: reason,
      );
      // No line is cut between two rows.
      if (newer != null) {
        expect(
          {
            for (final lane in graph.lanes)
              if (lane.below) lane.column,
          },
          {
            for (final lane in newer.lanes)
              if (lane.above) lane.column,
          },
          reason: reason,
        );
      }
      newer = graph;
    }
    expect(
      newer?.lanes.any((lane) => lane.above) ?? hasOlder,
      hasOlder,
      reason: reason,
    );
    if (isPage && filter.isAll) {
      for (final MapEntry(:key, :value) in before.entries) {
        // Without lanes before, the main one had no line either.
        if (value != null) expect(state.graphOf(key), value, reason: reason);
      }
    }
  }
}
