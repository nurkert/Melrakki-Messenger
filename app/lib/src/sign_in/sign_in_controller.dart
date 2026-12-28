// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../shared/clock.dart';
import '../start/environment.dart';
import '../start/left_place.dart';

/// The questions on the way to an account, each on the page before it.
enum SignInStep {
  /// A new one, or one that is there.
  start,

  /// An account that was begun before the app was locked.
  resume,

  /// Where the account is.
  provider,
  password,

  /// For a new account, in this order. Only what the server wants is asked.
  code,
  terms,
  mail,
  mailSent,
  create,

  /// The server lets nobody in here in a way that this app knows.
  noWay,
}

/// What is known about a user name for a new account.
enum NameState { unknown, free, taken, notAllowed }

@immutable
final class SignInState {
  const SignInState({
    this.steps = const [SignInStep.start],
    this.provider = Brand.provider,
    String? address,
    this.server,
    this.user = '',
    this.signUp,
    this.isNew = false,
    this.isBusy = false,
    this.problem,
    this.isElsewhere = false,
    this.isLost = false,
    this.name = NameState.unknown,
    this.isSentAgain = false,
  }) : address = address ?? provider;

  /// The one that is shown is the last.
  final List<SignInStep> steps;

  /// As people call it, such as `example.org`.
  final String provider;

  /// What is asked for it: the same, or an address as it was typed.
  final String address;

  /// Found when somebody has said what they want there. What is typed goes to
  /// this one and no other.
  final ServerInfo? server;

  /// From an ID that was typed for the provider, or from an account that
  /// perhaps is there.
  final String user;
  final SignUp? signUp;

  /// Whether a new account was asked for last.
  final bool isNew;
  final bool isBusy;
  final AccountException? problem;

  /// The user name named another provider, which is [provider] now. Nothing was
  /// sent there yet.
  final bool isElsewhere;

  /// Nobody knows whether the new account is there. Name and password must not
  /// change before that is clear.
  final bool isLost;
  final NameState name;
  final bool isSentAgain;

  SignInStep get step => steps.last;
  bool get offersBrowser =>
      server?.methods.contains(SignInMethod.browser) ?? false;
  bool get offersPassword =>
      server?.methods.contains(SignInMethod.password) ?? false;

  /// The same place. What was said about the last try is not kept.
  SignInState _with({
    List<SignInStep>? steps,
    String? provider,
    String? address,
    ServerInfo? Function()? server,
    String? user,
    SignUp? Function()? signUp,
    bool? isNew,
    bool isBusy = false,
    AccountException? problem,
    bool isElsewhere = false,
    bool isLost = false,
    NameState? name,
    bool isSentAgain = false,
  }) => SignInState(
    steps: steps ?? this.steps,
    provider: provider ?? this.provider,
    address: address ?? provider ?? this.address,
    server: server == null ? this.server : server(),
    user: user ?? this.user,
    signUp: signUp == null ? this.signUp : signUp(),
    isNew: isNew ?? this.isNew,
    isBusy: isBusy,
    problem: problem,
    isElsewhere: isElsewhere,
    isLost: isLost,
    name: name ?? this.name,
    isSentAgain: isSentAgain,
  );
}

final signInProvider =
    NotifierProvider.autoDispose<SignInController, SignInState>(
      SignInController.new,
    );

final class SignInController extends Notifier<SignInState> {
  /// Somebody who types has made a pause.
  static const _pause = Duration(milliseconds: 600);

  /// More names than anybody tries, for one account. Afterwards the server
  /// says at the end whether one is free.
  static const _mostNames = 40;

  Timer? _nameTimer;
  var _names = 0;
  DateTime? _noNamesBefore;

  /// Counts, so that the answer about an earlier name changes nothing.
  var _nameRun = 0;

  ChatAccount get _account => ref.read(accountProvider);

  @override
  SignInState build() {
    final place = ref.read(leftPlaceProvider);
    ref
      ..onDispose(() => _nameTimer?.cancel())
      ..listen(accountStateProvider, (_, next) {
        if (next != AccountState.signedOut) place.signIn = null;
      });
    // They belonged to an account that is not here any more.
    place
      ..identityStep = null
      ..isRenewing = false;
    listenSelf((_, next) => _note(place, next));
    final account = ref.read(accountProvider);
    final begun = account.begunSignUp;
    if (begun?.name == null) {
      if (_comeBack(account, place.signIn) case final state?) return state;
    }
    return switch (begun) {
      null => const SignInState(),
      BegunSignUp(:final server, :final name?) => SignInState(
        provider: server,
        user: name,
      ),
      BegunSignUp(:final server) => SignInState(
        provider: server,
        steps: const [SignInStep.start, SignInStep.resume],
      ),
    };
  }

  /// Where somebody was when a phone closed everything a moment ago.
  static SignInState? _comeBack(ChatAccount account, SignInPlace? place) {
    if (place == null) return null;
    final steps = [
      for (final name in place.steps) ?SignInStep.values.asNameMap()[name],
    ];
    final before = place.signUp;
    final signUp = before == null ? null : account.continueSignUp(before);
    final lacksSignUp = signUp == null && steps.any(_ofSignUp.contains);
    return SignInState(
      steps: lacksSignUp || steps.isEmpty ? const [SignInStep.start] : steps,
      provider: place.provider,
      address: place.address,
      server: place.server,
      signUp: signUp,
      isNew: place.isNew,
    );
  }

  static const _ofSignUp = {
    SignInStep.code,
    SignInStep.terms,
    SignInStep.mail,
    SignInStep.mailSent,
    SignInStep.create,
  };

  static void _note(LeftPlace place, SignInState state) =>
      place.signIn = SignInPlace(
        steps: [for (final step in state.steps) step.name],
        provider: state.provider,
        address: state.address,
        server: state.server,
        signUp: state.signUp,
        isNew: state.isNew,
      );

  /// Runs [action] once at a time, and shows why it failed.
  Future<bool> _run(Future<void> Function() action, {bool? isNew}) async {
    if (state.isBusy) return false;
    state = state._with(isBusy: true, isNew: isNew, isLost: state.isLost);
    final problem = await problemIn(action);
    if (!ref.mounted) return false;
    if (problem != null) {
      state = state._with(problem: problem, isLost: state.isLost);
    }
    return problem == null;
  }

  void _go(List<SignInStep> steps) => state = state._with(steps: steps);

  /// Asks the provider how to go on. Returns the server if that is in the
  /// browser.
  Future<ServerInfo?> choose({required bool isNew}) async {
    ServerInfo? found;
    SignUp? signUp;
    final isDone = await _run(() async {
      found = await _account.findServer(state.address);
      if (isNew) signUp = await _account.beginSignUp(found!);
    }, isNew: isNew);
    final server = found;
    if (!isDone || server == null) return null;
    state = state._with(server: () => server, signUp: () => signUp);
    if (isNew ? signUp != null : state.offersPassword) {
      _go([
        SignInStep.start,
        ...isNew ? _pathOf(signUp!) : const [SignInStep.password],
      ]);
      return null;
    }
    if (state.offersBrowser) return server;
    _go(const [SignInStep.start, SignInStep.noWay]);
    return null;
  }

  /// The questions up to the first one that has no answer yet.
  static List<SignInStep> _pathOf(SignUp signUp) {
    final steps = <SignInStep>[];
    for (final need in signUp.needs) {
      final (step, hasAnswer) = switch (need) {
        SignUpNeed.code => (SignInStep.code, signUp.code != null),
        SignUpNeed.terms => (SignInStep.terms, signUp.acceptsTerms),
        SignUpNeed.mail => (SignInStep.mail, signUp.mail != null),
      };
      steps.add(step);
      if (!hasAnswer) return steps;
      // Whether the link was pressed shows only at the end.
      if (need == SignUpNeed.mail) return steps..add(SignInStep.mailSent);
    }
    return steps..add(SignInStep.create);
  }

  void _goOn() => _go([SignInStep.start, ..._pathOf(state.signUp!)]);

  void changeProvider() {
    if (!state.isBusy) _go(const [SignInStep.start, SignInStep.provider]);
  }

  /// Takes a server or a whole ID, once it has answered.
  Future<void> useProvider(String typed) async {
    final parsed = parseAddress(typed);
    if (parsed == null) {
      if (state.isBusy) return;
      state = state._with(
        problem: const AccountException(AccountFailure.invalidServer),
      );
      return;
    }
    final (address, user) = parsed;
    ServerInfo? found;
    final isDone = await _run(
      () async => found = await _account.findServer(address),
    );
    if (!isDone) return;
    state = state._with(
      steps: const [SignInStep.start],
      provider: found!.name,
      address: address,
      server: () => null,
      user: user,
    );
  }

  Future<void> signIn({required String user, required String password}) async {
    final server = state.server;
    if (server == null) return;
    final home = serverOfId(user);
    ServerInfo? other;
    final isDone = await _run(() async {
      try {
        await _account.signIn(
          server,
          user: user.trim(),
          password: password,
          deviceName: deviceName(),
        );
      } on AccountException catch (e) {
        if (e.reason != RefusalReason.otherServer || home == null) rethrow;
        // The password has gone nowhere. The user sees first where it goes.
        other = await _account.findServer(home);
      }
    });
    final found = other;
    if (!ref.mounted || !isDone || found == null) return;
    state = state._with(
      provider: found.name,
      server: () => found,
      steps: [
        SignInStep.start,
        if (found.methods.contains(SignInMethod.password))
          SignInStep.password
        else if (!found.methods.contains(SignInMethod.browser))
          SignInStep.noWay,
      ],
      isElsewhere: true,
    );
  }

  Future<void> takeCode(String code) async {
    if (await _run(() => state.signUp!.takeCode(code))) _goOn();
  }

  void acceptTerms({required bool isAccepted}) {
    if (state.isBusy) return;
    state.signUp!.acceptsTerms = isAccepted;
    state = state._with();
  }

  void termsRead() {
    if (state.isBusy) return;
    if (state.signUp!.acceptsTerms) return _goOn();
    state = state._with(
      problem: const AccountException(AccountFailure.wrongState),
    );
  }

  Future<void> sendMail(String address) async {
    if (await _run(() => state.signUp!.sendMail(address))) _goOn();
  }

  Future<void> sendMailAgain() async {
    final signUp = state.signUp!;
    if (await _run(() => signUp.sendMail(signUp.mail!))) {
      state = state._with(isSentAgain: true);
    }
  }

  /// The user says that the link was pressed.
  void mailConfirmed() {
    if (state.isBusy || state.step != SignInStep.mailSent) return;
    _go([...state.steps, SignInStep.create]);
  }

  /// Asks about [name] after a pause, and only if it can be one.
  void nameTyped(String name) {
    _nameTimer?.cancel();
    final run = ++_nameRun;
    if (state.name != NameState.unknown ||
        state.problem?.reason == RefusalReason.nameTaken ||
        state.problem?.reason == RefusalReason.nameNotAllowed) {
      state = state._with(name: NameState.unknown, isLost: state.isLost);
    }
    if (name.isEmpty || nameProblem(name) != null) return;
    _nameTimer = Timer(_pause, () => unawaited(_checkName(name, run)));
  }

  Future<void> _checkName(String name, int run) async {
    final signUp = state.signUp;
    final before = _noNamesBefore;
    if (signUp == null ||
        state.step != SignInStep.create ||
        state.isBusy ||
        _names >= _mostNames ||
        before != null && clockTime().isBefore(before)) {
      return;
    }
    _names++;
    final problem = await problemIn(() => signUp.checkName(name));
    if (!ref.mounted) return;
    if (problem?.failure == AccountFailure.tooManyAttempts) {
      _noNamesBefore = clockTime().add(
        problem!.wait ?? const Duration(minutes: 1),
      );
    }
    if (run != _nameRun || state.step != SignInStep.create || state.isBusy) {
      return;
    }
    final result = switch (problem) {
      null => NameState.free,
      AccountException(reason: RefusalReason.nameTaken) => NameState.taken,
      AccountException(reason: RefusalReason.nameNotAllowed) =>
        NameState.notAllowed,
      // Whatever it is, the end will tell.
      _ => NameState.unknown,
    };
    state = state._with(
      name: result,
      problem: state.problem,
      isLost: state.isLost,
    );
  }

  Future<void> create({required String name, required String password}) async {
    final signUp = state.signUp;
    if (signUp == null) return;
    _nameTimer?.cancel();
    final isDone = await _run(
      () => signUp.create(
        name: name,
        password: password,
        deviceName: deviceName(),
      ),
    );
    if (isDone || !ref.mounted) return;
    final problem = state.problem;
    if (problem == null) return;
    final perhapsIsThere =
        _account.begunSignUp?.name != null &&
        problem.reason != RefusalReason.awaitsApproval;
    final back = switch (problem.reason) {
      RefusalReason.wrongCode => SignInStep.code,
      RefusalReason.mailTaken ||
      RefusalReason.mailNotAllowed => SignInStep.mail,
      RefusalReason.mailNotConfirmed => SignInStep.mailSent,
      _ => null,
    };
    state = state._with(
      steps: back == null || !state.steps.contains(back)
          ? null
          : [...state.steps.takeWhile((step) => step != back), back],
      problem: problem,
      isLost: perhapsIsThere,
    );
  }

  /// Goes on with what [SignInStep.resume] is about.
  Future<void> resume() async {
    SignUp? signUp;
    if (!await _run(() async => signUp = await _account.resumeSignUp())) return;
    if (signUp == null) {
      return _go(const [SignInStep.start, SignInStep.noWay]);
    }
    state = state._with(
      server: () => signUp!.server,
      signUp: () => signUp,
      isNew: true,
    );
    _goOn();
  }

  Future<void> beginAnew() async {
    if (await _run(_account.forgetSignUp)) _go(const [SignInStep.start]);
  }

  /// One page back.
  void back() {
    if (state.isBusy || state.steps.length < 2) return;
    _nameTimer?.cancel();
    final steps = [...state.steps]..removeLast();
    state = state._with(
      steps: steps,
      name: NameState.unknown,
      server: steps.length == 1 ? () => null : null,
      signUp: steps.length == 1 ? () => null : null,
    );
  }
}

/// The server and the user in what somebody typed: `example.org`,
/// `https://matrix.example.org` or `@anna:example.org`. Null if it is neither,
/// such as an email address, which could name a wrong server.
(String server, String user)? parseAddress(String text) {
  final address = text.trim();
  if (address.startsWith('@')) {
    final server = serverOfId(address);
    return server == null ? null : (server, address);
  }
  return address.isEmpty || address.contains(RegExp(r'[@\s]'))
      ? null
      : (address, '');
}

/// How far that is, and why it did not work.
typedef RenewalState = ({
  bool isBusy,
  AccountFailure? failure,
  AccountException? problem,
});

/// Continues a session for which the server wants a new sign-in.
final sessionRenewalProvider =
    NotifierProvider.autoDispose<SessionRenewal, RenewalState>(
      SessionRenewal.new,
    );

final class SessionRenewal extends Notifier<RenewalState> {
  @override
  RenewalState build() => (isBusy: false, failure: null, problem: null);

  /// True if the session goes on.
  Future<bool> renew(String password) =>
      _run(() => ref.read(accountProvider).continueSession(password));

  /// Ends the session. Fails with [AccountFailure.keysNotBackedUp] unless
  /// [loseKeys].
  Future<bool> signOut({
    bool loseKeys = false,
    bool cancelsScheduled = false,
  }) => _run(
    () => ref
        .read(accountProvider)
        .signOut(loseKeys: loseKeys, cancelsScheduled: cancelsScheduled),
  );

  /// Deletes what a session leaves that the server ended.
  Future<bool> deleteEnded() =>
      _run(() => ref.read(accountProvider).deleteEndedData());

  Future<bool> _run(Future<void> Function() action) async {
    if (state.isBusy) return false;
    state = (isBusy: true, failure: null, problem: null);
    final problem = await problemIn(action);
    if (ref.mounted) {
      state = (isBusy: false, failure: problem?.failure, problem: problem);
    }
    return problem == null;
  }
}
