// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps the rows of a list where they are seen when something above them comes
/// or goes: a chat that stays at the top now, or one that got a message.
///
/// Where the first row is in view, others come before it and it goes down, so
/// that what is new is seen. The same holds at the very top.
class SliverKeepPlace extends SingleChildRenderObjectWidget {
  /// [sliver] is a list that shows one row for each of [ids], in that order.
  const SliverKeepPlace({
    super.key,
    required this.ids,
    this.covered = 0,
    required Widget sliver,
  }) : super(child: sliver);

  final List<String> ids;

  /// What floats above the list hides so much of it.
  final double covered;

  @override
  RenderSliver createRenderObject(BuildContext context) =>
      _RenderKeepPlace(ids, covered);

  @override
  void updateRenderObject(BuildContext context, RenderSliver renderObject) =>
      (renderObject as _RenderKeepPlace)
        ..ids = ids
        ..covered = covered;
}

class _RenderKeepPlace extends RenderProxySliver {
  _RenderKeepPlace(this._ids, this.covered);

  /// Taken in with the next layout: what it stands for changes the layout too.
  double covered;

  List<String> _ids;
  set ids(List<String> value) {
    if (identical(value, _ids)) return;
    _ids = value;
    _isChanged = true;
    markNeedsLayout();
  }

  bool _isChanged = false;

  /// Of the last layout: how far the list was scrolled, what was above, and
  /// where the rows began that are seen from their beginning.
  double _scrolled = 0;
  double _above = 0;
  var _seen = <String, double>{};
  bool _isFirstInView = false;

  /// So close to the top somebody means to be there. A trackpad rarely stops
  /// at the last pixel.
  static const _almost = 20.0;

  /// The rows find their place with the first one. The others are for the odd
  /// case that this brings more of them.
  static const _mostTries = 4;
  int _tries = 0;

  @override
  void performLayout() {
    super.performLayout();
    if (geometry!.scrollOffsetCorrection case final by?) {
      // The rows stay where they are seen, so nobody has scrolled.
      _scrolled += by;
      return;
    }
    final constraints = this.constraints;
    final edge =
        constraints.viewportMainAxisExtent - constraints.remainingPaintExtent;
    final above = constraints.precedingScrollExtent;
    final scrolled = above + constraints.scrollOffset - edge;
    final rows = <String, double>{};
    void visit(RenderObject object) {
      if (object is! RenderSliverMultiBoxAdaptor) {
        return object.visitChildren(visit);
      }
      object.visitChildren((row) {
        final data = row.parentData! as SliverMultiBoxAdaptorParentData;
        final (index, offset) = (data.index, data.layoutOffset);
        if (data.keptAlive || index == null || offset == null) return;
        if (index >= _ids.length) return;
        rows[_ids[index]] = offset - constraints.scrollOffset + edge;
      });
    }

    visit(child!);
    if (_scrolled > _almost &&
        (above != _above || _isChanged && !_isFirstInView)) {
      // Who scrolls meanwhile goes on.
      final moved = scrolled - _scrolled;
      final votes = <int, ({int count, double by})>{};
      for (final MapEntry(key: id, value: before) in _seen.entries) {
        final by = switch (rows[id]) {
          null => null,
          final top => top - before + moved,
        };
        if (by == null) continue;
        final key = (by * 2).round();
        votes[key] = (count: (votes[key]?.count ?? 0) + 1, by: by);
      }
      // One of them can have been moved itself. The others say what is still.
      var most = (count: 0, by: 0.0);
      for (final vote in votes.values) {
        if (vote.count > most.count) most = vote;
      }
      // Not beyond the end of the list, which is known once the last row is.
      final left = !rows.containsKey(_ids.lastOrNull)
          ? double.infinity
          : above +
                geometry!.scrollExtent -
                constraints.viewportMainAxisExtent -
                scrolled;
      final by = clampDouble(most.by, -scrolled, math.max(0, left));
      if (by.abs() > precisionErrorTolerance && _tries < _mostTries) {
        _tries++;
        _scrolled += by;
        geometry = SliverGeometry(scrollOffsetCorrection: by);
        return;
      }
    }
    _tries = 0;
    _isChanged = false;
    _above = above;
    _scrolled = scrolled;
    // Until half of it is gone.
    _isFirstInView = switch (rows[_ids.firstOrNull]) {
      final top? => top + (rows[_ids.elementAtOrNull(1)] ?? top) >= 2 * covered,
      null => false,
    };
    _seen = {
      for (final MapEntry(key: id, value: top) in rows.entries)
        if (top >= covered && top < constraints.viewportMainAxisExtent) id: top,
    };
  }
}
