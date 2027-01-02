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
import '../timeline/row_motion.dart';
import '../tokens.g.dart';
import 'app_lane_gutter.dart';
import 'app_lane_lines.dart';
import 'app_lane_look.dart';
import 'app_lane_motion.dart';
import 'app_lane_symbol.dart';
import 'lane_colors.dart';
import 'lane_geometry.dart';
import 'lane_plan.dart';
import 'lane_swing.dart';

/// What the rows of one view tell its lanes.
///
/// The list has a layer of its own, so whoever draws beside it hears from here
/// when a row comes, goes or is laid out, and from the scrolling otherwise.
final class LaneRows extends ChangeNotifier {
  LaneRows(this.motion) {
    motion.addListener(changed);
  }

  /// Rows that go and come when lanes are hidden or shown.
  final RowMotion motion;

  /// The lanes as they were drawn last, and those from before the rows began to
  /// move, with how much of them was left then.
  _Drawing? _last;
  var _fading = <(_Drawing, double)>[];

  /// Other lanes come with the next frame. What is drawn now fades.
  void fade() {
    _awayBefore = _away ?? 0;
    final last = _last?..keep();
    _fading = [
      for (final (drawing, share) in _fading)
        if (share * motion.out > 0.02)
          (drawing..leave(last), share * motion.out),
      if (last != null) (last, 1),
    ];
  }

  /// How far the lanes are out of sight beyond the edge, from 0 to 1, as they
  /// were drawn last, and when the rows began to move. Null before the first
  /// time.
  double? _away;
  double _awayBefore = 0;

  double _awayNow({required bool isAway}) {
    final to = isAway ? 1.0 : 0.0;
    return _away = motion.isRunning && _away != null
        ? to + (_awayBefore - to) * motion.ahead
        : to;
  }

  /// Where each lane met its tab last and the height of its bend, for one whose
  /// tab goes in this frame.
  final _tabs = <Object, Offset>{};
  final _levels = <Object, double>{};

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

  void changed() {
    if (!motion.isRunning) _fading = const [];
    notifyListeners();
  }

  @override
  void dispose() {
    _drawing = _last = null;
    _fading = const [];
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

  /// What moves the rows now.
  @visibleForTesting
  RowMotion get rowMotion => _rows.motion;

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

  /// A finger that rests on a line gets its menu.
  late final _hold = LongPressGestureRecognizer(
    debugOwner: this,
    supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus},
  )..onLongPressStart = _onHold;

  /// Where the lines are, for the pointer.
  LanePlan? _plan;

  void update(AppLaneLines lanes, LaneLook look, double top, double bottom) {
    if (attached) {
      final now = _heard(lanes);
      for (final (i, old) in _heard(_lanes).indexed) {
        if (old == now[i]) continue;
        old?.removeListener(markNeedsPaint);
        now[i]?.addListener(markNeedsPaint);
      }
    }
    _lanes = lanes;
    _look = look;
    _top = top;
    _bottom = bottom;
    // The rows know something new too.
    markNeedsPaint();
  }

  static List<Listenable?> _heard(AppLaneLines lanes) => [
    lanes.look,
    lanes.tabs,
    lanes.motion,
  ];

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _moves.addListener(markNeedsPaint);
    for (final heard in _heard(_lanes)) {
      heard?.addListener(markNeedsPaint);
    }
  }

  @override
  void detach() {
    _moves.removeListener(markNeedsPaint);
    for (final heard in _heard(_lanes)) {
      heard?.removeListener(markNeedsPaint);
    }
    super.detach();
  }

  @override
  void dispose() {
    _tap.dispose();
    _hold.dispose();
    super.dispose();
  }

  // The symbols at the upper edge can be pressed.

  static const _reach = 22.0;

  LaneId? _pinAt(Offset position) {
    if (_lanes.onPin == null && _lanes.onLine == null) return null;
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

  /// The lane that a press at [position] means. Everything beside the messages
  /// belongs to the lanes, and the nearest line that is there counts.
  LaneId? _chosenAt(Offset position) {
    final plan = _plan;
    if (_lanes.onLine == null || plan == null || !isAbove) return null;
    final top = math.max(_top, _lanes.top);
    if (position.dy < top || position.dy > size.height - _bottom) return null;
    final from = _look.isRtl ? size.width - position.dx : position.dx;
    final last = _lanes.start + (_lanes.columns.length - 1) * _lanes.gap;
    if (from > last + _lanes.gap / 2) return null;
    // Above the first message of a lane its line is not there yet.
    final places = [
      for (var place = 0; place < _lanes.columns.length; place++)
        if (plan.passing(place, position.dy)?.lane.lane case final lane?)
          ((from - _lanes.start - place * _lanes.gap).abs(), lane),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return places.firstOrNull?.$2;
  }

  /// What lies below hears of it too: scrolling begins at a symbol as well.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_lanes.isAway) return false;
    _isOnPin = _pinAt(position) != null;
    if (_isOnPin || _lineAt(position) != null || _chosenAt(position) != null) {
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
    final chosen = _chosenAt(entry.localPosition) != null;
    if (event.buttons == kSecondaryButton
        ? _lanes.onMenu != null
        : chosen || _pinAt(entry.localPosition) != null) {
      _tap.addPointer(event);
    }
    if (chosen && _lanes.onMenu != null) _hold.addPointer(event);
  }

  void _onMenu(TapUpDetails details) {
    final at = details.globalPosition;
    final position = globalToLocal(at);
    if (_pinAt(position) ?? _lineAt(position) case final lane?) {
      _lanes.onMenu?.call(lane, at & Size.zero);
    }
  }

  void _onHold(LongPressStartDetails details) {
    final at = details.globalPosition;
    if (_chosenAt(globalToLocal(at)) case final lane?) {
      _lanes.onMenu?.call(lane, at & Size.zero);
    }
  }

  void _onTap(TapUpDetails details) {
    final at = details.globalPosition;
    final position = globalToLocal(at);
    if (_lanes.onLine case final choose?) {
      if (_pinAt(position) ?? _chosenAt(position) case final lane?) {
        choose(lane, at);
      }
      return;
    }
    if (_pinAt(position) case final lane?) _lanes.onPin?.call(lane);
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
    if (_lanes.isAway) {
      if (!isAbove) _rows.motion.settle();
      if (_rows._awayNow(isAway: true) == 1) {
        return _leave(context, offset);
      }
    }
    clock?.start();
    final canvas = context.canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    final motion = _rows.motion;
    if (isAbove) {
      // The other one was drawn just before: both lie in one layer.
      final drawing = _rows._drawing ?? _draw();
      _pins = drawing.above(canvas, _rows._fading);
      _plan = drawing.plan;
      _rows._drawing = null;
      canvas.restore();
    } else {
      motion.settle();
      final drawing = _rows._drawing = _rows._last = _draw();
      if (motion.isRunning) {
        canvas
          ..save()
          ..translate(0, _drift);
        for (final (old, share) in _rows._fading) {
          old.fadeFor(drawing, share * motion.out);
          canvas.save();
          old.behind(canvas);
          canvas.restore();
        }
        canvas.restore();
      }
      drawing.behind(canvas);
      canvas.restore();
      if (motion.hasLeaving) motion.paintLeaving(context, offset);
    }
    clock?.stop();
  }

  /// The lanes are out of sight. Rows that go still have to be painted.
  void _leave(PaintingContext context, Offset offset) {
    _pins = const [];
    _plan = null;
    _rows
      .._drawing = null
      .._last = null
      .._fading = const [];
    if (!isAbove && _rows.motion.hasLeaving) {
      _rows.motion.paintLeaving(context, offset);
    }
  }

  /// How far somebody has scrolled since the rows began to move.
  double get _drift => _rows.motion.drift((id) {
    for (final row in _rows._rows) {
      if (row.id == id && !row.isAway) {
        return row.localToGlobal(Offset.zero, ancestor: parent).dy;
      }
    }
    return null;
  });

  _Drawing _draw() {
    final motion = _lanes.motion;
    var plan = _planned();
    final endings = <LaneBend, (LaneEnding, double)>{};
    if (motion != null && motion.isActive) {
      for (final MapEntry(key: id, value: ending) in motion.endings.entries) {
        final lane = ending.lane ??=
            _laneOf(plan, id) ??
            (_rows._last == null ? null : _laneOf(_rows._last!.plan, id));
        if (lane == null) continue;
        final share = motion.shareOf(ending);
        final now = plan.curvingBack(
          lane,
          columns: _lanes.columns,
          top: -_near,
          bottom: _end - LaneGeometry.below,
          share: share,
          goesOn: ending.goesOn,
        );
        if (now == null) continue;
        plan = now.plan;
        endings[now.bend] = (ending, share);
      }
    }
    return _Drawing(this, plan, endings);
  }

  static RowLane? _laneOf(LanePlan plan, LaneId id) => [
    for (final line in plan.lines) line.lane,
    for (final bend in plan.bends) bend.lane,
  ].where((lane) => lane.lane == id).firstOrNull;

  /// Where the messages have faded out, and the lines go on into the tabs.
  double get _end => size.height - _bottom + AppLaneLines.fade;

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

    final motion = _rows.motion;
    for (final row in _rows._rows) {
      if (row.isAway) continue;
      final shift = motion.isRunning ? motion.shiftOf(row.id) : Offset.zero;
      final top = topOf(row) + shift.dy;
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
          edge: marks.edge == null ? null : marks.edge! + shift.dx,
          id: row.id,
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
  _Drawing(this.field, this.plan, this.endings)
    : lanes = field._lanes,
      look = field._look,
      size = field.size,
      grid = LaneGrid(field._look.ratio, field._rest);

  /// Another one if the lanes were built anew meanwhile.
  RenderLaneField field;
  final LanePlan plan;

  /// The bends of lanes that curve back now, and how far they have come.
  final Map<LaneBend, (LaneEnding, double)> endings;
  final AppLaneLines lanes;
  final LaneLook look;
  final Size size;
  final LaneGrid grid;

  AppLaneMotion? get _motion => switch (lanes.motion) {
    final motion? when motion.isActive => motion,
    _ => null,
  };

  // Lanes that fade, because others are shown now.

  /// Set in one that others have taken the place of: how much is left of it.
  double? _left;
  _Drawing? _next;
  void fadeFor(_Drawing next, double left) {
    _next = next;
    field = next.field;
    _left = left;
    _shares.clear();
  }

  /// How much of each lane was there when it was drawn last, for one that was
  /// still coming.
  var _shown = <LaneId?, double>{};
  double _shownOf(RowLane lane) => _shown[lane.lane] ?? 1;

  void keep() => _shown = {
    for (final line in plan.lines) line.lane.lane: _shareOf(line.lane),
  };

  /// Nothing is left here of the lanes that [next] has taken over.
  void leave(_Drawing? next) => _shown = {
    for (final line in plan.lines)
      line.lane.lane: next?._has(line.lane) ?? false ? 0 : _shownOf(line.lane),
  };

  /// How much of each lane there is.
  final _shares = <RowLane, double>{};

  double _shareOf(RowLane lane) => _shares[lane] ??= _findShare(lane);

  double _findShare(RowLane lane) {
    if (_left case final left?) {
      // Where it goes on, the new one is drawn at once.
      return _next!._has(lane) ? 0 : left * _shownOf(lane);
    }
    final rows = field._rows;
    if (!rows.motion.isRunning || rows._fading.isEmpty) return 1;
    var share = 0.0;
    for (final (old, left) in rows._fading) {
      if (old._has(lane)) share = math.max(share, left * old._shownOf(lane));
    }
    return share + (1 - share) * rows.motion.come;
  }

  bool _has(RowLane lane) => plan.lines.any((l) => l.lane.lane == lane.lane);

  /// How far a lane that was there before still is from its new place: it glides
  /// aside together with its messages.
  late final Map<int, double> _slides = () {
    final rows = field._rows;
    final ahead = rows.motion.ahead;
    final old = rows._fading.lastOrNull?.$1;
    return {
      if (_left == null && ahead > 0 && old != null)
        for (final line in plan.lines)
          if (old.plan.lines
                  .where((l) => l.lane.lane == line.lane.lane)
                  .firstOrNull
              case final before?)
            line.place: (old._stood(before.place) - _own(line.place)) * ahead,
    };
  }();

  /// How far down the lanes have grown, or null if they are all there.
  late final double? _front = switch (_motion?.growth) {
    null => null,
    final growth => _first + (size.height - _first) * growth,
  };

  /// Where the uppermost lane begins to be seen.
  late final double _first = math.max(
    math.max(field._top, lanes.top),
    plan.lines.fold(size.height, (top, line) => math.min(top, line.from)),
  );

  /// How large something at this height is, which appears as the lines pass.
  double _sizeAt(double y) =>
      _front == null ? 1 : ((_front - y) / _appears).clamp(0, 1);
  static const _appears = 16.0;

  /// Draws around [center] in another size.
  void _sized(
    Canvas canvas,
    Offset center,
    double size,
    void Function(Canvas canvas) draw,
  ) {
    if (size <= 0) return;
    if (size == 1) return draw(canvas);
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(size)
      ..translate(-center.dx, -center.dy);
    draw(canvas);
    canvas.restore();
  }

  late final widths = look.widths.on(look.ratio);
  late final corner = LaneGeometry.cornerFor(lanes.gap);
  final _fill = Paint();
  final _pen = Paint()..style = PaintingStyle.stroke;

  Color get ground => look.theme.colors.window;

  Color _faded(Color color, RowLane lane) => switch (_shareOf(lane)) {
    1 => color,
    final share => color.withValues(alpha: color.a * share),
  };

  Color _colorOf(RowLane lane) => _faded(_fullColorOf(lane), lane);

  Color _fullColorOf(RowLane lane) {
    final color =
        lanes.colorOf?.call(lane) ??
        look.theme.laneColor(lane.lane == null ? null : lane.column);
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

  /// How far all of them are on their way out beyond the edge, or back in.
  late final double _beyond =
      field._rows._awayNow(isAway: lanes.isAway) *
      (lanes.start + (lanes.columns.length - 1) * lanes.gap + look.symbol);

  /// The middle of a place, before it is moved to whole pixels.
  double _at(int place) => _stood(place) + (look.isRtl ? _beyond : -_beyond);

  /// The same without [_beyond].
  double _stood(int place) => _own(place) + (_slides[place] ?? 0);

  double _own(int place) {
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
    // Known from now on, whatever comes next.
    _slides;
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

  /// How much of a node is there. It comes with its drop, with the line that
  /// passes it, or with its message when others are shown.
  double _nodeSize(LaneNode node) {
    final id = node.row?.id;
    if (_motion?.flightTo(id) != null) return 0;
    return _sizeAt(node.at) *
        (id == null || _left != null ? 1 : field._rows.motion.opacityOf(id));
  }

  void _tie(Canvas canvas, LaneNode node) {
    final arrived = _motion?.sinceArrival(node.row?.id);
    final share =
        _nodeSize(node) *
        (arrived == null
            ? 1
            : (arrived * 1000 / AppDurations.fast.inMilliseconds).clamp(0, 1));
    if (node.edge == null || share == 0) return;
    final pixels = math.max(1, (LaneGeometry.tie * look.ratio).floor());
    final half = pixels / look.ratio / 2;
    final y = grid.y(node.at, pixels);
    final x = _at(node.place);
    final edge = x + (node.edge! - x) * share;
    canvas.drawRect(
      Rect.fromLTRB(math.min(x, edge), y - half, math.max(x, edge), y + half),
      _fill
        ..color = _faded(
          Color.lerp(ground, _fullColorOf(node.lane), LaneGeometry.tieShare)!,
          node.lane,
        ),
    );
  }

  Paint _penFor(RowLane lane) => _pen
    ..color = _colorOf(lane)
    ..strokeWidth = _pixelsOf(lane) / look.ratio;

  void _bend(Canvas canvas, LaneBend bend) {
    final pixels = _pixelsOf(bend.lane);
    final level = _levelOf(bend);
    // The line begins above this, so that nothing shows between them.
    final bottom = bend.node + LaneGeometry.below + 2 * corner + 2 / look.ratio;
    var share = _front == null
        ? 1.0
        : (_front - bend.node) / (bottom - bend.node);
    if (endings[bend] case (_, final way)?) {
      share = math.min(share, way * _curls);
    }
    // Nothing curves out of a lane that is not there yet.
    final other = bend.isEnd ? bend.to : bend.from;
    final parent = plan.passing(other, bend.node)?.lane;
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = pixels / look.ratio
      ..color = _colorOf(bend.lane);
    if (parent != null) ink.color = _faded(ink.color, parent);
    _curve(
      canvas,
      bend.lane,
      _x(bend.from, pixels),
      bend.node,
      _x(bend.to, pixels),
      bottom,
      level: level,
      corner: corner,
      end: share,
      ink: ink,
    );
  }

  /// A lane that curves back reaches the other one in this part of its way, and
  /// leaves its tab.
  static const _curls = 3.0;

  void _curve(
    Canvas canvas,
    RowLane lane,
    double from,
    double top,
    double to,
    double bottom, {
    required double level,
    required double corner,
    double begin = 0,
    double end = 1,
    Paint? ink,
  }) {
    if (end <= begin) return;
    final pen = ink ?? _penFor(lane);
    Path path({bool isRoundOnly = false}) => LaneGeometry.bend(
      from,
      top,
      to,
      bottom,
      level: level,
      corner: corner,
      isRoundOnly: isRoundOnly,
    );
    if (begin > 0 || end < 1) {
      final way = path().computeMetrics().first;
      canvas.drawPath(
        way.extractPath(way.length * begin, way.length * end),
        pen,
      );
      return;
    }
    canvas.drawPath(path(), pen);
    if (_pixelsOf(lane) > 1) return;
    canvas.drawPath(
      path(isRoundOnly: true),
      pen..strokeWidth = (1 + LaneGeometry.round) / look.ratio,
    );
  }

  void _line(Canvas canvas, LaneLine line) {
    final pixels = _pixelsOf(line.lane);
    final x = _x(line.place, pixels);
    final half = pixels / look.ratio / 2;
    _fill.color = _colorOf(line.lane);
    void piece(double from, double to) {
      final top = grid.edge(from);
      final bottom = grid.edge(_front == null ? to : math.min(to, _front));
      if (bottom <= top) return;
      canvas.drawRect(Rect.fromLTRB(x - half, top, x + half, bottom), _fill);
    }

    final from = math.max(line.from, -1.0);
    final to = math.min(line.to, size.height + 1);
    if (line.isDashed) return _dashes(from, to, piece);
    var at = from;
    final swing = _swings[line.place];
    final swings =
        swing != null &&
        swing.lane.lane == line.lane.lane &&
        swing.top >= from &&
        swing.bottom <= to;
    if (swings) canvas.drawPath(swing.path(x), _penFor(line.lane));
    for (final (cut, end) in [
      ...?_cuts[line.place],
      if (swings) (swing.top, swing.bottom),
    ]..sort((a, b) => a.$1.compareTo(b.$1))) {
      if (end <= at || cut >= to) continue;
      piece(at, cut);
      at = end;
    }
    piece(at, to);
  }

  /// The rows in which a lane swings now, by its place. One where a bend passes
  /// over it stays still.
  late final Map<int, _Swing> _swings = {
    if (_motion case final motion? when motion.hasDrops)
      for (final node in plan.nodes)
        if (motion.sinceArrival(node.row?.id) case final seconds?
            when !(_cuts[node.place] ?? const []).any(
              (cut) => cut.$2 > node.row!.top && cut.$1 < node.row!.bottom,
            ))
          node.place: _Swing(
            node.lane,
            grid.edge(node.row!.silence?.$2 ?? node.row!.top),
            grid.edge(node.row!.bottom),
            node.at,
            LaneSwing.at(seconds),
          ),
  };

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
    final swing = _swings[node.place];
    final center = Offset(
      _x(node.place, pixels) +
          (swing != null && swing.lane.lane == node.lane.lane
              ? swing.at(node.at)
              : 0),
      grid.y(node.at, pixels),
    );
    _sized(canvas, center, _nodeSize(node), (canvas) {
      if (node.isStart) {
        return _symbol(
          canvas,
          node.lane,
          center,
          look.symbol,
          LaneGeometry.symbolRim,
        );
      }
      canvas
        ..drawCircle(
          center,
          LaneGeometry.node + LaneGeometry.nodeRim,
          _fill..color = _faded(ground, node.lane),
        )
        ..drawCircle(
          center,
          LaneGeometry.node,
          _fill..color = _colorOf(node.lane),
        );
    });
  }

  void _symbol(
    Canvas canvas,
    RowLane lane,
    Offset center,
    double size,
    double rim,
  ) => paintLaneSymbol(
    canvas,
    lanes.symbolOf(lane.lane),
    center,
    size,
    color: _colorOf(lane),
    ink: _faded(look.theme.onLane(_fullColorOf(lane)), lane),
    style: look.letters,
    letters: field._rows._letters,
    ground: _faded(ground, lane),
    rim: rim,
  );

  /// Draws what does not move with the rows, and says where the symbols are.
  List<(Offset, LaneId)> above(Canvas canvas, List<(_Drawing, double)> fading) {
    _ground(canvas);
    if (field._rows.motion.isRunning) {
      for (final (old, _) in fading) {
        if (old._next == null) continue;
        old._symbols(canvas);
        // Without any now, the tabs are gone.
        if (lanes.tabOf.isNotEmpty) old._ends(canvas);
      }
    }
    _ends(canvas);
    return _symbols(canvas);
  }

  List<(Offset, LaneId)> _symbols(Canvas canvas) {
    final pins = <(Offset, LaneId)>[];
    final y = _pinned;
    for (var place = 0; place < lanes.columns.length; place++) {
      final line = plan.passing(place, y);
      if (line == null) continue;
      final lane = line.lane;
      final pixels = _pixelsOf(lane);
      final center = Offset(_x(place, pixels), grid.y(y, pixels));
      _sized(canvas, center, _sizeAt(y), (canvas) {
        _symbol(canvas, lane, center, look.pin, LaneGeometry.pinRim);
      });
      if (lane.lane case final id? when !id.isMain) pins.add((center, id));
    }
    return pins;
  }

  /// The messages fade out above the bends.
  void _ground(Canvas canvas) {
    if (lanes.tabs?.tabs == null || lanes.tabOf.isEmpty) return;
    final end = field._end;
    final begin = end - AppLaneLines.fade;
    canvas.drawRect(
      Rect.fromLTRB(0, begin, size.width, size.height),
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, begin), Offset(0, end), [
          ground.withValues(alpha: 0),
          ground,
        ]),
    );
  }

  /// The lanes run on into their tabs.
  void _ends(Canvas canvas) {
    final tabs = lanes.tabs?.tabs;
    if (tabs == null || lanes.tabOf.isEmpty) return;
    final end = field._end;
    final begin = end - AppLaneLines.fade;
    final found = <(LaneLine, double, Offset)>[];
    for (var place = 0; place < lanes.columns.length; place++) {
      final line = plan.passing(place, end);
      if (line == null || _curvesBack(line.lane)) continue;
      final id = lanes.tabOf[line.lane.lane];
      if (id == null) continue;
      final Offset to;
      if (_left != null) {
        // Its tab may be gone already.
        final last = field._rows._tabs[id];
        if (last == null) continue;
        to = last;
      } else {
        final target = tabs.endOf(id);
        if (target == null) continue;
        to = field._rows._tabs[id] = field.globalToLocal(target);
      }
      final pixels = _pixelsOf(line.lane);
      found.add((
        line,
        _x(place, pixels),
        // The first lane does not bend by a part of a pixel.
        (to.dx - _at(place)).abs() < 1
            ? Offset(_x(place, pixels), to.dy)
            : Offset(grid.x(to.dx, pixels), to.dy),
      ));
    }
    _leaveTabs(canvas, begin);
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
    final front = _front;
    for (final (i, (line, x, to)) in found.indexed.toList().reversed) {
      final top = grid.edge(math.max(begin, line.from));
      final level = grid.y(levels[i] - lift, _pixelsOf(line.lane));
      if (_left == null) {
        if (lanes.tabOf[line.lane.lane] case final id?) {
          field._rows._levels[id] = level;
        }
      }
      final share = _shareOf(line.lane);
      if (share == 0) continue;
      void way([Paint? ink]) => _curve(
        canvas,
        line.lane,
        x,
        top,
        to.dx,
        to.dy + 1,
        level: level,
        corner: LaneGeometry.corner,
        end: front == null
            ? 1
            : ((front - top) / (size.height - top)).clamp(0, 1),
        ink: ink,
      );
      // It begins on the line that is there already. One that is half there
      // would be darker where both are.
      if (share < 1) way(_penFor(line.lane)..color = ground);
      way();
      if (_motion?.hasDrops ?? false) {
        _drops(
          canvas,
          line,
          LaneGeometry.bend(x, top, to.dx, to.dy, level: level),
          Offset(x, top),
        );
      }
    }
    canvas.restore();
  }

  bool _curvesBack(RowLane lane) =>
      endings.keys.any((bend) => bend.lane.lane == lane.lane);

  /// What is left of a lane below the bend with which it curves back goes into
  /// its tab, which closes.
  void _leaveTabs(Canvas canvas, double begin) {
    for (final MapEntry(key: bend, value: (ending, share)) in endings.entries) {
      final to = field._rows._tabs[ending.tab];
      if (to == null || share * _curls >= 1) continue;
      final pixels = _pixelsOf(bend.lane);
      _curve(
        canvas,
        bend.lane,
        _x(bend.from, pixels),
        begin,
        grid.x(to.dx, pixels),
        to.dy + 1,
        level:
            field._rows._levels[ending.tab] ??
            grid.y(to.dy - LaneGeometry.lead - LaneGeometry.corner, pixels),
        corner: LaneGeometry.corner,
        begin: share * _curls,
      );
    }
  }

  /// Something sent runs up its lane: along [way], which leads from [top] down
  /// into the tab, and on to its node.
  void _drops(Canvas canvas, LaneLine line, Path way, Offset top) {
    for (final node in plan.nodes) {
      final flight = _motion!.flightTo(node.row?.id);
      if (flight == null || node.place != line.place) continue;
      final metric = way.computeMetrics().first;
      final total = metric.length + top.dy - node.at;
      final left = metric.length - math.max(0, total) * flight;
      final at = left > 0
          ? metric.getTangentForOffset(left)!
          : ui.Tangent(top.translate(0, left), const Offset(0, 1));
      // As long as it is quick, and round when it arrives.
      final stretch = 1 + _stretch * (1 - flight);
      final drop = Rect.fromCenter(
        center: Offset.zero,
        width: 2 * LaneGeometry.node / math.sqrt(stretch),
        height: 2 * LaneGeometry.node * stretch,
      );
      canvas
        ..save()
        ..translate(at.position.dx, at.position.dy)
        ..rotate(math.atan2(at.vector.dy, at.vector.dx) - math.pi / 2)
        ..drawOval(
          drop.inflate(LaneGeometry.nodeRim * flight),
          _fill..color = ground,
        )
        ..drawOval(drop, _fill..color = _colorOf(node.lane))
        ..restore();
    }
  }

  static const _stretch = 1.2;
}

/// A lane that swings within one row.
final class _Swing {
  const _Swing(this.lane, this.top, this.bottom, this.node, this.reach);

  final RowLane lane;
  final double top, bottom, node, reach;

  /// Farthest at the node.
  double at(double y) =>
      reach *
      LaneSwing.shape(
        y < node
            ? (y - top) / math.max(1, node - top) / 2
            : 1 - (bottom - y) / math.max(1, bottom - node) / 2,
      );

  Path path(double x) {
    final path = Path()..moveTo(x, top);
    for (var y = top + 3; y < bottom; y += 3) {
      path.lineTo(x + at(y), y);
    }
    return path..lineTo(x, bottom);
  }
}
