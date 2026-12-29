// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'bridge_registry.dart' show ConfirmedBridge;
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'sign_in.dart';

/// A bridge that is reached in one way or in two, and these can change: from the
/// chat to the API and back. Nobody has to sign in again: bot and accounts are
/// the same.
///
/// The first way is for the accounts and for whatever it can do. What it lacks
/// goes the second one. The way is chosen before anything is sent and never
/// after: what has failed, or may have happened, is not tried in the other way.
/// A sign-in or an action that runs stays where it has begun.
final class ChangingConnector implements BridgeConnector {
  /// [also] is the second way. This closes both.
  ChangingConnector(this._way, {BridgeConnector? also}) : _also = also {
    if (also != null) _checkSame(also);
  }

  BridgeConnector _way;
  BridgeConnector? _also;
  SignIn? _signIn;

  /// Where the last sign-in has begun. Its answers go there.
  BridgeConnector? _signInWay;
  bool _isBeginning = false;
  Future<void> _signInOver = Future.value();
  final _status = StreamController<BridgeStatus>.broadcast(sync: true);
  StreamSubscription<BridgeStatus>? _source;
  BridgeStatus? _last;
  int _listeners = 0;
  bool _isClosed = false;

  /// The ends of the actions that run on each way.
  final _acting = <BridgeConnector, Set<Future<void>>>{};

  /// Ways that are only there until what runs on them is over.
  final _leaving = <BridgeConnector, Future<void>>{};

  void _checkSame(BridgeConnector next) {
    final ConfirmedBridge(:id, :bot, :account) = _way.bridge;
    if (next.bridge.id != id ||
        next.bridge.bot != bot ||
        next.bridge.account != account) {
      throw ArgumentError('Not the same bridge');
    }
  }

  bool _isUsed(BridgeConnector way) =>
      identical(way, _way) || identical(way, _also);

  /// From now on [next] is used for everything new, and [also] for what it
  /// lacks. A way that is neither of them is closed as soon as nothing runs on
  /// it. Until then the change can be taken back.
  void change(BridgeConnector next, {BridgeConnector? also}) {
    if (identical(next, _way) && identical(also, _also)) return;
    if (_isClosed) throw ArgumentError('Closed');
    _checkSame(next);
    if (also != null) _checkSame(also);
    final before = [_way, ?_also];
    _way = next;
    _also = also;
    for (final old in before) {
      if (_isUsed(old)) continue;
      unawaited(
        _leaving[old] = _leave(old).whenComplete(() => _leaving.remove(old)),
      );
    }
    if (!identical(before.first, next)) _follow();
  }

  Future<void> _leave(BridgeConnector way) async {
    await _signInOver;
    while (_acting[way]?.isNotEmpty ?? false) {
      await _acting[way]!.first;
    }
    if (!_isUsed(way)) await way.close();
  }

  /// The way for [action], or null if neither can do it.
  BridgeConnector? _wayTo(String action) {
    for (final way in [_way, ?_also]) {
      if (way.actions.contains(action)) return way;
    }
    return null;
  }

  Future<T> _act<T>(
    String action,
    Future<T>? Function(BridgeConnector way) act,
  ) async {
    if (_isClosed) throw const BridgeFailure(FailReason.unreachable);
    final way = _wayTo(action);
    if (way == null) throw const BridgeFailure(FailReason.notSupported);
    return _keepOpen(way, act);
  }

  /// Runs [act] on [way], which is not closed by a change before that is over.
  Future<T> _keepOpen<T>(
    BridgeConnector way,
    Future<T>? Function(BridgeConnector way) act,
  ) async {
    final over = Completer<void>();
    final running = _acting[way] ??= {};
    running.add(over.future);
    try {
      final result = act(way);
      if (result == null) throw const BridgeFailure(FailReason.notSupported);
      return await result;
    } finally {
      running.remove(over.future);
      if (running.isEmpty) _acting.remove(way);
      over.complete();
    }
  }

  @override
  ConfirmedBridge get bridge => _way.bridge;

  /// While a sign-in runs, that of the way on which it has begun.
  @override
  SecretTrail get secretTrail =>
      (_signIn == null ? _way : _signInWay!).secretTrail;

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
  Set<String> get actions => {..._way.actions, ...?_also?.actions};

  @override
  Future<BridgeAbilities> abilities() async {
    final also = _also;
    final first = await _way.abilities();
    BridgeAbilities? second;
    try {
      second = await also?.abilities();
    } on BridgeFailure {
      // What the first one can do is still true.
    }
    return BridgeAbilities(
      signInMethods: first.signInMethods,
      actions: {...first.actions, ...?second?.actions},
      accountNeeded: {
        ...first.accountNeeded,
        ...?second?.accountNeeded.difference(first.actions),
      },
    );
  }

  @override
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  }) => _begin(
    (way) => way.signIn(method, renew: renew, takeOver: takeOver),
    takeOver: takeOver,
  );

  @override
  Future<SignIn> check(LoginId login) =>
      _begin((way) => way.check(login), takeOver: false);

  Future<SignIn> _begin(
    Future<SignIn> Function(BridgeConnector way) begin, {
    required bool takeOver,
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
      final way = _way;
      final started = await begin(way);
      _signInWay = way;
      _signIn = started;
      unawaited(
        started.steps.drain<void>().whenComplete(() async {
          _signIn = null;
          // Its last words to the bridge need the way as well.
          await started.cancel();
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
  Future<void> signOut(LoginId login) async {
    if (_isClosed) throw const BridgeFailure(FailReason.unreachable);
    await _keepOpen(_way, (way) => way.signOut(login));
  }

  @override
  PeopleSearch? get people =>
      actions.any(BridgeAbility.ofPeople.contains) ? _People(this) : null;
  @override
  GroupCreation? get groups {
    final needs = _wayTo(BridgeAbility.createGroup)?.groups?.needs;
    return needs == null ? null : _Groups(this, needs);
  }

  @override
  LinkJoining? get links =>
      _wayTo(BridgeAbility.joinByLink) == null ? null : _Links(this);
  @override
  Communities? get communities =>
      _wayTo(BridgeAbility.communities) == null ? null : _Communities(this);

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_source?.cancel());
    unawaited(_status.close());
    // Closing ends their sign-in as well.
    await Future.wait([
      for (final way in {_way, ?_also, ..._leaving.keys}) way.close(),
    ]);
  }
}

// Each part asks for its way at every call, so a screen may keep it.

final class _People implements PeopleSearch {
  const _People(this._ways);

  final ChangingConnector _ways;

  @override
  Future<List<BridgePerson>> contacts(LoginId login) =>
      _ways._act(BridgeAbility.contacts, (way) => way.people?.contacts(login));

  @override
  Future<List<BridgePerson>> search(LoginId login, String query) => _ways._act(
    BridgeAbility.search,
    (way) => way.people?.search(login, query),
  );

  @override
  Future<BridgePerson?> resolve(LoginId login, String identifier) => _ways._act(
    BridgeAbility.resolveIdentifier,
    (way) => way.people?.resolve(login, identifier),
  );

  @override
  Future<String> startChat(LoginId login, String person) => _ways._act(
    BridgeAbility.createDm,
    (way) => way.people?.startChat(login, person),
  );
}

final class _Groups implements GroupCreation {
  const _Groups(this._ways, this.needs);

  final ChangingConnector _ways;

  @override
  final GroupNeeds needs;

  @override
  Future<CreatedGroup> create(
    LoginId login,
    List<String> people, {
    String? name,
  }) => _ways._act(
    BridgeAbility.createGroup,
    (way) => way.groups?.create(login, people, name: name),
  );
}

final class _Links implements LinkJoining {
  const _Links(this._ways);

  final ChangingConnector _ways;

  @override
  bool accepts(String link) =>
      _ways._wayTo(BridgeAbility.joinByLink)?.links?.accepts(link) ?? false;

  @override
  Future<BridgeText?> preview(LoginId login, String link) => _ways._act(
    BridgeAbility.joinByLink,
    (way) => way.links?.preview(login, link),
  );

  @override
  Future<BridgeText?> join(LoginId login, String link) => _ways._act(
    BridgeAbility.joinByLink,
    (way) => way.links?.join(login, link),
  );
}

final class _Communities implements Communities {
  const _Communities(this._ways);

  final ChangingConnector _ways;

  @override
  Future<List<BridgeCommunity>> list(LoginId login) => _ways._act(
    BridgeAbility.communities,
    (way) => way.communities?.list(login),
  );

  @override
  Future<void> connect(LoginId login, String community) => _ways._act(
    BridgeAbility.communities,
    (way) => way.communities?.connect(login, community),
  );

  @override
  Future<void> disconnect(LoginId login, String community) => _ways._act(
    BridgeAbility.communities,
    (way) => way.communities?.disconnect(login, community),
  );
}
