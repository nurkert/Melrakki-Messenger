// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'fake_server.dart';

/// Lets people make accounts at a [FakeServer], as Synapse does it.
final class FakeSignUp {
  FakeSignUp(this._server) {
    _server.overrides
      ..['/register/available'] = _available
      ..['/register/m.login.registration_token/validity'] = _validity
      ..['/register/email/requestToken'] = _mail
      ..['/register'] = _register
      ..['/login'] = _login;
  }

  final FakeServer _server;

  /// What it wants. Tests change it.
  List<Object?> flows = [
    {
      'stages': ['m.login.dummy'],
    },
  ];
  Map<String, Object?> params = {};

  /// Said to the next question for an account, in place of an answer.
  (int, Object)? instead;

  /// The password by name of each account that was made.
  final accounts = <String, String>{'taken': 'of somebody else'};
  final codes = {'friend-of-anna'};

  /// The link in the mail was opened.
  var isConfirmed = false;

  /// So many answers get lost after the server has done its part.
  var lost = 0;

  /// It forgets the session of a question between two requests.
  var forgets = false;

  /// Whether it says who is signed in as soon as the account is there.
  var signsIn = true;

  final _done = <String, Set<String>>{};

  /// Who came out of a session, as Synapse remembers it.
  final _made = <String, String>{};
  var _count = 0;

  (int, Object) _available(Call call) {
    final name = call.url.queryParameters['username'];
    return accounts.containsKey(name)
        ? (400, {'errcode': 'M_USER_IN_USE', 'error': 'secret words'})
        : (200, {'available': true});
  }

  (int, Object) _validity(Call call) =>
      (200, {'valid': codes.contains(call.url.queryParameters['token'])});

  (int, Object) _mail(Call call) => (200, {'sid': 'mail-${++_count}'});

  (int, Object) _register(Call call) {
    if (instead case final answer?) {
      instead = null;
      return answer;
    }
    final Call(:body) = call;
    final auth = body['auth'] as Map<String, Object?>?;
    if (auth == null) return _question('session-${++_count}');
    final session = auth['session'] as String? ?? '';
    if (forgets || !_done.containsKey(session)) {
      forgets = false;
      return (400, {'errcode': 'M_UNKNOWN', 'error': 'secret words'});
    }
    final name = body['username']! as String;
    if (accounts.containsKey(name) && _made[session] != name) {
      return (400, {'errcode': 'M_USER_IN_USE'});
    }
    final stage = auth['type']! as String;
    final isRight = switch (stage) {
      'm.login.registration_token' => codes.contains(auth['token']),
      'm.login.email.identity' =>
        isConfirmed && (auth['threepid_creds']! as Map).length == 2,
      _ => true,
    };
    if (isRight) _done[session]!.add(stage);
    final isComplete = flows.any(
      (flow) => _done[session]!.containsAll((flow! as Map)['stages'] as List),
    );
    if (!isComplete) return _question(session);
    accounts[_made[session] = name] = body['password']! as String;
    if (lost > 0) {
      lost--;
      throw const SocketException('gone');
    }
    return (200, signsIn ? _session(name, body) : {'user_id': '@$name:x.test'});
  }

  (int, Object) _question(String session) => (
    401,
    {
      'flows': flows,
      'params': params,
      'session': session,
      if (_done.putIfAbsent(session, () => {}) case final done
          when done.isNotEmpty)
        'completed': [...done],
    },
  );

  (int, Object)? _login(Call call) {
    if (call.method == 'GET') return null;
    final user = (call.body['identifier']! as Map)['user'];
    return accounts[user] == call.body['password']
        ? (200, _session('$user', call.body))
        : (403, {'errcode': 'M_FORBIDDEN'});
  }

  Map<String, Object?> _session(String name, Map<String, Object?> body) => {
    'user_id': '@$name:example.test',
    'device_id': body['device_id'] ?? 'NEWDEVICE',
    'access_token': _server.validToken = 'invented-token-${++_count}',
  };
}
