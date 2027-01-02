// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'api_scene.dart';
import 'support.dart';

const _lena = '@example_lid-1:matrix.test';
const _ben = '@example_lid-2:matrix.test';
const _number = '+4915550100200';

Map<String, Object?> _contact(String user, Object? identifiers) => {
  'id': user.substring('@example_'.length).split(':').first,
  'name': 'Somebody',
  'identifiers': identifiers,
  'mxid': user,
};

/// An account with a bridge, and a day that passes at once.
final class _Scene {
  _Scene(this.async, this.bridge) {
    api = InventedApi(accounts: {'1': 'CONNECTED'}, now: now);
    api.contacts['1'] = [
      _contact(_lena, ['tel:$_number']),
      _contact(_ben, <Object?>[]),
      _contact('@example_lid-3:matrix.test', ['tel:+4915550100300']),
    ];
  }

  final FakeAsync async;
  final ConfirmedBridge bridge;
  late final InventedApi api;
  var people = [_lena, _ben];
  Set<BridgeId>? bridges;
  var isOnline = true;
  var isSet = Duration.zero;
  var opened = 0;
  var changes = 0;

  /// What stands in the store of the device, and how often it was written.
  String? kept;
  var written = 0;

  /// Opens something else in place of the API.
  Future<BridgeConnector?> Function()? instead;

  DateTime now() => DateTime(2026, 3).add(async.elapsed + isSet);

  late final numbers = AskedNumbers(
    people: () => [for (final user in people) (bridge: bridge, user: user)],
    bridges: () => bridges,
    holds: (_) => api.isConfirmed,
    isOnline: () => isOnline,
    onChanged: () => changes++,
    open: (bridge) async {
      opened++;
      if (instead != null) return instead!();
      api.isClosed = false;
      final opening = await openApi(
        bridge: bridge,
        address: testAddress,
        profile: testBook()['example']!,
        line: api,
        tokens: InventedTokens(),
        holds: () => api.isConfirmed,
        looksLikeOwnKey: (_) => false,
        hasPasskeys: false,
        consent: agreedTo(bridge, newAddress),
        now: now,
      );
      return opening is ApiOpened ? opening.connector : null;
    },
    now: now,
  );

  void use() => numbers.use(
    kept,
    keep: (text) {
      kept = text;
      written++;
    },
  );

  void begin() {
    use();
    numbers.ask();
    pass(const Duration(minutes: 1));
  }

  void pass(Duration time) => async.elapse(time);

  int get questions =>
      api.sent.where((path) => path.endsWith('/contacts')).length;

  String? of(String user) => numbers.of(bridge, user);
}

void _scene(String what, void Function(_Scene s) body) => test(what, () async {
  final bridge = await bridgeFor();
  fakeAsync((async) {
    final scene = _Scene(async, bridge)..bridges = {bridge.id};
    body(scene);
    scene.numbers.forget();
    async.elapse(const Duration(minutes: 5));
    expect(async.pendingTimers, isEmpty, reason: 'something goes on');
  });
});

void main() {
  _scene('numbers come from the contacts of the bridge', (s) {
    s.begin();
    expect(s.of(_lena), _number);
    expect(s.of(_ben), isNull);
    expect(s.changes, 1);
    expect(s.questions, 1);
    expect(s.api.isClosed, isTrue, reason: 'the way is closed');
    // Only for those who were in question.
    expect(s.kept, isNot(contains('0300')));
    expect(s.numbers.of(s.bridge, '@example_lid-3:matrix.test'), isNull);
  });

  _scene('nobody is asked before the word for it, or without a reason', (s) {
    s
      ..use()
      ..numbers.look()
      ..pass(const Duration(days: 3));
    expect(s.opened, 0);
    s
      ..people = []
      ..numbers.ask()
      ..pass(const Duration(days: 3));
    expect(s.opened, 0);
    s
      ..people = [_lena]
      ..isOnline = false
      ..numbers.look()
      ..pass(const Duration(days: 3));
    expect(s.opened, 0);
    s
      ..isOnline = true
      ..bridges = null
      ..numbers.look()
      ..pass(const Duration(days: 3));
    expect(s.opened, 0, reason: 'nobody knows yet which bridges there are');
    s
      ..bridges = {s.bridge.id}
      ..numbers.look()
      ..pass(const Duration(minutes: 1));
    expect(s.questions, 1);
  });

  _scene('once a day, also if somebody has no number', (s) {
    s.begin();
    for (var i = 0; i < 100; i++) {
      s
        ..numbers.look()
        ..pass(const Duration(minutes: 1));
    }
    expect(s.questions, 1);
    s.pass(const Duration(days: 5));
    expect(s.questions, inInclusiveRange(5, 6));
    expect(s.changes, 1, reason: 'nothing has changed');
  });

  _scene('somebody new is asked for, but not one by one', (s) {
    s.begin();
    for (var i = 10; i < 70; i++) {
      s
        ..people = [...s.people, '@example_lid-$i:matrix.test']
        ..numbers.look()
        ..pass(const Duration(minutes: 1));
    }
    expect(s.questions, inInclusiveRange(2, 8));
    s
      ..people = [...s.people, '@example_lid-3:matrix.test']
      ..numbers.look()
      ..pass(const Duration(minutes: 11));
    expect(s.of('@example_lid-3:matrix.test'), '+4915550100300');
  });

  _scene('one request at a time, for every account that is signed in', (s) {
    s.api.accounts.addAll({'2': 'BAD_CREDENTIALS', '3': 'CONNECTED'});
    s.api.contacts['3'] = [
      _contact(_ben, ['tel:+15550100']),
      _contact(_lena, ['tel:+15550199']),
    ];
    var (running, most) = (0, 0);
    s.api.instead = (_) async {
      running++;
      if (running > most) most = running;
      await Future<void>.delayed(const Duration(seconds: 1));
      running--;
      return null;
    };
    s.begin();
    expect(most, 1);
    expect(s.questions, 2);
    expect(s.of(_ben), '+15550100');
    // The first word counts.
    expect(s.of(_lena), _number);
  });

  _scene('an answer of a hostile bridge does no harm', (s) {
    s.api.contacts['1'] = [
      null,
      7,
      <Object?>[],
      {'id': 7},
      // Not one of its people, and one of another server.
      {
        ..._contact(_lena, ['tel:+15550100']),
        'mxid': '@mallory:matrix.test',
      },
      {
        ..._contact(_lena, ['tel:+15550100']),
        'mxid': '@example_lid-1:evil.test',
      },
      _contact(_ben, {'tel': '+15550100'}),
      _contact(_ben, ['tel:15550100', 'mailto:ben@example.org', 'tel:+0']),
    ];
    s.begin();
    expect(s.questions, 1);
    expect(s.of(_lena), isNull);
    expect(s.of(_ben), isNull);
    expect(s.changes, 0);
  });

  for (final (what, answer) in <(String, ApiReply Function())>[
    ('no JSON', () => const ApiReply(200, '[[[[')),
    ('a list that is none', () => InventedApi.json({'contacts': 'all'})),
    ('a redirect', () => const ApiReply(302, '')),
    ('a refusal', () => InventedApi.error(403, 'M_FORBIDDEN')),
    (
      'an endless one',
      () => ApiReply(200, '{"contacts":["${'x' * (17 * 1024 * 1024)}"]}'),
    ),
  ]) {
    _scene('$what is no answer, and is not asked for again at once', (s) {
      s.api.instead = (request) {
        if (!request.path.endsWith('/contacts')) return null;
        final reply = answer();
        // As the real line does.
        if (reply.body.length > 16 * 1024 * 1024) throw const ApiLineBroken();
        return reply;
      };
      s.begin();
      expect(s.of(_lena), isNull);
      for (var i = 0; i < 50; i++) {
        s
          ..numbers.look()
          ..pass(const Duration(minutes: 1));
      }
      expect(s.questions, lessThanOrEqualTo(1));
      s.api.instead = null;
      s.pass(const Duration(days: 1, hours: 1));
      expect(s.of(_lena), _number);
    });
  }

  _scene('a way that lacks the list, or leads through a chat, is left', (s) {
    s.api.hasContacts = false;
    s.begin();
    s.pass(const Duration(hours: 20));
    expect(s.opened, 1);
    expect(s.questions, 0);
    s.pass(const Duration(hours: 5));
    expect(s.opened, 2);
    final chat = _ChatWay(s.bridge);
    s.instead = () async => chat;
    s.pass(const Duration(days: 2));
    expect(chat.isClosed, isTrue);
    expect(chat.asked, 0);
    s.instead = () async => null;
    s.pass(const Duration(days: 2));
    expect(s.questions, 0);
  });

  _scene('a way that never opens is closed if it comes late', (s) {
    final late = Completer<BridgeConnector?>();
    s.instead = () => late.future;
    s
      ..begin()
      ..pass(const Duration(minutes: 5));
    final chat = _ChatWay(s.bridge);
    late.complete(chat);
    s.pass(const Duration(seconds: 1));
    expect(chat.isClosed, isTrue);
  });

  _scene('what was said is kept, and is there at once the next time', (s) {
    s.begin();
    final written = s.written;
    s.numbers.forget();
    expect(s.of(_lena), isNull);
    expect(s.written, written, reason: 'whoever ends it cleans up');
    expect(s.kept, contains(_number));
    s.changes = 0;
    s.use();
    expect(s.of(_lena), _number);
    expect(s.changes, 1);
    s.numbers.ask();
    s.pass(const Duration(hours: 12));
    expect(s.questions, 1, reason: 'the day goes on after a start');
  });

  _scene('what is kept is read with the same care', (s) {
    for (final text in [
      '',
      'nothing',
      '[]',
      '{"a":1}',
      '{"a":[1]}',
      '{"a":["1",{}]}',
      '{"${s.bridge.id.value}":[1,{"$_lena":7}]}',
      '{"${s.bridge.id.value}":[99999999999999999,{"$_lena":"$_number"}]}',
      '{"${s.bridge.id.value}":[1,{"$_lena":"no number"}]}',
    ]) {
      s
        ..kept = text
        ..use();
      expect(s.of(_lena), isNull, reason: text);
    }
  });

  _scene('an answer that comes after the end is dropped', (s) {
    s.api.instead = (request) async {
      if (!request.path.endsWith('/contacts')) return null;
      await Future<void>.delayed(const Duration(seconds: 10));
      return null;
    };
    s
      ..use()
      ..numbers.ask()
      ..pass(const Duration(seconds: 6));
    expect(s.questions, 1);
    s.numbers.forget();
    s.pass(const Duration(minutes: 2));
    expect(s.of(_lena), isNull);
    expect(s.kept, isNull);
    expect(s.written, 0);
  });

  _scene('not even one that does not stop when it is closed', (s) {
    final deaf = _ChatWay(s.bridge, secretTrail: SecretTrail.none);
    s.instead = () async => deaf;
    s
      ..use()
      ..numbers.ask()
      ..pass(const Duration(seconds: 6));
    expect(deaf.isClosed, isFalse);
    expect(deaf.asked, 2);
    s.numbers.forget();
    expect(deaf.isClosed, isTrue);
    s
      ..use()
      ..pass(const Duration(minutes: 2));
    expect(s.of(_lena), isNull);
    expect(s.kept, isNull);
  });

  _scene('a pause keeps what is known and asks nobody', (s) {
    s.begin();
    s.isOnline = false;
    s.numbers.pause();
    s
      ..numbers.look()
      ..pass(const Duration(days: 3));
    expect(s.questions, 1);
    expect(s.of(_lena), _number);
    expect(s.kept, contains(_number));
  });

  _scene('with the bridge goes what it has said', (s) {
    s.begin();
    s.bridges = null;
    s.numbers.look();
    expect(s.of(_lena), _number, reason: 'not known yet');
    s.bridges = {};
    s.people = [];
    s.numbers.look();
    expect(s.of(_lena), isNull);
    expect(s.kept, isNull);
  });

  _scene('a bridge that has stopped is not asked, and not believed', (s) {
    s.api.isConfirmed = false;
    s.begin();
    expect(s.questions, 0);
    s.api.isConfirmed = true;
    s.api.instead = (request) {
      if (request.path.endsWith('/contacts')) s.api.isConfirmed = false;
      return null;
    };
    s.pass(const Duration(hours: 2));
    expect(s.questions, 1);
    expect(s.of(_lena), isNull);
  });

  _scene('who is in no chat any more is forgotten within a day', (s) {
    s.begin();
    s.people = [_ben];
    s
      ..numbers.look()
      ..pass(const Duration(days: 1, minutes: 1));
    expect(s.kept, isNot(contains(_number)));
    s.people = [];
    final asked = s.questions;
    s
      ..numbers.look()
      ..pass(const Duration(days: 2));
    expect(s.kept, isNull);
    expect(s.questions, asked);
  });

  _scene('an account that is silent once takes nobody along', (s) {
    s.api.accounts['2'] = 'CONNECTED';
    s.api.contacts['2'] = <Object?>[];
    s.begin();
    expect(s.of(_lena), _number);
    s.api.accounts['1'] = 'BAD_CREDENTIALS';
    s.pass(const Duration(days: 1, minutes: 1));
    expect(s.questions, greaterThan(2));
    expect(s.of(_lena), _number);
  });

  _scene('a clock that was set back does not silence it for long', (s) {
    s.begin();
    s.isSet = const Duration(days: -40);
    s.numbers.forget();
    s.begin();
    expect(s.questions, 2);
  });

  _scene('nothing of it is in the words of an error', (s) {
    expect('${s.numbers}', isNot(contains('+')));
    final person = BridgePerson(
      id: '1',
      name: BridgeText('Lena'),
      numbers: const [_number],
    );
    expect('$person', isNot(contains(_number)));
    s.begin();
    final words = jsonDecode(s.kept!) as Map;
    expect(words.keys, [s.bridge.id.value]);
    // No request names anybody.
    for (final request in s.api.seen) {
      final said = Uri.decodeComponent('${request.address} ${request.body}');
      expect(said, isNot(contains('lid-')));
      expect(said, isNot(contains(_number)));
    }
  });
}

/// The chat with a bot that claims to have a list of contacts. With another
/// trail it is a way that goes on after it was closed.
final class _ChatWay implements BridgeConnector, PeopleSearch {
  _ChatWay(this.bridge, {this.secretTrail = SecretTrail.encryptedChat});

  @override
  final ConfirmedBridge bridge;
  var asked = 0;
  var isClosed = false;

  @override
  final SecretTrail secretTrail;
  @override
  Set<String> get actions => const {BridgeAbility.contacts};
  @override
  PeopleSearch get people => this;
  @override
  Stream<BridgeStatus> get status => Stream.fromFuture(
    Future(() {
      asked++;
      return BridgeStatus(
        isReachable: true,
        logins: [
          BridgeLogin(
            id: const LoginId('1'),
            name: BridgeText('Anna'),
            state: LoginState.connected,
          ),
        ],
        asOf: DateTime(2026),
      );
    }),
  );
  @override
  Future<List<BridgePerson>> contacts(LoginId login) async {
    asked++;
    await Future<void>.delayed(const Duration(seconds: 30));
    return [
      BridgePerson(
        id: '1',
        name: BridgeText('Lena'),
        user: _lena,
        numbers: const [_number],
      ),
    ];
  }

  @override
  Future<void> close() async => isClosed = true;
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
