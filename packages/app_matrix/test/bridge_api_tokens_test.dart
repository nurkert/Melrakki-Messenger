// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show Secret;
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';

const _path = '/user/%40alice%3Aexample.test/openid/request_token';

/// What the account shows to the API of a bridge.
void main() {
  late FakeServer server;
  late Storage storage;
  late MatrixAccount account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    account = await storage.openAccount(httpClient: server);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  String text(Secret secret) => secret.use((value) => value);

  test('an OpenID token is a new one each time, with its end', () async {
    await account.signInTo(server);
    var made = 0;
    server.overrides[_path] = (_) => (
      200,
      {
        'access_token': 'invented-${++made}',
        'expires_in': made == 1 ? 3600 : -5,
        'matrix_server_name': 'example.test',
        'token_type': 'Bearer',
      },
    );
    final tokens = account.apiTokens;
    expect(tokens.user, '@alice:example.test');
    final first = await tokens.identity();
    expect(text(first.value), 'invented-1');
    expect(first.validFor, const Duration(hours: 1));
    final second = await tokens.identity();
    expect(text(second.value), 'invented-2');
    expect(second.validFor, Duration.zero);
  });

  test('a refusal says nothing of what the server wrote', () async {
    await account.signInTo(server);
    server.overrides[_path] = (_) =>
        (403, {'errcode': 'M_FORBIDDEN', 'error': 'invented-secret'});
    await expectLater(
      account.apiTokens.identity(),
      throwsA(
        isA<AccountException>().having(
          (error) => '$error ${jsonEncode('${error.failure}')}',
          'text',
          isNot(contains('invented-secret')),
        ),
      ),
    );
  });

  test('the access token is the one of the session', () async {
    await account.signInTo(server);
    expect(
      text(await account.apiTokens.access()),
      account.sdkClient!.accessToken,
    );
  });

  test('without a session there is none', () {
    expect(() => account.apiTokens, throwsA(isA<AccountException>()));
  });
}
