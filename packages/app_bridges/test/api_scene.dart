// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_api.dart';
import 'support.dart';

export 'invented_api.dart';

final testAddress = ApiAddress('https://bridges.matrix.test/example');

/// The user has agreed to [risks] at [address].
ApiConsent agreedTo(
  ConfirmedBridge bridge,
  Set<ApiRisk> risks, {
  ApiAddress? address,
}) => ApiConsent(
  bridge: bridge.id,
  bot: bridge.bot,
  address: (address ?? testAddress).value,
  risks: risks,
);

bool isInventedKey(String entry) => entry.startsWith('EsT');

/// Somebody at a screen, with an invented bridge and a time that stands still.
final class ApiScene {
  ApiScene(this.async, this.api, this.tokens, this.connector);

  final FakeAsync async;
  final InventedApi api;
  final InventedTokens tokens;
  final BridgeConnector connector;
  late SignIn signIn;
  final steps = <SignInStep>[];

  /// Another way to the same bridge, or to another one.
  ApiScene sibling({bool isOther = false}) {
    final api = InventedApi(accounts: this.api.accounts, now: _now);
    final old = connector.bridge;
    ApiOpening? opening;
    Future<void> open() async {
      final bridge = isOther ? await bridgeFor(isSecond: true) : old;
      opening = await openApi(
        bridge: bridge,
        address: testAddress,
        profile: testBook()['example']!,
        line: api,
        tokens: tokens,
        holds: () => api.isConfirmed,
        looksLikeOwnKey: isInventedKey,
        hasPasskeys: true,
        consent: agreedTo(bridge, newAddress),
        now: _now,
      );
    }

    unawaited(open());
    pass(const Duration(seconds: 2));
    return ApiScene(async, api, tokens, (opening! as ApiOpened).connector);
  }

  DateTime _now() => DateTime(2026, 3).add(async.elapsed);

  SignInStep get step => steps.last;

  void pass([Duration time = const Duration(seconds: 10)]) =>
      async.elapse(time);

  /// The value of [future], which has to come soon.
  T wait<T>(Future<T> future, [Duration time = const Duration(seconds: 30)]) {
    late T result;
    Object? fault;
    var isThere = false;
    unawaited(
      future.then(
        (value) {
          result = value;
          isThere = true;
        },
        onError: (Object error) {
          fault = error;
          isThere = true;
        },
      ),
    );
    for (var i = 0; i < time.inMilliseconds / 50 && !isThere; i++) {
      async.elapse(const Duration(milliseconds: 50));
    }
    if (!isThere) fail('no answer in time');
    if (fault case final fault?) {
      // Of a call that is expected to fail.
      // ignore: only_throw_errors
      throw fault;
    }
    return result;
  }

  void start(String flow, {LoginId? renew, Duration? time}) {
    steps.clear();
    signIn = wait(
      connector.signIn(
        SignInMethod(id: flow, kind: SignInKind.other),
        renew: renew,
      ),
    );
    signIn.steps.listen(steps.add);
    pass(time ?? const Duration(seconds: 1));
  }

  /// Answers the open question and returns why that was refused, if it was.
  EntryProblem? answer(Map<String, String> values, {StepId? to}) {
    EntryProblem? problem;
    Future<void> send() async {
      try {
        await signIn.answer(
          to ?? step.id,
          SignInAnswer({
            for (final MapEntry(:key, :value) in values.entries)
              key: Secret(value),
          }),
        );
      } on EntryException catch (refusal) {
        problem = refusal.problem;
      }
    }

    unawaited(send());
    pass(const Duration(seconds: 1));
    return problem;
  }

  FailReason get failure => (step as SignInFailed).reason;
  String get done => (step as SignInDone).login.id.value;

  Iterable<Seen> requests(String part) =>
      api.seen.where((request) => request.path.contains(part));
}

const newAddress = {ApiRisk.newAddress};

/// A test with an opened API.
void apiScene(
  String what,
  void Function(ApiScene s) body, {
  Map<String, String> accounts = const {},
  int speaks = 4,
  String profile = 'example',
  bool hasPasskeys = true,
  Set<ApiRisk> risks = newAddress,
}) {
  test(what, () async {
    final bridge = await bridgeFor();
    fakeAsync((async) {
      final begin = DateTime(2026, 3);
      DateTime now() => begin.add(async.elapsed);
      final api = InventedApi(speaks: speaks, accounts: accounts, now: now);
      final tokens = InventedTokens();
      ApiOpening? opening;
      unawaited(
        openApi(
          bridge: bridge,
          address: testAddress,
          profile: testBook()[profile]!,
          line: api,
          tokens: tokens,
          holds: () => api.isConfirmed,
          looksLikeOwnKey: isInventedKey,
          hasPasskeys: hasPasskeys,
          consent: agreedTo(bridge, risks),
          now: now,
        ).then((value) => opening = value),
      );
      async.elapse(const Duration(seconds: 2));
      if (opening case ApiNotOpened(:final reason)) fail('not opened: $reason');
      final connector = (opening! as ApiOpened).connector;
      body(ApiScene(async, api, tokens, connector));
      unawaited(connector.close());
      async.elapse(const Duration(minutes: 1));
      expect(async.pendingTimers, isEmpty, reason: 'something goes on');
    });
  });
}
