// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps the rows of a list where they are seen when something above them comes
/// or goes: a chat that stays at the top now, or one that got a message.
///
/// At the very top of the list nothing is held, so that what is new is seen.
class SliverKeepPlace extends SingleChildRenderObjectWidget {
  /// [sliver] is a list that shows one row for each of [ids], in that order.
  const SliverKeepPlace({super.key, required this.ids, required Widget sliver})
    : super(child: sliver);

  final List<String> ids;

  @override
  RenderSliver createRenderObject(BuildContext context) =>
      _RenderKeepPlace(ids);

  @override
  void updateRenderObject(BuildContext context, RenderSliver renderObject) =>
      (renderObject as _RenderKeepPlace).ids = ids;
}

class _RenderKeepPlace extends RenderProxySliver {
  _RenderKeepPlace(this._ids);

  List<String> _ids;
  set ids(List<String> value) {
    if (identical(value, _ids)) return;
    _ids = value;
    _isChanged = true;
    markNeedsLayout();
  }

  bool _isChanged = false;

  /// Of the last layout: how far the list was scrolled, what was above, and
  /// where the visible rows began.
  double _scrolled = 0;
  double _above = 0;
  var _seen = <String, double>{};

  /// The rows find their place with the first one. The others are for the odd
  /// case that this brings more of them.
  static const _mostTries = 4;
  int _tries = 0;

  @override
  void performLayout() {
    super.performLayout();
    if (geometry!.scrollOffsetCorrection != null) return;
    final constraints = this.constraints;
    final edge =
        constraints.viewportMainAxisExtent - constraints.remainingPaintExtent;
    final above = constraints.precedingScrollExtent;
    final scrolled = above + constraints.scrollOffset - edge;
    final rows = <String, ({double top, double height})>{};
    void visit(RenderObject object) {
      if (object is! RenderSliverMultiBoxAdaptor) {
        return object.visitChildren(visit);
      }
      object.visitChildren((row) {
        final data = row.parentData! as SliverMultiBoxAdaptorParentData;
        final (index, offset) = (data.index, data.layoutOffset);
        if (data.keptAlive || index == null || offset == null) return;
        if (index >= _ids.length) return;
        rows[_ids[index]] = (
          top: offset - constraints.scrollOffset + edge,
          height: (row as RenderBox).size.height,
        );
      });
    }

    visit(child!);
    if ((_isChanged || above != _above) && _scrolled > 0) {
      // Who scrolls meanwhile goes on.
      final moved = scrolled - _scrolled;
      final votes = <int, ({int count, double by})>{};
      for (final MapEntry(key: id, value: before) in _seen.entries) {
        final by = switch (rows[id]) {
          null => null,
          final row => row.top - before + moved,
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
      final by = most.by < -scrolled ? -scrolled : most.by;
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
    _seen = {
      for (final MapEntry(key: id, value: row) in rows.entries)
        if (row.top + row.height > 0 &&
            row.top < constraints.viewportMainAxisExtent)
          id: row.top,
    };
  }
}
