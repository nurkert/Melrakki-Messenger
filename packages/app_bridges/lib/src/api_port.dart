// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';

enum ApiMethod { get, post }

/// One request to the API of a bridge. Never prints itself.
final class ApiRequest {
  const ApiRequest({
    required this.method,
    required this.address,
    required this.limit,
    required this.maxBytes,
    this.token,
    this.body,
    this.ended,
  });

  final ApiMethod method;
  final Uri address;

  /// What goes into the header `Authorization: Bearer`.
  final Secret? token;

  /// JSON.
  final Secret? body;

  /// For all of it, from the first byte sent to the last one received.
  final Duration limit;

  /// An answer that is longer is not read to its end.
  final int maxBytes;

  /// Once this completes, nobody waits for the answer any more.
  final Future<void>? ended;

  @override
  String toString() => 'ApiRequest(${method.name})';
}

final class ApiReply {
  const ApiReply(this.status, this.body);

  final int status;
  final String body;

  @override
  String toString() => 'ApiReply($status)';
}

/// There was no usable answer. Never says more, since addresses and answers can
/// hold what nobody else should see.
final class ApiLineBroken implements Exception {
  const ApiLineBroken({this.isSent = true, this.isTimeout = false});

  /// Whether the request can have arrived.
  final bool isSent;

  /// Whether only the time was over.
  final bool isTimeout;

  @override
  String toString() => 'ApiLineBroken';
}

/// The way to the API of a bridge. Whoever implements it knows HTTP; what uses
/// it does not.
abstract interface class ApiLine {
  /// Sends [request] once, over an encrypted connection only. It never follows
  /// a redirect but returns it as the answer, writes nothing to a log, and
  /// throws nothing but [ApiLineBroken].
  Future<ApiReply> send(ApiRequest request);

  /// Gives up whatever is still under way.
  void close();
}

/// Proves who the user is and gives no access to the Matrix account.
final class IdentityToken {
  const IdentityToken(this.value, {required this.validFor});

  final Secret value;
  final Duration validFor;
}

/// What the Matrix account can show to a bridge.
abstract interface class ApiTokens {
  /// The full Matrix ID.
  String get user;

  /// A new OpenID token of the user's server.
  Future<IdentityToken> identity();

  /// The access token of the account as it is now. Whoever holds it is signed
  /// in as the user, see `ApiRisk.accessToken`.
  Future<Secret> access();
}
