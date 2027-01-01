// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Holds messages of which some have something that lies on their neighbour. It
/// paints those after the others and asks them first about a press.
abstract interface class ReachPlane implements RenderObject {
  /// [thing] is somewhere below.
  void setReaching(AppRenderReach thing, {required bool isThere});
}

/// What reaches beyond its message and lies on the next one, such as reactions.
class AppReach extends SingleChildRenderObjectWidget {
  const AppReach({super.key, this.slack = 0, required Widget super.child});

  /// The lowest part of [child] that only makes it larger for a finger. There
  /// the neighbour comes first.
  final double slack;

  @override
  AppRenderReach createRenderObject(BuildContext context) =>
      AppRenderReach(slack);

  @override
  void updateRenderObject(BuildContext context, AppRenderReach renderObject) =>
      renderObject.slack = slack;
}

class AppRenderReach extends RenderProxyBox {
  AppRenderReach(this.slack);

  double slack;
  final _planes = <ReachPlane>[];

  /// A press on what is drawn of it, also outside of its message.
  bool hitDrawn(BoxHitTestResult result, Offset position) =>
      position.dy < size.height - slack && hitTest(result, position: position);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var node = parent; node != null; node = node.parent) {
      if (node is ReachPlane) {
        _planes.add(node..setReaching(this, isThere: true));
      }
    }
  }

  @override
  void detach() {
    for (final plane in _planes) {
      plane.setReaching(this, isThere: false);
    }
    _planes.clear();
    super.detach();
  }
}
