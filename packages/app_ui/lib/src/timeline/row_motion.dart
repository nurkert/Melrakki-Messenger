// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../tokens.g.dart';

/// A row of the view as it is, or was, on the screen.
final class RowSight {
  RowSight(this.id, this.place, {this.part, this.opacity = 1, Layer? layer}) {
    picture.layer = layer as OffsetLayer?;
  }

  final String id;
  final Rect place;

  /// What must not jump inside of it, such as its bubble.
  final Rect? part;
  final double opacity;

  /// What was drawn of it last. It outlives the row.
  final picture = LayerHandle<OffsetLayer>();

  void dispose() => picture.layer = null;
}

/// A row that is not in the view any more.
final class _Leaving {
  _Leaving(this.row, {this.way = 0});

  final RowSight row;

  /// How far it moves out of the view. Without that it fades.
  final double way;
  double opacity = 1;
}

/// Lets rows go and come when others are shown than before: those that go fade,
/// then the rest closes up, and back the same way.
///
/// The view has everything at its last place at once. This only paints the rows
/// where they are on the way there, from what is drawn already: nothing is
/// built, laid out or drawn anew, and somebody can scroll or change it again at
/// any moment.
final class RowMotion extends ChangeNotifier {
  RowMotion(TickerProvider vsync, this._look)
    : _time = AnimationController(vsync: vsync) {
    _time.addListener(() => _at < _length ? notifyListeners() : stop());
  }

  /// Says where the rows are after the layout, without those that nobody can
  /// see from here.
  final List<RowSight> Function() _look;
  final AnimationController _time;

  bool _isRunning = false, _isSettled = true;
  List<RowSight> _before = const [];
  Set<String> _known = const {}, _returning = const {};
  List<String> _ids = const [];

  final _from = <String, (Offset, double opacity)>{};
  final _coming = <String>{};
  final _leaving = <_Leaving>[];
  double _height = 0;
  bool _isRtl = false;

  /// The rows move from here on and are there at the end, in milliseconds.
  double _begins = 0, _length = 0;

  /// How long the animation runs at most: before the layout nobody knows whether
  /// a row stays.
  double _span = 0;

  /// The row that the others are measured from while somebody scrolls.
  (String, double)? _anchor;
  double _drift = 0;

  bool get isRunning => _isRunning;
  bool get hasLeaving => _leaving.isNotEmpty;

  static final double _fast = AppDurations.fast.inMilliseconds.toDouble();
  static final double _base = AppDurations.base.inMilliseconds.toDouble();

  /// [before] is on the screen now. In the next layout [next] is there instead
  /// of [last], the newest first.
  void begin(
    List<RowSight> before, {
    required Iterable<String> last,
    required List<String> next,
    required double height,
    bool isRtl = false,
  }) {
    final wasRunning = _isRunning;
    final left = next.toSet();
    // Whatever is still fading goes on with that, unless it comes back.
    final fading = [
      for (final gone in _leaving)
        if (gone.way == 0 && _opacityOf(gone) > 0.02)
          RowSight(
            gone.row.id,
            gone.row.place.translate(0, _drift),
            part: gone.row.part?.translate(0, _drift),
            opacity: _opacityOf(gone),
            layer: gone.row.picture.layer,
          ),
    ];
    _clear();
    _before = [...before, ...fading];
    _known = last.toSet();
    _returning = {for (final row in fading) row.id};
    _ids = next;
    _height = height;
    _isRtl = isRtl;
    final hasGone = _before.any(
      (row) => !left.contains(row.id) && _isSeen(row.place),
    );
    // Rows that are on their way do not stop for others.
    _begins = hasGone && !wasRunning ? _fast : 0;
    _length = _begins + _base;
    _span = math.max(_length, 2 * _fast);
    _isRunning = true;
    _isSettled = false;
    _time
      ..duration = Duration(milliseconds: _span.round())
      ..forward(from: 0);
  }

  bool _isSeen(Rect place) => place.bottom > 0 && place.top < _height;

  /// Called before anything is painted, when all rows have their place.
  void settle() {
    if (_isSettled) return;
    _isSettled = true;
    final now = _look()..sort((a, b) => a.place.top.compareTo(b.place.top));
    final before = {for (final row in _before) row.id: row};
    final here = {for (final row in now) row.id};
    double topOf(RowSight row, {required bool hasPart}) =>
        (hasPart ? row.part! : row.place).top;
    // From where to where, by the final height.
    final stays = <(double, double)>[];
    // One that faded and comes back did not move with the others. It goes on
    // between its neighbours.
    var least = double.negativeInfinity;
    for (final row in now) {
      final old = before[row.id];
      if (old == null) continue;
      final hasPart = row.part != null && old.part != null;
      var by = topOf(old, hasPart: hasPart) - topOf(row, hasPart: hasPart);
      if (_returning.contains(row.id)) {
        final next = now
            .skipWhile((other) => other != row)
            .where(
              (other) =>
                  before.containsKey(other.id) &&
                  !_returning.contains(other.id),
            )
            .firstOrNull;
        final most = next == null
            ? double.infinity
            : math.max(least, before[next.id]!.place.top);
        by = (row.place.top + by).clamp(least, most) - row.place.top;
      }
      least = math.max(least, row.place.top + by);
      var aside = 0.0;
      if (hasPart) {
        final left = old.part!.left - row.part!.left;
        final right = old.part!.right - row.part!.right;
        // One that keeps a side may only have another width now. The others
        // begin beside the lanes.
        final keeps = left.abs() < 0.5 || right.abs() < 0.5;
        aside = keeps
            ? 0
            : _isRtl
            ? right
            : left;
      }
      stays.add((row.place.top, by));
      _from[row.id] = (Offset(aside, by), old.opacity);
    }
    final isApart = stays.isEmpty;
    _comeIn(now, stays);
    _goOut(before.values.where((row) => !here.contains(row.id)), isApart);
    if (isApart) {
      // Nothing stays that could move: the others go, then these come, and no
      // words ever stand on others.
      _begins = 0;
      _length = _leaving.isEmpty ? _fast : 2 * _fast;
    }
    final held = now.where((row) => _isSeen(row.place));
    final first =
        held.where((row) => _from[row.id]?.$1.dy == 0).firstOrNull ??
        held.firstOrNull;
    _anchor = first == null ? null : (first.id, first.place.top);
    for (final row in [..._before, ...now]) {
      if (_leaving.every((gone) => gone.row != row)) row.dispose();
    }
    _before = const [];
  }

  /// The rows that were not on the screen before ride along with those that
  /// were.
  void _comeIn(List<RowSight> now, List<(double, double)> stays) {
    void enter(RowSight row, double by) {
      final isNew = !_known.contains(row.id) || stays.isEmpty;
      if (isNew) _coming.add(row.id);
      _from[row.id] = (Offset(0, by), isNew ? 0 : 1);
    }

    final others = [
      for (final row in now)
        if (!_from.containsKey(row.id)) row,
    ];
    if (stays.isEmpty) {
      for (final row in others) {
        enter(row, 0);
      }
      return;
    }
    var above = stays.first.$2, below = stays.last.$2;
    for (final row in others.reversed) {
      if (row.place.top >= stays.first.$1) continue;
      // One that was there, but further up than could be seen.
      if (_known.contains(row.id)) above = math.min(above, -row.place.bottom);
      enter(row, above);
    }
    for (final row in others) {
      final top = row.place.top;
      if (top < stays.first.$1) continue;
      final next = stays.indexWhere((stay) => stay.$1 > top);
      if (next < 0) {
        if (_known.contains(row.id)) below = math.max(below, _height - top);
        enter(row, below);
      } else {
        final (from, a) = stays[next - 1];
        final (to, b) = stays[next];
        enter(row, a + (b - a) * (top - from) / (to - from));
      }
    }
  }

  void _goOut(Iterable<RowSight> gone, bool isApart) {
    final place = {for (final (i, id) in _ids.indexed) id: i};
    // Newest first, so a larger number is further up.
    final stays = [
      for (final id in _from.keys)
        if (!_coming.contains(id)) ?place[id],
    ];
    final up = <RowSight>[], down = <RowSight>[];
    for (final row in gone) {
      if (!_isSeen(row.place)) continue;
      final at = place[row.id];
      if (at == null || stays.isEmpty) {
        _leaving.add(_Leaving(row)..opacity = row.opacity);
      } else {
        (at > stays.reduce(math.max) ? up : down).add(row);
      }
    }
    if (up.isNotEmpty) {
      final way = -up.map((row) => row.place.bottom).reduce(math.max);
      _leaving.addAll([for (final row in up) _Leaving(row, way: way)]);
    }
    if (down.isNotEmpty) {
      final way = _height - down.map((row) => row.place.top).reduce(math.min);
      _leaving.addAll([for (final row in down) _Leaving(row, way: way)]);
    }
    // What reaches over the next one lies on it, also on their way out.
    _leaving.sort((a, b) => b.row.place.top.compareTo(a.row.place.top));
  }

  double get _at => _time.value * _span;

  static double _ease(double share) =>
      Curves.easeOutCubic.transform(clampDouble(share, 0, 1));

  /// How far the rows have come.
  double get _moved => _ease((_at - _begins) / _base);

  /// How much of their way the rows still have before them: 1 to 0.
  double get ahead => _isRunning ? 1 - _moved : 0;

  /// How much is left of what goes: 1 to 0. And how much of what comes is there.
  double get out => _isRunning ? 1 - clampDouble(_at / _fast, 0, 1) : 0;
  double get come =>
      _isRunning ? clampDouble((_at - (_length - _fast)) / _fast, 0, 1) : 1;

  double _opacityOf(_Leaving gone) =>
      gone.way == 0 ? gone.opacity * out : gone.opacity;

  /// Other rows are there now, but not because of a [begin]: something has
  /// arrived meanwhile.
  void follow(List<String> ids) {
    if (_isRunning) _ids = ids;
  }

  /// A row that came into view on the way moves with the closest one, so that it
  /// never lies on others.
  (Offset, double) _join(String id) {
    final at = _ids.indexOf(id);
    if (at < 0) return (Offset.zero, 1);
    for (var by = 1; by < _ids.length; by++) {
      for (final i in [at - by, at + by]) {
        if (i < 0 || i >= _ids.length) continue;
        if (_from[_ids[i]] case (final from, _)) return (Offset(0, from.dy), 1);
      }
    }
    return (Offset.zero, 1);
  }

  (Offset, double)? _startOf(String id) =>
      _isRunning && _isSettled ? _from[id] ??= _join(id) : null;

  /// Where the row is painted, from its place.
  Offset shiftOf(String id) => switch (_startOf(id)) {
    (final from, _) => from * (1 - _moved),
    _ => Offset.zero,
  };

  double opacityOf(String id) => switch (_startOf(id)) {
    (_, final from) when from < 1 || _coming.contains(id) =>
      from + (1 - from) * (_coming.contains(id) ? come : 1 - out),
    _ => 1,
  };

  /// How far somebody has scrolled since the rows began to move. [topOf] says
  /// where a row is.
  double drift(double? Function(String id) topOf) {
    if (_anchor case (final id, final top)) {
      // Far away it tells nothing more, and neither do those that go.
      if (topOf(id) case final now?) _drift = now - top;
    }
    return _drift;
  }

  /// Paints the rows that are gone. [offset] is the one of the view.
  void paintLeaving(PaintingContext context, Offset offset) {
    for (final gone in _leaving) {
      final picture = gone.row.picture.layer;
      final alpha = (_opacityOf(gone) * 255).round();
      if (picture == null || alpha == 0) continue;
      final at =
          offset +
          gone.row.place.topLeft +
          Offset(0, _drift + gone.way * _moved);
      context.pushOpacity(Offset.zero, alpha, (context, _) {
        picture.offset = at;
        context.addLayer(picture);
      });
    }
  }

  /// Everything is at its place at once.
  void stop() {
    if (!_isRunning) return;
    _time.stop();
    _clear();
    notifyListeners();
  }

  void _clear() {
    _isRunning = false;
    _isSettled = true;
    for (final row in _before) {
      row.dispose();
    }
    for (final gone in _leaving) {
      gone.row.dispose();
    }
    _before = const [];
    _leaving.clear();
    _from.clear();
    _coming.clear();
    _anchor = null;
    _drift = 0;
  }

  @override
  void dispose() {
    _clear();
    _time.dispose();
    super.dispose();
  }
}
