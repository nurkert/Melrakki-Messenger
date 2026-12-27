// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:matrix/matrix.dart' show UserId;

import 'matrix_client.dart';
import 'quiet.dart';

/// What the signed-in account can show to the API of a bridge.
final class MatrixApiTokens implements ApiTokens {
  MatrixApiTokens(this._client);

  final MatrixClient _client;

  @override
  String get user => _client.userID!;

  @override
  Future<IdentityToken> identity() => quietly(() async {
    final given = await _client.requestOpenIdToken(UserId(user), const {});
    return IdentityToken(
      Secret(given.accessToken),
      validFor: Duration(seconds: given.expiresIn.clamp(0, 24 * 60 * 60)),
    );
  });

  @override
  Future<Secret> access() =>
      quietly(() async => Secret(await _client.freshAccessToken()));
}
