// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart' show generateRandomDeviceId;
// Not exported, but the source of the SDK's own random values.
// ignore: implementation_imports
import 'package:matrix/src/utils/crypto/crypto.dart' show secureRandomBytes;

import 'new_session.dart';
import 'quiet.dart';
import 'secure_http.dart';
import 'server_talk.dart';

/// What stays of an account that is being made while the app is closed. Never
/// the password.
final class SignUpNote {
  const SignUpNote({
    required this.name,
    required this.address,
    required this.deviceId,
    required this.until,
    this.code,
    this.mail,
    this.acceptsTerms = false,
    this.user,
  });

  /// Null for anything that this version has not written.
  static SignUpNote? fromJson(String? text) {
    if (text == null) return null;
    try {
      final json = jsonDecode(text) as Map<String, Object?>;
      return SignUpNote(
        name: json['name']! as String,
        address: Uri.parse(json['address']! as String),
        deviceId: json['device_id']! as String,
        until: DateTime.fromMillisecondsSinceEpoch(json['until']! as int),
        code: json['code'] as String?,
        acceptsTerms: json['accepts_terms'] == true,
        user: json['user'] as String?,
        mail: json['mail'] == null
            ? null
            : (
                address: json['mail']! as String,
                secret: json['secret']! as String,
                id: json['id']! as String,
                times: json['times']! as int,
              ),
      );
    } catch (_) {
      return null;
    }
  }

  /// A link in a mail does not live longer either.
  static const patience = Duration(days: 1);

  /// As [ServerInfo.name].
  final String name;
  final Uri address;

  /// Chosen here, so that asking twice does not begin two sessions.
  final String deviceId;
  final DateTime until;
  final String? code;
  final SentMail? mail;
  final bool acceptsTerms;

  /// The user name, once the server was asked to make the account.
  final String? user;

  String toJson() => jsonEncode({
    'name': name,
    'address': '$address',
    'device_id': deviceId,
    'until': until.millisecondsSinceEpoch,
    'code': ?code,
    if (acceptsTerms) 'accepts_terms': true,
    'user': ?user,
    if (mail case final mail?) ...{
      'mail': mail.address,
      'secret': mail.secret,
      'id': mail.id,
      'times': mail.times,
    },
  });
}

/// A mail that a server has sent. The secret proves that it was asked for here.
typedef SentMail = ({String address, String secret, String id, int times});

/// What an open account does for a sign-up. [save] keeps what must outlive the
/// app, [run] does nothing beside another step of the account, and [enter]
/// begins the session.
typedef SignUpDesk = ({
  SecureHttpClient network,
  Future<void> Function(SignUpNote? note) save,
  Future<void> Function(Future<void> Function() step) run,
  Future<void> Function(NewSession session, String deviceName) enter,
});

/// Makes an account the way Matrix calls user-interactive authentication: the
/// server names lists of stages, and one of them has to be gone through.
final class MatrixSignUp implements SignUp {
  MatrixSignUp._(this.server, this._desk, this._offer, this._note)
    : _talk = ServerTalk(_desk.network, server.address),
      _acceptsTerms = _note.acceptsTerms;

  static const _dummy = 'm.login.dummy';
  static const _token = 'm.login.registration_token';
  static const _terms = 'm.login.terms';
  static const _mail = 'm.login.email.identity';

  /// What each stage costs the user. A code costs most: whoever has none
  /// cannot go on, while everybody can get a mail.
  static const _costs = {_dummy: 0, _terms: 1, _mail: 4, _token: 8};

  /// Many times what an honest server asks.
  static const _mostFlows = 50;
  static const _mostTerms = 10;

  /// Asks [server] what it wants. Null if that is something this app does not
  /// know, or if it lets no app make an account.
  ///
  /// [before] is what is left of an earlier try.
  static Future<MatrixSignUp?> begin(
    ServerInfo server,
    SignUpDesk desk, {
    required SignUpNote? before,
    required DateTime now,
  }) async {
    final offer = await _ask(ServerTalk(desk.network, server.address));
    if (offer == null) return null;
    final isSame = before != null && before.address == server.address;
    final signUp = MatrixSignUp._(
      server,
      desk,
      offer,
      SignUpNote(
        name: server.name,
        address: server.address,
        deviceId: isSame ? before.deviceId : generateRandomDeviceId(),
        until: now.add(SignUpNote.patience),
        code: isSame ? before.code : null,
        mail: isSame ? before.mail : null,
        acceptsTerms: isSame && before.acceptsTerms,
        user: isSame ? before.user : null,
      ),
    );
    // Whoever leaves the app to read something finds the way back. What was
    // begun at another server is worth more than a look at this one.
    final keepsOther =
        before != null &&
        !isSame &&
        (before.mail != null || before.user != null);
    if (signUp.needs.isNotEmpty && !keepsOther) await signUp._change();
    return signUp;
  }

  /// The same with another account behind it, once the vault was closed and
  /// opened again.
  MatrixSignUp at(SignUpDesk desk) =>
      MatrixSignUp._(server, desk, _offer, _note);

  static Future<_Offer?> _ask(ServerTalk talk) async {
    final answer = await talk.post('v3/register', {
      // Should a server make an account of that, at least it gives no session.
      'inhibit_login': true,
    });
    if (answer.status == 401) return _Offer.from(answer.json, talk);
    if (answer.status == 429 || answer.status >= 500) throw answer.refusal;
    return null;
  }

  @override
  final ServerInfo server;
  final SignUpDesk _desk;
  final ServerTalk _talk;
  _Offer _offer;
  SignUpNote _note;
  bool _acceptsTerms;

  @override
  bool get acceptsTerms => _acceptsTerms;

  @override
  set acceptsTerms(bool value) {
    _acceptsTerms = value;
    // At the end it counts whether this was stored or not.
    unawaited(_change().onError((_, _) {}));
  }

  @override
  List<SignUpNeed> get needs => [
    if (_offer.stages.contains(_token)) SignUpNeed.code,
    if (_offer.stages.contains(_terms)) SignUpNeed.terms,
    if (_offer.stages.contains(_mail)) SignUpNeed.mail,
  ];

  @override
  List<SignUpTerms> terms(String language) => [
    for (final policy in _offer.policies)
      policy[language] ?? policy['en'] ?? policy.values.first,
  ];

  @override
  String? get code => _note.code;

  @override
  String? get mail => _note.mail?.address;

  Future<void> _change({
    String? Function()? code,
    SentMail? mail,
    String? Function()? user,
  }) {
    _note = SignUpNote(
      name: _note.name,
      address: _note.address,
      deviceId: _note.deviceId,
      until: _note.until,
      code: code == null ? _note.code : code(),
      mail: mail ?? _note.mail,
      acceptsTerms: acceptsTerms,
      user: user == null ? _note.user : user(),
    );
    return _desk.save(_note);
  }

  @override
  Future<void> takeCode(String code) => quietly(() async {
    final typed = code.trim();
    if (!RegExp(r'^[A-Za-z0-9._~-]{1,64}$').hasMatch(typed)) {
      throw const AccountException.refused(RefusalReason.wrongCode);
    }
    final answer = await _talk.get(
      'v1/register/m.login.registration_token/validity',
      {'token': typed},
    );
    if (answer.isYes) {
      if (answer.json['valid'] != true) {
        throw const AccountException.refused(RefusalReason.wrongCode);
      }
      // One that cannot tell will say so at the end.
    } else if (!answer.isUnknown) {
      throw answer.refusal;
    }
    await _change(code: () => typed);
  });

  @override
  Future<void> sendMail(String address) => quietly(() async {
    final to = address.trim();
    if (to.length > 254 || !RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(to)) {
      throw const AccountException.refused(RefusalReason.mailNotAllowed);
    }
    final before = _note.mail?.address == to ? _note.mail : null;
    // Another address gets another secret, or the link in the first mail would
    // confirm the second one.
    final secret =
        before?.secret ??
        base64UrlEncode(secureRandomBytes(32)).replaceAll('=', '');
    final times = (before?.times ?? 0) + 1;
    final answer = await _talk.post('v3/register/email/requestToken', {
      'client_secret': secret,
      'email': to,
      'send_attempt': times,
    });
    final id = answer.json['sid'];
    if (!answer.isYes || id is! String || id.isEmpty || id.length > 255) {
      throw answer.status == 400 &&
              answer.refusal.reason != RefusalReason.mailTaken
          ? const AccountException.refused(RefusalReason.mailNotAllowed)
          : answer.isYes
          ? const AccountException(AccountFailure.refused)
          : answer.refusal;
    }
    await _change(mail: (address: to, secret: secret, id: id, times: times));
  });

  @override
  Future<void> checkName(String name) => quietly(() async {
    if (name.isEmpty || nameProblem(name) != null) {
      throw const AccountException.refused(RefusalReason.nameNotAllowed);
    }
    final answer = await _talk.get('v3/register/available', {'username': name});
    if (!answer.isYes) throw answer.refusal;
    if (answer.json['available'] == false) {
      throw const AccountException.refused(RefusalReason.nameTaken);
    }
  });

  @override
  Future<void> create({
    required String name,
    required String password,
    required String deviceName,
  }) async {
    if (name.isEmpty || nameProblem(name) != null) {
      throw const AccountException.refused(RefusalReason.nameNotAllowed);
    }
    if (password.length < shortestAccountPassword) {
      throw const AccountException.refused(RefusalReason.weakPassword);
    }
    final lacksSomething = needs.any(
      (need) => switch (need) {
        SignUpNeed.code => _note.code == null,
        SignUpNeed.terms => !acceptsTerms,
        SignUpNeed.mail => _note.mail == null,
      },
    );
    if (lacksSomething) throw const AccountException(AccountFailure.wrongState);
    await _desk.run(
      () async =>
          _desk.enter(await _make(name, password, deviceName), deviceName),
    );
  }

  Future<NewSession> _make(
    String name,
    String password,
    String deviceName,
  ) async {
    final before = _note.user;
    if (before != null && before != name) {
      // That account may be there, and one is enough.
      final own = await _signIn(before, password, deviceName);
      if (own != null) return own;
    }
    final perhapsIsThere = before == name;
    await _change(user: () => name);
    try {
      return await _register(name, password, deviceName);
    } on AccountException catch (e) {
      // Then nobody knows whether the account is there.
      if (e.failure == AccountFailure.unreachable) rethrow;
      final isTaken = e.reason == RefusalReason.nameTaken;
      if (perhapsIsThere && isTaken) {
        final own = await _signIn(name, password, deviceName);
        if (own != null) return own;
      }
      final staysOpen =
          e.reason == RefusalReason.awaitsApproval ||
          perhapsIsThere && !isTaken;
      await _change(
        code: e.reason == RefusalReason.wrongCode ? () => null : null,
        user: staysOpen ? null : () => null,
      );
      rethrow;
    }
  }

  Future<NewSession> _register(
    String name,
    String password,
    String deviceName,
  ) async {
    var isFirst = true;
    // One question for each stage, and one more for a session that the server
    // has forgotten.
    for (var i = 0; i <= _offer.stages.length + 1; i++) {
      final stage =
          _offer.stages
              .where((stage) => !_offer.done.contains(stage))
              .firstOrNull ??
          _offer.stages.last;
      final answer = await _talk.post('v3/register', {
        'username': name,
        'password': password,
        'device_id': _note.deviceId,
        'initial_device_display_name': deviceName,
        'refresh_token': true,
        'auth': _authFor(stage),
      });
      if (answer.isYes) return _sessionOf(answer, name, password, deviceName);
      if (answer.status != 401) {
        final isForgotten =
            isFirst &&
            const {400, 403, 404}.contains(answer.status) &&
            const {'M_UNKNOWN', 'M_NOT_FOUND'}.contains(answer.code);
        if (!isForgotten) throw answer.refusal;
        isFirst = false;
        await _askAnew();
        continue;
      }
      isFirst = false;
      final next = _Offer.from(answer.json, _talk, known: _offer.policies);
      if (next == null || !next.allows(_offer.stages)) {
        throw const AccountException.refused(RefusalReason.notSupported);
      }
      _offer = _offer.after(next);
      if (!_offer.done.contains(stage)) {
        throw AccountException(AccountFailure.refused, switch (stage) {
          _token => RefusalReason.wrongCode,
          _mail => RefusalReason.mailNotConfirmed,
          _ => null,
        });
      }
    }
    throw const AccountException(AccountFailure.refused);
  }

  Future<void> _askAnew() async {
    final offer = await _ask(_talk);
    if (offer == null || !offer.allows(_offer.stages)) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    _offer = _offer.after(offer, isNew: true);
  }

  Map<String, Object?> _authFor(String stage) => {
    'type': stage,
    'session': ?_offer.session,
    if (stage == _token) 'token': _note.code,
    if (stage == _mail)
      'threepid_creds': {
        'sid': _note.mail!.id,
        'client_secret': _note.mail!.secret,
      },
  };

  Future<NewSession> _sessionOf(
    ServerAnswer answer,
    String name,
    String password,
    String deviceName,
  ) async {
    // Without one the account is there all the same.
    return NewSession.maybeFrom(answer.json) ??
        await _signIn(name, password, deviceName) ??
        (throw const AccountException(AccountFailure.unreachable));
  }

  /// Null if name and password do not belong together: then the name is
  /// somebody else's.
  Future<NewSession?> _signIn(
    String name,
    String password,
    String deviceName,
  ) async {
    try {
      return await logIn(
        _talk,
        user: name,
        password: password,
        deviceId: _note.deviceId,
        deviceName: deviceName,
      );
    } on AccountException catch (e) {
      if (e.failure == AccountFailure.wrongCredentials) return null;
      // It may still be the user's.
      throw const AccountException(AccountFailure.unreachable);
    }
  }
}

/// Signs in with a password, sent once and only to the server of [talk].
Future<NewSession> logIn(
  ServerTalk talk, {
  required String user,
  required String password,
  required String deviceName,
  String? deviceId,
}) async {
  final typed = user.trim();
  final isMail = !typed.startsWith('@') && typed.contains('@');
  final answer = await talk.post('v3/login', {
    'type': 'm.login.password',
    'identifier': isMail
        ? {'type': 'm.id.thirdparty', 'medium': 'email', 'address': typed}
        : {
            'type': 'm.id.user',
            'user': typed.contains(':') && !typed.startsWith('@')
                ? '@$typed'
                : typed,
          },
    'password': password,
    'device_id': ?deviceId,
    'initial_device_display_name': deviceName,
    'refresh_token': true,
  });
  if (answer.isYes) {
    return NewSession.maybeFrom(answer.json) ??
        (throw const AccountException(AccountFailure.refused));
  }
  final refusal = answer.refusal;
  if (refusal.failure != AccountFailure.refused) throw refusal;
  throw switch (refusal.reason) {
    RefusalReason.accountLocked || RefusalReason.awaitsApproval => refusal,
    RefusalReason.notAllowed ||
    // A name that no account can have.
    RefusalReason.nameNotAllowed => const AccountException(
      AccountFailure.wrongCredentials,
    ),
    _ => switch (answer.code) {
      'M_UNAUTHORIZED' || 'M_THREEPID_AUTH_FAILED' || 'M_INVALID_PARAM' =>
        const AccountException(AccountFailure.wrongCredentials),
      'M_RESOURCE_LIMIT_EXCEEDED' => refusal,
      _ => const AccountException.refused(RefusalReason.passwordNotTaken),
    },
  };
}

/// What a server has said it wants, read so that nothing in it can surprise.
final class _Offer {
  const _Offer({
    required this.stages,
    required this.flows,
    required this.done,
    required this.session,
    required this.policies,
  });

  /// Null if none of its ways can be gone here.
  ///
  /// [known] are the terms that were shown. Later answers may leave them out.
  static _Offer? from(
    Map<String, Object?> json,
    ServerTalk talk, {
    List<Map<String, SignUpTerms>>? known,
  }) {
    final policies = known ?? _policiesOf(json['params'], talk);
    final flows = <List<String>>[];
    if (json['flows'] case final List<Object?> all) {
      for (final flow in all.take(MatrixSignUp._mostFlows)) {
        if (flow case {'stages': final List<Object?> stages}) {
          final names = [...stages.whereType<String>()];
          final isKnown =
              names.isNotEmpty &&
              names.length == stages.length &&
              names.toSet().length == names.length &&
              names.every(MatrixSignUp._costs.containsKey) &&
              (policies.isNotEmpty || !names.contains(MatrixSignUp._terms));
          if (isKnown) flows.add(names);
        }
      }
    }
    if (flows.isEmpty) return null;
    int cost(List<String> flow) =>
        flow.fold(0, (sum, stage) => sum + MatrixSignUp._costs[stage]!);
    return _Offer(
      stages: flows.reduce((a, b) => cost(b) < cost(a) ? b : a),
      flows: flows,
      done: {
        if (json['completed'] case final List<Object?> done)
          ...done.take(MatrixSignUp._costs.length).whereType<String>(),
      },
      session: switch (json['session']) {
        final String session => session,
        _ => null,
      },
      policies: policies,
    );
  }

  /// Each by language. Empty unless all of them can be read: nobody accepts
  /// what they cannot open.
  static List<Map<String, SignUpTerms>> _policiesOf(
    Object? params,
    ServerTalk talk,
  ) {
    if (params
        case {MatrixSignUp._terms: {'policies': final Map<String, Object?> all}}
        when all.length <= MatrixSignUp._mostTerms) {
      final read = [
        for (final policy in all.values)
          {
            if (policy is Map<String, Object?>)
              for (final MapEntry(key: language, :value) in policy.entries.take(
                200,
              ))
                if (value
                    case {'name': final String name, 'url': final String url}
                    when url.length <= 2000)
                  if (Uri.tryParse(url) case final page?
                      when talk.accepts(page) && cleanName(name).isNotEmpty)
                    language: SignUpTerms(name: cleanName(name), page: page),
          },
      ];
      if (read.every((policy) => policy.isNotEmpty)) return read;
    }
    return const [];
  }

  /// The way that is gone.
  final List<String> stages;

  /// All that can be gone here.
  final List<List<String>> flows;
  final Set<String> done;
  final String? session;
  final List<Map<String, SignUpTerms>> policies;

  bool allows(List<String> way) => flows.any(
    (flow) => flow.length == way.length && flow.toSet().containsAll(way),
  );

  /// The same way, as far as [next] says it was gone.
  _Offer after(_Offer next, {bool isNew = false}) => _Offer(
    stages: stages,
    flows: next.flows,
    done: next.done,
    session: next.session ?? (isNew ? null : session),
    policies: policies,
  );
}
