// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

enum AppBesideSlot { bubble, readers }

/// A bubble with the pictures of its readers behind it, at its lower edge. They
/// do not change its height.
class AppBeside
    extends SlottedMultiChildRenderObjectWidget<AppBesideSlot, RenderBox> {
  const AppBeside({
    super.key,
    required this.bubble,
    required this.widest,
    this.readers,
    required this.isFlipped,
  });

  final Widget bubble;

  /// The most the bubble may take. The readers get the rest.
  final double widest;
  final Widget? readers;

  /// Whether it stands at the right.
  final bool isFlipped;

  static const gap = 6.0;

  @override
  Iterable<AppBesideSlot> get slots => AppBesideSlot.values;

  @override
  Widget? childForSlot(AppBesideSlot slot) => switch (slot) {
    AppBesideSlot.bubble => bubble,
    AppBesideSlot.readers => readers,
  };

  @override
  RenderBeside createRenderObject(BuildContext context) =>
      RenderBeside(widest, isFlipped: isFlipped);

  @override
  void updateRenderObject(BuildContext context, RenderBeside renderObject) =>
      renderObject.update(widest, isFlipped: isFlipped);
}

class RenderBeside extends RenderBox
    with SlottedContainerRenderObjectMixin<AppBesideSlot, RenderBox> {
  RenderBeside(this._widest, {required this._isFlipped});

  double _widest;
  bool _isFlipped;

  void update(double widest, {required bool isFlipped}) {
    if (widest == _widest && isFlipped == _isFlipped) return;
    _widest = widest;
    _isFlipped = isFlipped;
    markNeedsLayout();
  }

  void _put(RenderBox child, double x, double y) =>
      (child.parentData! as BoxParentData).offset = Offset(x, y);

  @override
  void performLayout() {
    final bubble = childForSlot(AppBesideSlot.bubble)!
      ..layout(BoxConstraints(maxWidth: _widest), parentUsesSize: true);
    final Size(:width, :height) = bubble.size;
    final readers = childForSlot(AppBesideSlot.readers)
      ?..layout(
        BoxConstraints(
          maxWidth: math.max(0, constraints.maxWidth - width - AppBeside.gap),
        ),
        parentUsesSize: true,
      );
    final more = readers == null || readers.size.width == 0
        ? 0.0
        : readers.size.width + AppBeside.gap;
    size = constraints.constrain(Size(width + more, height));
    _put(bubble, _isFlipped ? more : 0, 0);
    if (readers != null) {
      _put(
        readers,
        _isFlipped ? 0 : width + AppBeside.gap,
        height - readers.size.height,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  /// The pictures are lower than a finger needs, so their place begins above.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    for (final slot in [AppBesideSlot.readers, AppBesideSlot.bubble]) {
      final child = childForSlot(slot);
      if (child == null) continue;
      final isHit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, at) => child.hitTest(result, position: at),
      );
      if (isHit) {
        result.add(BoxHitTestEntry(this, position));
        return true;
      }
    }
    return false;
  }
}
