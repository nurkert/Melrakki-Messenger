// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';

const alice = '@alice:matrix.test';
const exampleBot = '@examplebot:matrix.test';

/// A confirmed bridge for tests, all in one place.
/// [isSecond] gives it another ID.
Future<ConfirmedBridge> bridgeFor({
  String account = alice,
  String bot = exampleBot,
  bool isSecond = false,
}) async {
  final records = MemoryRecords();
  if (isSecond) records.newBridgeId();
  return (await confirmedForTest(
    account: account,
    bot: bot,
    records: records,
  )).$2;
}

/// What goes wrong on the way, as shares of all requests.
final class ApiWeather {
  const ApiWeather({
    this.lost = 0,
    this.unanswered = 0,
    this.late = 0,
    this.twice = 0,
    this.hostile = 0,
  });

  static const calm = ApiWeather();

  /// Never arrives.
  final double lost;

  /// Arrives, but the answer does not come back.
  final double unanswered;
  final double late;

  /// Arrives twice, and the second answer comes back.
  final double twice;

  /// Is answered with something forged.
  final double hostile;
}

/// The tokens of an invented Matrix account.
final class InventedTokens implements ApiTokens {
  InventedTokens({this.user = alice, this.validFor = const Duration(hours: 1)});

  @override
  final String user;
  Duration validFor;
  int identities = 0;
  int accesses = 0;

  /// What the server waits for before it gives a token, if set.
  Future<void>? patience;

  /// Thrown instead of a token, if set.
  Object? fault;

  static const accessToken = 'invented-access-token';

  @override
  Future<IdentityToken> identity() async {
    if (fault case final fault?) throw fault;
    final number = ++identities;
    await patience;
    return IdentityToken(
      Secret('invented-identity-$number'),
      validFor: validFor,
    );
  }

  @override
  Future<Secret> access() async {
    accesses++;
    return const Secret(accessToken);
  }
}

/// A request as the bridge saw it.
typedef Seen = ({
  String path,
  Map<String, String> query,
  String? token,
  String? body,
  Uri address,
});

final class _Process {
  _Process(this.id, this.flow, this.renews);

  final String id;
  final String flow;
  final String? renews;
  int codes = 0;
  String phone = '+15550100';
  bool isOver = false;

  Map<String, Object?>? before;
  Map<String, Object?>? now;
  Completer<void>? running;
}

final class _Error implements Exception {
  const _Error(this.status, this.code, [this.text = 'Refused', this.kind]);
  final int status;
  final String code;
  final String text;
  final String? kind;
}

/// The provisioning API of an invented bridge. It keeps to what
/// provisioninglogin.go of mautrix-go does, with the ways to sign in of
/// server/simulated.
final class InventedApi implements ApiLine {
  InventedApi({
    int seed = 0,
    this.speaks = 4,
    this.bot = exampleBot,
    this.weather = ApiWeather.calm,
    Map<String, String> accounts = const {},
    DateTime Function()? now,
  }) : _random = Random(seed),
       _now = now ?? DateTime.now {
    this.accounts.addAll(accounts);
  }

  final Random _random;
  final DateTime Function() _now;
  int speaks;
  String bot;
  ApiWeather weather;

  /// The state of each account by its ID.
  final accounts = <String, String>{};
  final connectedAt = <String, DateTime>{};

  /// What has left the app, and what of it has arrived.
  final sent = <String>[];
  final seen = <Seen>[];
  final _processes = <String, _Process>{};
  var _ids = 0;

  /// What the registry says of its bridge.
  bool isConfirmed = true;
  bool takesIdentity = true;
  bool takesAccess = true;
  bool hasContacts = true;
  bool isDown = false;
  bool isClosed = false;

  /// Whom it lists for an account instead of its two usual people.
  final contacts = <String, Object?>{};

  /// The account that the next sign-in brings.
  String? nextAccount;

  /// The state in which a new account appears, and when it is connected.
  Duration connectTime = Duration.zero;

  /// How long the service thinks about an entry.
  Duration thinkingTime = const Duration(milliseconds: 100);

  /// Whether it can return to the step before.
  bool canGoBack = false;

  /// The accounts of which the service wants to know something, and those for
  /// which it was answered.
  final waiting = <String>{};
  final checked = <String>[];

  /// What it says beside the state of an account.
  final said = <String, Map<String, Object?>>{};

  /// How often a new code was sent to somebody.
  int codesSent = 0;

  /// Whether it calls a sign-in done without an account.
  bool liesAboutDone = false;

  /// Answers instead of the bridge, if it returns something.
  FutureOr<ApiReply?> Function(Seen request)? instead;

  /// What was entered, and the label of the field it was meant for.
  final meantFor = <String, String>{};

  /// Entries that were taken for another question.
  final misplaced = <String>[];

  /// How often a question has taken an entry, and how often each value.
  int taken = 0;
  final takenOf = <String, int>{};
  int asked = 0;

  /// How often it has said that an entry was wrong.
  int wrong = 0;

  int get open => _processes.length;

  void restart() {
    for (final process in _processes.values) {
      process.isOver = true;
      process.running?.complete();
      process.running = null;
    }
    _processes.clear();
  }

  @override
  void close() => isClosed = true;

  bool _is(double share) => share > 0 && _random.nextDouble() < share;

  @override
  Future<ApiReply> send(ApiRequest request) async {
    if (isClosed) throw const ApiLineBroken(isSent: false);
    final limit = Completer<Never>();
    final timer = Timer(
      request.limit,
      () => limit.completeError(const ApiLineBroken(isTimeout: true)),
    );
    limit.future.ignore();
    try {
      return await Future.any([
        _carry(request),
        limit.future,
        if (request.ended case final ended?)
          ended.then<Never>((_) => throw const ApiLineBroken()),
      ]);
    } finally {
      timer.cancel();
    }
  }

  Future<ApiReply> _carry(ApiRequest request) async {
    final address = request.address;
    final one = (
      path: address.path.split('/_matrix/provision').last,
      query: address.queryParameters,
      token: request.token?.use((token) => token),
      body: request.body?.use((body) => body),
      address: address,
    );
    sent.add(one.path);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (isDown) throw const ApiLineBroken(isSent: false);
    if (_is(weather.lost)) throw const ApiLineBroken();
    seen.add(one);
    if (await instead?.call(one) case final reply?) return reply;
    if (_is(weather.hostile)) return _forged(one);
    if (_is(weather.twice)) await _answer(one);
    final reply = await _answer(one);
    if (_is(weather.unanswered)) throw const ApiLineBroken();
    if (_is(weather.late)) {
      await Future<void>.delayed(
        Duration(milliseconds: _random.nextInt(90000)),
      );
    }
    if (reply.body.length > request.maxBytes) throw const ApiLineBroken();
    return reply;
  }

  static ApiReply json(Object? body, [int status = 200]) =>
      ApiReply(status, jsonEncode(body));

  static ApiReply error(int status, String code, [String text = 'Refused']) =>
      json({'errcode': code, 'error': text}, status);

  /// Something that no honest bridge would say here.
  ApiReply _forged(Seen request) {
    final process = _processes.keys.firstOrNull ?? 'nobody';
    final step = {
      'login_id': process,
      'step_id': 'forged',
      'txn_id': 'bls_forged-${_ids++}',
    };
    final all = [
      const ApiReply(200, ''),
      const ApiReply(200, 'null'),
      const ApiReply(200, '[[[['),
      const ApiReply(200, '<html>Successfully logged in</html>'),
      const ApiReply(302, ''),
      const ApiReply(502, 'Bad gateway'),
      error(500, 'M_UNKNOWN', 'Successfully logged in'),
      error(429, 'M_LIMIT_EXCEEDED'),
      error(401, 'M_UNKNOWN_TOKEN'),
      error(404, 'M_NOT_FOUND'),
      error(404, 'M_UNRECOGNIZED'),
      json({
        ...step,
        'type': 'complete',
        'complete': {'user_login_id': accounts.keys.firstOrNull ?? 'nobody'},
      }),
      json({...step, 'type': 'complete'}),
      json({
        ...step,
        'login_id': 'somebody-else',
        'type': 'display_and_wait',
        'display_and_wait': {'type': 'nothing'},
      }),
      json({
        ...step,
        'type': 'user_input',
        'user_input': {
          'fields': [
            {'type': 'password', 'id': 'forged', 'name': 'Forged'},
          ],
        },
      }),
      json({'logins': 'none', 'bridge_bot': bot}),
      json({
        'logins': [
          {'id': 7},
        ],
        'bridge_bot': bot,
      }),
    ];
    return all[_random.nextInt(all.length)];
  }

  Future<ApiReply> _answer(Seen request) async {
    try {
      return await _route(request);
    } on _Error catch (error) {
      return json({
        'errcode': error.code,
        'error': error.text,
        if (speaks == 4) 'com.beeper.login_error_kind': ?error.kind,
      }, error.status);
    }
  }

  Object _text(String text, String version) =>
      version == 'v4' ? {'text': text, 'key': 'invented:key'} : text;

  Future<ApiReply> _route(Seen request) async {
    final token = request.token ?? '';
    final isGood = token.startsWith('openid:invented-identity-')
        ? takesIdentity
        : token == InventedTokens.accessToken && takesAccess;
    if (!isGood || request.query['user_id'] != alice) {
      throw const _Error(401, 'M_UNKNOWN_TOKEN', 'Invalid auth token');
    }
    final parts = request.path.substring(1).split('/');
    final version = parts.removeAt(0);
    const localized = {'whoami', 'login'};
    final exists =
        version == 'v3' ||
        version == 'v4' &&
            speaks == 4 &&
            localized.contains(parts.first) &&
            !(parts.length > 1 && parts[1] == 'cancel');
    if (!exists) {
      throw const _Error(404, 'M_UNRECOGNIZED', 'Unrecognized endpoint');
    }
    final values = [for (final part in parts) Uri.decodeComponent(part)];
    final login = request.query['login_id'];
    switch (values) {
      case ['whoami']:
        return json(_whoami(version));
      case ['capabilities']:
        return json({
          'resolve_identifier': {
            'create_dm': true,
            'lookup_phone': true,
            'lookup_email': false,
            'lookup_username': false,
            'any_phone': false,
            'contact_list': hasContacts,
            'search': true,
          },
          'group_creation': {
            'group': {
              'type_description': 'a group',
              'name': {'allowed': true, 'required': true, 'max_length': 30},
              'participants': {
                'allowed': true,
                'required': true,
                'min_length': 2,
              },
            },
          },
        });
      case ['login', 'start', final flow]:
        if (login != null && !accounts.containsKey(login)) {
          throw const _Error(404, 'M_NOT_FOUND', 'Login not found');
        }
        return _start(flow, login, version);
      case ['login', 'challenge']:
        if (!accounts.containsKey(login)) {
          throw const _Error(403, 'FI.MAU.NOT_LOGGED_IN');
        }
        if (!waiting.contains(login)) {
          throw const _Error(404, 'FI.MAU.BRIDGE.NO_PENDING_CHALLENGE');
        }
        final process = _Process('process-${_ids++}', 'check', login);
        _processes[process.id] = process;
        _go(process, _checkPage);
        return _reply(process, process.now!, version);
      case ['login', 'step', final id, final step, 'cancel']:
        return _back(id, step, request, version);
      case ['login', 'step', final id, final step, final type]:
        return _step(id, step, type, request, version);
      case ['login', 'cancel', final id]:
        final process = _processes.remove(id);
        if (process == null) {
          throw const _Error(404, 'M_NOT_FOUND', 'Login not found');
        }
        process.isOver = true;
        process.running?.complete();
        process.running = null;
        return json({});
      case ['logout', final id]:
        if (id == 'all') {
          accounts.clear();
        } else if (accounts.remove(id) == null) {
          throw const _Error(404, 'M_NOT_FOUND', 'Login not found');
        }
        return json({});
    }
    if (login == null || !accounts.containsKey(login)) {
      throw const _Error(404, 'M_NOT_FOUND', 'Login not found');
    }
    if (accounts[login] == 'BAD_CREDENTIALS') {
      throw const _Error(403, 'M_FORBIDDEN', 'Login is not logged in');
    }
    switch (values) {
      case ['contacts']:
        return json({
          'contacts':
              contacts[login] ?? [_person('15550111'), _person('15550112')],
        });
      case ['search_users']:
        final query = (jsonDecode(request.body!) as Map)['query'];
        return json({
          'results': [if (query != 'nothing') _person('15550111')],
        });
      case ['resolve_identifier', final who] || ['create_dm', final who]:
        if (who == 'nobody') {
          throw const _Error(404, 'M_NOT_FOUND', 'Identifier not found');
        }
        if (who == 'broken') {
          throw const _Error(500, 'M_UNKNOWN', 'Internal error');
        }
        return json({
          ..._person(who.replaceFirst('+', '')),
          if (values.first == 'create_dm') 'dm_room_mxid': '!chat:matrix.test',
        });
      case ['create_group', 'group']:
        return json({
          'id': 'group-1',
          'mxid': '!group:matrix.test',
          'failed_participants': {
            '15550199': {
              'reason': 'does not want to be added',
              'user_mxid': '@example_15550199:matrix.test',
            },
          },
        });
    }
    throw const _Error(404, 'M_UNRECOGNIZED', 'Unrecognized endpoint');
  }

  static Map<String, Object?> _person(String id) => {
    'id': id,
    'name': 'Person [$id](x)',
    'identifiers': ['tel:+$id'],
    'mxid': '@example_$id:matrix.test',
  };

  static const flows = [
    'qr',
    'qr-timeout',
    'code',
    'phone',
    'cookies',
    'select',
    'approve',
    'passkey',
    'late',
    'fail',
  ];

  Map<String, Object?> _whoami(String version) => {
    'network': {
      'displayname': 'Example',
      'network_id': 'example',
      'beeper_bridge_type': 'example.invalid/simulated',
    },
    'login_flows': [
      for (final flow in flows)
        {
          'id': flow,
          'name': _text(flow, version),
          'description': _text('Example flow $flow', version),
        },
    ],
    'homeserver': 'matrix.test',
    'bridge_bot': bot,
    'command_prefix': '!ex',
    'management_room': '!management:matrix.test',
    'logins': [
      for (final MapEntry(key: id, value: state) in accounts.entries)
        {
          'id': id,
          'name': '+$id',
          'state_event': state,
          'state': {'state_event': state, 'timestamp': 1, ...?said[id]},
        },
    ],
  };

  // Sign-in

  Map<String, Object?> _ask(String id, String text, List<String> fields) {
    if (text.startsWith('Incorrect')) wrong++;
    const types = {
      'phone': ('phone_number', 'Phone number'),
      'code': ('2fa_code', 'Code'),
      'password': ('password', 'Password'),
      'way': ('select', 'Verification method'),
      'nickname': ('username', 'Nickname'),
    };
    return {
      'type': 'user_input',
      'step_id': id,
      'instructions': text,
      'user_input': {
        'fields': [
          for (final field in fields)
            {
              'type': types[field]!.$1,
              'id': field,
              'name': types[field]!.$2,
              'description': '',
              if (field == 'way') 'options': ['sms', 'app'],
              if (field == 'way') 'pattern': r'^(sms|app)$',
              if (field == 'nickname') 'optional': true,
            },
        ],
        'attachments': null,
        if (canGoBack && id != 'phone') 'can_cancel': true,
      },
    };
  }

  Map<String, Object?> _show(
    String id,
    String text,
    String type,
    String data,
  ) => {
    'type': 'display_and_wait',
    'step_id': id,
    'instructions': text,
    'display_and_wait': {
      'type': type,
      if (data.isNotEmpty) 'data': data,
      if (canGoBack && id == 'pairing') 'can_cancel': true,
    },
  };

  Map<String, Object?> _nextQr(_Process process) => _show(
    'qr',
    'Scan the QR code with the Example app',
    'qr',
    'https://example.com/link#invented-${++process.codes}',
  );

  static const _checkPage = {
    'type': 'cookies',
    'step_id': 'check',
    'instructions': 'Read the letters',
    'cookies': {
      'url': 'https://example.com/login',
      'fields': [
        {
          'id': 'captcha',
          'required': true,
          'sources': [
            {'type': 'special', 'name': 'captcha'},
          ],
        },
      ],
      'extract_js': 'invented()',
      'js_required': true,
    },
  };

  /// As the framework does it: whoever asks twice gets the step again to which
  /// it has returned, and what is on its way is given up.
  Future<ApiReply> _back(
    String id,
    String name,
    Seen request,
    String version,
  ) async {
    final process = _processes[id];
    if (process == null) throw _notFound;
    final turn = request.query['txn_id'];
    final now = process.now!;
    if (process.before != null && process.before!['txn_id'] == turn) {
      return _reply(process, now, version);
    }
    final part = now[now['type']] as Map?;
    if (now['step_id'] != name || part?['can_cancel'] != true) {
      throw const _Error(400, 'M_BAD_STATE', 'Login step cannot be cancelled');
    }
    process.running?.complete();
    process.running = null;
    _go(process, _ask('phone', '', const ['phone']));
    return _reply(process, process.now!, version);
  }

  Map<String, Object?> _done(_Process process) {
    final id = nextAccount ?? process.phone.replaceFirst('+', '');
    if (!liesAboutDone) {
      if (connectTime == Duration.zero) {
        accounts[id] = 'CONNECTED';
        connectedAt[id] = _now();
      } else {
        accounts[id] = 'CONNECTING';
        Timer(connectTime, () {
          accounts[id] = 'CONNECTED';
          connectedAt[id] = _now();
        });
      }
      if (process.renews != null && process.renews != id) {
        accounts.remove(process.renews);
      }
    }
    return {
      'type': 'complete',
      'step_id': 'complete',
      'instructions': 'Successfully logged in as $id',
      'complete': {'user_login_id': id},
    };
  }

  static const _notFound = _Error(
    404,
    'M_NOT_FOUND',
    'Login not found',
    'abandoned',
  );

  Map<String, Object?> _forVersion(Map<String, Object?> step, String version) {
    if (version != 'v4') return step;
    final copy = jsonDecode(jsonEncode(step)) as Map<String, Object?>;
    copy['instructions'] = _text(copy['instructions'] as String? ?? '', 'v4');
    for (final field
        in ((copy['user_input'] as Map?)?['fields'] as List? ?? const [])
            .cast<Map<String, Object?>>()) {
      field['name'] = _text(field['name']! as String, 'v4');
      field['description'] = _text(field['description']! as String, 'v4');
      if (field['options'] case final List<Object?> options) {
        field['options'] = [
          for (final option in options)
            {'value': option, 'label': _text('By $option', 'v4')},
        ];
      }
    }
    return copy;
  }

  ApiReply _reply(
    _Process process,
    Map<String, Object?> step,
    String version,
  ) => json({'login_id': process.id, ..._forVersion(step, version)});

  void _go(_Process process, Map<String, Object?> next) {
    process
      ..before = process.now
      ..now = {...next, 'txn_id': 'bls_${_ids++}'};
    if (next['type'] == 'complete') _processes.remove(process.id);
    const questions = {'user_input', 'cookies', 'webauthn'};
    if (questions.contains(next['type'])) asked++;
  }

  Future<ApiReply> _start(String flow, String? renews, String version) async {
    final process = _Process('process-${_ids++}', flow, renews);
    if (!flows.contains(flow)) {
      throw const _Error(404, 'M_NOT_FOUND', 'Invalid login flow ID');
    }
    if (flow == 'fail') {
      throw const _Error(500, 'M_UNKNOWN', 'Internal error starting login');
    }
    _processes[process.id] = process;
    if (flow == 'late') await Future<void>.delayed(const Duration(seconds: 5));
    if (process.isOver) throw _notFound;
    _go(process, switch (flow) {
      'qr' || 'qr-timeout' || 'late' => _nextQr(process),
      'code' || 'phone' => _ask('phone', '', const ['phone']),
      'select' => _ask('way', 'Choose how to continue.', const [
        'way',
        'nickname',
      ]),
      'approve' => _show('approve', 'Approve it', 'nothing', ''),
      'passkey' => {
        'type': 'webauthn',
        'step_id': 'passkey',
        'instructions': '',
        'webauthn': {
          'url': 'https://example.com',
          'publicKey': {'challenge': 'aW52ZW50ZWQ', 'rpId': 'example.com'},
        },
      },
      _ => {
        'type': 'cookies',
        'step_id': 'cookies',
        'instructions': 'Enter a JSON object with your cookies',
        'cookies': {
          'url': 'https://example.com/login',
          'fields': [
            for (final name in ['sessionid', 'csrftoken'])
              {
                'id': name,
                'required': true,
                'sources': [
                  {
                    'type': 'cookie',
                    'name': name,
                    'cookie_domain': 'example.com',
                  },
                ],
              },
          ],
        },
      },
    });
    return _reply(process, process.now!, version);
  }

  Future<ApiReply> _step(
    String id,
    String name,
    String type,
    Seen request,
    String version,
  ) async {
    final process = _processes[id];
    if (process == null) throw _notFound;
    final turn = request.query['txn_id'];
    final now = process.now!;
    final before = process.before;
    if (before != null && turn != null && before['txn_id'] == turn) {
      return _reply(process, now, version);
    }
    // As the framework does it: while a step runs that has the same name as the
    // one before it, a repeated request gets that step back and not the next.
    if (process.running != null && before?['step_id'] == name) {
      return _reply(process, now, version);
    }
    if (now['step_id'] != name ||
        turn != null && now['txn_id'] != turn ||
        now['type'] != type) {
      throw const _Error(400, 'M_BAD_STATE', 'Step ID does not match');
    }
    if (process.running == null) {
      final running = process.running = Completer<void>();
      unawaited(_run(process, type, request.body, running));
    }
    await process.running!.future;
    if (process.isOver) {
      throw _failure ?? const _Error(410, 'FI.MAU.BRIDGE.LOGIN_CANCELLED');
    }
    return _reply(process, process.now!, version);
  }

  _Error? _failure;

  Future<void> _run(
    _Process process,
    String type,
    String? body,
    Completer<void> running,
  ) async {
    await Future<void>.delayed(
      type == 'display_and_wait'
          ? const Duration(milliseconds: 1500)
          : thinkingTime,
    );
    // It was given up meanwhile.
    if (process.isOver || !identical(process.running, running)) return;
    try {
      _go(
        process,
        type == 'display_and_wait' ? _waited(process) : _took(process, body),
      );
    } on _Error catch (error) {
      _failure = error;
      process.isOver = true;
      _processes.remove(process.id);
    }
    process.running = null;
    running.complete();
  }

  Map<String, Object?> _waited(_Process process) {
    switch (process.flow) {
      case 'qr' when process.codes < 3:
      case 'qr-timeout' when process.codes < 2:
        return _nextQr(process);
      case 'qr':
        return _ask('password', 'You have two-factor authentication enabled.', [
          'password',
        ]);
      case 'qr-timeout' || 'late':
        throw const _Error(
          500,
          'M_UNKNOWN',
          'Internal error in login step',
          'abandoned',
        );
    }
    return _done(process);
  }

  Map<String, Object?> _took(_Process process, String? body) {
    final input = (jsonDecode(body!) as Map).cast<String, Object?>();
    taken++;
    const labels = {
      'phone': 'Phone number',
      'code': 'Code',
      'password': 'Password',
      'way': 'Verification method',
      'nickname': 'Nickname',
    };
    for (final MapEntry(:key, :value) in input.entries) {
      takenOf.update('$value', (count) => count + 1, ifAbsent: () => 1);
      final meant = meantFor[value];
      if (meant != null && meant != labels[key]) {
        misplaced.add('$value for $key');
      }
    }
    switch (process.now!['step_id']) {
      case 'check':
        if (input['captcha'] != 'right letters') return _checkPage;
        waiting.remove(process.renews);
        checked.add(process.renews!);
        return {
          'type': 'complete',
          'step_id': 'complete',
          'complete': {'user_login_id': liesAboutDone ? '1' : process.renews},
        };
      case 'phone':
        process.phone = input['phone']! as String;
        codesSent++;
        return process.flow == 'code'
            ? _show('pairing', 'Input the pairing code', 'code', 'ABCD-EFGH')
            : _ask('code', 'Enter the login code', ['code']);
      case 'code':
        return input['code'] == '12345'
            ? _ask('password', 'You have two-factor enabled.', ['password'])
            : _ask('code', 'Incorrect code ${input['code']}', ['code']);
      case 'password':
        return input['password'] == 'right horse'
            ? _done(process)
            : _ask('password', 'Incorrect password', ['password']);
      case 'way':
        return input['way'] == 'sms'
            ? _ask('code', 'Enter the login code', ['code'])
            : _show('emoji', 'Compare the emoji', 'emoji', '🐢');
      case 'cookies':
        if (input['sessionid'] != 'invented-right') {
          throw const _Error(
            400,
            'COM.EXAMPLE.CHECKPOINT',
            'Checkpoint required',
            'user_account',
          );
        }
        process.phone = '+15550104';
        return _done(process);
    }
    return _done(process);
  }
}
