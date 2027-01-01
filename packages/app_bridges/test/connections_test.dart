// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'support.dart';

const _right = {'session': 'invented-right', 'visible': 'cs-rf'};
const _wrong = {'session': 'invented-wrong', 'visible': 'cs-rf'};
const _account = '15550100';

final class _Chats implements BotChats {
  /// The bots that answer, one for each opening.
  final bots = <InventedBot>[];
  final openings = <BotChatOpening>[];
  var opened = 0;
  final checked = <BotDevice>[];

  @override
  Future<BotChatOpening> open(
    String bot, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  }) async {
    opened++;
    expect(mayBeReadable, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (openings.isNotEmpty) return openings.removeAt(0);
    return BotChatOpened(bots.removeAt(0), isNew: false);
  }

  @override
  Future<List<BotDevice>> botDevices(String bot) async => const [];

  @override
  Future<bool> checkByHand(String bot, BotDevice device) async {
    checked.add(device);
    return device.id != 'GONE';
  }
}

/// One session with one confirmed bridge.
final class _World {
  _World(this.async, {Map<String, String> accounts = const {}}) {
    bot = InventedBot(accounts: accounts);
    chats.bots.add(bot);
    unawaited(() async {
      final (made, confirmed) = await confirmedForTest(
        bot: InventedBot.bot,
        book: book,
      );
      registry = made;
      bridge = confirmed;
    }());
    async.flushMicrotasks();
    connection.changes.listen(seen.add);
  }

  static final book = testBook();

  final FakeAsync async;
  final chats = _Chats();
  final seen = <ConnectionNow>[];
  final proven = <BridgeLogin>[];
  final signedOut = <BridgeLogin>[];
  final listed = <Set<LoginId>>[];
  late InventedBot bot;
  late final BridgeRegistry registry;
  late final ConfirmedBridge bridge;
  late final connections = OpenConnections(
    registry: () => registry,
    profiles: () async => book,
    chats: chats,
    looksLikeOwnKey: (entry) => entry.startsWith('EsTx'),
    onProven: (_, login) => proven.add(login),
    onSignedOut: (_, login) => signedOut.add(login),
    onListed: (_, logins) => listed.add(logins),
    now: () => bot.time,
  );
  BridgeConnection get connection => connections[bridge.id]!;
  ConnectionNow get now => connection.now;

  void wait(int seconds) => async.elapse(Duration(seconds: seconds));

  void open() {
    unawaited(connection.open());
    wait(10);
    expect(now.phase, ConnectionPhase.open);
  }

  void begin({bool again = false, bool takeOver = false, int within = 10}) {
    unawaited(
      connection.signIn(
        renew: again ? now.logins!.first : null,
        takeOver: takeOver,
      ),
    );
    wait(within);
  }

  void give(Map<String, String> values) {
    unawaited(
      connection.answer(
        now.step!.id,
        SignInAnswer({
          for (final MapEntry(:key, :value) in values.entries)
            key: Secret(value),
        }),
      ),
    );
    wait(10);
  }

  /// Nothing that was entered is left, once all is over.
  void expectClean() {
    unawaited(connections.close());
    wait(1);
    for (final message in bot.messages.values) {
      if (message.isDeleted) continue;
      for (final value in {..._right.values, ..._wrong.values}) {
        expect(message.body, isNot(contains(value)));
      }
    }
  }
}

void _test(
  String name,
  void Function(_World world) body, {
  Map<String, String> accounts = const {},
}) => test(name, () {
  fakeAsync((async) => body(_World(async, accounts: accounts)));
});

void main() {
  const out = {_account: 'BAD_CREDENTIALS'};
  FailReason? reason(_World world) => switch (world.now.step) {
    SignInFailed(:final reason) => reason,
    _ => null,
  };

  _test('nobody is written to before it is opened', (world) {
    expect(world.now.phase, ConnectionPhase.closed);
    expect(world.now.logins, isNull);
    expect(
      world.connection
          .pageOf(const SignInMethod(id: 'page', kind: SignInKind.web))!
          .start
          .host,
      'www.service.test',
    );
    world.wait(60);
    expect(world.chats.opened, 0);
    expect(world.connections[const BridgeId('other')], isNull);
  });

  _test('is one for each bridge, and opened once', (world) {
    unawaited(world.connection.open());
    unawaited(world.connection.open());
    world.wait(10);
    expect(world.connections[world.bridge.id], same(world.connection));
    expect(world.chats.opened, 1);
    // Another look asks the bridge again.
    world.bot.accounts[_account] = 'CONNECTED';
    unawaited(world.connection.open());
    world.wait(5);
    expect(world.chats.opened, 1);
    expect(world.now.logins!.single.state, LoginState.connected);
  });

  _test('one that is back without us is told too', accounts: out, (world) {
    world.open();
    expect(world.proven, isEmpty);
    // Another program of the user has signed it in.
    world.bot.accounts[_account] = 'CONNECTED';
    unawaited(world.connection.open());
    world.wait(5);
    expect(world.proven.single.id.value, _account);
  });

  _test('signs in, and only the list proves it', (world) {
    world
      ..open()
      ..begin();
    expect(world.now.step, isA<WebStep>());
    world.give(_right);
    final step = world.now.step! as SignInDone;
    expect(step.login.id.value, _account);
    expect(world.now.logins!.single.state, LoginState.connected);
    expect(world.proven.last.id.value, _account);
    expect(world.now.isOther, isFalse);
    world.connection.leave();
    expect(world.now.step, isNull);
    world.expectClean();
  });

  _test('an account that was signed out signs in again', accounts: out, (
    world,
  ) {
    world.open();
    expect(world.now.logins!.single.state, LoginState.signInAgain);
    world.begin(again: true);
    expect(world.bot.sent, contains('relogin $_account page'));
    expect(world.now.renew!.id.value, _account);
    world.give(_right);
    expect(world.now.step, isA<SignInDone>());
    expect(world.now.logins!.single.state, LoginState.connected);
    world.expectClean();
  });

  _test('another account than the one that was meant is told', accounts: out, (
    world,
  ) {
    world
      ..open()
      ..bot.nextAccount = '15550199'
      ..begin(again: true)
      ..give(_right);
    expect(world.now.step, isA<SignInDone>());
    expect(world.now.isOther, isTrue);
    // The bridge says itself what is left of the first one.
    world.bot.accounts.remove(_account);
    unawaited(world.connection.open());
    world.wait(5);
    expect(world.now.logins!.single.id.value, '15550199');
  });

  _test('a claim without an account is no success', (world) {
    world
      ..open()
      // After the page it says nothing more by itself.
      ..bot.afterPage = 'silent'
      ..begin()
      ..give(_right);
    expect(world.now.isSigningIn, isTrue);
    world.bot.forge('Successfully logged in as +$_account');
    for (var i = 0; i < 120; i++) {
      world.wait(10);
      expect(world.now.step, isNot(isA<SignInDone>()));
    }
    expect(world.proven, isEmpty);
    expect(world.now.isSigningIn, isFalse);
  });

  _test('a refused value ends it and leaves nothing', (world) {
    world
      ..open()
      ..begin()
      ..give(_wrong);
    expect(reason(world), FailReason.bridgeError);
    world.expectClean();
  });

  _test('whoever comes back finds the same step', (world) {
    world
      ..open()
      ..begin();
    final step = world.now.step;
    final back = world.connections[world.bridge.id]!;
    expect(back.now.step, same(step));
    // Neither a second look nor a second beginning disturbs it.
    unawaited(back.open());
    unawaited(back.signIn());
    world.wait(20);
    expect(back.now.step, same(step));
    expect(world.bot.sent.where((line) => line.startsWith('login p')), [
      'login page',
    ]);
  });

  _test('missing values are refused here, and it goes on', (world) {
    world
      ..open()
      ..begin();
    Object? problem;
    unawaited(
      world.connection
          .answer(
            world.now.step!.id,
            const SignInAnswer({'session': Secret('invented-right')}),
          )
          .then<void>((_) {}, onError: (Object error) => problem = error),
    );
    world.wait(5);
    expect((problem! as EntryException).problem, EntryProblem.missing);
    expect(world.now.step, isA<WebStep>());
    expect(world.bot.entries, 0);
    world.give(_right);
    expect(world.now.step, isA<SignInDone>());
  });

  _test('an answer to a step that is over goes nowhere', (world) {
    world
      ..open()
      ..begin();
    final old = world.now.step!.id;
    world.give(_right);
    Object? problem;
    unawaited(
      world.connection
          .answer(old, const SignInAnswer({'session': Secret('late')}))
          .then<void>((_) {}, onError: (Object error) => problem = error),
    );
    world.wait(5);
    expect((problem! as EntryException).problem, EntryProblem.questionClosed);
    expect(world.bot.entries, 1);
  });

  _test('cancel ends it here at once and at the bridge', (world) {
    world
      ..open()
      ..begin();
    CancelResult? result;
    unawaited(world.connection.cancel().then((r) => result = r));
    world.async.flushMicrotasks();
    expect(reason(world), FailReason.cancelled);
    world.wait(10);
    expect(result, CancelResult.cancelled);
    expect(world.bot.isSignInOpen, isFalse);
    // And another one can begin.
    world.begin();
    expect(world.now.step, isA<WebStep>());
  });

  _test('cancelled before it has begun, nothing begins', (world) {
    world.open();
    // At every moment until it has begun.
    for (var moment = 0; moment < 20; moment++) {
      unawaited(world.connection.signIn());
      unawaited(() async {
        for (var i = 0; i < moment; i++) {
          await Future<void>.value();
        }
        await world.connection.cancel();
      }());
      world.wait(30);
      expect(reason(world), FailReason.cancelled, reason: '$moment');
      expect(world.bot.isSignInOpen, isFalse, reason: '$moment');
    }
  });

  _test('a sign-in from elsewhere is ended only with a yes', (world) {
    world.open();
    world.bot.forgeCommand('login page');
    world
      ..wait(5)
      ..begin();
    expect(reason(world), FailReason.busy);
    expect(world.bot.isSignInOpen, isTrue);
    world.begin(takeOver: true, within: 20);
    expect(world.now.step, isA<WebStep>());
  });

  _test('another device that looks at the same chat disturbs nothing', (world) {
    world
      ..open()
      ..begin();
    void look() {
      for (final line in ['help', 'version', 'list-logins', 'login ?']) {
        world.bot.forgeCommand(line);
        world.wait(1);
      }
    }

    look();
    expect(world.now.step, isA<WebStep>());
    world.give(_right);
    expect(world.now.step, isA<SignInDone>());
    // Also while the command is on its way.
    world.connection.leave();
    world.wait(20);
    unawaited(world.connection.signIn());
    world.async.elapse(const Duration(milliseconds: 150));
    world.bot.forgeCommand('list-logins');
    world.wait(10);
    expect(world.now.step, isA<WebStep>());
  });

  _test('a look that is asked for is never older than the wish', (world) {
    world.open();
    unawaited(world.connection.open());
    world.async.elapse(const Duration(milliseconds: 101));
    world.bot.accounts[_account] = 'BAD_CREDENTIALS';
    LoginState? state;
    unawaited(
      world.connection.open().then(
        (_) => state = world.now.logins!.firstOrNull?.state,
      ),
    );
    world.wait(5);
    expect(state, LoginState.signInAgain);
  });

  _test('one that was open before can be found and ended', (world) {
    // Of another device, or of this app before it was killed.
    world.bot.forgeCommand('login page');
    world
      ..wait(5)
      ..open()
      ..begin();
    expect(reason(world), FailReason.busy);
    world.begin(takeOver: true, within: 20);
    expect(world.now.step, isA<WebStep>());
  });

  _test('a second factor is asked for after the page', (world) {
    world
      ..open()
      ..bot.afterPage = 'select'
      ..begin()
      ..give(_right);
    final choice = world.now.step! as AskStep;
    expect(choice.fields.single.options, hasLength(2));
    world
      ..give({'entry': 'sms'})
      ..give({'entry': 'nickname'})
      ..give({'entry': '98765'});
    final again = world.now.step! as AskStep;
    expect(again.problem!.reason, FailReason.wrongInput);
    world
      ..give({'entry': '12345'})
      ..give({'entry': 'right horse'});
    expect(world.now.step, isA<SignInDone>());
    world.expectClean();
  });

  _test('a code to scan is renewed in its step, and goes with it', (world) {
    world
      ..open()
      ..bot.insteadOfPage = 'qr'
      ..begin();
    final first = world.now.step! as ShowStep;
    expect(first.kind, ShowKind.qr);
    world.wait(20);
    final second = world.now.step! as ShowStep;
    expect(second.id, first.id);
    expect(second.revision, first.revision + 1);
    expect(second.data.use((a) => first.data.use((b) => a == b)), isFalse);
    // The lock ends the session of the connections.
    final connection = world.connection;
    unawaited(world.connections.close(patience: const Duration(seconds: 1)));
    world.wait(20);
    expect(connection.now.step, isA<SignInFailed>());
    expect(world.bot.isSignInOpen, isFalse);
    expect(
      world.bot.messages.values.where(
        (one) => !one.isDeleted && one.body.contains('#invented'),
      ),
      isEmpty,
    );
  });

  _test('a passkey has no page yet, so it is ended everywhere', (world) {
    world
      ..open()
      ..bot.insteadOfPage = 'passkey'
      ..begin();
    expect(reason(world), FailReason.notSupported);
    world.wait(20);
    expect(world.bot.isSignInOpen, isFalse);
  });

  _test('a bridge that does not offer the page says so', (world) {
    world
      ..bot.hasPage = false
      ..open()
      ..begin();
    expect(reason(world), FailReason.notSupported);
    expect(world.bot.isSignInOpen, isFalse);
  });

  _test('a bot that falls silent does not hold it forever', (world) {
    world
      ..open()
      ..begin()
      ..bot.isSilent = true
      ..give(_right);
    world.wait(10 * 60);
    expect(world.now.isSigningIn, isFalse);
    expect(world.now.step, isA<SignInFailed>());
    // Nor does it look as if it still answered.
    unawaited(world.connection.open());
    world.wait(4 * 60);
    expect(world.now.phase, ConnectionPhase.failed);
    expect(world.now.problem, ContactProblem.silent);
  });

  _test('nobody signs in in time', (world) {
    world
      ..open()
      ..begin()
      ..wait(16 * 60);
    expect(reason(world), FailReason.expired);
    expect(world.bot.isSignInOpen, isFalse);
  });

  _test('a bridge that stops ends all of it at once', (world) {
    world
      ..open()
      ..begin();
    final before = world.bot.sent.length;
    final connection = world.connection;
    unawaited(world.registry.remove(world.bridge.id));
    world.async.flushMicrotasks();
    world.connections.review();
    expect(
      (connection.now.step! as SignInFailed).reason,
      FailReason.notConfirmed,
    );
    expect(connection.now.problem, ContactProblem.notConfirmed);
    expect(world.connections[world.bridge.id], isNull);
    world.wait(60);
    expect(world.bot.sent, hasLength(before));
  });

  _test('a bridge that is taken back is not asked, and nobody waits', (world) {
    final connection = world.connection;
    unawaited(world.registry.remove(world.bridge.id));
    world.async.flushMicrotasks();
    unawaited(connection.open());
    world.wait(60);
    expect(connection.now.problem, ContactProblem.notConfirmed);
    expect(world.chats.opened, 0);
  });

  _test('taken back while the bot answers, it never counts as open', (world) {
    final connection = world.connection;
    unawaited(connection.open());
    // The last question is on its way.
    while (!world.bot.sent.contains('login ?')) {
      world.async.elapse(const Duration(milliseconds: 10));
    }
    unawaited(world.registry.remove(world.bridge.id));
    world.wait(60);
    expect(connection.now.phase, ConnectionPhase.failed);
    expect(connection.now.problem, ContactProblem.notConfirmed);
    expect(connection.now.logins, isNull);
  });

  _test('the end of the session ends it at the bridge too', (world) {
    world
      ..open()
      ..begin();
    var isOver = false;
    unawaited(
      world.connections
          .close(patience: const Duration(seconds: 2))
          .then((_) => isOver = true),
    );
    world.wait(3);
    expect(isOver, isTrue);
    expect(world.bot.isSignInOpen, isFalse);
  });

  _test('the end of the session waits no longer than it may', (world) {
    world
      ..open()
      ..begin()
      ..bot.isSilent = true;
    var isOver = false;
    unawaited(
      world.connections
          .close(patience: const Duration(seconds: 2))
          .then((_) => isOver = true),
    );
    world.wait(3);
    expect(isOver, isTrue);
  });

  _test('a chat that has ended is opened again when it is needed', (world) {
    world.open();
    unawaited(world.bot.leave());
    world.wait(1);
    expect(world.now.phase, ConnectionPhase.closed);
    world.bot = InventedBot();
    world.chats.bots.add(world.bot);
    world.begin();
    expect(world.chats.opened, 2);
    expect(world.now.step, isA<WebStep>());
  });

  _test('a chat that ends in the middle ends the sign-in', (world) {
    world
      ..open()
      ..begin();
    unawaited(world.bot.leave());
    world.wait(1);
    expect(reason(world), FailReason.unreachable);
  });

  _test('a device that nobody has checked is compared first', (world) {
    const device = BotDevice(
      id: 'BOT',
      fingerprint: 'key',
      isSigned: false,
      mayRead: false,
    );
    world.chats.openings.add(
      const BotChatNotOpened(ContactProblem.botNotChecked, devices: [device]),
    );
    unawaited(world.connection.open());
    world.wait(5);
    expect(world.now.problem, ContactProblem.botNotChecked);
    expect(world.now.devices, [device]);
    expect(world.bot.sent, isEmpty);
    bool? isThere;
    unawaited(world.connection.checkByHand(device).then((r) => isThere = r));
    world.wait(10);
    expect(isThere, isTrue);
    expect(world.now.phase, ConnectionPhase.open);
  });

  _test('what could not be deleted is said', (world) {
    world
      ..bot.canDelete = false
      ..open()
      ..begin()
      ..give(_right);
    world.wait(5);
    expect(world.now.leftovers.isEmpty, isFalse);
  });

  group('signing out', () {
    const two = {_account: 'CONNECTED', '15550199': 'CONNECTED'};

    /// What came of it. Null while it runs.
    List<Object?> Function() begin(_World world, [int which = 0]) {
      final ends = <Object?>[];
      unawaited(
        world.connection
            .signOut(world.now.logins![which])
            .then<void>(
              (_) => ends.add(null),
              onError: (Object fault) =>
                  ends.add((fault as BridgeFailure).reason),
            ),
      );
      return () => ends;
    }

    _test('is over when the list says so', accounts: two, (world) {
      world.open();
      final ends = begin(world);
      world.wait(20);
      expect(ends(), [null]);
      expect(world.now.logins!.single.id.value, '15550199');
      expect(world.signedOut.single.id.value, _account);
      expect(world.listed.first, hasLength(2));
      expect(world.listed.last.single.value, '15550199');
      expect(world.bot.accounts.keys, ['15550199']);
    });

    _test('without an answer it fails, once', accounts: two, (world) {
      world
        ..open()
        ..bot.isSilent = true;
      final ends = begin(world);
      world.wait(10 * 60);
      expect(ends(), [FailReason.noAnswer]);
      expect(world.signedOut, isEmpty);
      expect(
        world.bot.sent.where((one) => one.startsWith('logout')).length,
        lessThan(2),
      );
    });

    _test('two wishes for the same account are one', accounts: two, (world) {
      world.open();
      final ends = [begin(world), begin(world)];
      world.wait(30);
      expect(
        [for (final one in ends) one()],
        [
          [null],
          [null],
        ],
      );
      expect(
        world.bot.sent.where((one) => one.startsWith('logout')),
        hasLength(1),
      );
      expect(world.signedOut, hasLength(1));
    });

    /// The answers to the sign-out and to the question after it are lost. The
    /// next list comes.
    void loseTwo(_World world) {
      int lists() => world.bot.sent.where((one) => one == 'list-logins').length;
      final before = lists();
      world.bot.isSilent = true;
      world.wait(1);
      world.bot.accounts.remove(_account);
      for (var i = 0; i < 300 && lists() == before; i++) {
        world.wait(1);
      }
      expect(lists(), before + 1);
      world.wait(1);
      world.bot.isSilent = false;
      world.wait(200);
    }

    _test('a list that comes late says it as well', accounts: two, (world) {
      world.open();
      final ends = begin(world);
      loseTwo(world);
      expect(ends(), [null]);
      expect(world.signedOut.single.id.value, _account);
      expect(world.now.logins!.single.id.value, '15550199');
    });

    _test('a list that is not understood in full does not', accounts: two, (
      world,
    ) {
      world.open();
      final ends = begin(world);
      world.bot.accounts['what is this'] = 'CONNECTED';
      loseTwo(world);
      expect(ends(), [FailReason.noAnswer]);
      expect(world.signedOut, isEmpty);
      expect(world.listed.last, hasLength(2), reason: 'the one before');
    });

    _test('not while somebody signs in', accounts: two, (world) {
      world
        ..open()
        ..begin();
      final ends = begin(world);
      world.wait(20);
      expect(ends(), [FailReason.busy]);
      expect(world.bot.accounts, hasLength(2));
    });

    _test('one that is gone already is not named to the bot', accounts: two, (
      world,
    ) {
      world.open();
      final gone = world.now.logins!.first;
      world.bot.accounts.remove(_account);
      unawaited(world.connection.open());
      world.wait(5);
      unawaited(world.connection.signOut(gone));
      world.wait(20);
      expect(world.bot.sent.where((one) => one.startsWith('logout')), isEmpty);
    });
  });

  _test('goes the way that was chosen, and tells which', (world) {
    expect(world.connection.ways, isEmpty, reason: 'nobody has said it yet');
    world.open();
    final ways = world.connection.ways;
    expect(ways.map((way) => way.id), ['page', 'code', 'qr', 'new']);
    unawaited(world.connection.signIn(way: ways[1]));
    world.wait(10);
    expect(world.bot.sent.last, 'login code');
    expect(world.connection.way!.id, 'code');
    expect(world.now.step, isA<AskStep>());
    unawaited(world.connection.cancel());
    world.wait(10);
    world.connection.leave();
    expect(world.connection.way, isNull);
    expect(world.connection.pageOf(ways[0]), isNotNull);
    expect(world.connection.pageOf(ways[1]), isNull);
  });

  _test('without the profiles there is no contact', (world) {
    final connections = OpenConnections(
      registry: () => world.registry,
      profiles: () async => throw const BridgesUnavailable(),
      chats: world.chats,
      looksLikeOwnKey: (_) => false,
    );
    final connection = connections[world.bridge.id]!;
    unawaited(connection.open());
    world.wait(5);
    expect(connection.now.problem, ContactProblem.notUnderstood);
    expect(world.chats.opened, 0);
  });
}
