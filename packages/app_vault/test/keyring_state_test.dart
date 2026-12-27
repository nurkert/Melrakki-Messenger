// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_vault/src/keys/keyring_state.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Secret Service, as far as it is asked. Notes everything that is asked.
class Service extends DBusObject {
  Service(this.keyring, this.asked)
    : super(DBusObjectPath('/org/freedesktop/secrets'));

  final String keyring;
  final List<String> asked;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    asked.add('${call.interface}.${call.name}');
    return DBusMethodSuccessResponse([DBusObjectPath(keyring)]);
  }
}

class Collection extends DBusObject {
  Collection(super.path, this.asked);

  final List<String> asked;
  Future<DBusMethodResponse> Function() isLocked = () async =>
      DBusGetPropertyResponse(const DBusBoolean(true));

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) {
    asked.add('$interface.$name');
    return isLocked();
  }
}

void main() {
  test(
    'the keyring is asked whether it is open, and for nothing else',
    () async {
      final folder = Directory.systemTemp.createTempSync('bus-');
      final server = DBusServer();
      final address = await server.listenAddress(DBusAddress.unix(dir: folder));
      DBusClient connect() =>
          DBusClient(address, authClient: DBusAuthClient(uid: '1'));
      // Nobody answers there.
      expect(await isKeyringOpen(session: connect()), isFalse);

      final asked = <String>[];
      const path = '/org/freedesktop/secrets/collection/login';
      final system = connect();
      await system.requestName('org.freedesktop.secrets');
      final none = Service('/', asked);
      await system.registerObject(none);
      expect(await isKeyringOpen(session: connect()), isFalse);
      await system.unregisterObject(none);

      await system.registerObject(Service(path, asked));
      final login = Collection(DBusObjectPath(path), asked);
      await system.registerObject(login);
      expect(await isKeyringOpen(session: connect()), isFalse);
      login.isLocked = () async =>
          DBusGetPropertyResponse(const DBusBoolean(false));
      expect(await isKeyringOpen(session: connect()), isTrue);
      login.isLocked = () async => DBusMethodErrorResponse.failed();
      expect(await isKeyringOpen(session: connect()), isFalse);
      login.isLocked = () => Future.delayed(
        const Duration(seconds: 4),
        () => DBusGetPropertyResponse(const DBusBoolean(false)),
      );
      final patience = Stopwatch()..start();
      expect(await isKeyringOpen(session: connect()), isFalse);
      expect(patience.elapsed, lessThan(const Duration(seconds: 4)));
      expect(asked.toSet(), {
        'org.freedesktop.Secret.Service.ReadAlias',
        'org.freedesktop.Secret.Collection.Locked',
      });
      await system.close();
      await server.close();
      folder.deleteSync(recursive: true);
    },
    skip: Platform.isWindows ? 'no Unix sockets' : null,
  );

  test('without a bus there is none', () async {
    final bus = DBusClient(DBusAddress.unix(path: '/nonexistent/session'));
    expect(await isKeyringOpen(session: bus), isFalse);
  });
}
