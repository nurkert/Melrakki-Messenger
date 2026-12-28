// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'ear/ear_listening.dart';
import 'media_source.dart';
import 'player_channel.dart';
import 'voice/voice_file.dart';

enum PlayerPhase {
  opening,
  ready,

  /// See [MediaPlayer.problem].
  failed,
  closed,
}

enum PlayerProblem {
  /// This system has no decoder for it, such as WebM on Apple, or its picture
  /// is larger than [MediaPlayer.largestSide] or [MediaPlayer.mostPixels]
  /// allow. The file itself may be fine and can still be saved.
  unsupported,

  /// It is not what its type says, or broken.
  damaged,

  /// The source did not give the bytes.
  unreadable,

  /// The player of the system went silent. Trying again can help.
  gaveUp,

  /// This version plays nothing on this system.
  notAvailable,
}

/// Plays one file with the player of the system. It belongs to no widget, so
/// sound goes on when the screen changes. Made by `AppPlayer.open`.
final class MediaPlayer extends ChangeNotifier implements NativePlayerListener {
  MediaPlayer._(
    this._source,
    this._isPreview,
    this._longest,
    this._ear,
    this._onPlay,
    this._onClosed,
  );

  /// The speeds that are offered. The pitch stays.
  static const speeds = [1.0, 1.5, 2.0];

  /// How long the system's player may be neither reading nor moving on. Some
  /// damaged files leave it waiting for ever.
  static const patience = Duration(seconds: 4);

  /// The same while the first one of the program opens. The system starts its
  /// sound only then, and on a busy Mac it was silent for more than eight
  /// seconds after it had every byte.
  static const firstPatience = Duration(seconds: 15);
  static var _wasReady = false;

  /// For tests: whether a player of this program was ready before.
  @visibleForTesting
  static set wasReady(bool value) => _wasReady = value;

  /// Enough for 8K. A file of a few hundred kilobytes can hold a picture that
  /// takes gigabytes once it is unpacked.
  static const largestSide = 8192;
  static const mostPixels = 40 * 1000 * 1000;
  static const _look = Duration(milliseconds: 100);
  static const _bufferingAfter = Duration(milliseconds: 400);

  /// For tests: hears why a player failed, in codes, with what the player of
  /// the system says about itself.
  @visibleForTesting
  static void Function(String why)? onFailed;

  /// How long closing may take. A lock waits for it, and has two seconds.
  static const _closingTime = Duration(milliseconds: 1500);

  MediaSource _source;

  /// Never heard, and it silences nobody else.
  final bool _isPreview;

  /// The longest side that the picture gets. Null for the one it has.
  final int? _longest;

  /// Only for a voice message.
  final EarListening? _ear;
  late final _earSound = _EarSound(this);
  var _isHeld = false;
  var _endedAtEar = false;
  final void Function(MediaPlayer) _onPlay;
  final void Function(MediaPlayer) _onClosed;
  VoiceFile? _voice;
  int? _id;

  var _phase = PlayerPhase.opening;
  PlayerProblem? _problem;
  int? _textureId;
  Duration? _duration;
  Size _size = Size.zero;
  int _quarterTurns = 0;
  var _hasPicture = false;
  var _isPlaying = false;
  var _hasEnded = false;
  var _isBuffering = false;
  var _speed = 1.0;
  late bool _isMuted = _isPreview;
  final _position = ValueNotifier(Duration.zero);

  int _reads = 0;
  Timer? _patience;
  Timer? _looks;
  var _isLooking = false;

  /// Since when the position has not moved although it should.
  Duration _still = Duration.zero;
  Duration? _seekTarget;
  Future<void>? _seeking;
  Future<void>? _closing;
  final _opened = Completer<void>();
  final _ended = Completer<void>();

  PlayerPhase get phase => _phase;

  PlayerProblem? get problem => _problem;

  /// For Flutter's [Texture]. `MediaPicture` shows it the right way round.
  int? get textureId => _textureId;

  /// Null while it is not known. Some sounds never say it.
  Duration? get duration => _duration;

  /// How the picture is meant to be seen, in pixels, after it was turned.
  /// Empty for sound.
  Size get size => _size;

  /// How far the texture has to be turned, clockwise.
  int get quarterTurns => _quarterTurns;

  /// Whether the texture shows something.
  bool get hasPicture => _hasPicture;

  /// Whether it is meant to play. It can still be [isBuffering].
  bool get isPlaying => _isPlaying;

  bool get isBuffering => _isBuffering;

  /// Played to the end. [play] begins again.
  bool get hasEnded => _hasEnded;

  /// Whether its end was heard at the ear. What follows should not be loud then
  /// if the phone has left the ear.
  bool get endedAtEar => _endedAtEar;

  double get speed => _speed;

  bool get isMuted => _isMuted;

  /// Follows the playing several times a second, apart from the other changes.
  ValueListenable<Duration> get position => _position;

  /// Completes when it is ready, failed or closed.
  Future<void> get opened => _opened.future;

  bool get _isOpen =>
      _phase == PlayerPhase.opening || _phase == PlayerPhase.ready;

  static MediaPlayer create(
    MediaSource source, {
    required bool isMuted,
    int? longest,
    EarListening? ear,
    required void Function(MediaPlayer) onPlay,
    required void Function(MediaPlayer) onClosed,
  }) {
    final player = MediaPlayer._(
      source,
      isMuted,
      longest,
      ear,
      onPlay,
      onClosed,
    );
    unawaited(player._open());
    return player;
  }

  Future<void> _open() async {
    // Whoever opens it can listen first, so that no failure is missed.
    await null;
    if (!_isOpen) return;
    if (!isAvailable) return _fail(PlayerProblem.notAvailable);
    try {
      if (_source.length <= 0) return _fail(PlayerProblem.damaged);
      final readsOgg = await PlayerChannel.prepare();
      if (!_isOpen) return;
      if (_source.type == 'audio/ogg' && !readsOgg) {
        final voice = await VoiceFile.open(_source, cancelled: _ended.future);
        if (!_isOpen) return await voice.close();
        _voice = voice;
        _source = voice.asWav;
      }
      final id = _id = PlayerChannel.register(this);
      final texture = await PlayerChannel.invoke<int>(id, 'open', {
        'length': _source.length,
        'type': _source.type,
        'muted': _isPreview,
        'largestSide': largestSide,
        'mostPixels': mostPixels,
        'longest': ?_longest,
        if (_ear != null) 'isVoice': true,
      });
      if (!_isOpen) return;
      if (texture == null) return _fail(PlayerProblem.notAvailable);
      _textureId = texture;
      if (_speed != 1) await _send<void>('speed', {'value': _speed});
      if (_isMuted && !_isPreview) await _send<void>('mute', {'value': true});
      if (_isPlaying) await _send<void>('play');
      _waitForNative();
      notifyListeners();
    } on SourceFailed {
      _fail(PlayerProblem.unreadable);
    } on FormatException {
      _fail(PlayerProblem.damaged);
    } catch (_) {
      _fail(PlayerProblem.notAvailable);
    }
  }

  /// False where this version cannot play at all: on Windows, whose part is
  /// not written yet.
  static bool get isAvailable =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows || TargetPlatform.fuchsia => false,
        _ => true,
      };

  Future<T?> _send<T>(
    String method, [
    Map<String, Object?> values = const {},
  ]) async {
    if (_textureId == null || !_isOpen) return null;
    return PlayerChannel.invoke<T>(_id!, method, values);
  }

  /// Begins or goes on. Others are paused.
  Future<void> play() async {
    if (!_isOpen || _isPlaying) return;
    _isPlaying = true;
    if (!_isMuted) _onPlay(this);
    if (_hasEnded) {
      _hasEnded = false;
      notifyListeners();
      await seek(Duration.zero);
      if (!_isPlaying) return;
    }
    _still = Duration.zero;
    _startLooking();
    notifyListeners();
    final sent = _send<void>('play');
    _tellEar();
    await sent;
  }

  /// Only what is ready can be held and moved.
  void _tellEar() {
    if (_isPlaying && _phase == PlayerPhase.ready) _ear?.begins(_earSound);
  }

  Future<void> pause() async {
    if (!_isPlaying) return;
    _stopped();
    notifyListeners();
    final sent = _send<void>('pause');
    // Afterwards, so that nothing is heard anywhere else for a moment.
    _ear?.stops(_earSound);
    await sent;
  }

  void _hold({required bool isHeld}) {
    _isHeld = isHeld;
    _still = Duration.zero;
    unawaited(
      _send<void>('hold', {'value': isHeld}).then((_) {}, onError: (_) {}),
    );
  }

  void _stopped() {
    _isPlaying = false;
    _isBuffering = false;
    _looks?.cancel();
    _looks = null;
  }

  /// Goes to a place. While one jump is on its way only the last of the
  /// following ones is carried out, so that a slider can call this freely.
  Future<void> seek(Duration to) {
    if (_phase != PlayerPhase.ready) return Future.value();
    final end = _duration;
    if (to < Duration.zero) to = Duration.zero;
    if (end != null && to > end) to = end;
    _seekTarget = to;
    _position.value = to;
    if (_hasEnded) {
      _hasEnded = false;
      notifyListeners();
    }
    return _seeking ??= _seek().whenComplete(() => _seeking = null);
  }

  Future<void> _seek() async {
    while (_seekTarget != null && _isOpen) {
      final to = _seekTarget!;
      _seekTarget = null;
      final done = Completer<void>();
      unawaited(
        _send<void>('seek', {
          'ms': to.inMilliseconds,
        }).then((_) {}, onError: (_) {}).whenComplete(() {
          if (!done.isCompleted) done.complete();
        }),
      );
      await _orStuck(done);
    }
    _still = Duration.zero;
  }

  /// Waits for native work, and fails if the player goes silent meanwhile.
  Future<void> _orStuck(Completer<void> done) async {
    var waited = Duration.zero;
    final timer = Timer.periodic(_look, (_) {
      waited = _reads > 0 ? Duration.zero : waited + _look;
      if (waited < patience || done.isCompleted) return;
      done.complete();
      _fail(PlayerProblem.gaveUp, 'no answer to a jump');
    });
    await done.future;
    timer.cancel();
  }

  Future<void> setSpeed(double speed) async {
    if (!speeds.contains(speed)) {
      throw ArgumentError.value(speed, 'speed', 'not one of $speeds');
    }
    if (_speed == speed) return;
    _speed = speed;
    notifyListeners();
    await _send<void>('speed', {'value': speed});
  }

  /// Takes the sound away or gives it back, also while it plays. What is not
  /// heard leaves other sound alone. One that was opened without sound has
  /// none.
  Future<void> setMuted({required bool isMuted}) async {
    if (_isPreview) throw StateError('opened without sound');
    if (_isMuted == isMuted) return;
    _isMuted = isMuted;
    if (!isMuted && _isPlaying) _onPlay(this);
    notifyListeners();
    await _send<void>('mute', {'value': isMuted});
  }

  /// Everything of it is released, also in the system's player. Completes even
  /// if that one hangs.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final failed = _phase == PlayerPhase.failed;
    _phase = PlayerPhase.closed;
    if (!failed) _end();
    notifyListeners();
    _onClosed(this);
    await _released;
  }

  Future<void>? _releasing;

  Future<void> get _released => _releasing ??= () async {
    final id = _id;
    if (id != null) PlayerChannel.unregister(id);
    await Future.wait([
      if (id != null) PlayerChannel.invoke<void>(id, 'close'),
      ?_voice?.close(),
    ]).then((_) {}, onError: (_) {}).timeout(_closingTime, onTimeout: () {});
  }();

  void _end() {
    if (_id case final id? when _isPlaying && _ear != null) {
      // Before it leaves the ear: until it is closed it would be loud.
      unawaited(
        PlayerChannel.invoke<void>(id, 'pause').then((_) {}, onError: (_) {}),
      );
    }
    _stopped();
    _patience?.cancel();
    _seekTarget = null;
    _textureId = null;
    _hasPicture = false;
    _ear?.stops(_earSound);
    if (!_ended.isCompleted) _ended.complete();
    if (!_opened.isCompleted) _opened.complete();
  }

  void _fail(PlayerProblem problem, [String how = '']) {
    if (!_isOpen) return;
    if (onFailed != null) unawaited(_tellWhy(problem, how));
    _problem = problem;
    _phase = PlayerPhase.failed;
    _end();
    notifyListeners();
    // Nothing of it is needed any more, so memory does not wait for the user.
    unawaited(_released);
  }

  Future<void> _tellWhy(PlayerProblem problem, String how) async {
    final here =
        '${problem.name} $how; ${_phase.name}, reads $_reads, '
        'at ${_position.value.inMilliseconds} ms, still for '
        '${_still.inMilliseconds} ms';
    Object? system;
    try {
      // Before it is closed, because calls keep their order.
      if (_id case final id?) {
        system = await PlayerChannel.invoke<String>(id, 'state');
      }
    } catch (_) {
      // Only Apple's side can say it.
    }
    onFailed?.call('$here; system: $system');
  }

  /// While it opens: fails if nothing happens for too long.
  void _waitForNative() {
    _patience?.cancel();
    if (_phase != PlayerPhase.opening || _reads > 0) return;
    _patience = Timer(_wasReady ? patience : firstPatience, () {
      _fail(PlayerProblem.gaveUp, 'nothing happened while it opened');
    });
  }

  void _startLooking() {
    if (_phase != PlayerPhase.ready) return;
    _looks ??= Timer.periodic(_look, (_) => unawaited(_lookAtPosition()));
  }

  Future<void> _lookAtPosition() async {
    if (_seeking != null || _isHeld) return;
    // Also counts while the player does not even answer.
    _still = _reads > 0 && _still >= _bufferingAfter ? _still : _still + _look;
    if (_still >= patience) {
      return _fail(PlayerProblem.gaveUp, 'the position stood still');
    }
    if (_still >= _bufferingAfter != _isBuffering) {
      _isBuffering = !_isBuffering;
      notifyListeners();
    }
    if (_isLooking) return;
    _isLooking = true;
    int? now;
    try {
      now = await _send<int>('position');
    } catch (_) {
      // The next look tells.
    } finally {
      _isLooking = false;
    }
    if (now == null || !_isPlaying || _seeking != null) return;
    final next = Duration(milliseconds: now);
    if (next == _position.value) return;
    _still = Duration.zero;
    _position.value = next;
  }

  @override
  Future<Uint8List?> read(int start, int length) async {
    if (!_isOpen) return null;
    _reads++;
    _patience?.cancel();
    try {
      final bytes = await _source.read(start, length);
      return _isOpen ? bytes : null;
    } on SourceFailed {
      _fail(PlayerProblem.unreadable);
      return null;
    } finally {
      _reads--;
      _waitForNative();
    }
  }

  @override
  void on(String event, Map<Object?, Object?> values) {
    if (!_isOpen) return;
    switch (event) {
      case 'ready' when _phase == PlayerPhase.opening:
        _patience?.cancel();
        _wasReady = true;
        _phase = PlayerPhase.ready;
        final ms = values['ms']! as int;
        _duration = ms > 0 ? Duration(milliseconds: ms) : null;
        _size = Size(
          (values['width']! as num).toDouble(),
          (values['height']! as num).toDouble(),
        );
        _quarterTurns = (values['turns']! as int) % 4;
        if (!_opened.isCompleted) _opened.complete();
        if (_isPlaying) _startLooking();
        _tellEar();
      case 'picture':
        _hasPicture = true;
      case 'paused' when _isPlaying && _phase == PlayerPhase.ready:
        // By the system: a call, other headphones, another program.
        _stopped();
        _ear?.stops(_earSound);
      case 'ended' when _phase == PlayerPhase.ready:
        _stopped();
        _hasEnded = true;
        _endedAtEar = _ear?.isAtEar ?? false;
        _ear?.stops(_earSound, hasEnded: true);
        _position.value = _duration ?? _position.value;
      case 'failed':
        return _fail(_problemOf(values['reason']));
      default:
        return;
    }
    notifyListeners();
  }

  PlayerProblem _problemOf(Object? reason) => switch (reason) {
    'unsupported' => PlayerProblem.unsupported,
    // The player does not know the file. If it knows the type, then the file
    // is not what it should be.
    'unrecognized' => switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS
          when !_playedByApple.contains(_source.type) =>
        PlayerProblem.unsupported,
      _ => PlayerProblem.damaged,
    },
    _ => PlayerProblem.damaged,
  };

  static const _playedByApple = {
    'audio/aac', 'audio/flac', 'audio/mp4', 'audio/mpeg', 'audio/ogg', //
    'audio/wav', 'video/3gpp', 'video/mp4', 'video/quicktime',
  };

  /// The pixels that are shown now, see `AppPlayer.firstPicture`.
  Future<Map<Object?, Object?>?> picture() => _send('picture');
}

/// What [EarListening] sees of a player.
final class _EarSound implements EarSound {
  _EarSound(this._player);

  final MediaPlayer _player;

  @override
  Duration get place => _player.position.value;

  @override
  void hold({required bool isHeld}) => _player._hold(isHeld: isHeld);

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Future<void> pause() => _player.pause();
}
