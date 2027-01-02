// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';

/// One tile of an [AppPinnedGrid].
@immutable
final class AppPinnedItem {
  const AppPinnedItem(this.id, {required this.onMenu, required this.child});

  final String id;

  /// Right click, or a finger that rests on it and goes up again. Gets the
  /// place that the menu belongs to.
  final ValueChanged<Rect> onMenu;
  final Widget child;
}

/// What the user keeps at a place of a list, in the order of the user. The
/// mouse drags a tile to another place, and so does a finger that has rested on
/// it; the others make room. A menu has to offer the same.
class AppPinnedGrid extends StatefulWidget {
  const AppPinnedGrid({
    super.key,
    required this.items,
    required this.touch,
    required this.onMove,
  }) : isRow = false,
       padding = EdgeInsets.zero;

  /// All in one line that scrolls sideways.
  const AppPinnedGrid.row({
    super.key,
    required this.items,
    required this.touch,
    required this.onMove,
    required this.padding,
  }) : isRow = true;

  final List<AppPinnedItem> items;
  final bool isRow;

  /// Around a row, and scrolled along with it.
  final EdgeInsets padding;

  /// Whether the tiles have larger pictures, for fingers.
  final bool touch;

  /// The tile [id] was dropped directly behind [after], or before all others.
  final void Function(String id, {required String? after}) onMove;

  /// How large the picture of a tile is.
  static double avatarSize({required bool touch}) => touch ? 64 : 52;

  @override
  State<AppPinnedGrid> createState() => _AppPinnedGridState();
}

class _AppPinnedGridState extends State<AppPinnedGrid>
    with SingleTickerProviderStateMixin {
  final _grid = GlobalKey();
  late final _slide = AnimationController(vsync: this);

  /// The tile that follows the pointer, and all in the order that would come.
  String? _held;
  List<String> _order = const [];

  /// Whether it is on its way. Until then a finger only rests on it.
  bool _isDragged = false;
  Offset _start = Offset.zero;
  Offset _pointer = Offset.zero;

  /// From the corner of the tile to the pointer.
  Offset _grip = Offset.zero;

  /// Where the tile is now.
  Offset _place = Offset.zero;
  EdgeDraggingAutoScroller? _scroller;

  _RenderGrid get _render =>
      _grid.currentContext!.findRenderObject()! as _RenderGrid;

  @override
  void didUpdateWidget(AppPinnedGrid old) {
    super.didUpdateWidget(old);
    final held = _held;
    if (held == null) return;
    // Another device may have changed something meanwhile.
    final ids = [for (final item in widget.items) item.id];
    if (!ids.remove(held)) return _letGo();
    _order = ids
      ..insert(math.min(math.max(0, _order.indexOf(held)), ids.length), held);
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    _slide.dispose();
    super.dispose();
  }

  void _hold(String id, Offset pointer) {
    // Another finger changes nothing.
    if (_held != null) return;
    _start = _pointer = pointer;
    _order = [for (final item in widget.items) item.id];
    _place = _render.placeOf(_order.indexOf(id));
    _grip = _render.globalToLocal(pointer) - _place;
    setState(() => _held = id);
    // In a row the one that scrolls sideways.
    if (Scrollable.maybeOf(_grid.currentContext!) case final scrollable?) {
      _scroller = EdgeDraggingAutoScroller(
        scrollable,
        onScrollViewScrolled: _follow,
        velocityScalar: 20,
      );
    }
  }

  void _drag(String id, Offset pointer) {
    if (_held != id || widget.items.length < 2) return;
    _pointer = pointer;
    if (!_isDragged) {
      // A finger is never quite still.
      if ((pointer - _start).distance < kTouchSlop) return;
      _isDragged = true;
    }
    _follow();
  }

  /// Brings the tile to the pointer, and the others out of its way.
  void _follow() {
    final held = _held;
    if (held == null || !_isDragged) return;
    final render = _render;
    final place = render.globalToLocal(_pointer) - _grip;
    // A row has no other line to go to.
    render.held = _place = widget.isRow ? Offset(place.dx, 0) : place;
    final to = render.nearest(_place);
    if (to != _order.indexOf(held)) {
      setState(
        () => _order = [..._order]
          ..remove(held)
          ..insert(to, held),
      );
    }
    _scroller?.startAutoScrollIfNecessary(
      render.localToGlobal(_place) & render.cellSize,
    );
  }

  void _drop(String held) {
    if (_held != held) return;
    final to = _order.indexOf(held);
    final isMoved = !listEquals(_order, [
      for (final item in widget.items) item.id,
    ]);
    final after = to == 0 ? null : _order[to - 1];
    setState(_letGo);
    if (isMoved) widget.onMove(held, after: after);
  }

  void _letGo() {
    _scroller?.stopAutoScroll();
    _scroller = null;
    _held = null;
    _isDragged = false;
  }

  void _cancel(String id) {
    if (_held == id) setState(_letGo);
  }

  void _endHold(AppPinnedItem item) {
    if (_held != item.id) return;
    if (_isDragged) return _drop(item.id);
    final render = _render;
    final place = render.placeOf(_order.indexOf(item.id));
    _cancel(item.id);
    item.onMenu(render.localToGlobal(place) & render.cellSize);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final items = {for (final item in widget.items) item.id: item};
    final order = _held == null ? items.keys.toList() : _order;
    // In large text two names side by side are worth more than three beginnings.
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final grid = _Grid(
      key: _grid,
      slide: _slide,
      duration: theme.duration(AppDurations.base),
      narrowest: (widget.touch ? 104 : 88) * math.max(1, scale / 1.3),
      held: _held == null ? null : (order.indexOf(_held!), _place),
      isRtl: Directionality.of(context) == TextDirection.rtl,
      children: [
        for (final id in order) _tile(theme, items[id]!, isHeld: id == _held),
      ],
    );
    if (!widget.isRow) return grid;
    return Listener(
      onPointerSignal: _onSignal,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: grid,
      ),
    );
  }

  /// A mouse wheel turns only up and down. Over a row it goes along it first,
  /// and at its end the list around it goes on.
  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.kind != PointerDeviceKind.mouse ||
        event.scrollDelta.dx != 0) {
      return;
    }
    final position = Scrollable.of(_grid.currentContext!).position;
    final to = (position.pixels + event.scrollDelta.dy).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to == position.pixels) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => position.jumpTo(to),
    );
  }

  Widget _tile(
    AppThemeData theme,
    AppPinnedItem item, {
    required bool isHeld,
  }) => RawGestureDetector(
    key: ValueKey(item.id),
    excludeFromSemantics: true,
    gestures: {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
                PointerDeviceKind.invertedStylus,
              },
            ),
            (recognizer) => recognizer
              ..onLongPressStart = ((details) {
                AppHaptics.of(context).mark();
                _hold(item.id, details.globalPosition);
              })
              ..onLongPressMoveUpdate = ((details) =>
                  _drag(item.id, details.globalPosition))
              ..onLongPressEnd = ((_) => _endHold(item))
              ..onLongPressCancel = (() => _cancel(item.id)),
          ),
      _MouseDragRecognizer:
          GestureRecognizerFactoryWithHandlers<_MouseDragRecognizer>(
            _MouseDragRecognizer.new,
            (recognizer) => recognizer
              ..dragStartBehavior = DragStartBehavior.down
              ..onStart = ((details) => _hold(item.id, details.globalPosition))
              ..onUpdate = ((details) => _drag(item.id, details.globalPosition))
              ..onEnd = ((_) => _drop(item.id))
              ..onCancel = (() => _cancel(item.id)),
          ),
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            TapGestureRecognizer.new,
            (recognizer) =>
                recognizer.onSecondaryTapUp = (details) =>
                    item.onMenu(details.globalPosition & Size.zero),
          ),
    },
    // The system can take a pointer away, which is not letting go.
    child: Listener(
      onPointerCancel: (_) => _cancel(item.id),
      child: AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        decoration: BoxDecoration(
          color: isHeld
              ? theme.colors.dialog
              : theme.colors.dialog.withAlpha(0),
          borderRadius: theme.radius(AppRadii.l),
          boxShadow: isHeld
              ? theme.shadow(theme.colors.floatingShadow)
              : const [],
        ),
        child: item.child,
      ),
    ),
  );
}

/// Begins where a press ends. Otherwise a click with a hand that is not quite
/// still would neither open the chat nor move it.
final class _MouseDragRecognizer extends PanGestureRecognizer {
  _MouseDragRecognizer()
    : super(supportedDevices: const {PointerDeviceKind.mouse});

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => globalDistanceMoved.abs() > kTouchSlop;
}

class _Grid extends MultiChildRenderObjectWidget {
  const _Grid({
    super.key,
    required this.slide,
    required this.duration,
    required this.narrowest,
    required this.held,
    required this.isRtl,
    required super.children,
  });

  final AnimationController slide;
  final Duration duration;
  final double narrowest;

  /// Which child follows the pointer, and where it is.
  final (int, Offset)? held;
  final bool isRtl;

  @override
  _RenderGrid createRenderObject(BuildContext context) => _RenderGrid(slide)
    ..duration = duration
    ..narrowest = narrowest
    ..isRtl = isRtl;

  @override
  void updateRenderObject(BuildContext context, _RenderGrid render) => render
    ..duration = duration
    ..narrowest = narrowest
    ..isRtl = isRtl
    ..hold(held);
}

final class _Cell extends ContainerBoxParentData<RenderBox> {
  /// Where it was when the last move began. [offset] is where it belongs.
  Offset? from;
}

/// Equal columns. A child whose place has changed slides there from where it is
/// seen, also out of a move that is still going on.
class _RenderGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Cell>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Cell> {
  _RenderGrid(this._slide);

  static const _gap = 6.0;
  static const _mostColumns = 6;

  final AnimationController _slide;
  Duration duration = Duration.zero;

  double _narrowest = 1;
  set narrowest(double value) {
    if (value == _narrowest) return;
    _narrowest = value;
    markNeedsLayout();
  }

  bool _isRtl = false;
  set isRtl(bool value) {
    if (value == _isRtl) return;
    _isRtl = value;
    markNeedsLayout();
  }

  /// The child that follows the pointer, and where it is.
  int? _heldIndex;
  Offset _held = Offset.zero;

  void hold((int, Offset)? value) {
    if (value?.$1 != _heldIndex) {
      // Also the one that is let go: from here it finds its place.
      _freeze();
      _heldIndex = value?.$1;
      markNeedsLayout();
    }
    if (value != null) held = value.$2;
  }

  set held(Offset value) {
    if (value == _held) return;
    _held = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  Size cellSize = Size.zero;
  double _width = 0;

  /// Where the child [index] belongs.
  Offset placeOf(int index) => _cellOf(getChildrenAsList()[index]).offset;

  /// The child whose place is the nearest to [place].
  int nearest(Offset place) {
    var best = 0;
    var least = double.infinity;
    for (final (i, child) in getChildrenAsList().indexed) {
      final away = (_cellOf(child).offset - place).distanceSquared;
      if (away < least) (best, least) = (i, away);
    }
    return best;
  }

  static _Cell _cellOf(RenderBox child) => child.parentData! as _Cell;

  RenderBox? get _heldChild => switch (_heldIndex) {
    final index? when index < childCount => getChildrenAsList()[index],
    _ => null,
  };

  Offset _seenAt(RenderBox child) {
    if (child == _heldChild) return _held;
    final cell = _cellOf(child);
    final from = cell.from;
    if (from == null) return cell.offset;
    final done = Curves.easeOutCubic.transform(_slide.value);
    return Offset.lerp(from, cell.offset, done)!;
  }

  /// Everything stays where it is seen now, and can go on from there.
  void _freeze() {
    final seen = {
      for (final child in getChildrenAsList())
        if (_cellOf(child).from != null) child: _seenAt(child),
    };
    for (final MapEntry(key: child, value: at) in seen.entries) {
      _cellOf(child).from = at;
    }
    _slide.value = 0;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Cell) child.parentData = _Cell();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _slide
      ..addListener(markNeedsPaint)
      ..addStatusListener(_onStatus);
  }

  @override
  void detach() {
    _slide
      ..removeListener(markNeedsPaint)
      ..removeStatusListener(_onStatus);
    super.detach();
  }

  void _onStatus(AnimationStatus status) {
    if (status.isCompleted) markNeedsSemanticsUpdate();
  }

  ({int columns, double width}) _columnsIn(double width) {
    if (width.isInfinite) return (columns: childCount, width: _narrowest);
    final columns = ((width + _gap) / (_narrowest + _gap)).floor().clamp(
      2,
      _mostColumns,
    );
    return (columns: columns, width: (width - _gap * (columns - 1)) / columns);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layOut(constraints, ChildLayoutHelper.dryLayoutChild).size;

  ({Size size, List<Offset> places}) _layOut(
    BoxConstraints constraints,
    ChildLayouter layout,
  ) {
    final (:columns, :width) = _columnsIn(constraints.maxWidth);
    final all = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : math.max(0.0, columns * (width + _gap) - _gap);
    final places = <Offset>[];
    var top = 0.0;
    var height = 0.0;
    for (final (i, child) in getChildrenAsList().indexed) {
      final column = i % columns;
      if (i > 0 && column == 0) {
        top += height + _gap;
        height = 0;
      }
      final size = layout(child, BoxConstraints.tightFor(width: width));
      height = math.max(height, size.height);
      final x = column * (width + _gap);
      places.add(Offset(_isRtl ? all - width - x : x, top));
    }
    return (size: Size(all, top + height), places: places);
  }

  @override
  void performLayout() {
    final (:size, :places) = _layOut(
      constraints,
      ChildLayoutHelper.layoutChild,
    );
    this.size = size;
    cellSize = firstChild?.size ?? Size.zero;
    final children = getChildrenAsList();
    // In a window of another size nothing slides.
    final isStill = size.width != _width;
    _width = size.width;
    var isMoved = false;
    for (final (i, child) in children.indexed) {
      final cell = _cellOf(child);
      if (cell.from != null && cell.offset != places[i]) isMoved = true;
    }
    if (isMoved) _freeze();
    for (final (i, child) in children.indexed) {
      final cell = _cellOf(child)..offset = places[i];
      if (isStill || cell.from == null) cell.from = places[i];
      if (cell.from != cell.offset) isMoved = true;
    }
    if (isStill) {
      _slide.value = 1;
    } else if (isMoved && _slide.value == 0) {
      _slide.animateTo(1, duration: duration);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final held = _heldChild;
    for (final child in getChildrenAsList()) {
      if (child != held) context.paintChild(child, offset + _seenAt(child));
    }
    if (held != null) context.paintChild(held, offset + _held);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = _seenAt(child);
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in getChildrenAsList().reversed) {
      final isHit = result.addWithPaintOffset(
        offset: _seenAt(child),
        position: position,
        hitTest: (result, at) => child.hitTest(result, position: at),
      );
      if (isHit) return true;
    }
    return false;
  }
}
