// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:dbus/dbus.dart';

/// Whether the keyring of Linux answers without asking the person for its
/// password: there is one, and it is open. Asks the Secret Service only for
/// these two facts, which it says without a question.
///
/// False also inside a sandbox that may not talk to the service.
Future<bool> isKeyringOpen({DBusClient? session}) async {
  const service = 'org.freedesktop.secrets';
  const interface = 'org.freedesktop.Secret';
  final bus = session ?? DBusClient.session();
  Future<bool> ask() async {
    final answer = await bus.callMethod(
      destination: service,
      path: DBusObjectPath('/org/freedesktop/secrets'),
      interface: '$interface.Service',
      name: 'ReadAlias',
      values: const [DBusString('default')],
      replySignature: DBusSignature('o'),
      allowInteractiveAuthorization: false,
    );
    final keyring = answer.returnValues.single.asObjectPath();
    // There is none yet, and storing something would ask for its password.
    if (keyring.value == '/') return false;
    final object = DBusRemoteObject(bus, name: service, path: keyring);
    final isLocked = await object.getProperty(
      '$interface.Collection',
      'Locked',
      signature: DBusSignature('b'),
    );
    return !isLocked.asBoolean();
  }

  try {
    return await ask().timeout(const Duration(seconds: 2));
  } catch (_) {
    return false; // No bus, no service, or one that does not answer.
  } finally {
    await bus.close();
  }
}
