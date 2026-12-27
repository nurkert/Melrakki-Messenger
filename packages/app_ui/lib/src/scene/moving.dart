// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// A number on its way to [target]. It can get another one at any time and
/// goes on from where it is.
sealed class Moving {
  Moving(this.value) : target = value;

  double value;
  double target;
  double velocity = 0;

  bool get isStill => value == target && velocity == 0;

  /// There at once.
  void jump(double to) {
    value = target = to;
    velocity = 0;
  }

  void step(double seconds);
}

/// Follows a critically damped spring and keeps its speed when it is sent
/// elsewhere.
final class SpringMoving extends Moving {
  SpringMoving(super.value, {required double response, required this.near})
    : _pace = 2 * math.pi / response;

  final double _pace;

  /// Closer than this it is there.
  final double near;

  @override
  void step(double seconds) {
    final away = value - target;
    final push = velocity + _pace * away;
    final fall = math.exp(-_pace * seconds);
    final now = (away + push * seconds) * fall;
    velocity = (push - _pace * (away + push * seconds)) * fall;
    value = target + now;
    if (now.abs() < near && velocity.abs() < near * 20) jump(target);
  }
}

/// Goes from 0 to 1 in [seconds], and back just as fast.
final class SteadyMoving extends Moving {
  SteadyMoving(super.value, Duration duration)
    : seconds = duration.inMicroseconds / Duration.microsecondsPerSecond;

  final double seconds;

  /// Waits this long before it goes on.
  double delay = 0;

  @override
  bool get isStill => value == target;

  @override
  void jump(double to) {
    delay = 0;
    super.jump(to);
  }

  @override
  void step(double seconds) {
    if (isStill) return;
    var left = seconds;
    if (delay > 0) {
      left -= delay;
      delay = math.max(0, -left);
      if (left <= 0) return;
    }
    final most = left / this.seconds;
    value = (target - value).abs() <= most
        ? target
        : value + (target > value ? most : -most);
  }
}

/// Moves many numbers with one clock. It stands still, and asks for no frames,
/// as soon as all of them have arrived.
///
/// Listeners only draw. Whoever has to build something listens to [onStep].
class MovingGroup extends ChangeNotifier {
  MovingGroup(TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick);
  }

  late final Ticker _ticker;
  final _all = <Moving>{};
  Duration _last = Duration.zero;

  /// Called after each step, between frames.
  final onStep = ObserverList<VoidCallback>();

  /// What a finger holds: from where to where each number goes with [way].
  Map<Moving, (double, double)> held = const {};

  bool get isMoving => _ticker.isActive;

  T add<T extends Moving>(T moving) {
    _all.add(moving);
    return moving;
  }

  void remove(Moving moving) => _all.remove(moving);

  /// Sends [moving] to [to]. A held one follows its finger instead.
  void send(Moving moving, double to, {bool atOnce = false}) {
    assert(to.isFinite, 'nothing arrives at $to');
    if (held.containsKey(moving)) return;
    if (atOnce) {
      moving.jump(to);
    } else {
      moving.target = to;
    }
    wake();
  }

  /// Where [moving] is going has moved to [to], and it moves along: what was
  /// left of its way stays the same.
  void shift(Moving moving, double to) {
    if (held.containsKey(moving)) return;
    moving
      ..value += to - moving.target
      ..target = to;
    wake();
  }

  /// Puts every held number at [way] between its two ends.
  void drive(double way) {
    for (final MapEntry(key: moving, value: (from, to)) in held.entries) {
      moving
        ..value = from + (to - from) * way
        ..target = moving.value
        ..velocity = 0;
    }
    notifyListeners();
  }

  /// Draws the change, and starts the clock if something is not there yet.
  void wake() {
    notifyListeners();
    if (_ticker.isActive || _all.every((moving) => moving.isStill)) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _onTick(Duration now) {
    final seconds =
        (now - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = now;
    if (seconds > 0) {
      for (final moving in [..._all]) {
        if (!held.containsKey(moving)) moving.step(seconds);
      }
    }
    for (final listener in [...onStep]) {
      listener();
    }
    if (_ticker.isActive && _all.every((moving) => moving.isStill)) {
      _ticker.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
