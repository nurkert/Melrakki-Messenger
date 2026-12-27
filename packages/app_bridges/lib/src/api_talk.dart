// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'account_list.dart';
import 'api_address.dart';
import 'api_consent.dart';
import 'api_port.dart';
import 'api_reader.dart';
import 'bot_profile.dart';
import 'bridge_registry.dart' show BridgeRegistry, ConfirmedBridge;
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'secret_cover.dart';

/// The bridge on the user's own server takes only the access token, and the
/// user has not agreed to that.
final class AccessTokenWanted implements Exception {
  const AccessTokenWanted();
}

typedef _Token = ({Secret value, DateTime? until, bool isAccess});

/// Requests to the API of one confirmed bridge. Sends nothing without the
/// consent for it, nothing to an address that names another bot, and nothing
/// once the bridge is not what the user has confirmed any more.
final class ApiTalk {
  ApiTalk({
    required this.bridge,
    required this.address,
    required this.consent,
    required this.holds,
    required this.profile,
    required this.hasPasskeys,
    required this._line,
    required this._tokens,
    required this.now,
  });

  final ConfirmedBridge bridge;
  final ApiAddress address;
  final ApiConsent? consent;

  /// Whether the user has confirmed [bridge] as it is now, see
  /// [BridgeRegistry.holds].
  final bool Function() holds;
  final BotProfile profile;
  final bool hasPasskeys;
  final ApiLine _line;
  final ApiTokens _tokens;
  final DateTime Function() now;

  /// What was entered in the sign-in that runs.
  final cover = SecretCover();

  static const _limit = Duration(seconds: 25);
  static const _tokenLimit = Duration(seconds: 30);

  /// How long the bot behind the address counts as checked.
  static const _checkAge = Duration(minutes: 1);

  /// A token that ends sooner is not used any more.
  static const _tokenMargin = Duration(minutes: 2);
  static const _small = 512 * 1024;

  final _closed = Completer<void>();

  /// What stops as soon as everything is closed. Each goes with its answer,
  /// since this can stay open for days.
  final _open = <Completer<void>>{};
  bool get isClosed => _closed.isCompleted;

  /// Set once the address has named another bot.
  bool get isOther => _isOther;
  bool _isOther = false;
  DateTime? _checkedAt;
  Future<void>? _checking;

  /// Null while nobody knows which the bridge speaks.
  int? _version;
  int get version => _version ?? 3;
  _Token? _token;
  Future<_Token>? _fetching;
  bool _usesAccess = false;

  static String _serverOf(String id) => id.substring(id.indexOf(':') + 1);

  late final reader = ApiReader(
    profile,
    server: _serverOf(bridge.bot),
    clean: cover.clean,
    cleanName: cover.cleanName,
    hasPasskeys: hasPasskeys,
  );

  /// Whether bot and address both belong to the user's own server.
  late final bool isOwn =
      _serverOf(bridge.bot) == _serverOf(_tokens.user) &&
      address.belongsTo(_serverOf(_tokens.user));

  bool _isAgreed(ApiRisk risk) =>
      consent?.covers(bridge, address, risk) ?? false;

  /// What the user still has to agree to before the first request.
  Set<ApiRisk> get openRisks => {
    if (!_isAgreed(ApiRisk.newAddress)) ApiRisk.newAddress,
    if (!isOwn && !_isAgreed(ApiRisk.identityTokenOutside))
      ApiRisk.identityTokenOutside,
  };

  /// Asks the bridge who it is. Whoever answers with another bot or service is
  /// not asked anything again.
  Future<ApiSelf> self() async {
    final json = await _whoami();
    final self = reader.self(json);
    if (self == null) throw const BridgeFailure(FailReason.notUnderstood);
    final known = profile.service == null
        ? const <String>{}
        : profile.signs.protocols;
    final isOtherService =
        known.isNotEmpty &&
        self.networks.isNotEmpty &&
        known.intersection(self.networks).isEmpty;
    if (self.bot != bridge.bot || isOtherService) {
      _isOther = true;
      _token = null;
      throw const BridgeFailure(FailReason.otherBridge);
    }
    _checkedAt = now();
    return self;
  }

  Future<Json> _whoami() async {
    if (_version != 3) {
      try {
        final json = await _call(const ['whoami'], version: 4, isCheck: true);
        _version = 4;
        return json;
      } on ApiRefusal catch (refusal) {
        if (!refusal.isUnknownCall) rethrow;
      }
    }
    final json = await _call(const ['whoami'], version: 3, isCheck: true);
    _version = 3;
    return json;
  }

  /// The accounts as they are now. Looking does no harm, so one lost answer is
  /// not the end.
  Future<AccountList> accounts() async {
    for (var tries = 1; ; tries++) {
      try {
        return (await self()).accounts;
      } on ApiLineBroken {
        if (isClosed || tries == 3) rethrow;
      }
      await Future.any([
        Future<void>.delayed(Duration(seconds: tries)),
        _closed.future,
      ]);
    }
  }

  Future<ApiOffer> offer() async {
    try {
      return reader.offer(await call(const ['capabilities']));
    } on ApiRefusal catch (refusal) {
      // Older ones do not know the question.
      if (refusal.isUnknownCall) return const ApiOffer();
      rethrow;
    }
  }

  /// One request. Throws an [ApiRefusal], an [ApiLineBroken] or a
  /// [BridgeFailure], and never says more than these do.
  ///
  /// Most calls exist in v3 only, also at a bridge that speaks v4. Right before
  /// it leaves, [isWanted] is asked once more. [hasEntry] says that [body] holds
  /// something the user has entered. With [isLast] it may still go out while
  /// everything is being closed.
  Future<Json> call(
    List<String> path, {
    int version = 3,
    Map<String, String> query = const {},
    Secret? body,
    Duration limit = _limit,
    int maxBytes = _small,
    Future<void>? ended,
    bool Function()? isWanted,
    bool isLast = false,
    bool isPost = false,
    bool hasEntry = false,
  }) => _call(
    path,
    version: version,
    query: query,
    body: body,
    isPost: isPost,
    limit: limit,
    maxBytes: maxBytes,
    ended: ended,
    isWanted: isWanted,
    isLast: isLast,
    hasEntry: hasEntry,
  );

  Future<Json> _call(
    List<String> path, {
    required int version,
    Map<String, String> query = const {},
    Secret? body,
    bool isPost = false,
    Duration limit = _limit,
    int maxBytes = _small,
    Future<void>? ended,
    bool Function()? isWanted,
    bool isLast = false,
    bool isCheck = false,
    bool hasEntry = false,
  }) async {
    // They would turn into another address.
    if (path.any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const BridgeFailure(FailReason.wrongInput);
    }
    var isRenewed = false;
    while (true) {
      // At the very end there is no time for it.
      if (!isCheck && !isClosed) {
        // An entry goes only to a bot that has just said its name.
        if (hasEntry) _checkedAt = null;
        try {
          await _check();
        } on ApiLineBroken {
          // That was the check. The call itself has not left.
          throw const ApiLineBroken(isSent: false);
        }
      }
      // Nothing is even asked for, and asking can take a while.
      _requireHold();
      final token = await _currentToken();
      _requireHold();
      if (_isOther) throw const BridgeFailure(FailReason.otherBridge);
      if (isClosed && !isLast) throw const ApiLineBroken(isSent: false);
      if (!(isWanted?.call() ?? true)) {
        throw const BridgeFailure(FailReason.cancelled);
      }
      final over = Completer<void>();
      if (!isLast) _open.add(over);
      void end() => over.isCompleted ? null : over.complete();
      unawaited(ended?.then((_) => end()));
      final reply = await _send(
        ApiRequest(
          method: isPost ? ApiMethod.post : ApiMethod.get,
          address: address.call(version, path, {
            'user_id': _tokens.user,
            ...query,
          }),
          token: token.value,
          body: body,
          limit: limit,
          maxBytes: maxBytes,
          ended: over.future,
        ),
      ).whenComplete(() => _open.remove(over));
      try {
        return _read(reply);
      } on ApiRefusal catch (refusal) {
        if (!refusal.isAboutToken) rethrow;
      }
      // Nothing behind the door has seen the request.
      _checkedAt = null;
      if (_token?.value == token.value) _token = null;
      if (!isRenewed) {
        isRenewed = true;
        continue;
      }
      if (token.isAccess || !isOwn) {
        throw const BridgeFailure(FailReason.notAllowed);
      }
      if (!_isAgreed(ApiRisk.accessToken)) throw const AccessTokenWanted();
      _usesAccess = true;
      isRenewed = false;
    }
  }

  /// Also for the last request: a cancel carries a token too.
  void _requireHold() {
    if (!holds()) throw const BridgeFailure(FailReason.notConfirmed);
  }

  /// Makes sure that the confirmed bot is still behind the address.
  Future<void> _check() async {
    if (_checkedAt case final checkedAt?) {
      final age = now().difference(checkedAt);
      // The clock can have been set back.
      if (!age.isNegative && age < _checkAge) return;
    }
    await (_checking ??= self().whenComplete(() => _checking = null));
  }

  Future<_Token> _currentToken() async {
    if (openRisks.isNotEmpty) {
      // Nobody gets here: opening asks first.
      throw const BridgeFailure(FailReason.notAllowed);
    }
    final token = _token;
    if (token != null &&
        token.isAccess == _usesAccess &&
        !(token.until?.isBefore(now()) ?? false)) {
      return token;
    }
    return _fetching ??= _fetchToken().whenComplete(() => _fetching = null);
  }

  Future<_Token> _fetchToken() async {
    try {
      if (_usesAccess) {
        final access = await _tokens.access().timeout(_tokenLimit);
        // It can be renewed at any time, so it is asked for every time.
        return (value: access, until: now(), isAccess: true);
      }
      final asked = now();
      final token = await _tokens.identity().timeout(_tokenLimit);
      final margin = token.validFor > _tokenMargin * 2
          ? _tokenMargin
          : token.validFor ~/ 2;
      return _token = (
        value: token.value.use((text) => Secret('openid:$text')),
        until: asked.add(token.validFor - margin),
        isAccess: false,
      );
      // Whatever it is, it can hold the token or an address.
    } catch (_) {
      throw const ApiLineBroken(isSent: false);
    }
  }

  Future<ApiReply> _send(ApiRequest request) async {
    try {
      // The line has the same limit; this is for one that does not keep to it.
      return await _line
          .send(request)
          .timeout(request.limit + const Duration(seconds: 5));
    } on ApiLineBroken catch (broken) {
      _forgetCheck(isTimeout: broken.isTimeout);
      rethrow;
    } on TimeoutException {
      throw const ApiLineBroken(isTimeout: true);
    } catch (_) {
      _forgetCheck();
      throw const ApiLineBroken();
    }
  }

  /// Another program can stand behind the address after a break.
  void _forgetCheck({bool isTimeout = false}) {
    _checkedAt = null;
    if (!isTimeout) _version = null;
  }

  Json _read(ApiReply reply) {
    final ApiReply(:status, :body) = reply;
    final json = ApiReader.object(body);
    if (status >= 200 && status < 300) {
      if (json != null) return json;
      throw const BridgeFailure(FailReason.notUnderstood);
    }
    final refusal = reader.refusal(status, json);
    if (refusal.code != null || const {401, 403, 429}.contains(status)) {
      throw refusal;
    }
    // Not the words of a bridge. A program in front of it can say so for a
    // moment; anything else, also a redirect, means that there is none.
    _forgetCheck();
    if (status >= 500) throw const ApiLineBroken();
    throw const BridgeFailure(FailReason.unreachable);
  }

  /// Ends all requests except a last one.
  void stop() {
    if (isClosed) return;
    _closed.complete();
    for (final over in _open) {
      if (!over.isCompleted) over.complete();
    }
  }

  void close() {
    stop();
    _token = null;
    cover.forget();
    _line.close();
  }
}
