// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';

import 'fake_timeline.dart';

/// The connections of an account without a bridge.
final class FakeConnections implements BridgeConnections {
  final all = <String, FakeConnection>{};

  /// Those of a test that brings a bot of its own.
  final real = <String, BridgeConnection>{};

  @override
  BridgeConnection? operator [](BridgeId id) => real[id.value] ?? all[id.value];
}

BridgeLogin login(
  String id, {
  String? name,
  LoginState state = LoginState.connected,
}) => BridgeLogin(id: LoginId(id), name: BridgeText(name ?? id), state: state);

/// The page of an invented service.
WebPage inventedPage({List<WebValue>? values}) => WebPage(
  start: Uri.parse('https://www.service.test/login'),
  domains: const {'service.test'},
  finishedAt: SafePattern(r'https://www\.service\.test/home'),
  asDesktop: true,
  values:
      values ??
      const [
        WebValue(
          id: 'session',
          places: [
            WebPlace(
              source: WebSource.cookie,
              key: 'session',
              domain: 'service.test',
            ),
          ],
        ),
      ],
);

/// One of them: the test says what happens at the bridge.
final class FakeConnection with FakeCalls implements BridgeConnection {
  FakeConnection({this.logins = const [], WebPage? page})
    : page = page ?? inventedPage();

  /// What the bridge lists when it is asked.
  List<BridgeLogin> logins;
  ContactProblem? problem;
  List<BotDevice> devices = const [];
  BridgeText? words;
  EntryProblem? refusal;

  /// Whether the next answer does not get away.
  bool isBroken = false;
  CancelResult cancels = CancelResult.cancelled;

  /// Whether a compared device is still there.
  bool isThere = true;

  /// What was given to the bridge, by the ID of the step.
  final given = <int, Map<String, String>>{};

  WebPage? page;

  /// As the bridge offers them.
  @override
  List<SignInMethod> ways = const [
    SignInMethod(id: 'page', kind: SignInKind.web, isRecommended: true),
  ];
  @override
  SignInMethod? way;
  @override
  WebPage? pageOf(SignInMethod way) => way.kind == SignInKind.web ? page : null;

  /// Those of a test that brings some.
  @override
  BridgeStarts? starts;

  /// What the next sign-out comes to, and whether the account goes with it.
  FailReason? signOutProblem;
  bool signsOut = true;

  @override
  Future<void> signOut(BridgeLogin login) async {
    await call('sign out ${login.id.value}');
    if (signsOut) logins = [...logins]..removeWhere((l) => l.id == login.id);
    set(ConnectionNow(phase: ConnectionPhase.open, logins: logins));
    if (signOutProblem case final problem? when !signsOut) {
      throw BridgeFailure(problem);
    }
  }

  @override
  RiskLevel risk = RiskLevel.raised;
  @override
  bool isChecked = true;

  final _changes = StreamController<ConnectionNow>.broadcast(sync: true);

  @override
  ConnectionNow now = const ConnectionNow();

  @override
  Stream<ConnectionNow> get changes => _changes.stream;

  void set(ConnectionNow next) {
    now = next;
    _changes.add(next);
  }

  /// The bridge goes on to [step].
  void go(SignInStep? step, {Leftovers leftovers = const Leftovers()}) => set(
    ConnectionNow(
      phase: ConnectionPhase.open,
      logins: now.logins,
      step: step,
      renew: now.renew,
      leftovers: leftovers,
    ),
  );

  @override
  Future<void> open() async {
    if (now.isSigningIn) return call('open');
    set(
      ConnectionNow(
        phase: ConnectionPhase.opening,
        logins: now.logins,
        step: now.step,
        leftovers: now.leftovers,
      ),
    );
    await call('open');
    set(
      ConnectionNow(
        phase: problem == null ? ConnectionPhase.open : ConnectionPhase.failed,
        problem: problem,
        devices: devices,
        words: words,
        logins: problem == null ? logins : null,
        step: now.step,
        renew: now.renew,
        leftovers: now.leftovers,
      ),
    );
  }

  @override
  Future<bool> checkByHand(BotDevice device) async {
    await call('check ${device.id}');
    if (!isThere) return false;
    problem = null;
    devices = const [];
    await open();
    return true;
  }

  @override
  Future<void> signIn({
    SignInMethod? way,
    BridgeLogin? renew,
    bool takeOver = false,
  }) async {
    this.way = way;
    set(
      ConnectionNow(
        phase: ConnectionPhase.open,
        logins: now.logins,
        renew: renew,
        step: const WaitStep(id: StepId(0)),
      ),
    );
    await call(
      [
        'sign in',
        ?renew?.id.value,
        if (takeOver) 'and end the other',
      ].join(' '),
    );
  }

  final wished = <StepWish>[];

  @override
  Future<void> wish(StepId step, StepWish wish) async {
    wished.add(wish);
    if (isBroken) {
      isBroken = false;
      throw const BridgeFailure(FailReason.unreachable);
    }
  }

  @override
  Future<void> answer(StepId step, SignInAnswer answer) async {
    if (now.step?.id != step) {
      throw const EntryException(EntryProblem.questionClosed);
    }
    if (refusal case final problem?) {
      refusal = null;
      throw EntryException(problem);
    }
    if (isBroken) {
      isBroken = false;
      final open = now.step;
      go(const WaitStep(id: StepId(98)));
      go(open);
      throw const BridgeFailure(FailReason.unreachable);
    }
    given[step.value] = {
      for (final MapEntry(:key, :value) in answer.values.entries)
        key: value.use((text) => text),
    };
    go(WaitStep(id: StepId(step.value + 1)));
  }

  @override
  Future<CancelResult?> cancel() async {
    if (!now.isSigningIn) return null;
    calls.add('cancel');
    go(const SignInFailed(id: StepId(99), reason: FailReason.cancelled));
    return cancels;
  }

  @override
  void leave() {
    calls.add('leave');
    if (!now.isSigningIn) go(null);
  }
}
