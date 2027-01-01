// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' show lerpDouble;

import 'package:app_core/app_core.dart';
import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../tokens.g.dart';
import 'lane_swing.dart';

/// What moves in the lanes beside a conversation. Only the lines are painted
/// anew for it: no message is built or laid out, and all of them can be read
/// from the first frame on. At rest nothing runs.
final class AppLaneMotion extends ChangeNotifier {
  AppLaneMotion(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  Duration _now = Duration.zero;
  bool _isStill = false;

  /// With reduced motion everything is at its end at once.
  set isStill(bool value) {
    if (value == _isStill) return;
    _isStill = value;
    if (value) _stop();
  }

  Duration? _grows;
  final _sent = <String, Duration>{};
  final _ends = <LaneId, LaneEnding>{};

  bool get isActive => _ticker.isActive;

  /// The chat is opened: the lanes grow from the top down.
  void grow() {
    if (_begin()) _grows = _now;
  }

  /// The user has sent what stands in the row [id]: a drop runs from the tab up
  /// to its node. Nothing happens if it has none, because it goes on with a
  /// block of messages.
  void sent(String id) {
    if (_begin()) _sent[id] = _now;
  }

  /// The [lane] that led to [tab] curves back into the one it came from.
  void ended(LaneId lane, Object tab) {
    if (_begin()) (_ends[lane] ??= LaneEnding._(tab))._turn(_now, to: 1);
  }

  /// It goes on after all, from wherever its line is now.
  void goesOn(LaneId lane) => _ends[lane]?._turn(_now, to: 0);

  bool _begin() {
    if (_isStill) return false;
    if (!_ticker.isActive) {
      _now = Duration.zero;
      _ticker.start();
    }
    return true;
  }

  void _tick(Duration elapsed) {
    _now = elapsed;
    bool isOver(Duration from, Duration length) => elapsed - from >= length;
    if (_grows case final from? when isOver(from, AppDurations.grow)) {
      _grows = null;
    }
    _sent.removeWhere((_, from) => isOver(from, _flight + LaneSwing.length));
    _ends.removeWhere((_, end) => isOver(end._since, AppDurations.grow));
    if (_grows == null && _sent.isEmpty && _ends.isEmpty) return _stop();
    notifyListeners();
  }

  void _stop() {
    _ticker.stop();
    _grows = null;
    _sent.clear();
    _ends.clear();
    notifyListeners();
  }

  static const _flight = AppDurations.base;

  static double _share(Duration since, Duration now, Duration length) =>
      Curves.easeOutCubic.transform(
        clampDouble((now - since).inMicroseconds / length.inMicroseconds, 0, 1),
      );

  /// How far the lanes have grown, or null if they are all there.
  double? get growth => switch (_grows) {
    final from? => _share(from, _now, AppDurations.grow),
    null => null,
  };

  bool get hasDrops => _sent.isNotEmpty;

  /// How far the drop for this row has come, or null if there is none.
  double? flightTo(String? id) => switch (_sent[id]) {
    final from? when _now - from < _flight => _share(from, _now, _flight),
    _ => null,
  };

  /// How long ago a drop arrived there, in seconds, or null.
  double? sinceArrival(String? id) => switch (_sent[id]) {
    final from? when _now - from >= _flight =>
      (_now - from - _flight).inMicroseconds / 1e6,
    _ => null,
  };

  Map<LaneId, LaneEnding> get endings => _ends;

  /// How far this one has curved back.
  double shareOf(LaneEnding ending) => ending._at(_now);

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// A lane on its way back, or going on again.
final class LaneEnding {
  LaneEnding._(this.tab);

  final Object tab;

  /// Its column, for when the message where it ends is further up.
  RowLane? lane;

  double _from = 0, _to = 0;
  Duration _since = Duration.zero;

  bool get goesOn => _to == 0;

  void _turn(Duration now, {required double to}) {
    if (to == _to) return;
    _from = _at(now);
    _to = to;
    _since = now;
  }

  double _at(Duration now) => lerpDouble(
    _from,
    _to,
    AppLaneMotion._share(_since, now, AppDurations.grow),
  )!;
}
