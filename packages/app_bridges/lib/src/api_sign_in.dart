// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'account_list.dart';
import 'api_port.dart';
import 'api_reader.dart';
import 'api_talk.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'entry.dart';
import 'fail_reason.dart';
import 'sign_in.dart';
import 'web_page.dart';

enum _At { starting, asking, sending, showing, waiting, proving, over }

/// A sign-in through the API. The bridge names the steps; this asks for the
/// next one, sends one entry for one step, and believes only the list of
/// accounts.
final class ApiSignIn implements SignIn {
  ApiSignIn(
    this._talk,
    this._method, {
    required this.looksLikeOwnKey,
    this.renew,
  }) : _isCheck = false {
    _endsAt = _talk.now().add(_wholeLimit);
    _wait(at: _At.starting);
  }

  /// See [BridgeConnector.check].
  ApiSignIn.check(this._talk, LoginId login, {required this.looksLikeOwnKey})
    : _method = null,
      _isCheck = true,
      renew = login {
    _endsAt = _talk.now().add(_wholeLimit);
    _wait(at: _At.starting);
  }

  final ApiTalk _talk;

  /// Null for a check.
  final SignInMethod? _method;
  final bool _isCheck;
  final bool Function(String entry) looksLikeOwnKey;
  final LoginId? renew;

  /// After this time the bridge drops a sign-in.
  static const _wholeLimit = Duration(minutes: 30);

  /// Some bridges stay silent until the service has answered.
  static const _startLimit = Duration(minutes: 2);

  /// How long one request waits for something to happen. Programs in front of a
  /// bridge often end one after a minute or two, and then it is asked again.
  static const _holdLimit = Duration(seconds: 100);
  static const _entryLimit = Duration(minutes: 2);

  /// How long the bridge can be out of reach while a code is shown.
  static const _breakLimit = Duration(minutes: 2);

  /// How often the bridge is asked to end it.
  static const _cancelTries = 3;

  /// Steps are big if pictures belong to them.
  static const _maxStep = 6 * 1024 * 1024;

  /// A code that is renewed every 20 seconds needs 90.
  static const _maxSteps = 300;

  /// A bridge that answers faster than anybody can look is slowed down.
  static const _pace = Duration(milliseconds: 250);

  /// An account can take a while until it is connected.
  static const _checks = [
    Duration.zero,
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 12),
    Duration(seconds: 25),
  ];

  final _changes = StreamController<SignInStep>.broadcast(sync: true);
  final _over = Completer<void>();
  final _cancelled = Completer<CancelResult>();
  late final DateTime _endsAt;
  int? _spoken;

  /// The version of the API with which it has begun, and with which it goes on.
  int get _version => _spoken ??= _talk.version;
  late SignInStep _step;
  int _ids = 0;
  _At _at = _At.starting;
  Timer? _whole;
  AccountProof? _proof;

  /// Whether the bridge has called it done, and with which account.
  bool _isClaimed = false;
  LoginId? _claimed;

  /// The bridge's ID of this sign-in, once it is known.
  String? _signIn;

  /// Whether the bridge was asked to begin, and when that is clear.
  bool _isBegun = false;
  Future<void> _beginning = Future.value();

  /// The step of the bridge that is shown or asked for.
  ApiStep? _current;

  /// The question that was answered last.
  ApiStep? _answered;
  int _steps = 0;

  /// Whether something was entered, so that there is something to go back to.
  bool _hasAnswered = false;

  /// Counts what the bridge was asked for. An answer to an older request means
  /// nothing.
  int _asking = 0;

  // For the screen

  @override
  Stream<SignInStep> get steps => Stream.multi((listener) {
    listener.add(_step);
    if (_at == _At.over) {
      unawaited(listener.close());
      return;
    }
    final changes = _changes.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = () => unawaited(changes.cancel());
  });

  bool get isOver => _at == _At.over;
  Future<void> get whenOver => _over.future;

  @override
  Future<void> answer(StepId step, SignInAnswer answer) async {
    final current = _current;
    if (_at != _At.asking || step != _step.id || current == null) {
      throw const EntryException(EntryProblem.questionClosed);
    }
    final entry = switch (current.content) {
      ApiAsks(:final fields) => _fieldEntry(fields, answer.values),
      ApiWeb(:final page) => _webEntry(page.values, answer.values),
      ApiPasskey() => _passkeyEntry(answer.values),
      _ => throw const EntryException(EntryProblem.questionClosed),
    };
    _answered = current;
    _hasAnswered = true;
    _wait(at: _At.sending);
    await _submit(current, entry: entry);
  }

  @override
  Future<void> wish(StepId step, StepWish wish) async {
    final current = _current;
    final way = step == _step.id ? _step.wishes[wish] : null;
    if (isOver || current == null || way == null) {
      throw const EntryException(EntryProblem.questionClosed);
    }
    _answered = null;
    switch (way) {
      case WishWay.bridge:
        _wait(at: _At.sending);
        await _submit(current, goesBack: true);
      case WishWay.anew:
        await _beginAnew();
    }
  }

  /// What can be done at [step] instead of answering it.
  Map<StepWish, WishWay> _wishesAt(ApiStep step) {
    final canBegin = _hasAnswered && !_isCheck;
    final asksForCode = switch (step.content) {
      ApiAsks(:final fields) => fields.any(
        (field) => field.kind == FieldKind.code,
      ),
      _ => false,
    };
    return {
      if (step.canGoBack)
        StepWish.back: WishWay.bridge
      else if (canBegin)
        StepWish.back: WishWay.anew,
      if (canBegin && asksForCode) StepWish.sendAgain: WishWay.anew,
    };
  }

  /// Ends the sign-in at the bridge and begins again with the first step. Not if
  /// nobody knows whether it has ended, and not if it has worked meanwhile.
  Future<void> _beginAnew() async {
    _asking++;
    _current = null;
    _wait(at: _At.proving);
    if (await _endAtBridge() != CancelResult.cancelled) {
      return _fail(FailReason.noAnswer, isOpen: true);
    }
    if (isOver) return;
    final look = await _lookOnce();
    if (isOver) return;
    switch (look) {
      case _Look.proven:
        return;
      case _Look.coming:
        return _prove();
      case _Look.failed:
        return _fail(FailReason.noAnswer);
      case _Look.nothing:
        break;
    }
    _signIn = null;
    _isBegun = false;
    _hasAnswered = false;
    _wait(at: _At.starting);
    await _start();
  }

  @override
  Future<CancelResult> cancel() {
    _fail(FailReason.cancelled, isOpen: true);
    return _cancelled.future;
  }

  /// Nobody can reach the bridge through this any more.
  void onClosed() => _fail(FailReason.unreachable, isOpen: true);

  // Entries

  Secret _fieldEntry(List<SignInField> fields, Map<String, Secret> values) {
    _onlyKnown(values, {for (final field in fields) field.id});
    final result = <String, String>{};
    for (final field in fields) {
      final value = values[field.id]?.use((text) => text) ?? '';
      Never refuse(EntryProblem problem) =>
          throw EntryException(problem, field.id);

      if (value.trim().isEmpty) {
        if (!field.isOptional) refuse(EntryProblem.missing);
        // Left out, it is empty for the bridge as well.
        continue;
      }
      if (value.length > 8192 || !isVisibleLine(value)) {
        refuse(EntryProblem.notALine);
      }
      if (field.options.isNotEmpty) {
        if (field.options.every((option) => option.value != value)) {
          refuse(EntryProblem.notAnOption);
        }
      } else {
        if (looksLikeOwnKey(value)) refuse(EntryProblem.isOwnKey);
      }
      if (!(field.pattern?.matches(value) ?? true)) {
        refuse(EntryProblem.wrongForm);
      }
      result[field.id] = value;
    }
    for (final field in fields) {
      final value = result[field.id];
      if (value == null || field.options.isNotEmpty) continue;
      _talk.cover.remember(Secret(value), isName: field.kind.isName);
    }
    return Secret(jsonEncode(result));
  }

  Secret _webEntry(List<WebValue> wanted, Map<String, Secret> values) {
    _onlyKnown(values, {for (final value in wanted) value.id});
    final result = <String, String>{};
    for (final one in wanted) {
      final value = values[one.id]?.use((text) => text) ?? '';
      if (value.isEmpty) {
        if (one.isOptional) continue;
        throw EntryException(EntryProblem.missing, one.id);
      }
      if (looksLikeOwnKey(value)) {
        throw EntryException(EntryProblem.isOwnKey, one.id);
      }
      if (!one.accepts(value)) {
        throw EntryException(EntryProblem.wrongForm, one.id);
      }
      result[one.id] = value;
    }
    for (final value in result.values) {
      _talk.cover.remember(Secret(value));
    }
    return Secret(jsonEncode(result));
  }

  Secret _passkeyEntry(Map<String, Secret> values) {
    const id = PasskeyStep.answerId;
    _onlyKnown(values, const {id});
    final value = values[id];
    if (value == null) throw const EntryException(EntryProblem.missing, id);
    if (value.use(ApiReader.object) == null) {
      throw const EntryException(EntryProblem.wrongForm, id);
    }
    return value;
  }

  static void _onlyKnown(Map<String, Secret> values, Set<String> known) {
    for (final id in values.keys) {
      if (!known.contains(id)) throw EntryException(EntryProblem.wrongForm, id);
    }
  }

  // The way through

  Future<void> run() async {
    if (isOver) return;
    _whole = Timer(_wholeLimit, () => unawaited(_onWholeLimit()));
    try {
      final before = await _talk.accounts();
      if (isOver) return;
      // In a list with a gap, nobody can tell later what is new.
      if (!before.isComplete) return _fail(FailReason.notUnderstood);
      if (renew != null && before[renew!] == null) {
        return _fail(FailReason.notFound);
      }
      _proof = AccountProof(before, renew: renew);
    } on ApiRefusal catch (refusal) {
      return _onRefusal(refusal);
    } on ApiLineBroken {
      return _fail(FailReason.unreachable);
    } on BridgeFailure catch (failure) {
      return _fail(failure.reason, text: failure.text);
    } on AccessTokenWanted {
      return _fail(FailReason.notAllowed);
    }
    await _start();
  }

  Future<void> _start() async {
    try {
      final begun = _begin();
      _beginning = begun.then<void>((_) {}, onError: (Object _) {});
      _onStep(await begun);
    } on ApiRefusal catch (refusal) {
      _onRefusal(refusal);
    } on ApiLineBroken catch (broken) {
      // Asked again, it would begin twice.
      _fail(
        broken.isSent && _isBegun
            ? FailReason.noAnswer
            : FailReason.unreachable,
      );
    } on BridgeFailure catch (failure) {
      _fail(failure.reason, text: failure.text, isOpen: _signIn != null);
    } on AccessTokenWanted {
      _fail(FailReason.notAllowed);
    }
  }

  Future<ApiStep?> _begin() async {
    final json = await _talk.call(
      [
        'login',
        if (_isCheck) 'challenge' else ...['start', _method!.id],
      ],
      isPost: true,
      version: _version,
      query: {'login_id': ?renew?.value},
      body: _version < 4
          ? null
          : Secret(
              jsonEncode({
                'client_capabilities': [if (_talk.hasPasskeys) 'webauthn'],
              }),
            ),
      limit: _startLimit,
      maxBytes: _maxStep,
      isWanted: () => _isBegun = !isOver,
    );
    // Also if it is over by now: only with its ID it can be ended.
    _signIn = ApiReader.signInOf(json);
    return _talk.reader.step(json);
  }

  /// Asks for what follows on [step], with the [entry] for it if it is a
  /// question, or for the step before it with [goesBack]. The bridge takes a
  /// repeated request with the same turn only once, so it is repeated until
  /// there is an answer.
  Future<void> _submit(
    ApiStep step, {
    Secret? entry,
    bool goesBack = false,
  }) async {
    final asking = ++_asking;
    bool isWanted() => !isOver && asking == _asking;
    final isEntry = entry != null || goesBack;
    final began = _talk.now();
    DateTime? brokenSince;
    var pause = const Duration(seconds: 1);
    while (isWanted()) {
      final asked = _talk.now();
      try {
        final json = await _talk.call(
          [
            ...['login', 'step', _signIn!, step.name],
            if (goesBack) 'cancel' else step.type,
          ],
          isPost: true,
          version: _version,
          query: {'txn_id': ?step.turn},
          body: entry,
          hasEntry: entry != null,
          limit: isEntry ? const Duration(minutes: 1) : _holdLimit,
          maxBytes: _maxStep,
          ended: _over.future,
          isWanted: isWanted,
        );
        if (!isWanted()) return;
        if (_talk.now().difference(asked) < _pace) {
          await Future<void>.delayed(_pace);
          if (!isWanted()) return;
        }
        final next = _talk.reader.step(json);
        // It has not gone on; what was asked for is still the same. For an
        // entry this means that the bridge still works on it, and not that it
        // was wrong: then the question would come with a new turn.
        if (next != null &&
            next.turn != null &&
            next.turn == step.turn &&
            next.signIn == step.signIn) {
          if (isEntry) {
            if (_talk.now().difference(began) >= _entryLimit) {
              return await _look(FailReason.noAnswer);
            }
            if (pause < const Duration(seconds: 8)) pause *= 2;
          }
          await Future<void>.delayed(pause);
          continue;
        }
        return _onStep(next);
      } on ApiRefusal catch (refusal) {
        if (!isWanted()) return;
        return _onRefusal(refusal);
      } on ApiLineBroken catch (broken) {
        if (!isWanted()) return;
        final now = _talk.now();
        if (isEntry) {
          // Without a turn it could be taken for the next question.
          final canRepeat = step.turn != null || !broken.isSent;
          if (!canRepeat || now.difference(began) >= _entryLimit) {
            return _look(FailReason.noAnswer);
          }
        } else if (broken.isTimeout) {
          // Nothing has happened yet.
          brokenSince = null;
          if (now.difference(asked) >= _pace) continue;
        } else if (now.difference(brokenSince ??= asked) >= _breakLimit) {
          return _look(FailReason.unreachable);
        }
        await Future<void>.delayed(pause);
        if (pause < const Duration(seconds: 8)) pause *= 2;
      } on BridgeFailure catch (failure) {
        if (!isWanted()) return;
        return _fail(failure.reason, text: failure.text, isOpen: true);
      } on AccessTokenWanted {
        return _fail(FailReason.notAllowed, isOpen: true);
      }
    }
  }

  void _onStep(ApiStep? step) {
    if (isOver) return;
    if (step == null || step.signIn != _signIn || ++_steps > _maxSteps) {
      return _fail(FailReason.notUnderstood, isOpen: true);
    }
    final last = _current;
    _current = step;
    final text = step.instructions;
    final wishes = _wishesAt(step);
    switch (step.content) {
      case ApiAsks(:final fields, :final pictures):
        final problem = _problemOf(step);
        _at = _At.asking;
        _emit(
          AskStep(
            id: _nextId(),
            fields: fields,
            pictures: pictures,
            problem: problem,
            instructions: problem == null ? text : null,
            expiresAt: _endsAt,
            wishes: wishes,
          ),
        );
      case ApiWeb(:final page):
        final problem = _problemOf(step);
        _at = _At.asking;
        _emit(
          WebStep(
            id: _nextId(),
            page: page,
            problem: problem,
            instructions: problem == null ? text : null,
            expiresAt: _endsAt,
            wishes: wishes,
          ),
        );
      case ApiPasskey():
        final ApiPasskey(:origin, :relyingParty, :options, :needsReview) =
            step.content as ApiPasskey;
        _at = _At.asking;
        _emit(
          PasskeyStep(
            id: _nextId(),
            origin: origin,
            relyingParty: relyingParty,
            options: options,
            needsReview: needsReview,
            instructions: text,
            expiresAt: _endsAt,
            wishes: wishes,
          ),
        );
      case ApiShows(:final kind, :final data):
        _onCode(step, last, kind, data);
        unawaited(_submit(step));
      case ApiWaits():
        _wait(at: _At.waiting, text: text, wishes: wishes);
        unawaited(_submit(step));
      case ApiClaim(:final login):
        _isClaimed = true;
        _claimed = login;
        unawaited(_isCheck ? _endCheck() : _prove());
      case ApiCannot(:final reason):
        _fail(reason, text: text, isOpen: true);
    }
  }

  /// The same question again means that the last answer was wrong. The bridge
  /// says why in its instructions.
  SignInProblem? _problemOf(ApiStep step) {
    final answered = _answered;
    _answered = null;
    if (answered == null ||
        answered.name != step.name ||
        answered.type != step.type ||
        !_isAlike(answered.content, step.content)) {
      return null;
    }
    return SignInProblem(FailReason.wrongInput, step.instructions);
  }

  static bool _isAlike(ApiStepContent a, ApiStepContent b) => switch ((a, b)) {
    (ApiAsks(fields: final a), ApiAsks(fields: final b)) =>
      a.length == b.length &&
          a.every((one) => b.any((other) => other.id == one.id)),
    (ApiWeb(), ApiWeb()) => true,
    _ => false,
  };

  void _onCode(ApiStep step, ApiStep? last, ShowKind kind, Secret data) {
    final old = _step;
    final goesOn =
        _at == _At.showing &&
        old is ShowStep &&
        old.kind == kind &&
        last?.name == step.name;
    _at = _At.showing;
    if (goesOn && old.data.use((a) => data.use((b) => a == b))) return;
    _emit(
      ShowStep(
        id: goesOn ? old.id : _nextId(),
        kind: kind,
        data: data,
        revision: goesOn ? old.revision + 1 : 1,
        instructions: step.instructions,
        expiresAt: _endsAt,
        wishes: _wishesAt(step),
      ),
    );
  }

  // The end

  /// The account has to be the one that was asked about, and still be there.
  Future<void> _endCheck() async {
    _wait(at: _At.proving);
    final AccountList now;
    try {
      now = await _talk.accounts();
    } on Exception {
      return _fail(FailReason.noAnswer);
    }
    if (isOver) return;
    final login = _claimed == renew ? now[renew!] : null;
    if (login == null) return _fail(FailReason.notUnderstood);
    _end(CheckDone(id: _nextId(), login: login));
  }

  void _onRefusal(ApiRefusal refusal) {
    // Gone at the bridge, or on another step than this app. It can have come to
    // its end before, with an answer that was lost.
    if (_signIn == null && _isCheck) {
      _fail(refusal.reason, text: refusal.text);
    } else if (_signIn == null && refusal.code == 'M_NOT_FOUND') {
      _fail(FailReason.needsOtherMethod, text: refusal.text);
    } else if (refusal.isLostSignIn) {
      unawaited(_look(FailReason.lost));
    } else if (refusal.code == 'M_BAD_STATE') {
      unawaited(_look(FailReason.notUnderstood));
    } else {
      // The bridge ends a sign-in with its first failure. But a program in
      // front of it can say no as well, and then the bridge still waits.
      _fail(refusal.reason, text: refusal.text, isOpen: _signIn != null);
    }
  }

  /// One look at the list of accounts, and [reason] if it shows nothing new.
  Future<void> _look(FailReason reason) async {
    _wait(at: _At.proving);
    final result = await _lookOnce();
    if (isOver || result == _Look.proven) return;
    if (result == _Look.coming) return _prove();
    _fail(reason, isOpen: reason != FailReason.lost);
  }

  /// Asks for the list of accounts until it shows the new one.
  Future<void> _prove() async {
    _wait(at: _At.proving);
    var last = _Look.nothing;
    for (final pause in _checks) {
      await Future<void>.delayed(pause);
      if (isOver) return;
      last = await _lookOnce();
      if (isOver) return;
    }
    // One that still connects has the whole time.
    while (last == _Look.coming) {
      await Future<void>.delayed(_checks.last);
      if (isOver) return;
      last = await _lookOnce();
      if (isOver) return;
    }
    if (last == _Look.failed) return _fail(FailReason.noAnswer);
    // It said that it has worked, and yet nothing is new.
    final hadOne = _proof!.before.logins.any(
      (login) =>
          login.state == LoginState.connected &&
          (_claimed == null || login.id == _claimed),
    );
    _fail(hadOne ? FailReason.alreadySignedIn : FailReason.notUnderstood);
  }

  Future<_Look> _lookOnce() async {
    final AccountList now;
    try {
      now = await _talk.accounts();
    } on BridgeFailure catch (failure) {
      // It gets no further question, so waiting would change nothing.
      const isFinal = {FailReason.notConfirmed, FailReason.otherBridge};
      if (isFinal.contains(failure.reason)) {
        _fail(failure.reason, isOpen: true);
      }
      return _Look.failed;
    } on Exception {
      return _Look.failed;
    }
    if (isOver) return _Look.nothing;
    final login = _proof!.newIn(now, isClaimed: _isClaimed, one: _claimed);
    if (login != null) {
      _end(SignInDone(id: _nextId(), login: login));
      return _Look.proven;
    }
    if (_proof!.isComingIn(now, one: _claimed)) return _Look.coming;
    // What is new can be in the gap.
    return now.isComplete ? _Look.nothing : _Look.failed;
  }

  Future<void> _onWholeLimit() async {
    if (isOver) return;
    final wasProving = _at == _At.proving;
    if (_proof != null && _at != _At.starting) {
      await _lookOnce();
    }
    _fail(
      wasProving ? FailReason.noAnswer : FailReason.expired,
      isOpen: !wasProving,
    );
  }

  /// [isOpen] says that the bridge may still wait and has to be told.
  void _fail(FailReason reason, {BridgeText? text, bool isOpen = false}) {
    if (isOver) return;
    _end(
      SignInFailed(id: _nextId(), reason: reason, text: text),
      isOpen: isOpen,
    );
  }

  void _end(SignInStep step, {bool isOpen = false}) {
    if (isOver) return;
    _at = _At.over;
    _whole?.cancel();
    _current = _answered = null;
    // Its texts are read by now, and a late one is not shown.
    _talk.cover.forget();
    _emit(step);
    unawaited(_changes.close());
    _over.complete();
    if (isOpen && _isBegun) {
      unawaited(_endAtBridge().then(_cancelled.complete));
    } else {
      _cancelled.complete(CancelResult.cancelled);
    }
  }

  Future<CancelResult> _endAtBridge() async {
    // Its ID comes with the first step.
    await _beginning;
    final signIn = _signIn;
    if (signIn == null) return CancelResult.mayRunOutLater;
    for (var i = 0; i < _cancelTries; i++) {
      if (i > 0) {
        if (_talk.isClosed) break;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      try {
        await _talk.call(
          ['login', 'cancel', signIn],
          isPost: true,
          limit: const Duration(seconds: 5),
          isLast: true,
        );
        return CancelResult.cancelled;
      } on ApiRefusal catch (refusal) {
        // Then there is nothing to end any more.
        if (refusal.isLostSignIn) return CancelResult.cancelled;
      } on ApiLineBroken {
        continue;
      } on Exception {
        break;
      }
    }
    return CancelResult.mayRunOutLater;
  }

  // Small things

  void _wait({
    required _At at,
    BridgeText? text,
    Map<StepWish, WishWay> wishes = const {},
  }) {
    _at = at;
    _emit(
      WaitStep(
        id: _nextId(),
        instructions: text,
        expiresAt: _endsAt,
        wishes: wishes,
      ),
    );
  }

  void _emit(SignInStep step) {
    _step = step;
    if (!_changes.isClosed) _changes.add(step);
  }

  StepId _nextId() => StepId(++_ids);
}

enum _Look { proven, coming, nothing, failed }
