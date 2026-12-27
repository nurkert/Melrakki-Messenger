// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

/// When one kind of shared state goes to the server.
///
/// The server sees when something changes. So it does not learn the rhythm of
/// writing, and never hears more than [most] times in an hour, whatever the
/// user, other devices or the server itself do.
///
/// All times are of a clock that only goes forward, not of the one on the wall.
final class WriteTimes {
  WriteTimes({required this.quiet, math.Random? random})
    : _random = random ?? math.Random();

  /// How long nobody has to change anything before it goes out.
  final Duration quiet;
  final math.Random _random;

  /// What can go out at once after a rest, and how long it takes until one more
  /// can.
  static const _burst = 6;
  static const _refill = Duration(seconds: 150);

  /// In any hour.
  static const most = _burst + 24;

  /// How long to wait before what the server lacks is written once more: at
  /// random, because the other device may be doing the same, and longer with
  /// each time.
  static const _shortest = Duration(seconds: 1);
  static const _longest = Duration(seconds: 5);
  static const _longestAfterLosses = Duration(hours: 1);

  /// So long after the last time it counts as a new one.
  static const _forgets = Duration(minutes: 10);

  /// When it could be written so many times again as to be full.
  Duration _fullAt = Duration.zero;
  Duration? _changed;
  Duration? _again;
  Duration _notBefore = Duration.zero;
  Duration? _lastLoss;
  Duration _lastWait = Duration.zero;
  var _losses = 0;
  var _failures = 0;
  var _isRefused = false;

  /// Null if there is nothing to write.
  Duration? get due {
    final after = switch ((_changed, _again)) {
      (null, null) => null,
      (null, final again?) => again,
      (final changed?, null) => changed + quiet,
      (final changed?, final again?) => _least(changed + quiet, again),
    };
    return after == null ? null : _most(after, _most(_notBefore, _nextFree));
  }

  bool isDue(Duration now) => switch (due) {
    final due? => due <= now,
    null => false,
  };

  Duration get _nextFree => _fullAt - _refill * (_burst - 1);

  static Duration _least(Duration a, Duration b) => a < b ? a : b;
  static Duration _most(Duration a, Duration b) => a > b ? a : b;

  /// Somebody has changed something here, as with every key.
  void changed(Duration now) => _changed = now;

  /// The user turns to something else.
  void hurry(Duration now) {
    if (_changed != null) soon(now);
  }

  /// There is something to write that nobody works on.
  void soon(Duration now) => _again = _least(_again ?? now, now);

  /// The server does not have what it had before, or should have.
  void lost(Duration now) {
    if (_again != null) return;
    if (_lastLoss case final last?
        when now - last > _most(_forgets, _lastWait * 2)) {
      _losses = 0;
    }
    _lastLoss = now;
    final wait = _shortest + (_longest - _shortest) * _random.nextDouble();
    _lastWait = _least(
      wait * (1 << math.min(_losses++, 12)),
      _longestAfterLosses,
    );
    _again = now + _lastWait;
  }

  /// What was lost before says nothing about what comes.
  void forgetLosses() => _losses = 0;

  /// How long it takes from [now] on until there was enough rest.
  Duration restAt(Duration now) => _most(_fullAt - now, Duration.zero);

  /// Goes on from an earlier session, which still had [rest] to wait. More than
  /// there can be is due to a clock that was set.
  void goOn(Duration now, Duration rest) =>
      _fullAt = now + _least(_most(rest, Duration.zero), _refill * _burst);

  /// The server has everything, or nothing of the rest has room there.
  void settled() => _changed = _again = null;

  /// It goes out now.
  void begin(Duration now) {
    _changed = _again = null;
    _fullAt = _most(_fullAt, now) + _refill;
  }

  void succeeded() => _failures = 0;

  /// [asked] is how long the server wants to be left alone.
  void failed(Duration now, {Duration? asked}) {
    _isRefused = asked != null;
    _notBefore =
        now +
        (asked ??
            Duration(seconds: math.min(1 << math.min(_failures++, 10), 300)));
    soon(now);
  }

  /// The connection is back.
  void online(Duration now) {
    if (!_isRefused) _notBefore = _least(_notBefore, now);
  }
}
