// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Something that scrolls, and what floats above it at the top and at the
/// bottom. The scrolling part fills all of the room and gets to know, in the
/// same frame, how much of it is covered.
///
/// The keyboard and a screen reader go from top to bottom: the scrolling part
/// begins at the same edge as [top], so its place alone would not say it.
class AppFloating extends StatelessWidget {
  const AppFloating({
    super.key,
    required this.top,
    required this.bottom,
    required this.builder,
  });

  final Widget top;
  final Widget bottom;

  /// Gets the heights of [top] and [bottom].
  final Widget Function(BuildContext context, EdgeInsets covered) builder;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: OrderedTraversalPolicy(),
    child: BackdropGroup(
      child: CustomMultiChildLayout(
        delegate: _FloatingLayout(),
        children: [
          _part(
            _Part.body,
            1,
            LayoutBuilder(
              builder: (context, constraints) =>
                  builder(context, (constraints as _BodyConstraints).covered),
            ),
          ),
          _part(_Part.top, 0, top),
          _part(_Part.bottom, 2, bottom),
        ],
      ),
    ),
  );

  Widget _part(_Part id, double order, Widget child) => LayoutId(
    id: id,
    child: Semantics(
      container: true,
      explicitChildNodes: true,
      sortKey: OrdinalSortKey(order),
      child: FocusTraversalOrder(
        order: NumericFocusOrder(order),
        child: FocusTraversalGroup(child: child),
      ),
    ),
  );
}

enum _Part { body, top, bottom }

/// Tells a [LayoutBuilder] more than the size.
class _BodyConstraints extends BoxConstraints {
  _BodyConstraints(super.size, this.covered) : super.tight();

  final EdgeInsets covered;

  @override
  bool operator ==(Object other) =>
      super == other && other is _BodyConstraints && covered == other.covered;

  @override
  int get hashCode => Object.hash(super.hashCode, covered);
}

class _FloatingLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final room = BoxConstraints(
      minWidth: size.width,
      maxWidth: size.width,
      maxHeight: size.height,
    );
    final top = layoutChild(_Part.top, room).height;
    final bottom = layoutChild(_Part.bottom, room).height;
    layoutChild(
      _Part.body,
      _BodyConstraints(size, EdgeInsets.only(top: top, bottom: bottom)),
    );
    positionChild(_Part.body, Offset.zero);
    positionChild(_Part.top, Offset.zero);
    positionChild(_Part.bottom, Offset(0, size.height - bottom));
  }

  @override
  bool shouldRelayout(_FloatingLayout old) => false;
}

/// A list that goes on below what floats above it. Whatever has to come into
/// view, for the keyboard or a screen reader, comes out from below that.
class AppCoveredScroll extends CustomScrollView {
  const AppCoveredScroll({
    super.key,
    super.controller,
    super.slivers,
    super.physics,
    required this.covered,
  });

  final EdgeInsets covered;

  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) => _CoveredViewport(
    axisDirection: axisDirection,
    offset: offset,
    covered: covered,
    clipBehavior: clipBehavior,
    slivers: slivers,
  );
}

/// The same for one row after the other.
class AppCoveredList extends ListView {
  AppCoveredList({
    super.key,
    super.controller,
    super.padding,
    required this.covered,
    required super.itemCount,
    required super.itemBuilder,
    required super.separatorBuilder,
    super.findItemIndexCallback,
  }) : super.separated();

  final EdgeInsets covered;

  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) => _CoveredViewport(
    axisDirection: axisDirection,
    offset: offset,
    covered: covered,
    clipBehavior: clipBehavior,
    slivers: slivers,
  );
}

class _CoveredViewport extends Viewport {
  _CoveredViewport({
    super.axisDirection,
    required super.offset,
    required this.covered,
    super.clipBehavior,
    super.slivers,
  });

  final EdgeInsets covered;

  @override
  RenderViewport createRenderObject(BuildContext context) =>
      _RenderCoveredViewport(
        axisDirection: axisDirection,
        crossAxisDirection: Viewport.getDefaultCrossAxisDirection(
          context,
          axisDirection,
        ),
        offset: offset,
        clipBehavior: clipBehavior,
        covered: covered,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderCoveredViewport renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject.covered = covered;
  }
}

class _RenderCoveredViewport extends RenderViewport {
  _RenderCoveredViewport({
    super.axisDirection,
    required super.crossAxisDirection,
    required super.offset,
    super.clipBehavior,
    required this.covered,
  });

  /// Only asked for when something is to come into view.
  EdgeInsets covered;

  @override
  RevealedOffset getOffsetToReveal(
    RenderObject target,
    double alignment, {
    Rect? rect,
    Axis? axis,
  }) {
    final found = super.getOffsetToReveal(
      target,
      alignment,
      rect: rect,
      axis: axis,
    );
    // In a small window the edges can cover most of it. The room for one row
    // is always left, or at least half of the window.
    double least(double here, double there) =>
        math.min(here, math.max(size.height / 2, size.height - there - 72));
    final by =
        least(covered.bottom, covered.top) * alignment -
        least(covered.top, covered.bottom) * (1 - alignment);
    return RevealedOffset(
      offset: found.offset + by,
      rect: found.rect.translate(0, -by),
    );
  }
}
