// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' hide Client;
import 'package:http/http.dart' as http show Client;
import 'package:matrix/matrix.dart' show DeviceKeys;

import '../support/homeserver.dart';
import '../support/storage.dart';

/// The list of devices is loaded anew at any moment, also while a new device
/// notes what a comparison has proven.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  test('devices loaded meanwhile do not undo a comparison', () async {
    final storages = <Storage>[];
    final accounts = <MatrixAccount>[];
    final line = _HeldLine();
    addTearDown(() async {
      for (final account in accounts) {
        await account.close();
      }
      for (final storage in storages) {
        storage.delete();
      }
    });
    final name = await register('alice');
    Future<MatrixAccount> signIn() async {
      final storage = await Storage.temporary();
      storages.add(storage);
      final account = await storage.openAccount(httpClient: line);
      accounts.add(account);
      await account.signInAs(name);
      await account.reaches(AccountState.online);
      return account;
    }

    final first = await signIn();
    await first.createIdentity();
    final ends = <String>[];
    for (var round = 0; round < 4; round++) {
      final second = await signIn();
      await second.ownIdentity.shows(
        (s) => s.state == IdentityState.unconfirmed && s.hasOtherDevices,
      );
      final asked = first.ownIdentity.requests.first;
      final started = await second.ownIdentity.compareDevice();
      final request = await asked;
      await request.accept();
      await started.reaches(ComparisonState.comparing);
      await request.reaches(ComparisonState.comparing);

      final client = second.sdkClient! as MatrixClient;
      var isOver = false;
      // The database has other work, so storing takes its time.
      final work = () async {
        while (!isOver) {
          await client.store.transaction(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }();
      // The new list comes when the first of both keys is noted.
      final answer = line.held = Completer<void>();
      final loading = client.updateUserDeviceKeys(
        additionalUsers: {client.userID!},
      );
      unawaited(() async {
        final other = first.sdkClient!.deviceID;
        while (!isOver &&
            !(client
                    .userDeviceKeys[client.userID]
                    ?.deviceKeys[other]
                    ?.directVerified ??
                false)) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        answer.complete();
      }());
      await request.answer(isSame: true);
      await started.answer(isSame: true);
      for (final side in [started, request]) {
        await until<ComparisonState>(
          side.states,
          () => side.state,
          (s) => const {
            ComparisonState.confirmed,
            ComparisonState.mismatch,
            ComparisonState.cancelled,
          }.contains(s),
        );
      }
      isOver = true;
      await work;
      await loading;
      ends.add('${started.state.name} ${request.state.name}');
      if (request.asksOwner) await request.setOwner(isMine: true);
      await second.close();
      accounts.remove(second);
    }
    expect(ends, everyElement('confirmed confirmed'));

    // Trust that is taken away from one object is taken from the device.
    final client = first.sdkClient!;
    DeviceKeys now() => client.userDeviceKeys[client.userID]!.deviceKeys.values
        .firstWhere((device) => device.deviceId != client.deviceID);
    final held = now();
    expect(held.directVerified, isTrue);
    await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
    expect(now(), isNot(same(held)));
    await held.setVerified(false, false);
    expect(now().directVerified, isFalse);
    await held.setBlocked(true);
    expect(now().blocked, isTrue);
  });
}

/// Holds back the next answer about devices.
final class _HeldLine extends BaseClient {
  final _inner = http.Client();
  Completer<void>? held;

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    if (!request.url.path.endsWith('/keys/query')) return _inner.send(request);
    final answer = held;
    held = null;
    final response = await _inner.send(request);
    await answer?.future;
    return response;
  }

  /// Both devices use it, so it stays when one of them goes.
  @override
  void close() {}
}
