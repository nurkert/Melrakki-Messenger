// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;

import 'secure_http.dart';

/// An answer of a server, whatever it says.
final class ServerAnswer {
  const ServerAnswer(this.status, this.json);

  final int status;

  /// Empty if it was none.
  final Map<String, Object?> json;

  bool get isYes => status == 200;

  /// What went wrong, as Matrix names it. Never shown.
  String get code => switch (json['errcode']) {
    final String code => code,
    _ => '',
  };

  /// Whether it does not know what it was asked.
  bool get isUnknown =>
      code == 'M_UNRECOGNIZED' ||
      (status == 404 || status == 405) && json.isEmpty;

  /// Why it said no, without a word of its own.
  AccountException get refusal {
    if (code == 'M_LIMIT_EXCEEDED' || status == 429) {
      return AccountException(AccountFailure.tooManyAttempts, null, _wait);
    }
    // What was asked may have happened all the same.
    if (status >= 500) {
      return const AccountException(AccountFailure.unreachable);
    }
    return switch (code) {
      'M_USER_IN_USE' => const AccountException.refused(
        RefusalReason.nameTaken,
      ),
      'M_INVALID_USERNAME' || 'M_EXCLUSIVE' => const AccountException.refused(
        RefusalReason.nameNotAllowed,
      ),
      'M_WEAK_PASSWORD' => const AccountException.refused(
        RefusalReason.weakPassword,
      ),
      final code when code.startsWith('M_PASSWORD_') =>
        const AccountException.refused(RefusalReason.weakPassword),
      'M_THREEPID_IN_USE' => const AccountException.refused(
        RefusalReason.mailTaken,
      ),
      'M_THREEPID_DENIED' => const AccountException.refused(
        RefusalReason.mailNotAllowed,
      ),
      'M_USER_LOCKED' || 'M_USER_SUSPENDED' || 'M_USER_DEACTIVATED' =>
        const AccountException.refused(RefusalReason.accountLocked),
      'M_USER_AWAITING_APPROVAL' => const AccountException.refused(
        RefusalReason.awaitsApproval,
      ),
      'M_FORBIDDEN' => const AccountException.refused(RefusalReason.notAllowed),
      _ => const AccountException(AccountFailure.refused),
    };
  }

  Duration? get _wait => switch (json['retry_after_ms']) {
    final num ms when ms.isFinite && ms > 0 => Duration(
      milliseconds: ms.clamp(1000, 24 * 60 * 60 * 1000).toInt(),
    ),
    _ => null,
  };
}

/// Asks one server before there is a session. Without the SDK, whose errors
/// neither tell the status nor how long to wait.
final class ServerTalk {
  ServerTalk(SecureHttpClient network, this.server) : _network = network.brief;

  static const _patience = Duration(seconds: 30);

  final SecureHttpClient _network;
  final Uri server;

  bool accepts(Uri page) =>
      _network.accepts(page) && page.host.isNotEmpty && page.userInfo.isEmpty;

  /// The server's own address decides where it goes. No redirect is followed.
  Future<ServerAnswer> get(String path, [Map<String, String>? query]) =>
      _send(http.Request('GET', _at(path, query)));

  Future<ServerAnswer> post(String path, Map<String, Object?> body) => _send(
    http.Request('POST', _at(path))
      ..headers['content-type'] = 'application/json'
      ..bodyBytes = utf8.encode(jsonEncode(body)),
  );

  Uri _at(String path, [Map<String, String>? query]) => server.resolveUri(
    Uri(path: '/_matrix/client/$path', queryParameters: query),
  );

  Future<ServerAnswer> _send(http.Request request) async {
    final response = await _network
        .send(request)
        .then(http.Response.fromStream)
        .timeout(_patience);
    Map<String, Object?> json;
    try {
      json =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>;
    } catch (_) {
      // Half an answer, or a page of something in between.
      if (response.statusCode == 200) {
        throw const AccountException(AccountFailure.unreachable);
      }
      json = const {};
    }
    return ServerAnswer(response.statusCode, json);
  }
}
