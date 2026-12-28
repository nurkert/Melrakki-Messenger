// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

/// The sensor beside the earpiece and the way of the sound. `EarChannel` is the
/// phone; tests put their own in its place.
abstract interface class EarSystem {
  /// Whether this is a phone that can do it. Asks no sensor.
  Future<bool> get isThere;

  /// From now on [listener] is told, and nobody else.
  void listen(EarListener listener);

  /// Turns the sensor on or off. While it is on, the system makes the screen
  /// dark as long as something is near. Where the sound goes elsewhere already,
  /// to headphones, a car or a call, the sensor stays off and
  /// [EarListener.taken] is called.
  ///
  /// Something can still be near when it is turned off. Then the screen stays
  /// dark until it has left.
  void watch({required bool isOn});

  /// Leads the sound to the earpiece. False if it does not go there.
  Future<bool> toEar();

  /// The way that the sound had before. Without a sound, other programs go on.
  void giveBack();
}

abstract interface class EarListener {
  void near({required bool isNear});

  /// The sound goes to headphones, a loudspeaker elsewhere, a car or a call.
  void taken();
}

/// The voice message that plays, as far as it matters here.
abstract interface class EarSound {
  Duration get place;

  /// Stands still without being paused: nobody is told, and other programs do
  /// not begin.
  void hold({required bool isHeld});

  Future<void> seek(Duration to);
  Future<void> pause();
}

/// Decides when a voice message is heard at the ear.
///
/// - The sensor is on only while a voice message plays, and after its end until
///   the phone has left the ear.
/// - At the first sign of something near the sound stands still, so that it is
///   never loud at the ear. If it was only a hand, it goes on where it was.
///   Otherwise it goes on at the ear, a little earlier.
/// - Once the phone has left the ear the message is paused, so that nobody else
///   hears the rest.
/// - Whatever ends the sound gives everything back.
final class EarListening implements EarListener {
  EarListening(
    this._system, {
    this._mayBegin = _always,
    this._onChanged,
    this._onUse,
  });

  /// So long something has to be near.
  static const settling = Duration(milliseconds: 300);

  /// So long it has to be gone. A phone moves at the ear.
  static const leaving = Duration(milliseconds: 500);

  /// What was said while the phone was on its way is heard once more.
  static const back = Duration(seconds: 2);

  /// The next message may take a moment to load, and music that went on at once
  /// would be loud at the ear.
  static const lingering = Duration(seconds: 10);

  /// So long the system may take to lead the sound to the ear.
  static const patience = Duration(seconds: 2);

  /// Whoever listens uses the app, but not for ever: a phone can also lie on
  /// its face, with a long row of messages. So this is for one lift, not for one
  /// message: every further one needs a hand that plays.
  static const use = Duration(seconds: 10);
  static const longestUse = Duration(minutes: 15);

  static bool _always() => true;

  final EarSystem _system;

  /// False while a recording has the sound of the phone.
  final bool Function() _mayBegin;
  final void Function()? _onChanged;

  /// Called again and again while somebody listens at the ear.
  final void Function()? _onUse;

  EarSound? _sound;
  var _isOn = true;
  var _isClosed = false;
  var _isWatching = false;
  var _isNear = false;
  var _isHeld = false;
  var _isAtEar = false;

  /// Where it was when the phone left the ear.
  Duration _leftAt = Duration.zero;

  /// The one thing that is waited for: settling or leaving.
  Timer? _timer;

  /// Runs between two messages, however the phone moves.
  Timer? _lingers;
  Timer? _uses;

  /// How often [_onUse] was called since the phone was lifted.
  var _used = 0;

  /// Counts what makes an answer of the system too late.
  var _run = 0;

  /// Whether the sound is at the ear, also shortly after its end.
  bool get isAtEar => _isAtEar;

  /// The choice of the user. While it is off the sensor is never asked.
  set isOn(bool value) {
    if (_isOn == value) return;
    _isOn = value;
    if (value) {
      if (_sound case final sound?) {
        _sound = null;
        begins(sound);
      }
      return;
    }
    _end();
  }

  /// Not with [release] alone: at the ear, or on the way there, the rest would be
  /// loud.
  void _end() {
    if (_isAtEar || _isHeld) unawaited(_sound?.pause());
    release();
  }

  /// [sound] plays from now on.
  void begins(EarSound sound) {
    if (_isClosed || identical(sound, _sound)) return;
    if (_sound case final other?) stops(other);
    _sound = sound;
    if (!_isOn || !_mayBegin()) return;
    if (_isAtEar) {
      // The next one of a row, or the same again.
      _lingers?.cancel();
      // It can be leaving already. Then this one stops with it.
      _leftAt = sound.place;
      _countUse();
      return;
    }
    if (!_isWatching) {
      _isWatching = true;
      _system
        ..listen(this)
        ..watch(isOn: true);
    }
  }

  /// [sound] does not play any more, for whatever reason.
  void stops(EarSound sound, {bool hasEnded = false}) {
    if (!identical(sound, _sound)) return;
    _uses?.cancel();
    if (hasEnded && _isAtEar && _isNear && !_isHeld) {
      _sound = null;
      _lingers = Timer(lingering, release);
    } else {
      release();
      _sound = null;
    }
  }

  @override
  void near({required bool isNear}) {
    if (!_isWatching || isNear == _isNear) return;
    _isNear = isNear;
    if (_isAtEar) {
      if (isNear) {
        // It has not really left.
        _timer?.cancel();
        return;
      }
      _leftAt = _sound?.place ?? Duration.zero;
      _wait(leaving, _leave);
    } else if (_sound case final sound?) {
      if (isNear) {
        _isHeld = true;
        sound.hold(isHeld: true);
        _wait(settling, _turn);
      } else {
        // A hand, or a sleeve.
        _timer?.cancel();
        _letGo();
      }
    }
  }

  @override
  void taken() {
    if (_isWatching) release();
  }

  Future<void> _turn() async {
    final sound = _sound!;
    final run = _run;
    _isAtEar = true;
    _onChanged?.call();
    var isThere = false;
    try {
      isThere = await _system.toEar().timeout(patience, onTimeout: () => false);
    } catch (_) {
      // Then it is not there.
    }
    if (run != _run) return;
    // Better silent than loud.
    if (!isThere) return unawaited(sound.pause());
    final place = sound.place;
    await sound.seek(place > back ? place - back : Duration.zero);
    if (run != _run) return;
    _letGo();
    _used = 0;
    _countUse();
  }

  void _leave() {
    final sound = _sound;
    if (sound == null) return release();
    final to = _leftAt;
    final since = sound.place - to;
    unawaited(sound.pause());
    // Unless somebody has moved it meanwhile.
    if (since > Duration.zero && since < back) unawaited(sound.seek(to));
  }

  /// Gives everything back at once, whatever is going on. A sound that still
  /// plays goes on, wherever the system leads it.
  void release() {
    _run++;
    _timer?.cancel();
    _lingers?.cancel();
    _uses?.cancel();
    if (_isAtEar) {
      _isAtEar = false;
      _system.giveBack();
      _onChanged?.call();
    }
    _letGo();
    if (_isWatching) {
      _isWatching = _isNear = false;
      _system.watch(isOn: false);
    }
  }

  /// For good.
  void close() {
    _isClosed = true;
    _end();
    _sound = null;
  }

  void _letGo() {
    if (!_isHeld) return;
    _isHeld = false;
    _sound?.hold(isHeld: false);
  }

  void _wait(Duration time, void Function() then) {
    _timer?.cancel();
    _timer = Timer(time, then);
  }

  void _countUse() {
    _uses?.cancel();
    if (_used > longestUse.inSeconds ~/ use.inSeconds) return;
    _used++;
    _onUse?.call();
    _uses = Timer(use, _countUse);
  }
}
