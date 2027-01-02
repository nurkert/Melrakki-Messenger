// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_lane_field.dart';
import 'app_lane_lines.dart';

/// What the content of a row tells the lanes beside it. In a chat without lanes
/// nobody provides one.
final class LaneRowPlaces {
  /// The part of the message that its lane leads to.
  GlobalKey? bubble;

  /// Says that nobody wrote for hours.
  BuildContext? silence;
}

class LaneRowScope extends InheritedWidget {
  const LaneRowScope({
    super.key,
    required this.places,
    required this.inset,
    required super.child,
  });

  final LaneRowPlaces places;

  /// How much of the width of the row belongs to the lanes.
  final double inset;

  static LaneRowScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LaneRowScope>();

  @override
  bool updateShouldNotify(LaneRowScope old) =>
      old.places != places || old.inset != inset;
}

/// What the lane of a row leads to, if that is no `AppBubble`.
class LaneGoal extends StatefulWidget {
  const LaneGoal({super.key, required this.child});

  final Widget child;

  /// What is drawn of the one below [context], or null.
  static RenderBox? boxBelow(BuildContext context) {
    RenderBox? found;
    void visit(Element element) {
      if (found != null) return;
      if (element case StatefulElement(state: final _LaneGoalState goal)) {
        found = goal._key.currentContext?.findRenderObject() as RenderBox?;
      } else {
        element.visitChildElements(visit);
      }
    }

    context.visitChildElements(visit);
    return found;
  }

  @override
  State<LaneGoal> createState() => _LaneGoalState();
}

class _LaneGoalState extends State<LaneGoal> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    LaneRowScope.maybeOf(context)?.places.bubble = _key;
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

/// Leaves room for the lanes beside one row and says what they do there. They
/// are drawn by the [AppLaneField] behind all rows.
class AppLaneGutter extends StatefulWidget {
  const AppLaneGutter({
    super.key,
    required this.id,
    required this.row,
    required this.rows,
    required this.inset,
    required this.child,
  });

  /// Of the item.
  final String id;
  final AppLaneRow row;
  final LaneRows rows;
  final double inset;
  final Widget child;

  @override
  State<AppLaneGutter> createState() => _AppLaneGutterState();
}

class _AppLaneGutterState extends State<AppLaneGutter> {
  final _places = LaneRowPlaces();

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // The middle of the first line of a text.
    final line =
        (theme.space(8) +
            theme.space(9) +
            MediaQuery.textScalerOf(context).scale(AppTextSizes.body) * 1.4) /
        2;
    return _Gutter(
      id: widget.id,
      row: widget.row,
      rows: widget.rows,
      inset: widget.inset,
      isRtl: Directionality.of(context) == TextDirection.rtl,
      line: line,
      places: _places,
      child: LaneRowScope(
        places: _places,
        inset: widget.inset,
        child: widget.child,
      ),
    );
  }
}

class _Gutter extends SingleChildRenderObjectWidget {
  const _Gutter({
    required this.id,
    required this.row,
    required this.rows,
    required this.inset,
    required this.isRtl,
    required this.line,
    required this.places,
    required super.child,
  });

  final String id;
  final AppLaneRow row;
  final LaneRows rows;
  final double inset, line;
  final bool isRtl;
  final LaneRowPlaces places;

  @override
  RenderLaneGutter createRenderObject(BuildContext context) =>
      RenderLaneGutter(id, row, rows, inset, line, places, isRtl: isRtl);

  @override
  void updateRenderObject(BuildContext context, RenderLaneGutter gutter) =>
      gutter.update(id, row, inset, line, isRtl: isRtl);
}

/// One row, as the field finds it.
class RenderLaneGutter extends RenderShiftedBox {
  RenderLaneGutter(
    this._id,
    this._row,
    this._rows,
    this._inset,
    this._line,
    this._places, {
    required this._isRtl,
  }) : super(null);

  String _id;
  AppLaneRow _row;
  double _inset, _line;
  bool _isRtl;
  final LaneRowPlaces _places;

  /// The same as long as the view is there.
  final LaneRows _rows;

  /// The item of the list that this row is in.
  SliverMultiBoxAdaptorParentData? _item;
  RenderSliver? _list;

  String get id => _id;
  AppLaneRow get row => _row;

  /// Whether it is only kept, such as a row in which somebody types while it is
  /// far away. Then it has no place.
  bool get isAway => _item?.keptAlive ?? false;

  /// How far below [other] this row begins, or null if they are not in the same
  /// list. Much cheaper than to ask for the place of each on the screen.
  double? below(RenderLaneGutter other) {
    final list = _list;
    final from = other._item?.layoutOffset, to = _item?.layoutOffset;
    if (list == null || list != other._list || from == null || to == null) {
      return null;
    }
    final SliverConstraints(:axisDirection, :growthDirection) =
        list.constraints;
    return applyGrowthDirectionToAxisDirection(
              axisDirection,
              growthDirection,
            ) ==
            AxisDirection.down
        ? to - from
        : from + other.size.height - to - size.height;
  }

  /// Only until the next layout.
  ({double node, double? edge, (double, double)? silence})? _marks;

  void update(
    String id,
    AppLaneRow row,
    double inset,
    double line, {
    required bool isRtl,
  }) {
    // The field is drawn anew with every new set of rows.
    _id = id;
    _row = row;
    _marks = null;
    if (inset == _inset && line == _line && isRtl == _isRtl) return;
    _inset = inset;
    _line = line;
    _isRtl = isRtl;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var up = parent; up != null && _item == null; up = up.parent) {
      if (up.parentData case final SliverMultiBoxAdaptorParentData item) {
        _item = item;
        _list = up.parent! as RenderSliver;
      }
    }
    _rows.add(this);
  }

  @override
  void detach() {
    _rows.remove(this);
    _item = null;
    _list = null;
    super.detach();
  }

  @override
  void performLayout() {
    _marks = null;
    _rows.changed();
    final width = constraints.maxWidth;
    final room = math.max(0.0, width - _inset);
    final child = this.child!;
    child.layout(
      constraints.copyWith(minWidth: room, maxWidth: room),
      parentUsesSize: true,
    );
    (child.parentData! as BoxParentData).offset = Offset(
      _isRtl ? 0 : width - room,
      0,
    );
    size = constraints.constrain(Size(width, child.size.height));
  }

  /// Where the message begins, how high it is tied to its lane, and where the
  /// row speaks of a silence. Asked when everything is laid out.
  ({double node, double? edge, (double, double)? silence}) get marks =>
      _marks ??= _measure();

  ({double node, double? edge, (double, double)? silence}) _measure() {
    Rect? find(BuildContext? context) {
      if (context == null || !context.mounted) return null;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero, ancestor: this) & box.size;
    }

    final bubble = find(_places.bubble?.currentContext);
    final silence = find(_places.silence);
    return (
      node: bubble == null
          ? size.height / 2
          : bubble.top + math.min(bubble.height / 2, _line),
      edge: _isRtl ? bubble?.right : bubble?.left,
      silence: silence == null ? null : (0, silence.bottom),
    );
  }
}
