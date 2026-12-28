// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'account_list.dart';
import 'api_address.dart';
import 'api_consent.dart';
import 'api_port.dart';
import 'api_reader.dart';
import 'api_sign_in.dart';
import 'api_talk.dart';
import 'bot_profile.dart';
import 'bridge_registry.dart' show BridgeRegistry, ConfirmedBridge;
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'sign_in.dart';

/// What came of trying the API of a bridge.
sealed class ApiOpening {
  const ApiOpening();
}

final class ApiOpened extends ApiOpening {
  const ApiOpened(this.connector);
  final BridgeConnector connector;
}

/// Nothing goes on before the user has answered. With the consent for it the
/// API is opened again.
final class ApiWantsConsent extends ApiOpening {
  const ApiWantsConsent(this.question);
  final ApiQuestion question;
}

/// It does not work this way. The chat with the bot stays.
final class ApiNotOpened extends ApiOpening {
  const ApiNotOpened(this.reason);
  final FailReason reason;
}

/// Opens the API of a confirmed bridge as a way to talk to it. Without the
/// [consent] that is needed nothing at all is sent. [line] belongs to the
/// connector from then on and is closed if there is none.
///
/// [holds] says at every moment whether the user has confirmed [bridge] as it is
/// now, see [BridgeRegistry.holds]. Without that nothing leaves, also in a
/// sign-in that has begun, not even a cancel.
///
/// [profile] is the one of the bot; its pages limit those that the API names.
/// [looksLikeOwnKey] recognises the recovery keys of the app and of the Matrix
/// account. [hasPasskeys] says whether the app can ask for a passkey here.
Future<ApiOpening> openApi({
  required ConfirmedBridge bridge,
  required ApiAddress address,
  required BotProfile profile,
  required ApiLine line,
  required ApiTokens tokens,
  required bool Function() holds,
  required bool Function(String entry) looksLikeOwnKey,
  required bool hasPasskeys,
  ApiConsent? consent,
  DateTime Function()? now,
}) async {
  final talk = ApiTalk(
    bridge: bridge,
    address: address,
    consent: consent,
    holds: holds,
    profile: profile,
    hasPasskeys: hasPasskeys,
    line: line,
    tokens: tokens,
    now: now ?? DateTime.now,
  );
  ApiWantsConsent ask(Set<ApiRisk> risks) => ApiWantsConsent(
    ApiQuestion(
      bridge: bridge,
      address: address,
      risks: risks,
      agreed: {
        for (final risk in ApiRisk.values)
          if (consent?.covers(bridge, address, risk) ?? false) risk,
      },
    ),
  );
  if (!holds()) {
    talk.close();
    return const ApiNotOpened(FailReason.notConfirmed);
  }
  if (tokens.user != bridge.account) {
    talk.close();
    return const ApiNotOpened(FailReason.notAllowed);
  }
  if (talk.openRisks.isNotEmpty) {
    talk.close();
    return ask(talk.openRisks);
  }
  try {
    final self = await talk.self();
    return ApiOpened(
      ApiConnector._(talk, self, await talk.offer(), looksLikeOwnKey),
    );
  } on AccessTokenWanted {
    talk.close();
    return ask(const {ApiRisk.accessToken});
  } on Exception catch (problem) {
    talk.close();
    return ApiNotOpened(_failureOf(problem).reason);
  }
}

BridgeFailure _failureOf(Exception problem, {bool mayHaveHappened = false}) =>
    switch (problem) {
      BridgeFailure() => problem,
      ApiRefusal(:final reason, :final text) => BridgeFailure(reason, text),
      AccessTokenWanted() => const BridgeFailure(FailReason.notAllowed),
      ApiLineBroken(isSent: true) when mayHaveHappened => const BridgeFailure(
        FailReason.noAnswer,
      ),
      _ => const BridgeFailure(FailReason.unreachable),
    };

/// The provisioning API of a mautrix bridge as a way to talk to it.
///
/// Older messages (`history` in the plan) belong here later: as one more
/// ability in [ApiOffer] and a part beside [people].
final class ApiConnector implements BridgeConnector {
  ApiConnector._(this._talk, ApiSelf self, this._offer, this._looksLikeOwnKey)
    : _flows = self.flows {
    _status = _statusOf(self);
  }

  final ApiTalk _talk;
  final bool Function(String entry) _looksLikeOwnKey;
  Map<String, BridgeText?> _flows;
  ApiOffer _offer;
  late BridgeStatus _status;
  final _news = StreamController<BridgeStatus>.broadcast(sync: true);
  ApiSignIn? _signIn;
  Timer? _next;
  int _listeners = 0;
  bool _isLooking = false;
  bool _looksAgain = false;
  Future<void>? _closing;

  /// How often the accounts are looked at while somebody wants to know, and
  /// while one of them is about to change.
  static const _calm = Duration(seconds: 30);
  static const _soon = Duration(seconds: 5);

  /// Creating a chat waits for the service.
  static const _createLimit = Duration(seconds: 60);

  /// Contacts can be many.
  static const _maxPeople = 16 * 1024 * 1024;

  @override
  ConfirmedBridge get bridge => _talk.bridge;

  @override
  SecretTrail get secretTrail => SecretTrail.none;

  // Status

  BridgeStatus _statusOf(ApiSelf self) => BridgeStatus(
    isReachable: true,
    logins: self.accounts.logins,
    asOf: _talk.now(),
    managementChat: self.managementChat,
  );

  @override
  Stream<BridgeStatus> get status => Stream.multi((listener) {
    listener.add(_status);
    if (_talk.isClosed) {
      unawaited(listener.close());
      return;
    }
    final news = _news.stream.listen(listener.add, onDone: listener.close);
    if (_listeners++ == 0) unawaited(_look());
    listener.onCancel = () {
      if (--_listeners == 0) _next?.cancel();
      unawaited(news.cancel());
    };
  });

  /// Looks at the bridge and says so to all who listen. The bridge does not
  /// tell by itself when something changes.
  Future<void> _look() async {
    if (_talk.isClosed) return;
    if (_isLooking) {
      // What is on its way can be older than the reason to look.
      _looksAgain = true;
      return;
    }
    _isLooking = true;
    _next?.cancel();
    try {
      final self = await _talk.self();
      _flows = self.flows;
      _status = _statusOf(self);
    } on Exception {
      // What was known stays, with its age.
      _status = BridgeStatus(
        isReachable: false,
        logins: _status.logins,
        asOf: _status.asOf,
        managementChat: _status.managementChat,
      );
    }
    _isLooking = false;
    if (_talk.isClosed) return;
    if (_looksAgain) {
      _looksAgain = false;
      return _look();
    }
    _news.add(_status);
    if (_listeners == 0 || _talk.isOther) return;
    final isChanging = _status.logins.any(
      (login) =>
          login.state == LoginState.connecting ||
          login.state == LoginState.importing,
    );
    _next = Timer(
      isChanging && _status.isReachable ? _soon : _calm,
      () => unawaited(_look()),
    );
  }

  @override
  Set<String> get actions => _offer.actions;

  @override
  Future<BridgeAbilities> abilities() async {
    await _guard(() async {
      _flows = (await _talk.self()).flows;
      _offer = await _talk.offer();
    });
    return BridgeAbilities(
      signInMethods: _talk.profile.methodsFor(_flows),
      actions: _offer.actions,
      accountNeeded: _offer.actions,
    );
  }

  /// Everything that goes wrong ends as a [BridgeFailure].
  Future<T> _guard<T>(
    Future<T> Function() body, {
    bool mayHaveHappened = false,
  }) async {
    if (_talk.isClosed) throw const BridgeFailure(FailReason.unreachable);
    try {
      return await body();
    } on Exception catch (problem) {
      throw _failureOf(problem, mayHaveHappened: mayHaveHappened);
    }
  }

  // Accounts

  @override
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  }) => _begin(
    () => ApiSignIn(
      _talk,
      method,
      looksLikeOwnKey: _looksLikeOwnKey,
      renew: renew,
    ),
    takeOver: takeOver,
  );

  @override
  Future<SignIn> check(LoginId login) => _begin(
    () => ApiSignIn.check(_talk, login, looksLikeOwnKey: _looksLikeOwnKey),
    takeOver: false,
  );

  Future<SignIn> _begin(
    ApiSignIn Function() make, {
    required bool takeOver,
  }) async {
    final running = _signIn;
    if (running != null && !running.isOver) {
      if (!takeOver) throw const BridgeFailure(FailReason.busy);
      await running.cancel();
    }
    if (_talk.isClosed) throw const BridgeFailure(FailReason.unreachable);
    if (!(_signIn?.isOver ?? true)) throw const BridgeFailure(FailReason.busy);
    final started = _signIn = make();
    unawaited(started.run());
    unawaited(started.whenOver.then((_) => _listeners > 0 ? _look() : null));
    return started;
  }

  @override
  Future<void> signOut(LoginId login) => _guard(() async {
    // For the bridge this word means every account.
    if (login.value == 'all') throw const BridgeFailure(FailReason.notFound);
    BridgeFailure? failure;
    try {
      await _talk.call(['logout', login.value], isPost: true);
    } on Exception catch (problem) {
      failure = _failureOf(problem, mayHaveHappened: true);
    }
    final AccountList after;
    try {
      after = await _talk.accounts();
    } on ApiLineBroken {
      throw failure ?? const BridgeFailure(FailReason.noAnswer);
    }
    if (_listeners > 0) unawaited(_look());
    if (after.isComplete && after[login] == null) return;
    throw failure ?? const BridgeFailure(FailReason.bridgeError);
  });

  // Actions

  bool _offers(String action) => _offer.actions.contains(action);

  /// One action of an account.
  Future<Json> _act(
    String action,
    LoginId login,
    List<String> path, {
    bool isPost = false,
    bool creates = false,
    Map<String, Object?>? body,
    int maxBytes = 512 * 1024,
  }) => _guard(() async {
    if (!_offers(action)) throw const BridgeFailure(FailReason.notSupported);
    try {
      return await _talk.call(
        path,
        isPost: isPost,
        query: {'login_id': login.value},
        body: body == null ? null : Secret(jsonEncode(body)),
        limit: creates ? _createLimit : const Duration(seconds: 30),
        maxBytes: maxBytes,
      );
    } on ApiRefusal catch (refusal) {
      // Both can also mean that the account is not signed in any more, and only
      // the list of accounts tells.
      final canBeAccount =
          refusal.code == 'M_NOT_FOUND' || refusal.code == 'M_FORBIDDEN';
      if (canBeAccount) {
        final state = (await _talk.accounts())[login]?.state;
        final isIn =
            state != null &&
            state != LoginState.signInAgain &&
            state != LoginState.signedOut;
        if (!isIn) throw const BridgeFailure(FailReason.notSignedIn);
      }
      rethrow;
    }
  }, mayHaveHappened: creates);

  @override
  late final PeopleSearch people = _People(this);

  @override
  GroupCreation? get groups =>
      _offers(BridgeAbility.createGroup) ? _Groups(this) : null;

  /// The API has no such parts.
  @override
  LinkJoining? get links => null;
  @override
  Communities? get communities => null;

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _next?.cancel();
    _talk.stop();
    unawaited(_news.close());
    final signIn = _signIn;
    if (signIn != null) {
      signIn.onClosed();
      // The code must not go on being valid. The line has its own limit.
      await signIn.cancel();
    }
    _talk.close();
  }
}

final class _People implements PeopleSearch {
  const _People(this._way);

  final ApiConnector _way;

  @override
  Future<List<BridgePerson>> contacts(LoginId login) async {
    final json = await _way._act(BridgeAbility.contacts, login, const [
      'contacts',
    ], maxBytes: ApiConnector._maxPeople);
    return _way._talk.reader.people(json['contacts']);
  }

  @override
  Future<List<BridgePerson>> search(LoginId login, String query) async {
    final json = await _way._act(
      BridgeAbility.search,
      login,
      const ['search_users'],
      isPost: true,
      body: {'query': query},
      maxBytes: ApiConnector._maxPeople,
    );
    return _way._talk.reader.people(json['results']);
  }

  @override
  Future<BridgePerson?> resolve(LoginId login, String identifier) async {
    try {
      final json = await _way._act(BridgeAbility.resolveIdentifier, login, [
        'resolve_identifier',
        identifier,
      ]);
      return _way._talk.reader.person(json) ??
          (throw const BridgeFailure(FailReason.notUnderstood));
    } on BridgeFailure catch (failure) {
      if (failure.reason == FailReason.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<String> startChat(LoginId login, String person) async {
    final json = await _way._act(
      BridgeAbility.createDm,
      login,
      ['create_dm', person],
      isPost: true,
      creates: true,
    );
    return _way._talk.reader.person(json)?.chat ??
        (throw const BridgeFailure(FailReason.notUnderstood));
  }
}

final class _Groups implements GroupCreation {
  _Groups(this._way)
    : needs = _way._offer.groupNeeds!,
      _type = _way._offer.groupType!;

  final ApiConnector _way;
  final String _type;

  @override
  final GroupNeeds needs;

  @override
  Future<CreatedGroup> create(
    LoginId login,
    List<String> people, {
    String? name,
  }) async {
    final server = _way.bridge.bot.substring(_way.bridge.bot.indexOf(':'));
    final title = name?.trim() ?? '';
    final max = needs.maxName;
    if (people.length < needs.minPeople ||
        people.any((id) => !id.startsWith('@') || !id.endsWith(server)) ||
        title.isEmpty && needs.name == GroupName.required ||
        title.isNotEmpty && needs.name == GroupName.none ||
        // The bridge counts bytes.
        max != null && utf8.encode(title).length > max) {
      throw const BridgeFailure(FailReason.wrongInput);
    }
    final json = await _way._act(
      BridgeAbility.createGroup,
      login,
      ['create_group', _type],
      isPost: true,
      creates: true,
      body: {
        'participants': people,
        if (title.isNotEmpty) 'name': {'name': title},
      },
    );
    return _way._talk.reader.group(json) ??
        (throw const BridgeFailure(FailReason.notUnderstood));
  }
}
