// SPDX-License-Identifier: AGPL-3.0-or-later
import 'links.dart';
import 'oauth.dart';

/// What a sign-in brought, whichever way it went.
final class NewSession {
  const NewSession({
    required this.userId,
    required this.deviceId,
    required this.token,
    this.expiresAt,
    this.refresh,
    this.oauth,
  });

  NewSession.withOAuth({
    required this.userId,
    required this.deviceId,
    required OAuthTokens tokens,
    required String clientId,
    required Uri revocation,
  }) : token = tokens.access,
       expiresAt = tokens.expiresAt,
       refresh = tokens.refresh,
       oauth = (clientId: clientId, revocation: revocation);

  /// From the answer of a server to a password. Null if that is no session.
  static NewSession? maybeFrom(Map<String, Object?> json) => switch (json) {
    {
      'user_id': final String user,
      'device_id': final String device,
      'access_token': final String token,
    }
        when isUserId(user) && device.isNotEmpty && token.isNotEmpty =>
      NewSession(
        userId: user,
        deviceId: device,
        token: token,
        refresh: switch (json['refresh_token']) {
          final String refresh when refresh.isNotEmpty => refresh,
          _ => null,
        },
        expiresAt: endAfter(json['expires_in_ms']),
      ),
    _ => null,
  };

  /// When something ends that a server gives for so many [milliseconds].
  static DateTime? endAfter(Object? milliseconds) => milliseconds is num
      ? DateTime.now().add(
          Duration(milliseconds: milliseconds.clamp(0, 1 << 41).toInt()),
        )
      : null;

  final String userId;
  final String deviceId;
  final String token;

  /// Null for a [token] without an end.
  final DateTime? expiresAt;

  /// Brings the next [token].
  final String? refresh;

  /// Null for a session that the Matrix server itself began.
  final ({String clientId, Uri revocation})? oauth;
}
