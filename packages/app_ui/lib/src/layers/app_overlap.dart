// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lets [child] reach beyond its place, to any side. What reaches out is
/// drawn and takes touches, but needs no room. Touches only arrive if the parent
/// is large enough, such as the column in which it lies between others.
class AppOverlap extends SingleChildRenderObjectWidget {
  const AppOverlap({
    super.key,
    this.above = 0,
    this.below = 0,
    this.left = 0,
    this.right = 0,
    required Widget super.child,
  });

  final double above;
  final double below;
  final double left, right;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOverlap(above, below, left, right);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderOverlap)
        ..above = above
        ..below = below
        ..left = left
        ..right = right;
}

class _RenderOverlap extends RenderShiftedBox {
  _RenderOverlap(this._above, this._below, this._left, this._right)
    : super(null);

  double _left;
  set left(double value) {
    if (_left == value) return;
    _left = value;
    markNeedsLayout();
  }

  double _right;
  set right(double value) {
    if (_right == value) return;
    _right = value;
    markNeedsLayout();
  }

  double _above;
  set above(double value) {
    if (_above == value) return;
    _above = value;
    markNeedsLayout();
  }

  double _below;
  set below(double value) {
    if (_below == value) return;
    _below = value;
    markNeedsLayout();
  }

  Size _around(Size child) => Size(
    (child.width - _left - _right).clamp(0, 9999),
    (child.height - _above - _below).clamp(0, 9999),
  );

  BoxConstraints _within(BoxConstraints box) => box.copyWith(
    minHeight: 0,
    minWidth: _left + _right == 0 ? null : 0,
    maxWidth: box.maxWidth + _left + _right,
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      _around(Size(0, super.computeMinIntrinsicHeight(width))).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _around(Size(0, super.computeMaxIntrinsicHeight(width))).height;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_around(child!.getDryLayout(_within(constraints))));

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(_within(constraints), parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset(-_left, -_above);
    size = constraints.constrain(_around(child.size));
  }

  /// Also outside its own size.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}
