// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'api_scene.dart';
import 'invented_bot.dart';
import 'scene.dart' show exampleBook, inventedBridges;

const _login = LoginId('15550100');
const _in = {'15550100': 'CONNECTED'};
const _link = 'https://example.com/join/invented';

/// The chat with a bot as a way to a bridge.
final class _Chat {
  _Chat(ConfirmedBridge bridge, {Dialect? dialect, Map<String, String>? of})
    : bot = InventedBot(accounts: of ?? _in, dialect: dialect) {
    final talk = talkWith(bot, exampleBook);
    connector = ChatConnector(
      bridge,
      Contact(
        talk: talk,
        room: bot,
        accounts: AccountList([
          for (final MapEntry(key: id, value: state) in bot.accounts.entries)
            BridgeLogin(
              id: LoginId(id),
              name: BridgeText('+$id'),
              state: exampleBook['example']!.stateOf(state),
            ),
        ], isComplete: true),
        methods: exampleBook['example']!.methodsFor(const {'page': null}),
      ),
    );
  }

  final InventedBot bot;
  late final ChatConnector connector;
}

Matcher _fails(FailReason reason) => throwsA(
  isA<BridgeFailure>().having((failure) => failure.reason, 'reason', reason),
);

void main() {
  void waysScene(
    String what,
    void Function(ApiScene s, _Chat chat, ChangingConnector way) body, {
    Map<String, String> accounts = _in,
  }) => apiScene(what, (s) {
    final chat = _Chat(s.connector.bridge, of: accounts);
    final way = ChangingConnector(s.connector, also: chat.connector);
    body(s, chat, way);
    unawaited(way.close());
    s.pass(const Duration(minutes: 1));
    // One more, so that a hanging way is seen at the end of the test.
    expect(chat.bot.isSignInOpen, isFalse);
  }, accounts: accounts);

  group('each ability has its own way:', () {
    waysScene('the API first, the chat for what it lacks', (s, chat, way) {
      expect(s.connector.links, isNull);
      expect(way.links!.accepts(_link), isTrue);
      expect(way.links!.accepts('https://example.org/join/x'), isFalse);
      s.wait(way.links!.join(_login, _link));
      expect(chat.bot.joined, [_link]);

      chat.bot.sent.clear();
      expect(s.wait(way.people!.search(_login, 'erika')).single.id, '15550111');
      expect(s.wait(way.people!.contacts(_login)), hasLength(2));
      expect(
        s.wait(way.people!.startChat(_login, '15550111')),
        '!chat:matrix.test',
      );
      expect(chat.bot.sent, isEmpty, reason: 'the API can do these');
      expect(way.groups!.needs.maxName, 30);
      expect(
        s
            .wait(
              way.groups!.create(_login, const [
                '@example_1:matrix.test',
                '@example_2:matrix.test',
              ], name: 'Tea'),
            )
            .chat,
        isNotEmpty,
      );
      expect(way.communities, isNull, reason: 'neither has them');
    });

    waysScene('what can be done is what both can do', (s, chat, way) {
      final all = s.wait(way.abilities());
      expect(all.actions, {
        ...s.wait(s.connector.abilities()).actions,
        BridgeAbility.joinByLink,
      });
      expect(way.actions, all.actions);
      expect(all.accountNeeded, contains(BridgeAbility.joinByLink));
      // Signing in stays with the first way.
      expect(all.signInMethods.map((one) => one.id), contains('approve'));
    });

    waysScene('what has failed is not tried in the other way', (s, chat, way) {
      s.api.instead = (request) => request.path.contains('/create_dm/')
          ? throw const ApiLineBroken()
          : null;
      expect(
        () => s.wait(way.people!.startChat(_login, '15550111')),
        _fails(FailReason.noAnswer),
      );
      s.pass(const Duration(minutes: 5));
      expect(chat.bot.sent, isEmpty);
      s.api
        ..instead = null
        ..isDown = true;
      expect(
        () => s.wait(way.people!.search(_login, 'erika')),
        _fails(FailReason.unreachable),
      );
      expect(chat.bot.sent, isEmpty);
    });

    waysScene('the same for the chat', (s, chat, way) {
      chat.bot.isSilent = true;
      expect(
        () =>
            s.wait(way.links!.join(_login, _link), const Duration(minutes: 2)),
        _fails(FailReason.noAnswer),
      );
      expect(chat.bot.joined, [_link]);
      expect(s.api.sent.where((path) => path.contains('join')), isEmpty);
    });

    waysScene('a running action keeps its way open', (s, chat, way) {
      final next = s.sibling();
      Object? result;
      unawaited(
        way.links!
            .join(_login, _link)
            .then((_) => result = 'joined', onError: (Object e) => result = e),
      );
      way.change(next.connector);
      expect(way.links, isNull);
      s.pass();
      expect(result, 'joined');
      expect(chat.bot.joined, [_link]);
      expect(
        () => s.wait(chat.connector.links!.join(_login, _link)),
        _fails(FailReason.unreachable),
        reason: 'closed after that',
      );
    });

    waysScene('a part that a screen has kept follows the change', (
      s,
      chat,
      way,
    ) {
      final people = way.people!;
      way.change(chat.connector);
      expect(s.wait(people.search(_login, 'erika')).single.id, '15550111');
      expect(chat.bot.sent.last, contains('erika'));
      expect(
        () => s.wait(people.contacts(_login)),
        _fails(FailReason.notSupported),
      );
      expect(s.api.isClosed, isTrue);
    });

    test('only with ways to the same bridge', () async {
      final bridge = await bridgeFor();
      final other = await bridgeFor(isSecond: true);
      fakeAsync((async) {
        final one = _Chat(bridge);
        final two = _Chat(other);
        expect(
          () => ChangingConnector(one.connector, also: two.connector),
          throwsArgumentError,
        );
        final way = ChangingConnector(one.connector);
        expect(
          () => way.change(one.connector, also: two.connector),
          throwsArgumentError,
        );
        unawaited(way.close());
        unawaited(two.connector.close());
        async.elapse(const Duration(minutes: 1));
      });
    });

    test('random changes never do anything twice', () async {
      final bridge = await bridgeFor();
      for (var seed = 0; seed < 60; seed++) {
        fakeAsync((async) {
          final random = Random(seed);
          final chats = <_Chat>[];
          final ways = <ChangingConnector>[];
          _Chat chat() {
            final made = _Chat(bridge);
            made.bot
              ..sendTime = Duration(milliseconds: random.nextInt(3000))
              ..weather = Weather(lost: seed.isEven ? 0.2 : 0);
            chats.add(made);
            return made;
          }

          final way = ChangingConnector(chat().connector);
          ways.add(way);
          final results = <String, Object>{};
          for (var i = 0; i < 12; i++) {
            final link = '$_link-$i';
            unawaited(
              way.links!
                  .join(_login, link)
                  .then<void>(
                    (_) => results[link] = true,
                    onError: (Object error) => results[link] = error,
                  ),
            );
            async.elapse(Duration(milliseconds: random.nextInt(2500)));
            if (random.nextBool()) {
              way.change(
                chat().connector,
                also: random.nextBool() ? chat().connector : null,
              );
            }
          }
          async.elapse(const Duration(hours: 1));
          final joined = [for (final chat in chats) ...chat.bot.joined];
          expect(joined.toSet(), hasLength(joined.length), reason: '$seed');
          expect(results, hasLength(12), reason: '$seed');
          for (final MapEntry(key: link, value: result) in results.entries) {
            if (result == true) expect(joined, contains(link));
            if (!joined.contains(link)) expect(result, isA<BridgeFailure>());
          }
          unawaited(way.close());
          async.elapse(const Duration(minutes: 3));
        });
      }
    });
  });

  group('the chat with the bot', () {
    void chatScene(
      String what,
      void Function(FakeAsync async, _Chat chat) body, {
      Map<String, String> accounts = _in,
    }) {
      for (final MapEntry(key: which, value: dialect)
          in inventedBridges.entries) {
        test('$what$which', () async {
          final bridge = await bridgeFor();
          fakeAsync((async) {
            final chat = _Chat(bridge, dialect: dialect, of: accounts);
            body(async, chat);
            unawaited(chat.connector.close());
            async.elapse(const Duration(minutes: 1));
          });
        });
      }
    }

    Object? result(FakeAsync async, Future<Object?>? work) {
      Object? result;
      unawaited(
        work!.then<void>(
          (value) => result = value ?? 'done',
          onError: (Object error) =>
              result = error is BridgeFailure ? error.reason : error,
        ),
      );
      async.elapse(const Duration(minutes: 2));
      return result;
    }

    chatScene('finds people and joins by link', (async, chat) {
      final way = chat.connector;
      final found = result(async, way.people!.search(_login, 'erika'))!;
      final person = (found as List<BridgePerson>).single;
      expect(person.name.value, 'Erika erika');
      // Only somebody of the bridge itself.
      expect(
        person.user,
        chat.bot.dialect == null ? '@example_15550111:matrix.test' : isNull,
      );
      expect(result(async, way.links!.join(_login, _link)), 'done');
      expect(chat.bot.joined, [_link]);
      expect(
        result(async, way.links!.preview(_login, _link)),
        'done',
        reason: 'it cannot look before',
      );
      expect(
        result(async, way.links!.join(_login, 'https://example.org/x')),
        FailReason.wrongInput,
      );
      expect(result(async, way.check(_login)), FailReason.notSupported);
      expect(way.groups, isNull);
      expect(way.communities, isNull);
      expect(chat.bot.joined, [_link]);
    });

    chatScene('sends nothing where the server can read it', (async, chat) {
      chat.bot.secretTrail = SecretTrail.readableChat;
      expect(
        result(async, chat.connector.links!.join(_login, _link)),
        FailReason.chatNotSafe,
      );
      expect(chat.bot.sent, isEmpty);
    });
  });

  test('a command without an account is only for the only one', () async {
    final bridge = await bridgeFor();
    for (final (accounts, isSure) in [
      (['1'], true),
      (['1', '2'], false),
      (['2'], false),
      (<String>[], false),
    ]) {
      fakeAsync((async) {
        final bot = InventedBot();
        final talk = BotTalk(
          profile: exampleBook['mautrix-whatsapp']!,
          room: bot,
          bot: InventedBot.bot,
          holds: () => true,
          looksLikeOwnKey: (_) => false,
          now: () => bot.time,
        );
        final way = ChatConnector(
          bridge,
          Contact(
            talk: talk,
            room: bot,
            accounts: AccountList([
              for (final id in accounts)
                BridgeLogin(
                  id: LoginId(id),
                  name: BridgeText(id),
                  state: LoginState.connected,
                ),
            ], isComplete: true),
            methods: const [],
          ),
        );
        Object? failure;
        way.links!
            .join(const LoginId('1'), 'https://chat.whatsapp.com/invented')
            .catchError((Object error) => failure = error)
            .ignore();
        async.elapse(const Duration(seconds: 1));
        final sent = bot.messages.values.where((message) => message.isMine);
        expect(sent, hasLength(isSure ? 1 : 0), reason: '$accounts');
        if (!isSure) {
          expect((failure! as BridgeFailure).reason, FailReason.notSupported);
        }
        unawaited(way.close());
        async.elapse(const Duration(minutes: 3));
      });
    }
  });

  test('communities of an older program', () async {
    final bridge = await bridgeFor();
    fakeAsync((async) {
      final bot = InventedBot();
      final talk = BotTalk(
        profile: exampleBook['mautrix-discord-legacy']!,
        room: bot,
        bot: InventedBot.bot,
        holds: () => true,
        looksLikeOwnKey: (_) => false,
        now: () => bot.time,
      );
      final way = ChatConnector(
        bridge,
        Contact(
          talk: talk,
          room: bot,
          accounts: AccountList([
            BridgeLogin(
              id: const LoginId('1'),
              name: BridgeText('erika'),
              state: LoginState.connected,
            ),
          ], isComplete: true),
          methods: const [],
        ),
      );
      List<BridgeCommunity>? all;
      unawaited(
        way.communities!.list(const LoginId('1')).then((list) => all = list),
      );
      async.elapse(const Duration(seconds: 1));
      bot.forge(
        'List of guilds:\n\n* Tea (`17`) - never bridge messages\n'
        '* Cats (`18`) - bridge new channels',
      );
      async.elapse(const Duration(seconds: 1));
      expect(all!.map((one) => (one.id, one.isConnected)), [
        ('17', false),
        ('18', true),
      ]);
      Object? result;
      way.communities!
          .connect(const LoginId('1'), '17')
          .then((_) => result = 'done')
          .ignore();
      async.elapse(const Duration(seconds: 1));
      expect(bot.messages.values.last.body, '!discord guilds bridge 17');
      bot.forge('Successfully bridged guild');
      async.elapse(const Duration(seconds: 1));
      expect(result, 'done');
      unawaited(way.close());
      async.elapse(const Duration(minutes: 3));
    });
  });
}
