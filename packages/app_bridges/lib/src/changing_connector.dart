// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'bridge_registry.dart' show ConfirmedBridge;
import 'connector.dart';
import 'fail_reason.dart';
import 'sign_in.dart';

/// A bridge whose way of talking can change, from the chat to the API and back.
/// Nobody has to sign in again: bot and accounts are the same. A sign-in that
/// runs stays with the way on which it has begun.
final class ChangingConnector implements BridgeConnector {
  ChangingConnector(this._way);

  BridgeConnector _way;
  SignIn? _signIn;
  bool _isBeginning = false;
  Future<void> _signInOver = Future.value();
  final _status = StreamController<BridgeStatus>.broadcast(sync: true);
  StreamSubscription<BridgeStatus>? _source;
  BridgeStatus? _last;
  int _listeners = 0;
  bool _isClosed = false;

  /// Ways that are only there until their sign-in is over.
  final _leaving = <BridgeConnector, Future<void>>{};

  /// From now on [next] is used for everything new. The way before it is closed
  /// as soon as no sign-in needs it. Until then the change can be taken back.
  void change(BridgeConnector next) {
    final old = _way;
    if (identical(old, next)) return;
    if (_isClosed ||
        next.bridge.id != old.bridge.id ||
        next.bridge.bot != old.bridge.bot) {
      throw ArgumentError('Not the same bridge');
    }
    _way = next;
    _leaving[old] = _signInOver
        .then((_) => identical(old, _way) ? null : old.close())
        .whenComplete(() => _leaving.remove(old));
    unawaited(_leaving[old]);
    _follow();
  }

  @override
  ConfirmedBridge get bridge => _way.bridge;

  @override
  SecretTrail get secretTrail => _way.secretTrail;

  void _follow() {
    if (_listeners == 0) return;
    unawaited(_source?.cancel());
    _source = _way.status.listen((status) {
      _last = status;
      _status.add(status);
    });
  }

  @override
  Stream<BridgeStatus> get status => Stream.multi((listener) {
    if (_isClosed) {
      unawaited(listener.close());
      return;
    }
    final isFirst = _listeners++ == 0;
    if (!isFirst && _last != null) listener.add(_last!);
    final news = _status.stream.listen(listener.add, onDone: listener.close);
    if (isFirst) _follow();
    listener.onCancel = () {
      if (--_listeners == 0) {
        unawaited(_source?.cancel());
        _source = null;
        _last = null;
      }
      unawaited(news.cancel());
    };
  });

  @override
  Future<BridgeAbilities> abilities() => _way.abilities();

  @override
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  }) async {
    if (_isBeginning) throw const BridgeFailure(FailReason.busy);
    final running = _signIn;
    if (running != null && !takeOver) {
      throw const BridgeFailure(FailReason.busy);
    }
    _isBeginning = true;
    final over = Completer<void>();
    try {
      if (running != null) {
        await running.cancel();
        await _signInOver;
      }
      // The way can change while it is only about to begin.
      _signInOver = over.future;
      final started = _signIn = await _way.signIn(
        method,
        renew: renew,
        takeOver: takeOver,
      );
      unawaited(
        started.steps.drain<void>().whenComplete(() {
          _signIn = null;
          over.complete();
        }),
      );
      return started;
    } on Object {
      over.complete();
      rethrow;
    } finally {
      _isBeginning = false;
    }
  }

  @override
  Future<void> signOut(LoginId login) => _way.signOut(login);

  @override
  PeopleSearch? get people => _way.people;
  @override
  GroupCreation? get groups => _way.groups;
  @override
  LinkJoining? get links => _way.links;
  @override
  Communities? get communities => _way.communities;

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_source?.cancel());
    unawaited(_status.close());
    // Closing ends their sign-in as well.
    await Future.wait([
      for (final way in {_way, ..._leaving.keys}) way.close(),
    ]);
  }
}
