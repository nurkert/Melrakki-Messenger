// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'api_scene.dart';

const _login = LoginId('15550100');
const _in = {'15550100': 'CONNECTED'};

Matcher _failsWith(FailReason reason) => throwsA(
  isA<BridgeFailure>().having((failure) => failure.reason, 'reason', reason),
);

void main() {
  group('the status', () {
    apiScene('comes at once, and says how old it is', (s) {
      final news = <BridgeStatus>[];
      final listening = s.connector.status.listen(news.add);
      s.async.flushMicrotasks();
      expect(news.first.isReachable, isTrue);
      expect(news.first.managementChat, '!management:matrix.test');
      expect(news.first.logins.single.id, _login);
      expect(news.first.logins.single.name.value, '+15550100');
      expect(news.first.logins.single.state, LoginState.connected);
      s.api.accounts['15550100'] = 'BAD_CREDENTIALS';
      s.pass(const Duration(seconds: 31));
      expect(news.last.logins.single.state, LoginState.signInAgain);
      final known = news.last.asOf;

      s.api.isDown = true;
      s.pass(const Duration(minutes: 5));
      expect(news.last.isReachable, isFalse);
      expect(news.last.logins.single.id, _login);
      expect(news.last.asOf.difference(known).inSeconds, lessThan(31));

      s.api.isDown = false;
      s.pass(const Duration(minutes: 1));
      expect(news.last.isReachable, isTrue);

      unawaited(listening.cancel());
      s.pass();
      final asked = s.api.seen.length;
      s.pass(const Duration(minutes: 5));
      expect(s.api.seen, hasLength(asked), reason: 'nobody listens');
    }, accounts: _in);

    apiScene('is asked for more often while an account connects', (s) {
      final news = <BridgeStatus>[];
      s.connector.status.listen(news.add);
      s.pass(const Duration(seconds: 1));
      s.api.accounts['15550100'] = 'CONNECTED';
      s.pass(const Duration(seconds: 6));
      expect(news.last.logins.single.state, LoginState.connected);
    }, accounts: {'15550100': 'BACKFILLING'});

    apiScene('knows at once that an account is gone', (s) {
      final news = <BridgeStatus>[];
      s.connector.status.listen(news.add);
      s.pass(const Duration(seconds: 1));
      // An older question is still open, with an older answer.
      final old = Completer<ApiReply>();
      var isFirst = true;
      s.api.instead = (request) {
        if (!isFirst || !request.path.endsWith('/whoami')) return null;
        isFirst = false;
        return old.future;
      };
      s.pass(const Duration(seconds: 30));
      s.wait(s.connector.signOut(_login));
      old.complete(
        InventedApi.json({
          'bridge_bot': exampleBot,
          'logins': [
            {'id': '15550100', 'state_event': 'CONNECTED'},
          ],
        }),
      );
      s.pass(const Duration(seconds: 1));
      expect(news.last.logins, isEmpty);
    }, accounts: _in);

    apiScene('ends with the connector', (s) {
      var ends = 0;
      s.connector.status.listen((_) {}, onDone: () => ends++);
      unawaited(s.connector.close());
      s.pass();
      s.connector.status.listen((_) {}, onDone: () => ends++);
      s.pass();
      expect(ends, 2);
    });
  });

  group('the abilities', () {
    apiScene('are those that the bridge names', (s) {
      final abilities = s.wait(s.connector.abilities());
      expect(abilities.signInMethods.map((method) => method.id), [
        ...InventedApi.flows,
      ]);
      expect(abilities.signInMethods.first.text?.value, 'Example flow qr');
      expect(abilities.actions, {
        BridgeAbility.contacts,
        BridgeAbility.search,
        BridgeAbility.resolveIdentifier,
        BridgeAbility.createDm,
        BridgeAbility.createGroup,
      });
      expect(abilities.accountNeeded, abilities.actions);
      final needs = s.connector.groups!.needs;
      expect(needs.minPeople, 2);
      expect(needs.name, GroupName.required);
      expect(needs.maxName, 30);
      expect(s.connector.links, isNull);
      expect(s.connector.communities, isNull);
    });

    apiScene('that are missing are not offered and do not run', (s) {
      s.api.instead = (request) => request.path.endsWith('/capabilities')
          ? InventedApi.json({
              'resolve_identifier': {'create_dm': 'true', 'unheard_of': true},
              'group_creation': {
                'group': {
                  'topic': {'allowed': true, 'required': true},
                },
              },
            })
          : null;
      expect(s.wait(s.connector.abilities()).actions, isEmpty);
      expect(s.connector.groups, isNull);
      final asked = s.api.seen.length;
      expect(
        () => s.wait(s.connector.people!.contacts(_login)),
        _failsWith(FailReason.notSupported),
      );
      expect(s.api.seen, hasLength(asked));
    }, accounts: _in);

    apiScene('hide a way to sign in that needs more than the app has', (s) {
      s.api.instead = (request) => request.path.endsWith('/whoami')
          ? InventedApi.json({
              'bridge_bot': exampleBot,
              'login_flows': [
                {'id': 'a', 'name': 'A'},
                {
                  'id': 'b',
                  'name': 'B',
                  'required_client_capabilities': ['client_http'],
                },
                {
                  'id': 'c',
                  'name': 'C',
                  'required_client_capabilities': ['webauthn'],
                },
                {'name': 'without an ID'},
              ],
            })
          : null;
      final methods = s.wait(s.connector.abilities()).signInMethods;
      expect(methods.map((method) => method.id), ['a', 'c']);
      expect(methods.first.text?.value, 'A');
    });
  });

  group('people', () {
    apiScene('are listed, found and written to', (s) {
      final people = s.connector.people!;
      final contacts = s.wait(people.contacts(_login));
      expect(contacts.map((person) => person.id), ['15550111', '15550112']);
      // Names are chosen by people. This one is no link.
      expect(contacts.first.name.value, 'Person [15550111](x)');
      expect(contacts.first.user, '@example_15550111:matrix.test');
      expect(contacts.first.chat, isNull);
      expect(s.api.seen.last.query['login_id'], '15550100');

      expect(s.wait(people.search(_login, 'anna')), hasLength(1));
      expect(s.api.seen.last.body, '{"query":"anna"}');
      expect(s.wait(people.search(_login, 'nothing')), isEmpty);

      final found = s.wait(people.resolve(_login, '+15550111'));
      expect(found?.id, '15550111');
      expect(s.wait(people.resolve(_login, 'nobody')), isNull);

      expect(s.wait(people.startChat(_login, '15550111')), '!chat:matrix.test');
    }, accounts: _in);

    apiScene('are not none because the answer was something else', (s) {
      s.api.instead = (request) => request.path.endsWith('/contacts')
          ? const ApiReply(200, '<html>Welcome</html>')
          : null;
      expect(
        () => s.wait(s.connector.people!.contacts(_login)),
        _failsWith(FailReason.notUnderstood),
      );
    }, accounts: _in);

    apiScene('cannot be asked for with a name that leads elsewhere', (s) {
      for (final name in ['.', '..', '']) {
        expect(
          () => s.wait(s.connector.people!.resolve(_login, name)),
          _failsWith(FailReason.wrongInput),
        );
      }
    }, accounts: _in);

    apiScene('need an account that is signed in', (s) {
      final people = s.connector.people!;
      expect(
        () => s.wait(people.resolve(const LoginId('15550199'), '15550111')),
        _failsWith(FailReason.notSignedIn),
      );
      s.api.accounts['15550100'] = 'BAD_CREDENTIALS';
      expect(
        () => s.wait(people.contacts(_login)),
        _failsWith(FailReason.notSignedIn),
      );
    }, accounts: _in);

    apiScene('or a clear reason', (s) {
      final people = s.connector.people!;
      expect(
        () => s.wait(people.startChat(_login, 'broken')),
        _failsWith(FailReason.bridgeError),
      );
      s.api.instead = (request) => request.path.contains('/create_dm')
          ? InventedApi.json({'id': '1', 'dm_room_mxid': 'https://example.com'})
          : null;
      expect(
        () => s.wait(people.startChat(_login, '15550111')),
        _failsWith(FailReason.notUnderstood),
      );
      s.api.instead = (request) => request.path.contains('/create_dm')
          ? throw const ApiLineBroken()
          : null;
      expect(
        () => s.wait(people.startChat(_login, '15550111')),
        _failsWith(FailReason.noAnswer),
        reason: 'it may have happened',
      );
      s.api.isDown = true;
      expect(
        () => s.wait(people.startChat(_login, '15550111')),
        _failsWith(FailReason.unreachable),
        reason: 'it has not happened',
      );
      s.api
        ..isDown = false
        ..instead = (request) => throw const ApiLineBroken();
      expect(
        () => s.wait(people.startChat(_login, '15550111')),
        _failsWith(FailReason.unreachable),
        reason: 'only the check before it has left',
      );
    }, accounts: _in);
  });

  apiScene('a group is made, and says who is not in it', (s) {
    final groups = s.connector.groups!;
    const people = [
      '@example_15550111:matrix.test',
      '@example_15550199:matrix.test',
    ];
    final group = s.wait(groups.create(_login, people, name: 'Hiking'));
    expect(group.chat, '!group:matrix.test');
    expect(group.notAdded, {'@example_15550199:matrix.test'});
    expect(jsonDecode(s.api.seen.last.body!), {
      'participants': people,
      'name': {'name': 'Hiking'},
    });
    final asked = s.api.seen.length;
    for (final (who, name) in [
      (people, ''),
      (people, 'ä' * 16),
      (people.take(1).toList(), 'Hiking'),
      ([people.first, '@anna:example.org'], 'Hiking'),
    ]) {
      expect(
        () => s.wait(groups.create(_login, who, name: name)),
        _failsWith(FailReason.wrongInput),
      );
    }
    expect(s.api.seen, hasLength(asked));
  }, accounts: _in);

  apiScene('a group that is not offered any more is not made', (s) {
    final groups = s.connector.groups!;
    s.api.instead = (request) =>
        request.path.endsWith('/capabilities') ? InventedApi.json({}) : null;
    s.wait(s.connector.abilities());
    expect(
      () => s.wait(
        groups.create(_login, const [
          '@example_15550111:matrix.test',
          '@example_15550112:matrix.test',
        ], name: 'Hiking'),
      ),
      _failsWith(FailReason.notSupported),
    );
  }, accounts: _in);

  group('signing out', () {
    apiScene('is over when the list says so', (s) {
      s.wait(s.connector.signOut(_login));
      expect(s.api.accounts, isEmpty);
    }, accounts: _in);

    apiScene('has worked although the answer was lost', (s) {
      s.api.instead = (request) {
        if (!request.path.contains('/logout/')) return null;
        s.api.accounts.clear();
        throw const ApiLineBroken();
      };
      s.wait(s.connector.signOut(_login));
    }, accounts: _in);

    apiScene('is uncertain if nobody can look afterwards', (s) {
      s.api.instead = (request) {
        if (!request.path.contains('/logout/')) return null;
        s.api.isDown = true;
        return InventedApi.json({});
      };
      expect(
        () => s.wait(s.connector.signOut(_login)),
        _failsWith(FailReason.noAnswer),
      );
    }, accounts: _in);

    apiScene('has not worked although the bridge says so', (s) {
      s.api.instead = (request) =>
          request.path.contains('/logout/') ? InventedApi.json({}) : null;
      expect(
        () => s.wait(s.connector.signOut(_login)),
        _failsWith(FailReason.bridgeError),
      );
    }, accounts: _in);

    apiScene('never means all accounts', (s) {
      expect(
        () => s.wait(s.connector.signOut(const LoginId('all'))),
        _failsWith(FailReason.notFound),
      );
      expect(s.api.accounts, hasLength(1));
    }, accounts: _in);
  });

  group('another way to talk', () {
    ChangingConnector? changing;
    late BridgeConnector first;

    void changeScene(
      String what,
      void Function(ApiScene s, ApiScene next, ChangingConnector way) body,
    ) => apiScene(what, (s) {
      final way = ChangingConnector(s.connector);
      changing = way;
      final next = s.sibling();
      first = s.connector;
      body(ApiScene(s.async, s.api, s.tokens, way), next, way);
      unawaited(changing!.close());
      s.pass(const Duration(minutes: 1));
    }, accounts: _in);

    changeScene('brings the same accounts', (s, next, way) {
      final news = <BridgeStatus>[];
      way.status.listen(news.add);
      s.pass();
      final before = news.last.logins.map((login) => login.id);
      final isOldClosed = s.api;
      way.change(next.connector);
      s.pass();
      expect(news.last.logins.map((login) => login.id), before);
      expect(isOldClosed.isClosed, isTrue);
      expect(way.bridge.id, next.connector.bridge.id);
      expect(s.wait(way.abilities()).signInMethods, isNotEmpty);
    });

    changeScene('gives every screen the same news and parts', (s, next, way) {
      final first = <BridgeStatus>[];
      final second = <BridgeStatus>[];
      final one = way.status.listen(first.add);
      s.pass();
      final two = way.status.listen(second.add);
      s.async.flushMicrotasks();
      expect(second.single, same(first.last));
      expect(way.secretTrail, SecretTrail.none);
      expect(way.people, isNotNull);
      expect(way.groups, isNotNull);
      expect(way.links, isNull);
      expect(way.communities, isNull);
      s.wait(way.signOut(_login));
      s.pass();
      expect(second.last.logins, isEmpty);
      unawaited(one.cancel());
      unawaited(two.cancel());
      s.pass();
      final asked = s.api.seen.length;
      s.pass(const Duration(minutes: 5));
      expect(s.api.seen, hasLength(asked), reason: 'nobody listens');
      s.wait(way.close());
      var isOver = false;
      way.status.listen((_) {}, onDone: () => isOver = true);
      s.pass();
      expect(isOver, isTrue);
    });

    changeScene('leaves a running sign-in where it is', (s, next, way) {
      s.start('phone');
      way.change(next.connector);
      s.pass();
      expect(s.api.isClosed, isFalse);
      s
        ..answer({'phone': '+15550122'})
        ..answer({'code': '12345'})
        ..answer({'password': 'right horse'});
      expect(s.done, '15550122');
      expect(next.requests('/login/'), isEmpty);
      s.pass(const Duration(minutes: 1));
      expect(s.api.isClosed, isTrue);
      s.start('approve');
      expect(next.requests('/login/start'), hasLength(1));
    });

    changeScene('waits for its turn with a new sign-in', (s, next, way) {
      s.start('phone');
      way.change(next.connector);
      const method = SignInMethod(id: 'approve', kind: SignInKind.other);
      expect(() => s.wait(way.signIn(method)), _failsWith(FailReason.busy));
      s
        ..wait(way.signIn(method, takeOver: true))
        ..pass();
      expect(s.failure, FailReason.cancelled);
      expect(next.requests('/login/start'), hasLength(1));
    });

    changeScene('stays open for the first of two sign-ins', (s, next, way) {
      const method = SignInMethod(id: 'phone', kind: SignInKind.phone);
      final first = way.signIn(method);
      final second = expectLater(
        way.signIn(method),
        _failsWith(FailReason.busy),
      );
      way.change(next.connector);
      final running = s.wait(first);
      s
        ..wait(second)
        ..pass();
      expect(s.api.isClosed, isFalse);
      unawaited(running.cancel());
      s.pass();
      expect(s.api.isClosed, isTrue);
    });

    changeScene('can go back while a sign-in runs', (s, next, way) {
      s.start('phone');
      way.change(next.connector);
      s.pass();
      way.change(first);
      s
        ..pass()
        ..signIn.cancel().ignore()
        ..pass();
      expect(next.api.isClosed, isTrue);
      expect(s.api.isClosed, isFalse, reason: 'it is the one in use');
      expect(s.wait(way.abilities()).signInMethods, isNotEmpty);
    });

    changeScene('takes over once, whoever taps twice', (s, next, way) {
      s.start('phone');
      const method = SignInMethod(id: 'phone', kind: SignInKind.phone);
      final results = <Object>[];
      for (var i = 0; i < 2; i++) {
        unawaited(
          way
              .signIn(method, takeOver: true)
              .then<void>(results.add, onError: results.add),
        );
      }
      s.pass();
      expect(results.whereType<SignIn>(), hasLength(1));
      expect(results.whereType<BridgeFailure>().single.reason, FailReason.busy);
      expect(s.api.open, 1);
    });

    changeScene('gives a stopped sign-in no new way', (s, next, way) {
      s.start('phone');
      // The user has confirmed the bridge again, which makes a new connector.
      s.api.isConfirmed = false;
      way.change(next.connector);
      final sent = s.api.sent.length;
      s.answer({'phone': '+15550100'});
      expect(s.failure, FailReason.notConfirmed);
      s.pass();
      expect(s.api.sent, hasLength(sent));
      expect(s.api.isClosed, isTrue);
      expect(next.requests('/login/'), isEmpty);
      next.api.nextAccount = '15550122';
      s
        ..start('approve')
        ..pass();
      expect(next.requests('/login/start'), hasLength(1));
      expect(s.done, '15550122');
    });

    changeScene('can be taken over from a stopped one', (s, next, way) {
      s.start('phone');
      s.api.isConfirmed = false;
      way.change(next.connector);
      final sent = s.api.sent.length;
      const method = SignInMethod(id: 'phone', kind: SignInKind.phone);
      s.wait(way.signIn(method, takeOver: true));
      s.pass();
      expect(s.failure, FailReason.cancelled);
      expect(s.api.sent, hasLength(sent));
      expect(next.requests('/login/start'), hasLength(1));
    });

    changeScene('closes both', (s, next, way) {
      s.start('phone');
      way.change(next.connector);
      s.wait(way.close());
      expect(s.failure, FailReason.unreachable);
      expect(s.api.isClosed, isTrue);
      expect(next.api.isClosed, isTrue);
    });

    apiScene('is that of the same bridge', (s) {
      final way = ChangingConnector(s.connector);
      final other = s.sibling(isOther: true);
      expect(() => way.change(other.connector), throwsArgumentError);
      way.change(s.connector);
      unawaited(other.connector.close());
    });
  });
}
