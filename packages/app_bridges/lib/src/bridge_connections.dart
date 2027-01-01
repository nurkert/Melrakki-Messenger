// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'bot_chats.dart';
import 'bot_profile.dart';
import 'bot_room.dart';
import 'bridge_registry.dart';
import 'bridge_starts.dart';
import 'bridge_text.dart';
import 'changing_connector.dart';
import 'chat_connector.dart';
import 'connector.dart';
import 'entry.dart';
import 'fail_reason.dart';
import 'first_contact.dart';
import 'profile_book.dart';
import 'sign_in.dart';
import 'web_page.dart';

/// How far the app has come with a bridge.
enum ConnectionPhase {
  /// Nobody has asked for it yet, or the chat has ended since.
  closed,
  opening,

  /// It answers, and its accounts are known.
  open,

  /// See [ConnectionNow.problem].
  failed,
}

/// All that a screen shows of a connection at one moment.
final class ConnectionNow {
  const ConnectionNow({
    this.phase = ConnectionPhase.closed,
    this.problem,
    this.words,
    this.devices = const [],
    this.logins,
    this.step,
    this.renew,
    this.leftovers = const Leftovers(),
  });

  final ConnectionPhase phase;

  /// Why there is no contact.
  final ContactProblem? problem;

  /// What the bot said to that, to be shown as its words.
  final BridgeText? words;

  /// With [ContactProblem.botNotChecked], what can be compared.
  final List<BotDevice> devices;

  /// The accounts as the bridge itself has listed them last. Null as long as it
  /// has not.
  final List<BridgeLogin>? logins;

  /// Where the sign-in is, also after its end, until [BridgeConnection.leave].
  final SignInStep? step;

  /// The account that signs in again with it.
  final BridgeLogin? renew;

  /// What could not be deleted from the chat.
  final Leftovers leftovers;

  bool get isSigningIn =>
      step != null &&
      step is! SignInDone &&
      step is! CheckDone &&
      step is! SignInFailed;

  /// The sign-in was meant for one account and has led to another.
  bool get isOther => switch (step) {
    SignInDone(:final login) => renew != null && renew!.id != login.id,
    _ => false,
  };

  ConnectionNow _with({
    ConnectionPhase? phase,
    List<BridgeLogin>? logins,
    SignInStep? Function()? step,
    BridgeLogin? Function()? renew,
    Leftovers? leftovers,
  }) => ConnectionNow(
    phase: phase ?? this.phase,
    problem: phase == null ? problem : null,
    words: phase == null ? words : null,
    devices: phase == null ? devices : const [],
    logins: logins ?? this.logins,
    step: step == null ? this.step : step(),
    renew: renew == null ? this.renew : renew(),
    leftovers: leftovers ?? this.leftovers,
  );
}

/// What a screen may do with one confirmed bridge. It lives as long as the
/// session, so whoever comes back finds the step at which the sign-in is.
abstract interface class BridgeConnection {
  ConnectionNow get now;

  /// Every change of [now].
  Stream<ConnectionNow> get changes;

  /// The ways to sign in that the bridge offers, the best one first. Empty until
  /// it has said so.
  List<SignInMethod> get ways;

  /// The one of the sign-in in [ConnectionNow.step].
  SignInMethod? get way;

  /// The page of the service to which [way] leads. Null if there is none or if
  /// nobody can tell which.
  WebPage? pageOf(SignInMethod way);

  /// What can be begun at the service. Null where the account does not know its
  /// chats.
  BridgeStarts? get starts;

  /// How much the service minds that a bridge uses an account.
  RiskLevel get risk;

  /// Whether a profile of the app itself names the service.
  bool get isChecked;

  /// Opens the chat with the bot and asks for the accounts, or asks for them
  /// again. Writes to the bot. Never fails, see [ConnectionNow.problem].
  Future<void> open();

  /// The user has compared [device]. False if it is not there any more as it
  /// was shown. Opens if it is.
  Future<bool> checkByHand(BotDevice device);

  /// Begins with [way], or on the page of the service that comes first. With
  /// [renew] this account signs in again. Does nothing while a sign-in runs.
  /// Every fault is a [ConnectionNow.step].
  Future<void> signIn({
    SignInMethod? way,
    BridgeLogin? renew,
    bool takeOver = false,
  });

  /// See [SignIn.answer]. Fails with `EntryException` if nothing was sent.
  Future<void> answer(StepId step, SignInAnswer answer);

  /// See [SignIn.wish].
  Future<void> wish(StepId step, StepWish wish);

  /// Null if none runs.
  Future<CancelResult?> cancel();

  /// The user has seen how the sign-in ended.
  void leave();

  /// Ends the session of [login] at the bridge. Over only when the bridge does
  /// not list it any more, otherwise fails with [BridgeFailure]. After
  /// [FailReason.noAnswer] it may have happened, so it is never sent again by
  /// itself; [ConnectionNow.logins] is what the bridge lists then.
  Future<void> signOut(BridgeLogin login);
}

abstract interface class BridgeConnections {
  /// Null for a bridge that the user has not confirmed.
  BridgeConnection? operator [](BridgeId id);
}

/// An account that has them.
abstract interface class HasConnections {
  BridgeConnections get connections;
}

/// The connections of one session, at most one for each confirmed bridge.
/// Nobody else makes a [BridgeConnector].
final class OpenConnections implements BridgeConnections {
  /// [registry] is the one of this session, or null while there is none.
  /// [onProven] hears of every account that the list of a bridge shows as
  /// signed in, whoever has done that, [onSignedOut] of every one that the
  /// user has signed out here, and [onListed] of every list that was understood
  /// in full: what is not in it is not signed in.
  OpenConnections({
    required this._registry,
    required this._profiles,
    required this._chats,
    required this._looksLikeOwnKey,
    this._onProven,
    this._onSignedOut,
    this._onListed,
    this._places,
    this._groups,
    this._now = DateTime.now,
  });

  final BridgeRegistry? Function() _registry;
  final Future<ProfileBook> Function() _profiles;
  final BotChats _chats;
  final bool Function(String entry) _looksLikeOwnKey;
  final void Function(ConfirmedBridge bridge, BridgeLogin login)? _onProven;
  final void Function(ConfirmedBridge bridge, BridgeLogin login)? _onSignedOut;
  final void Function(ConfirmedBridge bridge, Set<LoginId> logins)? _onListed;
  final ServiceChats? _places;
  final GroupRooms? _groups;
  final DateTime Function() _now;

  final _all = <BridgeId, _Connection>{};

  @override
  BridgeConnection? operator [](BridgeId id) {
    final known = _registry()?[id];
    if (known == null) return null;
    return _all[id] ??= _Connection(this, id);
  }

  /// The bridges can have changed: whatever does not hold ends at once.
  void review() {
    for (final one in _all.values) {
      one._review();
    }
  }

  /// Ends everything. A sign-in that runs gets [patience] to be ended at the
  /// bridge as well.
  Future<void> close({Duration patience = Duration.zero}) async {
    final all = [..._all.values];
    _all.clear();
    await Future.wait([for (final one in all) one._close(patience)]);
  }
}

final class _Connection implements BridgeConnection {
  _Connection(this._home, this._id);

  final OpenConnections _home;
  final BridgeId _id;

  final _changes = StreamController<ConnectionNow>.broadcast(sync: true);
  ChangingConnector? _connector;
  ChatConnector? _way;
  StreamSubscription<BridgeStatus>? _status;
  StreamSubscription<Leftovers>? _left;
  Future<void>? _opening;

  /// What runs, from the moment it is wanted. The number tells an old one from
  /// the one that counts.
  SignIn? _signIn;
  var _round = 0;
  var _isClosed = false;

  @override
  ConnectionNow now = const ConnectionNow();

  @override
  Stream<ConnectionNow> get changes => _changes.stream;

  void _set(ConnectionNow next) {
    now = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  KnownBridge? get _known => _home._registry()?[_id];

  BotProfile? get _profile => switch (_known) {
    null => null,
    final known => _home._registry()!.profileOf(known.bridge),
  };

  @override
  List<SignInMethod> ways = const [];

  @override
  SignInMethod? way;

  @override
  WebPage? pageOf(SignInMethod way) => _profile?.pageOf(way.id);

  @override
  RiskLevel get risk => _profile?.risk ?? RiskLevel.high;

  @override
  bool get isChecked => switch (_profile) {
    null => false,
    final profile =>
      !profile.isAdded && profile.service == _known?.bridge.service,
  };

  @override
  late final BridgeStarts? starts = switch (_home._places) {
    null => null,
    final chats => BridgeStarts(
      registry: _home._registry,
      bridge: () => switch (_known?.bridge) {
        final bridge? when _home._registry()!.holds(bridge) => bridge,
        _ => null,
      },
      way: () async {
        if (_way == null) await open();
        return _way == null ? null : _connector;
      },
      chats: chats,
      makesGroups: _home._groups != null,
      hasOneAccount: () => now.logins?.length == 1,
    ),
  };

  // The contact

  @override
  Future<void> open() async {
    // Its accounts are asked for once it is over.
    if (_isClosed || now.isSigningIn) return;
    if (_way case final way?) return _look(way);
    await (_opening ??= _open().whenComplete(() => _opening = null));
  }

  Future<void> _open() async {
    _set(now._with(phase: ConnectionPhase.opening));
    final registry = _home._registry();
    final bridge = registry?[_id]?.bridge;
    if (registry == null || bridge == null) {
      return _fail(ContactProblem.notConfirmed);
    }
    final made = await _contact(registry, bridge);
    // Stopped, taken back or closed while the bot was asked.
    final holds = !_isClosed && registry.holds(bridge);
    if (made is Contact && !holds) await made.talk.close();
    if (_isClosed) return;
    switch (made) {
      case Contact() when holds:
        _use(
          ChatConnector(bridge, made, now: _home._now, rooms: _home._groups),
        );
      case Contact():
        _fail(ContactProblem.notConfirmed);
      case NoContact(:final problem, :final text, :final devices):
        _fail(problem, words: text, devices: devices);
    }
  }

  Future<FirstContact> _contact(
    BridgeRegistry registry,
    ConfirmedBridge bridge,
  ) async {
    final BotProfile? profile;
    final ProfileBook book;
    try {
      book = await _home._profiles();
      profile = registry.profileOf(bridge);
    } on Exception {
      return const NoContact(ContactProblem.notUnderstood);
    }
    if (profile == null) return const NoContact(ContactProblem.notUnderstood);
    return FirstContact.make(
      bridge: bridge,
      registry: registry,
      profile: profile,
      book: book,
      chats: _home._chats,
      looksLikeOwnKey: _home._looksLikeOwnKey,
      now: _home._now,
    );
  }

  void _use(ChatConnector way) {
    _way = way;
    final connector = _connector;
    if (connector == null || connector.bridge.bot != way.bridge.bot) {
      connector?.close().ignore();
      _connector = ChangingConnector(way);
    } else {
      connector.change(way);
    }
    unawaited(_status?.cancel());
    _status = _connector!.status.listen((status) {
      // An answer that is older than the end of the contact says nothing.
      if (_way != way || !status.isReachable) return;
      _set(now._with(logins: status.logins));
      _tellProven(way.bridge, status.logins);
      if (way.isComplete) {
        _home._onListed?.call(way.bridge, {
          for (final login in status.logins) login.id,
        });
      }
    });
    unawaited(_left?.cancel());
    _left = way.leftovers.listen((left) => _set(now._with(leftovers: left)));
    unawaited(way.ended.then((_) => _onEnded(way)));
    ways = List.unmodifiable(way.methods);
    _set(now._with(phase: ConnectionPhase.open, logins: way.logins));
  }

  void _tellProven(ConfirmedBridge bridge, List<BridgeLogin> logins) {
    for (final login in logins) {
      if (login.state == LoginState.connected) {
        _home._onProven?.call(bridge, login);
      }
    }
  }

  Future<void> _look(ChatConnector way) async {
    try {
      await way.look();
      if (_way == way) {
        _set(now._with(phase: ConnectionPhase.open, logins: way.logins));
      }
    } on BridgeFailure catch (failure) {
      if (_way != way || now.isSigningIn) return;
      _fail(FirstContact.problemOf(failure), words: failure.text);
    }
  }

  void _fail(
    ContactProblem problem, {
    BridgeText? words,
    List<BotDevice> devices = const [],
  }) => _set(
    ConnectionNow(
      phase: ConnectionPhase.failed,
      problem: problem,
      words: words,
      devices: devices,
      logins: now.logins,
      step: now.step,
      renew: now.renew,
      leftovers: now.leftovers,
    ),
  );

  /// The chat has ended by itself.
  void _onEnded(ChatConnector way) {
    if (_way != way) return;
    _way = null;
    unawaited(_status?.cancel());
    _status = null;
    // What is left there is still tried, see [BotRoom.leftovers].
    if (now.phase == ConnectionPhase.open) {
      _set(now._with(phase: ConnectionPhase.closed));
    }
  }

  @override
  Future<bool> checkByHand(BotDevice device) async {
    final bot = _known?.bridge.bot;
    if (bot == null) return false;
    final bool isThere;
    try {
      isThere = await _home._chats.checkByHand(bot, device);
    } on Exception {
      return false;
    }
    if (isThere) await open();
    return isThere;
  }

  // The sign-in

  @override
  Future<void> signIn({
    SignInMethod? way,
    BridgeLogin? renew,
    bool takeOver = false,
  }) async {
    if (_isClosed || now.isSigningIn) return;
    if (_way == null) {
      // The chat has ended since the last look at it.
      await open();
      if (_isClosed || _way == null || now.isSigningIn) return;
    }
    final round = ++_round;
    this.way = way;
    _set(
      now._with(
        step: () => const WaitStep(id: StepId(0)),
        renew: () => renew,
      ),
    );
    void fail(FailReason reason, [BridgeText? text]) {
      if (round != _round) return;
      _set(
        now._with(
          step: () =>
              SignInFailed(id: const StepId(0), reason: reason, text: text),
        ),
      );
    }

    final connector = _connector!;
    final SignIn started;
    try {
      final offered = await connector.abilities();
      final flow = way?.id ?? _profile?.recommendedPage?.$1;
      final method = offered.signInMethods
          .where((one) => one.id == flow)
          .firstOrNull;
      if (method == null) return fail(FailReason.notSupported);
      // Cancelled or closed in the meantime.
      if (round != _round) return;
      this.way = method;
      started = await connector.signIn(
        method,
        renew: renew?.id,
        takeOver: takeOver,
      );
    } on BridgeFailure catch (failure) {
      return fail(failure.reason, failure.text);
    }
    if (round != _round) {
      await started.cancel();
      return;
    }
    _signIn = started;
    started.steps.listen((step) {
      if (round == _round) _onStep(started, step);
    });
  }

  void _onStep(SignIn signIn, SignInStep step) {
    if (!_canShow(step)) {
      _round++;
      _signIn = null;
      unawaited(signIn.cancel());
      return _set(
        now._with(
          step: () =>
              SignInFailed(id: step.id, reason: FailReason.needsOtherMethod),
        ),
      );
    }
    if (step is SignInFailed || step is SignInDone || step is CheckDone) {
      _signIn = null;
    }
    if (step case SignInDone(:final login)) {
      // It is from the list, so that is what the list says now.
      _set(
        now._with(
          step: () => step,
          logins: [
            for (final one in now.logins ?? const <BridgeLogin>[])
              if (one.id != login.id) one,
            login,
          ],
        ),
      );
      if (_known case final known?) _home._onProven?.call(known.bridge, login);
      return;
    }
    _set(now._with(step: () => step));
  }

  /// Passkeys have no page yet. Whoever adds one takes them out here.
  static bool _canShow(SignInStep step) => switch (step) {
    PasskeyStep() => false,
    ShowStep() ||
    AskStep() ||
    WebStep() ||
    WaitStep() ||
    SignInDone() ||
    CheckDone() ||
    SignInFailed() => true,
  };

  @override
  Future<void> answer(StepId step, SignInAnswer answer) =>
      _signIn?.answer(step, answer) ??
      Future.error(const EntryException(EntryProblem.questionClosed));

  @override
  Future<void> wish(StepId step, StepWish wish) =>
      _signIn?.wish(step, wish) ??
      Future.error(const EntryException(EntryProblem.questionClosed));

  @override
  Future<CancelResult?> cancel() async {
    if (!now.isSigningIn) return null;
    final running = _signIn;
    // Between the wish and its beginning, nothing is at the bridge yet.
    if (running == null) {
      _endHere(FailReason.cancelled);
      return CancelResult.cancelled;
    }
    return running.cancel();
  }

  void _endHere(FailReason reason) {
    _round++;
    _signIn = null;
    _set(
      now._with(
        step: () => SignInFailed(id: const StepId(0), reason: reason),
      ),
    );
  }

  @override
  void leave() {
    if (now.step == null || now.isSigningIn) return;
    way = null;
    _set(now._with(step: () => null, renew: () => null));
  }

  /// Those that are on their way. A second wish for the same account, also from
  /// another screen, is the first one.
  final _signingOut = <LoginId, Future<void>>{};

  @override
  Future<void> signOut(BridgeLogin login) =>
      _signingOut[login.id] ??= _signOutOnce(login).whenComplete(() {
        unawaited(_signingOut.remove(login.id));
      });

  Future<void> _signOutOnce(BridgeLogin login) async {
    if (_way == null) {
      await open();
      if (_way == null) throw const BridgeFailure(FailReason.unreachable);
    }
    final way = _way!;
    // Another device can have been faster. Nothing is named to the bot that it
    // does not list.
    if (!(now.logins ?? const []).any((one) => one.id == login.id)) return;
    try {
      await _connector!.signOut(login.id);
    } on BridgeFailure {
      // Whatever came of it, the list says it. One that was not understood in
      // full does not.
      if (_way == way) await _look(way);
      if (!way.isGone(login.id)) rethrow;
    }
    _home._onSignedOut?.call(way.bridge, login);
    _set(
      now._with(
        logins: [
          for (final one in now.logins ?? const <BridgeLogin>[])
            if (one.id != login.id) one,
        ],
      ),
    );
    if (_way == way) await _look(way);
  }

  // The end

  void _review() {
    final way = _way;
    if (way == null || (_home._registry()?.holds(way.bridge) ?? false)) return;
    if (now.isSigningIn) _endHere(FailReason.notConfirmed);
    _way = null;
    unawaited(_status?.cancel());
    _status = null;
    _fail(ContactProblem.notConfirmed);
    way.close().ignore();
  }

  Future<void> _close(Duration patience) async {
    if (_isClosed) return;
    _isClosed = true;
    if (patience > Duration.zero) {
      await cancel().timeout(patience, onTimeout: () => null);
    }
    if (now.isSigningIn) _endHere(FailReason.cancelled);
    _way = null;
    unawaited(_status?.cancel());
    unawaited(_left?.cancel());
    await _connector?.close();
    await _changes.close();
  }
}
