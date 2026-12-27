// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../layers/app_split.dart';
import '../theme/app_theme.dart';
import 'app_lane_gutter.dart';
import 'app_lane_lines.dart';
import 'app_lane_look.dart';
import 'app_lane_symbol.dart';
import 'lane_colors.dart';
import 'lane_geometry.dart';
import 'lane_plan.dart';

/// What the rows of one view tell its lanes.
///
/// The list has a layer of its own, so whoever draws beside it hears from here
/// when a row comes, goes or is laid out, and from the scrolling otherwise.
final class LaneRows extends ChangeNotifier {
  final _rows = <RenderLaneGutter>{};

  /// What is drawn in this frame, for what lies above the list.
  _Drawing? _drawing;

  final _letters = LaneLetters();

  void add(RenderLaneGutter row) {
    _rows.add(row);
    notifyListeners();
  }

  void remove(RenderLaneGutter row) {
    _rows.remove(row);
    notifyListeners();
  }

  void changed() => notifyListeners();

  @override
  void dispose() {
    _drawing = null;
    _letters.dispose();
    super.dispose();
  }
}

/// Draws the lanes of a conversation, from the symbols at the upper edge down
/// into the tabs: once behind the list, and once above it for what does not move
/// with the rows. Both lie beside the list and never around it, so it keeps its
/// place when the first lane comes.
///
/// They are drawn anew in every frame in which the rows move. So each lane is
/// one line across all of them, and everything lies on whole pixels of the
/// screen wherever the list comes to rest. Only the rows that are there are
/// asked.
class AppLaneField extends LeafRenderObjectWidget {
  const AppLaneField({
    super.key,
    required this.lanes,
    required this.rows,
    required this.scroll,
    required this.topPadding,
    required this.bottomPadding,
    this.isAbove = false,
  });

  final AppLaneLines lanes;
  final LaneRows rows;

  /// Of the list with the rows.
  final Listenable scroll;

  /// What floats above the messages at both edges.
  final double topPadding, bottomPadding;

  /// Whether it lies above the list, and not behind it.
  final bool isAbove;

  LaneLook _look(BuildContext context) => LaneLook(
    theme: AppTheme.of(context),
    ratio: MediaQuery.devicePixelRatioOf(context),
    widths: MediaQuery.highContrastOf(context)
        ? AppLaneWidths.strong
        : AppLaneWidths.usual,
    isRtl: Directionality.of(context) == TextDirection.rtl,
    symbol: AppSplit.isNarrow(context) ? 20 : 22,
    pin: AppSplit.isNarrow(context) ? 16 : 20,
    letters: DefaultTextStyle.of(context).style,
  );

  @override
  RenderLaneField createRenderObject(BuildContext context) => RenderLaneField(
    lanes,
    _look(context),
    topPadding,
    bottomPadding,
    rows,
    scroll,
    isAbove: isAbove,
  );

  @override
  void updateRenderObject(BuildContext context, RenderLaneField renderObject) =>
      renderObject.update(lanes, _look(context), topPadding, bottomPadding);
}

/// How everything looks here.
@immutable
final class LaneLook {
  const LaneLook({
    required this.theme,
    required this.ratio,
    required this.widths,
    required this.isRtl,
    required this.symbol,
    required this.pin,
    required this.letters,
  });

  final AppThemeData theme;
  final double ratio;
  final AppLaneWidths widths;
  final bool isRtl;

  /// The size of the symbol where a lane begins, and of one that waits at the
  /// upper edge.
  final double symbol, pin;
  final TextStyle letters;
}

class RenderLaneField extends RenderBox implements MouseTrackerAnnotation {
  RenderLaneField(
    this._lanes,
    this._look,
    this._top,
    this._bottom,
    this._rows,
    Listenable scroll, {
    required this.isAbove,
  }) : _moves = Listenable.merge([_rows, scroll]);

  // The same as long as this is there.
  final LaneRows _rows;
  final Listenable _moves;
  final bool isAbove;

  AppLaneLines _lanes;
  LaneLook _look;
  double _top, _bottom;

  /// The symbols at the upper edge as they were drawn last.
  var _pins = <(Offset, LaneId)>[];

  /// Whether the pointer was on one of [_pins] last.
  var _isOnPin = false;

  late final _tap = TapGestureRecognizer(debugOwner: this)
    ..onTapUp = _onTap
    ..onSecondaryTapUp = _onMenu;

  /// Where the lines are, for the pointer.
  LanePlan? _plan;

  void update(AppLaneLines lanes, LaneLook look, double top, double bottom) {
    if (attached && lanes.look != _lanes.look) {
      _lanes.look?.removeListener(markNeedsPaint);
      lanes.look?.addListener(markNeedsPaint);
    }
    if (attached && lanes.tabs != _lanes.tabs) {
      _lanes.tabs?.removeListener(markNeedsPaint);
      lanes.tabs?.addListener(markNeedsPaint);
    }
    _lanes = lanes;
    _look = look;
    _top = top;
    _bottom = bottom;
    // The rows know something new too.
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _moves.addListener(markNeedsPaint);
    _lanes.tabs?.addListener(markNeedsPaint);
    _lanes.look?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _moves.removeListener(markNeedsPaint);
    _lanes.tabs?.removeListener(markNeedsPaint);
    _lanes.look?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  // The symbols at the upper edge can be pressed.

  static const _reach = 22.0;

  LaneId? _pinAt(Offset position) {
    if (_lanes.onPin == null) return null;
    for (final (at, lane) in _pins) {
      if ((position.dx - at.dx).abs() <= _lanes.gap / 2 &&
          (position.dy - at.dy).abs() <= _reach) {
        return lane;
      }
    }
    return null;
  }

  /// The lane whose line is close to [position]. The pointer need not hit a line
  /// that is one pixel wide. Lanes that share one have no line that is theirs.
  LaneId? _lineAt(Offset position) {
    final plan = _plan;
    if (plan == null || !isAbove) return null;
    if (position.dy < math.max(_top, _lanes.top)) return null;
    final from = _look.isRtl ? size.width - position.dx : position.dx;
    final place = ((from - _lanes.start) / _lanes.gap).round();
    if (place < 0 || place >= _lanes.columns.length) return null;
    final away = (from - _lanes.start - place * _lanes.gap).abs();
    return away > _lineReach
        ? null
        : plan.passing(place, position.dy)?.lane.lane;
  }

  static const _lineReach = 7.0;

  /// What lies below hears of it too: scrolling begins at a symbol as well.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    _isOnPin = _pinAt(position) != null;
    if (_isOnPin || _lineAt(position) != null) {
      result.add(BoxHitTestEntry(this, position));
    }
    return false;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerHoverEvent) {
      _lanes.look?.rest(_lineAt(entry.localPosition));
    }
    if (event is! PointerDownEvent) return;
    _lanes.look?.end();
    if (event.buttons == kSecondaryButton
        ? _lanes.onMenu != null
        : _pinAt(entry.localPosition) != null) {
      _tap.addPointer(event);
    }
  }

  void _onMenu(TapUpDetails details) {
    final at = details.globalPosition;
    final position = globalToLocal(at);
    if (_pinAt(position) ?? _lineAt(position) case final lane?) {
      _lanes.onMenu?.call(lane, at & Size.zero);
    }
  }

  void _onTap(TapUpDetails details) {
    final lane = _pinAt(globalToLocal(details.globalPosition));
    if (lane != null) _lanes.onPin?.call(lane);
  }

  @override
  MouseCursor get cursor =>
      _isOnPin ? SystemMouseCursors.click : MouseCursor.defer;
  @override
  PointerEnterEventListener? get onEnter => null;
  @override
  PointerExitEventListener? get onExit => (_) {
    _isOnPin = false;
    _lanes.look?.rest(null);
  };
  @override
  bool get validForMouseTracker => attached;

  // Drawing.

  /// Runs while lanes are worked out and drawn.
  @visibleForTesting
  static Stopwatch? clock;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    clock?.start();
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    if (isAbove) {
      // The other one was drawn just before: both lie in one layer.
      final drawing = _rows._drawing ?? _Drawing(this, _planned());
      _pins = drawing.above(context.canvas);
      _plan = drawing.plan;
      _rows._drawing = null;
    } else {
      _rows._drawing = _Drawing(this, _planned())..behind(context.canvas);
    }
    context.canvas.restore();
    clock?.stop();
  }

  /// Where this stands when nothing around it moves. Lines that were drawn for
  /// a place on the way of a page would be blurred when it has arrived.
  Offset get _rest {
    var at = Offset.zero;
    for (RenderObject? up = this; up != null; up = up.parent) {
      if (up.parentData case BoxParentData(:final offset)) at += offset;
    }
    return at;
  }

  LanePlan _planned() {
    final shapes = <LaneRowShape>[];
    // Above this and the list, which begin at the same corner.
    final view = parent!;
    // The last one of each list whose place was asked for.
    final known = <(RenderLaneGutter, double)>[];
    double topOf(RenderLaneGutter row) {
      for (final (other, top) in known) {
        if (row.below(other) case final by?) return top + by;
      }
      final top = row.localToGlobal(Offset.zero, ancestor: view).dy;
      known.add((row, top));
      return top;
    }

    for (final row in _rows._rows) {
      if (row.isAway) continue;
      final top = topOf(row);
      final bottom = top + row.size.height;
      // A bend can reach into the next row.
      if (bottom < -_near || top > size.height + _near) continue;
      final marks = row.marks;
      shapes.add(
        LaneRowShape(
          top: top,
          bottom: bottom,
          node: top + marks.node,
          graph: row.row.graph,
          hasNode: row.row.hasNode,
          edge: marks.edge,
          silence: switch (marks.silence) {
            (final from, final to) => (top + from, top + to),
            null => null,
          },
        ),
      );
    }
    shapes.sort((a, b) => a.top.compareTo(b.top));
    return LanePlan(
      shapes,
      columns: _lanes.columns,
      top: -_near,
      bottom: size.height + _near,
      reach: LaneGeometry.below + 2 * LaneGeometry.cornerFor(_lanes.gap),
    );
  }

  static const _near = 40.0;
}

/// One picture of the lanes.
final class _Drawing {
  _Drawing(this.field, this.plan)
    : lanes = field._lanes,
      look = field._look,
      size = field.size,
      grid = LaneGrid(field._look.ratio, field._rest);

  final RenderLaneField field;
  final LanePlan plan;
  final AppLaneLines lanes;
  final LaneLook look;
  final Size size;
  final LaneGrid grid;

  late final widths = look.widths.on(look.ratio);
  late final corner = LaneGeometry.cornerFor(lanes.gap);
  final _fill = Paint();
  final _pen = Paint()..style = PaintingStyle.stroke;

  Color get ground => look.theme.colors.window;

  Color _colorOf(RowLane lane) {
    final color = look.theme.laneColor(lane.lane == null ? null : lane.column);
    final looked = lanes.look?.lane;
    final isIn =
        looked == null ||
        looked == lane.lane ||
        lane.lane == null && lanes.isShared(looked);
    return isIn ? color : Color.lerp(ground, color, AppLaneLook.faded)!;
  }

  bool _isSelected(RowLane lane) =>
      lanes.columns.length > 1 && lanes.isSelected(lane);

  int _pixelsOf(RowLane lane) => lanes.columns.length < 2
      ? widths.single
      : _isSelected(lane)
      ? widths.selected
      : widths.other;

  /// The middle of a place, before it is moved to whole pixels.
  double _at(int place) {
    final from = lanes.start + place * lanes.gap;
    return look.isRtl ? size.width - from : from;
  }

  double _x(int place, int pixels) => grid.x(_at(place), pixels);

  double _levelOf(LaneBend bend) =>
      grid.y(bend.node + LaneGeometry.below + corner, _pixelsOf(bend.lane));

  /// The middle of the symbols that wait at the upper edge.
  double get _pinned => math.max(field._top, lanes.top) + look.pin / 2 + 2;

  /// The lines hang from these symbols. Nothing of them shows between what
  /// floats above.
  late final bool _hangs = Iterable<int>.generate(lanes.columns.length)
      .any((place) => plan.passing(place, _pinned) != null);

  /// The nearer one lies above where two leave the same message.
  late final List<LaneBend> _bends = [
    for (final bend in plan.bends)
      // What is left of a lane that ended above the edge would hang in the air.
      if (!_hangs || !bend.isEnd || bend.node >= _pinned) bend,
  ]..sort((a, b) => (b.to - b.from).abs() - (a.to - a.from).abs());

  void behind(Canvas canvas) {
    if (_hangs) {
      canvas.clipRect(
        Rect.fromLTRB(0, grid.edge(_pinned), size.width, size.height),
      );
    }
    for (final node in plan.nodes) {
      _tie(canvas, node);
    }
    for (final bend in _bends) {
      _bend(canvas, bend);
    }
    final lines = [...plan.lines]..sort((a, b) => _rank(a) - _rank(b));
    for (final line in lines) {
      _line(canvas, line);
    }
    for (final node in plan.loose) {
      _loose(canvas, node);
    }
    for (final node in plan.nodes) {
      _node(canvas, node);
    }
  }

  /// The main lane above the others, the chosen one above all.
  int _rank(LaneLine line) => _isSelected(line.lane)
      ? 2
      : line.place == 0
      ? 1
      : 0;

  void _tie(Canvas canvas, LaneNode node) {
    final edge = node.edge;
    if (edge == null) return;
    final pixels = math.max(1, (LaneGeometry.tie * look.ratio).floor());
    final half = pixels / look.ratio / 2;
    final y = grid.y(node.at, pixels);
    final x = _at(node.place);
    canvas.drawRect(
      Rect.fromLTRB(math.min(x, edge), y - half, math.max(x, edge), y + half),
      _fill
        ..color = Color.lerp(
          ground,
          _colorOf(node.lane),
          LaneGeometry.tieShare,
        )!,
    );
  }

  Paint _penFor(RowLane lane) => _pen
    ..color = _colorOf(lane)
    ..strokeWidth = _pixelsOf(lane) / look.ratio;

  void _bend(Canvas canvas, LaneBend bend) {
    final pixels = _pixelsOf(bend.lane);
    final level = _levelOf(bend);
    _curve(
      canvas,
      bend.lane,
      _x(bend.from, pixels),
      bend.node,
      _x(bend.to, pixels),
      // The line begins above this, so that nothing shows between them.
      bend.node + LaneGeometry.below + 2 * corner + 2 / look.ratio,
      level: level,
      corner: corner,
    );
  }

  void _curve(
    Canvas canvas,
    RowLane lane,
    double from,
    double top,
    double to,
    double bottom, {
    required double level,
    required double corner,
  }) {
    Path path({bool isRoundOnly = false}) => LaneGeometry.bend(
      from,
      top,
      to,
      bottom,
      level: level,
      corner: corner,
      isRoundOnly: isRoundOnly,
    );
    canvas.drawPath(path(), _penFor(lane));
    if (_pixelsOf(lane) > 1) return;
    canvas.drawPath(
      path(isRoundOnly: true),
      _penFor(lane)..strokeWidth = (1 + LaneGeometry.round) / look.ratio,
    );
  }

  void _line(Canvas canvas, LaneLine line) {
    final pixels = _pixelsOf(line.lane);
    final x = _x(line.place, pixels);
    final half = pixels / look.ratio / 2;
    _fill.color = _colorOf(line.lane);
    void piece(double from, double to) {
      final top = grid.edge(from), bottom = grid.edge(to);
      if (bottom <= top) return;
      canvas.drawRect(Rect.fromLTRB(x - half, top, x + half, bottom), _fill);
    }

    final from = math.max(line.from, -1.0);
    final to = math.min(line.to, size.height + 1);
    if (line.isDashed) return _dashes(from, to, piece);
    var at = from;
    for (final (cut, end) in _cuts[line.place] ?? const <(double, double)>[]) {
      if (end <= at || cut >= to) continue;
      piece(at, cut);
      at = end;
    }
    piece(at, to);
  }

  /// Whole pixels, the same distance everywhere, and a gap at both ends.
  void _dashes(double from, double to, void Function(double, double) piece) {
    double whole(double length) =>
        math.max(1, (length * look.ratio).round()) / look.ratio;
    final dash = whole(LaneGeometry.dash);
    final gap = whole(LaneGeometry.period - LaneGeometry.dash);
    final count = math.max(1, ((to - from - gap) / (dash + gap)).floor());
    final length = count * (dash + gap) - gap;
    final first = grid.edge((from + to - length) / 2);
    for (var i = 0; i < count; i++) {
      final at = first + i * (dash + gap);
      piece(at, at + dash);
    }
  }

  /// Where a bend passes over a lane, that one stops for a moment.
  late final Map<int, List<(double, double)>> _cuts = () {
    final cuts = <int, List<(double, double)>>{};
    for (final bend in _bends) {
      final level = _levelOf(bend);
      final half = _pixelsOf(bend.lane) / look.ratio / 2 + LaneGeometry.bridge;
      for (
        var place = math.min(bend.from, bend.to) + 1;
        place < math.max(bend.from, bend.to);
        place++
      ) {
        (cuts[place] ??= []).add((level - half, level + half));
      }
    }
    for (final list in cuts.values) {
      list.sort((a, b) => a.$1.compareTo(b.$1));
    }
    return cuts;
  }();

  /// Nobody knows whether the lane goes on: it fades into dots.
  void _loose(Canvas canvas, LaneNode node) {
    final pixels = _pixelsOf(node.lane);
    final x = _x(node.place, pixels);
    final width = pixels / look.ratio;
    _fill.color = _colorOf(node.lane);
    for (var i = 0; i < 3; i++) {
      final y = grid.edge(node.at + LaneGeometry.node + 4 + i * 5);
      canvas.drawRect(
        Rect.fromLTWH(x - width / 2, y, width, math.max(width, 1.5)),
        _fill,
      );
    }
  }

  void _node(Canvas canvas, LaneNode node) {
    final pixels = _pixelsOf(node.lane);
    final center = Offset(_x(node.place, pixels), grid.y(node.at, pixels));
    final color = _colorOf(node.lane);
    if (node.isStart) {
      return paintLaneSymbol(
        canvas,
        lanes.symbolOf(node.lane.lane),
        center,
        look.symbol,
        color: color,
        ink: look.theme.onLane(color),
        style: look.letters,
        letters: field._rows._letters,
        ground: ground,
        rim: LaneGeometry.symbolRim,
      );
    }
    canvas
      ..drawCircle(
        center,
        LaneGeometry.node + LaneGeometry.nodeRim,
        _fill..color = ground,
      )
      ..drawCircle(center, LaneGeometry.node, _fill..color = color);
  }

  /// Draws what does not move with the rows, and says where the symbols are.
  List<(Offset, LaneId)> above(Canvas canvas) {
    _ends(canvas);
    final pins = <(Offset, LaneId)>[];
    final y = _pinned;
    for (var place = 0; place < lanes.columns.length; place++) {
      final line = plan.passing(place, y);
      if (line == null) continue;
      final lane = line.lane;
      final pixels = _pixelsOf(lane);
      final center = Offset(_x(place, pixels), grid.y(y, pixels));
      final color = _colorOf(lane);
      paintLaneSymbol(
        canvas,
        lanes.symbolOf(lane.lane),
        center,
        look.pin,
        color: color,
        ink: look.theme.onLane(color),
        style: look.letters,
        letters: field._rows._letters,
        ground: ground,
        rim: LaneGeometry.pinRim,
      );
      if (lane.lane case final id? when !id.isMain) pins.add((center, id));
    }
    return pins;
  }

  /// The messages fade out above the bends, and the lanes run on into their
  /// tabs.
  void _ends(Canvas canvas) {
    final tabs = lanes.tabs?.tabs;
    if (tabs == null || lanes.tabOf.isEmpty) return;
    final end = size.height - field._bottom + AppLaneLines.fade;
    final begin = end - AppLaneLines.fade;
    canvas.drawRect(
      Rect.fromLTRB(0, begin, size.width, size.height),
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, begin), Offset(0, end), [
          ground.withValues(alpha: 0),
          ground,
        ]),
    );
    final found = <(LaneLine, double, Offset)>[];
    for (var place = 0; place < lanes.columns.length; place++) {
      final line = plan.passing(place, end);
      if (line == null) continue;
      final id = lanes.tabOf[line.lane.lane];
      final target = id == null ? null : tabs.endOf(id);
      if (target == null) continue;
      final pixels = _pixelsOf(line.lane);
      final to = field.globalToLocal(target);
      found.add((
        line,
        _x(place, pixels),
        // The first lane does not bend by a part of a pixel.
        (to.dx - _at(place)).abs() < 1
            ? Offset(_x(place, pixels), to.dy)
            : Offset(grid.x(to.dx, pixels), to.dy),
      ));
    }
    if (found.isEmpty) return;
    // From left to right.
    if (look.isRtl) found.setAll(0, found.reversed.toList());
    final levels = LaneGeometry.levels(
      [for (final (_, x, _) in found) x],
      [for (final (_, _, to) in found) to.dx],
      found.first.$3.dy,
    );
    // A bar above the tabs covers the bends. Then no piece of one looks out
    // below it.
    final tabsTop = found.first.$3.dy;
    // A lane alone can bend as well, where it is not the one of the first tab.
    final bends = found.where((f) => (f.$3.dx - f.$2).abs() > 0.5).length;
    final free = tabsTop - LaneGeometry.turn(bends) - end;
    final lift = free.clamp(0, LaneGeometry.step);
    final room = field.globalToLocal(tabs.visible.topLeft).dx;
    final width = tabs.visible.width;
    canvas
      ..save()
      ..clipRect(
        Rect.fromLTRB(math.min(room, 0), 0, room + width, size.height),
      );
    for (final (i, (line, x, to)) in found.indexed.toList().reversed) {
      _curve(
        canvas,
        line.lane,
        x,
        grid.edge(math.max(begin, line.from)),
        to.dx,
        to.dy + 1,
        level: grid.y(levels[i] - lift, _pixelsOf(line.lane)),
        corner: LaneGeometry.corner,
      );
    }
    canvas.restore();
  }
}
