// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The lines of the lanes, down to the single pixel of a screen.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:app_ui/src/lanes/app_lane_gutter.dart';
import 'package:app_ui/src/lanes/lane_geometry.dart';
import 'package:app_ui/src/lanes/lane_plan.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/lane_talk.dart';

/// Physical pixels for a selected, another and a single lane.
final _table = {
  1.0: (3, 1, 2),
  1.25: (4, 1, 3),
  1.5: (5, 2, 3),
  2.0: (6, 3, 4),
  3.0: (9, 4, 6),
};

/// What is on the screen, pixel by pixel.
final class Shot {
  Shot(this.width, this.height, this._data);

  final int width, height;
  final ByteData _data;

  int at(int x, int y) => _data.getUint32((y * width + x) * 4);

  /// How many pixels in the line [y] have this colour, one beside the other,
  /// around [x]. The ones beside them must have the [ground].
  int widthAt(int x, int y, int color, int ground) {
    if (at(x, y) != color) return 0;
    var left = x, right = x;
    while (at(left - 1, y) == color) {
      left--;
    }
    while (at(right + 1, y) == color) {
      right++;
    }
    return at(left - 1, y) == ground && at(right + 1, y) == ground
        ? right - left + 1
        : -1;
  }
}

int _rgba(Color color) {
  final argb = color.toARGB32();
  return ((argb << 8) | (argb >> 24)) & 0xFFFFFFFF;
}

void main() {
  void screen(
    WidgetTester tester,
    double ratio, [
    Size size = const Size(360, 640),
  ]) {
    tester.view
      ..devicePixelRatio = ratio
      ..physicalSize = size * ratio;
    addTearDown(tester.view.reset);
  }

  Future<Shot> shoot(WidgetTester tester, double ratio) async {
    final view = tester.renderObject<RenderBox>(find.byType(AppTimelineView));
    // The nearest layer, whatever it is.
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    return (await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & (view.size * ratio));
      final data = (await image.toByteData())!;
      final shot = Shot(image.width, image.height, data);
      image.dispose();
      return shot;
    }))!;
  }

  RowLane lane(
    int column, {
    LaneId? id,
    bool above = true,
    bool below = true,
    bool isNode = false,
    bool isStart = false,
    bool isEnd = false,
    int? forkFrom,
    int? mergeInto,
  }) => RowLane(
    lane: id ?? (column == 0 ? mainLane : thread(column)),
    column: column,
    above: above,
    below: below,
    isNode: isNode,
    isStart: isStart,
    isEnd: isEnd,
    forkFrom: forkFrom,
    mergeInto: mergeInto,
  );

  group('widths', () {
    test('are whole pixels, as in the table of the study', () {
      for (final MapEntry(key: ratio, value: (selected, other, single))
          in _table.entries) {
        final now = AppLaneWidths.usual.on(ratio);
        expect(
          (now.selected, now.other, now.single),
          (selected, other, single),
        );
      }
      // Never nothing, also on a screen that shrinks everything.
      expect(AppLaneWidths.usual.on(0.5).other, 1);
      final strong = AppLaneWidths.strong.on(1);
      expect((strong.selected, strong.other, strong.single), (4, 2, 3));
    });

    test('lie between whole pixels wherever the view is', () {
      final random = math.Random(4);
      for (var i = 0; i < 2000; i++) {
        final ratio = _table.keys.elementAt(random.nextInt(5));
        final pixels = 1 + random.nextInt(9);
        final origin = Offset(random.nextDouble() * 400, random.nextDouble());
        final grid = LaneGrid(ratio, origin);
        final at = random.nextDouble() * 100;
        for (final (middle, from) in [
          (grid.x(at, pixels), origin.dx),
          (grid.y(at, pixels), origin.dy),
        ]) {
          final edge = (middle + from) * ratio - pixels / 2;
          expect(edge, closeTo(edge.round(), 1e-6));
          expect((middle - at).abs(), lessThanOrEqualTo(0.5 / ratio + 1e-9));
        }
      }
    });

    for (final MapEntry(key: ratio, value: (selected, other, single))
        in _table.entries) {
      testWidgets('on a screen of $ratio', (tester) async {
        screen(tester, ratio);
        final rows = [
          for (var i = 9; i >= 0; i--)
            TalkRow(
              '$i',
              RowGraph([lane(0, isNode: true), lane(1)], own: mainLane),
              'text',
            ),
        ];
        final light = AppColors.light;
        Future<int> measured(int place, Color color, double y) async {
          final shot = await shoot(tester, ratio);
          final x = ((LaneTalk.start + place * 18) * ratio).floor();
          return shot.widthAt(
            x,
            (y * ratio).round(),
            _rgba(color),
            _rgba(light.window),
          );
        }

        final first = find.byType(AppLaneGutter);
        for (final chosen in [mainLane, thread(1)]) {
          await tester.pumpWidget(
            LaneTalk(rows: rows, columns: const [0, 1], selected: chosen),
          );
          await tester.pumpAndSettle();
          // The upper part of a row, away from its node.
          final y = tester.getTopLeft(first.at(3)).dy + 3;
          expect(
            await measured(0, light.accent, y),
            chosen == mainLane ? selected : other,
          );
          expect(
            await measured(1, light.lane1, y),
            chosen == mainLane ? other : selected,
          );
        }
        await tester.pumpWidget(LaneTalk(rows: rows, columns: const [0]));
        await tester.pumpAndSettle();
        final y = tester.getTopLeft(first.at(3)).dy + 3;
        expect(await measured(0, light.accent, y), single);
      });
    }

    testWidgets('are larger where the system asks for more contrast', (
      tester,
    ) async {
      screen(tester, 1);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final rows = [
        for (var i = 9; i >= 0; i--)
          TalkRow(
            '$i',
            RowGraph([lane(0, isNode: true), lane(1)], own: mainLane),
            'text',
          ),
      ];
      await tester.pumpWidget(LaneTalk(rows: rows, columns: const [0, 1]));
      await tester.pumpAndSettle();
      final shot = await shoot(tester, 1);
      final y = tester.getTopLeft(find.byType(AppLaneGutter).at(3)).dy + 3;
      final colors = AppColors.light;
      expect(
        [
          for (final (place, color) in [colors.accent, colors.lane1].indexed)
            shot.widthAt(
              (LaneTalk.start + place * 18).floor(),
              y.round(),
              _rgba(color),
              _rgba(colors.window),
            ),
        ],
        [4, 2],
      );
    });
  });
  _plans(lane);
  _seams(screen, shoot);
  _view(screen, shoot, lane);
}

class _Kept extends StatefulWidget {
  const _Kept();

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return const SizedBox();
  }
}

typedef _Lane = RowLane Function(
  int column, {
  LaneId? id,
  bool above,
  bool below,
  bool isNode,
  bool isStart,
  bool isEnd,
  int? forkFrom,
  int? mergeInto,
});

/// What is drawn, before anything is drawn.
void _plans(_Lane lane) {
  LanePlan plan(
    List<(List<RowLane>, (double, double)?)> rows, {
    List<int> columns = const [0, 1, 2],
  }) => LanePlan(
    [
      for (final (i, (lanes, silence)) in rows.indexed)
        LaneRowShape(
          top: i * 100,
          bottom: i * 100 + 100,
          node: i * 100 + 50,
          graph: RowGraph(lanes, own: lanes.firstWhere((l) => l.isNode).lane!),
          silence: silence,
        ),
    ],
    columns: columns,
    top: -40,
    bottom: 600,
    reach: 25,
  );
  Set<(int, double, double)> lines(LanePlan plan) => {
    for (final line in plan.lines)
      if (!line.isDashed) (line.place, line.from, line.to),
  };

  group('a plan', () {
    test('has one line for each lane, however many rows it passes', () {
      final now = plan([
        ([lane(0, isNode: true), lane(1, above: false, forkFrom: 0)], null),
        ([lane(0), lane(1, isNode: true)], null),
        (
          [
            lane(0),
            lane(1, isNode: true, below: false, isEnd: true, mergeInto: 0),
          ],
          null,
        ),
        ([lane(0, isNode: true)], null),
      ]);
      expect(lines(now), {(0, -40.0, 600.0), (1, 75.0, 250.0)});
      expect(
        [for (final bend in now.bends) (bend.from, bend.to, bend.node)],
        [(0, 1, 50), (1, 0, 250)],
      );
      expect(now.nodes, hasLength(4));
      expect(now.loose, isEmpty);
    });

    test('begins with a symbol, and leaves open what nobody knows', () {
      final now = plan([
        ([lane(0, above: false, isStart: true, isNode: true)], null),
        ([lane(0), lane(1, isNode: true, below: false)], null),
      ]);
      expect(now.nodes.first.isStart, isTrue);
      // Up to the first message, not beyond it.
      expect(lines(now), {(0, 50.0, 600.0), (1, 100.0, 150.0)});
      expect(now.loose.single.place, 1);
      expect(now.bends, isEmpty);
    });

    test('begins with a symbol beside the message of another lane too', () {
      // A draft took up a thread that had rested, and then somebody wrote in
      // the main lane.
      final now = plan([
        ([lane(0, isNode: true)], null),
        ([lane(0, isNode: true), lane(1, above: false, isStart: true)], null),
        ([lane(0), lane(1, isNode: true)], null),
      ]);
      final begins = now.nodes.where((node) => node.isStart).single;
      expect((begins.place, begins.at, begins.edge), (1, 150, null));
      expect(lines(now), contains((1, 150.0, 600.0)));
      // Also one that leaves a lane without a place here.
      final other = plan([
        (
          [lane(0), lane(3, isNode: true), lane(1, above: false, forkFrom: 3)],
          null,
        ),
        ([lane(0), lane(1, isNode: true)], null),
      ]);
      expect(other.nodes.where((node) => node.isStart).single.place, 1);
      expect(other.bends, isEmpty);
    });

    test('a bend that reaches into a silence has no dashes beside it', () {
      final now = LanePlan(
        [
          LaneRowShape(
            top: 0,
            bottom: 60,
            node: 50,
            graph: RowGraph([
              lane(0, isNode: true),
              lane(1, above: false, forkFrom: 0),
            ], own: mainLane),
          ),
          LaneRowShape(
            top: 60,
            bottom: 160,
            node: 130,
            graph: RowGraph([lane(0, isNode: true), lane(1)], own: mainLane),
            silence: (60, 100),
          ),
        ],
        columns: const [0, 1],
        top: -40,
        bottom: 600,
        reach: 25,
      );
      expect(
        [
          for (final line in now.lines)
            if (line.place == 1) (line.isDashed, line.from, line.to),
        ],
        [(true, 75.0, 100.0), (false, 100.0, 600.0)],
      );
    });

    test('is dashed where nobody wrote', () {
      final now = plan([
        ([lane(0, isNode: true), lane(1)], null),
        ([lane(0, isNode: true), lane(1)], (100.0, 140.0)),
      ]);
      expect(
        [
          for (final line in now.lines)
            if (line.isDashed) (line.place, line.from, line.to),
        ],
        [(0, 100.0, 140.0), (1, 100.0, 140.0)],
      );
      expect(now.passing(1, 120)!.isDashed, isTrue);
      expect(now.passing(1, 141)!.to, 600);
    });

    test('keeps what shares a place in one line', () {
      const all = RowLane(lane: null, column: 3, above: true, below: true);
      final now = plan(
        columns: const [0, 3],
        [
          ([lane(0, isNode: true), all], null),
          (
            [
              lane(0, isNode: true),
              const RowLane(
                lane: null,
                column: 3,
                above: true,
                below: true,
                isEnd: true,
                forkFrom: 0,
                mergeInto: 0,
              ),
            ],
            null,
          ),
        ],
      );
      expect(lines(now), {(0, -40.0, 600.0), (1, -40.0, 600.0)});
      expect(now.bends, hasLength(2));
    });

    test('ends at a row that knows nothing of its lane', () {
      final now = plan([
        ([lane(0, isNode: true), lane(1)], null),
        ([lane(0, isNode: true)], null),
      ]);
      expect(lines(now), {(0, -40.0, 600.0), (1, -40.0, 100.0)});
    });

    test('leaves out a lane that there is no room for yet', () {
      final now = plan(
        columns: const [0],
        [
          ([lane(0, isNode: true), lane(1, above: false, forkFrom: 0)], null),
          ([lane(0), lane(1, isNode: true)], null),
        ],
      );
      expect(lines(now), {(0, -40.0, 600.0)});
      expect(now.nodes, hasLength(1));
      expect(now.bends, isEmpty);
    });

    test('the bends into the tabs never cross', () {
      final random = math.Random(7);
      for (var i = 0; i < 500; i++) {
        final count = 1 + random.nextInt(4);
        final from = [for (var i = 0; i < count; i++) 31.0 + 18 * i];
        final isLeft = random.nextBool();
        var x = isLeft ? 0.0 : 31.0;
        final to = [
          for (var i = 0; i < count; i++)
            if (i == 0) from[0] else x += (isLeft ? 6 : 50) + random.nextInt(9),
        ];
        final levels = LaneGeometry.levels(from, to, 200);
        for (var a = 0; a < count; a++) {
          for (var b = a + 1; b < count; b++) {
            // Of two that go the same way: the level part of one may not meet
            // the straight parts of the other.
            bool meets(int one, int other) {
              final (left, right) = (
                math.min(from[one], to[one]),
                math.max(from[one], to[one]),
              );
              bool isIn(double x) => x > left && x < right;
              return isIn(from[other]) && levels[one] < levels[other] ||
                  isIn(to[other]) && levels[one] > levels[other];
            }

            if (from[a] == to[a] || from[b] == to[b]) continue;
            if (to[a] > from[a] != to[b] > from[b]) continue;
            expect(meets(a, b) || meets(b, a), isFalse, reason: '$from $to');
          }
        }
      }
    });
  });
}

/// Every border between two rows is looked at, at random places of the list.
void _seams(
  void Function(WidgetTester, double, [Size]) screen,
  Future<Shot> Function(WidgetTester, double) shoot,
) {
  testWidgets('no seam in 10,000 rows', (tester) async {
    const size = Size(280, 1600);
    const ratios = [1.0, 1.25, 1.5, 2.0, 3.0];
    final random = math.Random(11);
    final rows = randomTalk(10000);
    final indexOf = Map<RowGraph, int>.identity()
      ..addEntries([
        for (final (i, row) in rows.indexed) MapEntry(row.graph, i),
      ]);
    final controller = AppTimelineController();
    final seen = <String>{};
    final colors = AppColors.light;
    final ofPlace = [
      colors.accent,
      colors.lane1,
      colors.lane2,
      colors.textMuted,
    ];
    // Unselected, so that the thinnest lines are looked at.
    final talk = LaneTalk(
      rows: rows,
      columns: const [0, 1, 2, 3],
      controller: controller,
      selected: null,
      bottom: 0,
    );
    var page = 0, checked = 0;
    for (var at = rows.length - 1; at >= 0; page++) {
      final ratio = ratios[page % ratios.length];
      screen(tester, ratio, size);
      await tester.pumpWidget(talk);
      controller.show(rows[at].id);
      await tester.pump();
      // It glows for a moment.
      await tester.pump(AppDurations.glow * 2);
      await tester.pump(AppDurations.glow * 2);
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(
        (position.pixels + random.nextDouble() * 7).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      await tester.pump();
      final shot = await shoot(tester, ratio);
      var newest = at;
      for (final element in find.byType(AppLaneGutter).evaluate()) {
        final box = element.renderObject! as RenderLaneGutter;
        if (box.isAway) continue;
        final top = box.localToGlobal(Offset.zero).dy;
        final row = (element.widget as AppLaneGutter).row.graph!;
        final index = indexOf[row]!;
        final id = rows[index].id;
        // Clear of the symbols above and the button below.
        if (top < 70 || top > size.height - 90) continue;
        if (index < newest) newest = index;
        if (!seen.add(id)) continue;
        final border = (top * ratio).round();
        // Nodes and level parts lie inside of a row.
        for (final lane in row.lanes) {
          if (!lane.above) continue;
          // Of a bend the last part can still be a little round there.
          final older = rows.elementAtOrNull(index + 1)?.graph.lanes;
          final bends =
              older?.any(
                (l) => l.column == lane.column && l.forkFrom != null,
              ) ??
              false;
          final x = ((LaneTalk.start + 18 * lane.column) * ratio).floor();
          final color = _rgba(ofPlace[lane.column]);
          for (var y = bends ? border : border - 2; y <= border + 2; y++) {
            checked++;
            final found = [
              for (final by in [0, -1, 1]) shot.at(x + by, y),
            ];
            if (!found.contains(color)) {
              fail(
                'a seam above $id in ${lane.column} at $ratio, '
                '${y - border} from the border, after '
                '${rows.elementAtOrNull(index + 1)?.graph}: '
                '${found.map((c) => c.toRadixString(16))}',
              );
            }
          }
        }
      }
      at = newest == at ? at - 1 : newest;
      if (newest == 0) break;
    }
    // The oldest one has none above it.
    expect(seen.length, greaterThanOrEqualTo(rows.length - 1));
    expect(checked, greaterThan(100000));
  });
}

/// The view with its lanes.
void _view(
  void Function(WidgetTester, double, [Size]) screen,
  Future<Shot> Function(WidgetTester, double) shoot,
  _Lane lane,
) {
  TalkRow row(int i, List<RowLane> lanes, [String text = 'text']) => TalkRow(
    '$i',
    RowGraph(lanes, own: lanes.firstWhere((l) => l.isNode).lane!),
    text,
    isMine: i.isOdd,
  );

  /// A fork, a bend across another lane, an end and one that goes on.
  final talk = [
    row(0, [lane(0, above: false, isStart: true, isNode: true)]),
    row(1, [lane(0, isNode: true), lane(1, above: false, forkFrom: 0)]),
    row(2, [lane(0), lane(1, isNode: true)]),
    row(3, [
      lane(0, isNode: true),
      lane(1),
      lane(2, above: false, forkFrom: 0),
    ]),
    row(4, [lane(0), lane(1), lane(2, isNode: true)]),
    row(5, [
      lane(0),
      lane(1),
      lane(2, isNode: true, below: false, isEnd: true, mergeInto: 0),
    ]),
    row(6, [lane(0, isNode: true), lane(1)]),
    row(7, [lane(0), lane(1, isNode: true)]),
  ].reversed.toList();

  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      testWidgets('looks right, ${brightness.name} ${direction.name}', (
        tester,
      ) async {
        final folder = Platform.environment['PICTURES'];
        for (final ratio in _table.keys) {
          for (final chosen in [mainLane, thread(1)]) {
            screen(tester, ratio, const Size(300, 560));
            await tester.pumpWidget(
              LaneTalk(
                rows: talk,
                columns: const [0, 1, 2],
                selected: chosen,
                brightness: brightness,
                direction: direction,
                silentBefore: '6',
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            if (folder == null) continue;
            final layer =
                tester.binding.renderViews.single.debugLayer! as OffsetLayer;
            await tester.runAsync(() async {
              final image = await layer.toImage(
                Offset.zero & (const Size(300, 560) * ratio),
              );
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              File(
                '$folder/zoom-${brightness.name}-${direction.name}'
                '-${chosen.isMain ? 'main' : 'thread'}-$ratio.png',
              ).writeAsBytesSync(png!.buffer.asUint8List());
            });
          }
        }
      });
    }
  }

  testWidgets('a lane stops for a moment where a bend passes over it', (
    tester,
  ) async {
    screen(tester, 2);
    await tester.pumpWidget(LaneTalk(rows: talk, columns: const [0, 1, 2]));
    await tester.pumpAndSettle();
    final shot = await shoot(tester, 2);
    final colors = AppColors.light;
    // Down the second lane, in the row where the third one leaves the first.
    final gutter = find.byType(AppLaneGutter);
    final row = tester
        .widgetList<AppLaneGutter>(gutter)
        .toList()
        .indexWhere((g) => identical(g.row.graph, talk[4].graph));
    final place = tester.getRect(gutter.at(row));
    final x = ((LaneTalk.start + 18) * 2).floor();
    final seen = <int>[];
    for (var y = place.top * 2 + 2; y < place.bottom * 2 - 2; y++) {
      final color = shot.at(x, y.round());
      if (seen.lastOrNull != color) seen.add(color);
    }
    final (lane1, lane2, ground) = (
      _rgba(colors.lane1),
      _rgba(colors.lane2),
      _rgba(colors.window),
    );
    expect(seen, [lane1, ground, lane2, ground, lane1]);
  });

  testWidgets('a bend that is over leaves no gap behind', (tester) async {
    screen(tester, 2);
    final rows = [
      row(0, [lane(0, isNode: true), lane(1), lane(2)]),
      row(1, [
        lane(0),
        lane(1),
        lane(2, isNode: true, below: false, isEnd: true, mergeInto: 0),
      ]),
      for (var i = 2; i < 40; i++) row(i, [lane(0, isNode: true), lane(1)]),
    ].reversed.toList();
    await tester.pumpWidget(LaneTalk(rows: rows, columns: const [0, 1, 2]));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 2; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    // The message with which it ends, just above the middle of the symbols.
    final end = find.byWidgetPredicate(
      (w) => w is AppLaneGutter && identical(w.row.graph, rows[38].graph),
    );
    position.jumpTo(position.pixels - (tester.getCenter(end).dy - 48));
    await tester.pump();
    final shot = await shoot(tester, 2);
    final x = ((LaneTalk.start + 18) * 2).floor();
    expect(
      {for (var y = 63 * 2; y < 90 * 2; y++) shot.at(x, y)},
      {_rgba(AppColors.light.lane1)},
    );
  });

  testWidgets('has nothing of the lanes without them', (tester) async {
    screen(tester, 2);
    List<Type> all() => [
      for (final element in find.byWidgetPredicate((_) => true).evaluate())
        element.widget.runtimeType,
    ];
    await tester.pumpWidget(LaneTalk(rows: talk, columns: const []));
    await tester.pumpAndSettle();
    final without = all();
    expect(without.where((type) => '$type'.contains('Lane')), [LaneTalk]);
    // They come and go, and the list keeps its place.
    final list = tester.state(find.byType(Scrollable).first);
    await tester.pumpWidget(LaneTalk(rows: talk, columns: const [0, 1, 2]));
    await tester.pumpAndSettle();
    expect(find.byType(AppLaneField), findsNWidgets(2));
    expect(tester.state(find.byType(Scrollable).first), same(list));
    await tester.pumpWidget(LaneTalk(rows: talk, columns: const []));
    await tester.pumpAndSettle();
    expect(all(), without);
  });

  testWidgets('leads back to the start of a lane that has scrolled away', (
    tester,
  ) async {
    screen(tester, 2);
    final pressed = <LaneId>[];
    final rows = [
      for (var i = 60; i > 0; i--)
        row(i, [lane(0, isNode: true), lane(1), lane(2)]),
    ];
    for (final direction in TextDirection.values) {
      pressed.clear();
      await tester.pumpWidget(
        LaneTalk(
          rows: rows,
          columns: const [0, 1, 2],
          onPin: pressed.add,
          direction: direction,
        ),
      );
      await tester.pumpAndSettle();
      Offset at(int place) => Offset(
        direction == TextDirection.ltr
            ? LaneTalk.start + 18 * place
            : 360 - LaneTalk.start - 18 * place,
        52,
      );
      for (final place in [0, 1, 2]) {
        await tester.tapAt(at(place));
      }
      // The main lane began long ago: nobody is led away from here.
      expect(pressed, [thread(1), thread(2)]);
      // Below them nothing is pressed, and scrolling begins there as well.
      await tester.tapAt(at(1) + const Offset(0, 60));
      expect(pressed, hasLength(2));
      final before = tester.getTopLeft(find.byType(AppBubble).first).dy;
      await tester.dragFrom(at(1), const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(AppBubble).first).dy, isNot(before));
      expect(pressed, hasLength(2));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(1));
      await tester.pump();
      MouseCursor? cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      expect(cursor(), SystemMouseCursors.click);
      await mouse.moveTo(at(1) + const Offset(0, 80));
      await tester.pump();
      expect(cursor(), isNot(SystemMouseCursors.click));
      await mouse.removePointer();
    }
  });

  /// The line to each message lies at its height, and there are no others.
  Future<void> together(WidgetTester tester, String what) async {
    final shot = await shoot(tester, 1);
    final colors = AppColors.light;
    final tie = _rgba(Color.lerp(colors.window, colors.accent, 0.4)!);
    // The middle of the first line of its text.
    final view = tester.element(find.byType(AppTimelineView));
    final theme = AppTheme.of(view);
    final text = MediaQuery.textScalerOf(view).scale(AppTextSizes.body);
    final line = (theme.space(8) + theme.space(9) + text * 1.4) / 2;
    // Clear of the symbols above and the button below.
    final (top, end) = (80, shot.height - 50);
    final drawn = [
      for (var y = top; y < end; y++)
        if (shot.at(58, y) == tie) y + 0.5,
    ];
    final wanted = [
      for (final bubble in find.byType(AppBubbleLook).evaluate())
        if (tester.getRect(find.byWidget(bubble.widget)) case final place)
          place.top + math.min(place.height / 2, line),
    ];
    expect(drawn, isNotEmpty, reason: what);
    for (final y in drawn) {
      expect(wanted, contains(closeTo(y, 1.01)), reason: what);
    }
    for (final y in wanted) {
      if (y < top + 2 || y > end - 2) continue;
      expect(drawn, contains(closeTo(y, 1.01)), reason: what);
    }
  }

  testWidgets(
    'goes with its message in every frame of a fling, a window that '
    'changes and a larger text',
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
    (tester) async {
      screen(tester, 1);
      final rows = [
        for (var i = 80; i > 0; i--)
          row(i, [lane(0, isNode: true), lane(1)], 'word ' * (1 + i * 7 % 23)),
      ];
      await tester.pumpWidget(
        LaneTalk(rows: rows, columns: const [0, 1], bottom: 40),
      );
      await tester.pumpAndSettle();
      final list = find.byType(AppTimelineView);
      Future<void> frames(String what, [int count = 12]) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          await together(tester, '$what, frame $i');
        }
      }

      // Past the end and back: on iOS the messages follow the finger there.
      final finger = await tester.startGesture(tester.getCenter(list));
      for (var i = 0; i < 6; i++) {
        await finger.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
        await together(tester, 'pulled past the end $i');
      }
      await finger.up();
      await frames('back from there');
      await tester.fling(list, const Offset(0, 300), 6000);
      await frames('flung', 20);
      // A window that somebody pulls at its corner.
      for (final size in const [
        Size(340, 600),
        Size(420, 560),
        Size(700, 500),
        Size(360, 640),
      ]) {
        screen(tester, 1, size);
        await frames('window of $size', 3);
      }
      tester.platformDispatcher.textScaleFactorTestValue = 1.7;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      // One message can fill the view now: to where the next one begins.
      await tester.drag(list, const Offset(0, -150));
      await tester.pumpAndSettle();
      await together(tester, 'larger text');
    },
  );

  testWidgets('goes with its message, whatever moves it', (tester) async {
    screen(tester, 1);
    final controller = AppTimelineController();
    final rows = [
      for (var i = 60; i > 0; i--) row(i, [lane(0, isNode: true), lane(1)]),
    ];
    // One that grows by itself, as when its picture arrives. What is in a bubble
    // lies in a builder of its own, so nothing around the list is built or laid
    // out for it: only the row can tell the lanes.
    var extra = 0.0;
    late StateSetter grow;
    var pushed = 0.0;
    late StateSetter push;
    await tester.pumpWidget(
      LaneTalk(
        rows: rows,
        columns: const [0, 1],
        controller: controller,
        // It moves its message down in its row.
        above: (i) => i != 5
            ? null
            : LayoutBuilder(
                builder: (_, _) => StatefulBuilder(
                  builder: (context, setState) {
                    push = setState;
                    return SizedBox(height: pushed);
                  },
                ),
              ),
        below: (i) => switch (i) {
          3 => LayoutBuilder(
            builder: (_, _) => StatefulBuilder(
              builder: (context, setState) {
                grow = setState;
                return SizedBox(height: extra);
              },
            ),
          ),
          // It stays when it is far away, as a row in which somebody types.
          30 => const _Kept(),
          _ => null,
        },
      ),
    );
    await tester.pumpAndSettle();
    Future<void> check(String what) => together(tester, what);

    await check('at first');
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    // So little that no row comes or goes.
    position.jumpTo(7.4);
    await tester.pump();
    await check('scrolled a little');
    // Also so little that no other row comes or goes for it.
    for (final height in [4.0, 40.0]) {
      grow(() => extra = height);
      await tester.pump();
      await check('grown to $height');
    }
    push(() => pushed = 24);
    await tester.pump();
    await check('pushed down in its row');
    // Two lists around a fixed point, of which one is seen.
    controller.show('30');
    await tester.pump();
    await tester.pump(AppDurations.glow * 2);
    await tester.pump(AppDurations.glow * 2);
    await check('elsewhere');
    for (final by in [330.0, 60.0, 60.0, 900.0, -1900.0, 60.0, 60.0, 60.0]) {
      position.jumpTo(position.pixels + by);
      await tester.pump();
      await check('moved by $by');
    }
  });

  testWidgets('lies on whole pixels wherever the list comes to rest', (
    tester,
  ) async {
    screen(tester, 1);
    final controller = AppTimelineController();
    final rows = [
      for (var i = 40; i > 0; i--) row(i, [lane(0, isNode: true), lane(1)]),
    ];
    await tester.pumpWidget(
      LaneTalk(rows: rows, columns: const [0, 1], controller: controller),
    );
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final colors = AppColors.light;
    final tie = _rgba(Color.lerp(colors.window, colors.accent, 0.4)!);
    for (final by in [0.0, 0.25, 0.5, 0.75]) {
      position.jumpTo(100 + by);
      await tester.pump();
      final shot = await shoot(tester, 1);
      // Beside the last lane only the lines to the messages can be met: each
      // is one line of full colour, without a pale one beside it.
      final found = [
        for (var y = 80; y < 580; y++)
          if (shot.at(58, y) case final color
              when color != _rgba(colors.window))
            color,
      ];
      expect(found.length, greaterThan(5), reason: '$by');
      expect(found.toSet(), {tie}, reason: '$by');
    }
  });
}
