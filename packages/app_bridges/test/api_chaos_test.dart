// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'api_scene.dart';
import 'support.dart';

const _flows = [
  'qr',
  'phone',
  'code',
  'cookies',
  'select',
  'approve',
  'passkey',
  'late',
];

/// Somebody who signs in: answers right, wrong, twice, too late, or gives up.
final class _Person {
  _Person(this.api, this.random, this.signIn) {
    signIn.steps.listen(_onStep);
  }

  final InventedApi api;
  final Random random;
  final SignIn signIn;
  final steps = <SignInStep>[];
  int _entries = 0;

  /// What was entered only once, all in all.
  final once = <String>{};

  bool get isDone =>
      steps.lastOrNull is SignInDone || steps.lastOrNull is SignInFailed;

  void _onStep(SignInStep step) {
    steps.add(step);
    if (random.nextInt(60) == 0) _later(() => signIn.cancel().ignore());
    final values = switch (step) {
      AskStep(:final fields) => {
        for (final field in fields) field.id: _entry(field),
      },
      WebStep() => {
        'sessionid': random.nextInt(4) == 0 ? 'invented-old' : 'invented-right',
        'csrftoken': 'invented-token',
      },
      PasskeyStep() => {PasskeyStep.answerId: '{"id":"invented"}'},
      _ => null,
    };
    if (values == null) return;
    void send() => signIn
        .answer(
          step.id,
          SignInAnswer({
            for (final MapEntry(:key, :value) in values.entries)
              key: Secret(value),
          }),
        )
        .ignore();
    _later(send);
    if (random.nextInt(5) == 0) _later(send);
  }

  void _later(void Function() what) =>
      Timer(Duration(milliseconds: 300 + random.nextInt(15000)), what);

  String _entry(SignInField field) {
    final label = field.label.value;
    final isWrong = random.nextInt(4) == 0;
    final entry = switch (label) {
      'Phone number' => isWrong ? '+1555${1000 + _entries}' : '+15550100',
      'Code' => isWrong ? '9${1000 + _entries}' : '12345',
      'Password' => isWrong ? 'wrong horse $_entries' : 'right horse',
      'Verification method' => random.nextBool() ? 'sms' : 'app',
      'Nickname' => 'anna$_entries',
      _ => 'other-$_entries',
    };
    const again = {'+15550100', '12345', 'right horse', 'sms', 'app'};
    if (!again.contains(entry)) once.add(entry);
    _entries++;
    api.meantFor[entry] = label;
    return entry;
  }
}

/// One order of events. Returns how the sign-ins ended.
List<String> play(int seed, ProfileBook book, ConfirmedBridge bridge) {
  final random = Random(seed);
  final ends = <String>[];
  var calledWrong = 0;
  fakeAsync((async) {
    double share(double most) =>
        random.nextBool() ? 0 : random.nextDouble() * most;
    final begin = DateTime(2026, 3);
    DateTime now() => begin.add(async.elapsed);
    final api = InventedApi(
      seed: seed,
      speaks: random.nextBool() ? 3 : 4,
      now: now,
      accounts: {
        if (random.nextBool()) '15550100': 'CONNECTED',
        if (random.nextBool()) '15550101': 'BAD_CREDENTIALS',
      },
    );
    final tokens = InventedTokens(
      validFor: Duration(minutes: 1 + random.nextInt(60)),
    );
    late final ApiOpening opening;
    unawaited(
      openApi(
        bridge: bridge,
        address: testAddress,
        profile: book['example']!,
        line: api,
        tokens: tokens,
        holds: () => api.isConfirmed,
        looksLikeOwnKey: isInventedKey,
        hasPasskeys: true,
        consent: agreedTo(bridge, newAddress),
        now: now,
      ).then((value) => opening = value),
    );
    async.elapse(const Duration(seconds: 2));
    final way = (opening as ApiOpened).connector;
    api.weather = ApiWeather(
      lost: share(0.2),
      unanswered: share(0.2),
      late: share(0.3),
      twice: share(0.4),
      hostile: share(0.15),
    );
    int? sentAtStop;
    int given() => tokens.identities + tokens.accesses;
    var givenAtStop = 0;
    if (random.nextInt(10) == 0) {
      Timer(Duration(seconds: random.nextInt(120)), () {
        api.isConfirmed = false;
        sentAtStop = api.sent.length;
        givenAtStop = given();
      });
    }
    if (random.nextInt(3) == 0) way.status.listen((_) {});

    for (var round = 1 + random.nextInt(3); round > 0; round--) {
      api.takenOf.clear();
      api
        ..nextAccount = '1555010${random.nextInt(3)}'
        ..connectTime = Duration(seconds: random.nextInt(3) * 20)
        ..thinkingTime = Duration(seconds: random.nextInt(4) == 0 ? 75 : 0)
        ..liesAboutDone = random.nextInt(8) == 0;
      if (random.nextInt(6) == 0) {
        way.signOut(LoginId(api.nextAccount!)).ignore();
      }
      if (random.nextInt(8) == 0) {
        Timer(Duration(seconds: random.nextInt(60)), api.restart);
      }
      final flow = _flows[random.nextInt(_flows.length)];
      final began = now();
      late final SignIn signIn;
      unawaited(
        way
            .signIn(SignInMethod(id: flow, kind: SignInKind.other))
            .then((value) => signIn = value),
      );
      async.flushMicrotasks();
      final person = _Person(api, random, signIn);
      var isChecked = false;
      signIn.steps.listen((step) {
        if (step case AskStep(problem: SignInProblem())) calledWrong++;
        if (step is! SignInDone) return;
        isChecked = true;
        final id = step.login.id.value;
        final connected = api.connectedAt[id];
        expect(
          connected != null && !connected.isBefore(began),
          isTrue,
          reason: 'seed $seed, $flow: $id is not new',
        );
      });
      if (random.nextInt(12) == 0) {
        // The app ends in the middle.
        async.elapse(Duration(seconds: random.nextInt(90)));
        unawaited(way.close());
        async.flushMicrotasks();
        expect(person.isDone, isTrue, reason: 'seed $seed');
        final steps = api.sent.where((path) => path.contains('/step/')).length;
        async.elapse(const Duration(minutes: 3));
        expect(
          api.sent.where((path) => path.contains('/step/')),
          hasLength(steps),
          reason: 'seed $seed: an entry after the end',
        );
        ends.add('closed');
        break;
      }
      for (var i = 0; i < 40 && !person.isDone; i++) {
        async.elapse(const Duration(minutes: 1));
      }
      expect(person.isDone, isTrue, reason: 'seed $seed, $flow has no end');
      expect(isChecked, person.steps.last is SignInDone);
      for (final entry in person.once) {
        expect(
          api.takenOf[entry] ?? 0,
          lessThan(2),
          reason: 'seed $seed, $flow: $entry was taken twice',
        );
      }
      ends.add(switch (person.steps.last) {
        SignInFailed(:final reason) => reason.name,
        _ => 'done',
      });
      if (random.nextBool()) {
        async.elapse(Duration(seconds: random.nextInt(300)));
      }
    }
    expect(api.misplaced, isEmpty, reason: 'seed $seed');
    // Nothing is called wrong that the bridge still works on.
    expect(calledWrong, lessThanOrEqualTo(api.wrong), reason: 'seed $seed');
    // One question takes one entry, however often it arrives.
    expect(api.taken, lessThanOrEqualTo(api.asked), reason: 'seed $seed');
    // Nothing that was entered stands in an address.
    for (final Seen(:address) in api.seen) {
      for (final entry in api.meantFor.keys.where((e) => e.length > 3)) {
        expect(
          Uri.decodeFull('$address'),
          isNot(contains(entry)),
          reason: 'seed $seed',
        );
      }
      expect('$address', isNot(contains('invented-identity')));
    }
    unawaited(way.close());
    async.elapse(const Duration(minutes: 3));
    if (sentAtStop case final sent?) {
      expect(api.sent, hasLength(sent), reason: 'seed $seed: after a stop');
      expect(given(), givenAtStop, reason: 'seed $seed: after a stop');
    }
  });
  return ends;
}

void main() {
  final book = testBook();
  late final ConfirmedBridge bridge;
  setUpAll(() async => bridge = await bridgeFor());

  // A tenth of it for each test, so that a failure names its part.
  const parts = int.fromEnvironment('parts', defaultValue: 10);
  for (var part = 0; part < parts; part++) {
    test('500 orders of events, part ${part + 1}', () {
      final ends = <String, int>{};
      for (var seed = part * 500; seed < (part + 1) * 500; seed++) {
        for (final end in play(seed, book, bridge)) {
          ends[end] = (ends[end] ?? 0) + 1;
        }
      }
      printOnFailure('$ends');
      // Otherwise the test would prove nothing.
      expect(ends['done'], greaterThan(150), reason: '$ends');
      expect(ends.length, greaterThan(6), reason: '$ends');
    });
  }
}
