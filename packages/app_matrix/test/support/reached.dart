// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:http/http.dart' as http;

import 'bot_talk.dart' show Entries, goThrough;
import 'bridge.dart';
import 'homeserver.dart';

/// Whether server/with_bridge.py has started a bridge that does not sign its
/// device.
final bridgeIsUnsigned = Platform.environment['BRIDGE_SELF_SIGN'] == 'false';

/// The person at the invented service. Repeats what the bridge has read.
const repeater = '@example_15550111:matrix.test';

/// Signs [account] in at the invented service, and returns the private chat
/// with [repeater] that the bridge makes. The user confirms no bridge by this:
/// what is needed for the way there is thrown away again.
Future<String> openRepeater(
  MatrixAccount account,
  ProfileBook book, {
  String person = '15550111',
}) async {
  final bridge = await bridgeFor(account.identity!.userId);
  final address = ApiAddress(
    bridgeApi!,
    isNamedByServer: true,
    allowLoopback: true,
  );
  final opening = await openApi(
    bridge: bridge,
    address: address,
    profile: book['example']!,
    line: WatchedLine(),
    tokens: account.apiTokens,
    holds: () => true,
    looksLikeOwnKey: (_) => false,
    hasPasskeys: false,
    consent: ApiConsent(
      bridge: bridge.id,
      bot: bridge.bot,
      address: address.value,
      risks: const {ApiRisk.newAddress},
    ),
  );
  final way = (opening as ApiOpened).connector;
  try {
    final done = await goThrough(
      await way.signIn(const SignInMethod(id: 'phone', kind: SignInKind.phone)),
      Entries(DateTime.now().microsecondsSinceEpoch % 10000000),
    );
    final chat = await way.people!.startChat(
      (done as SignInDone).login.id,
      person,
    );
    await eventually(
      'the chat',
      () async => account.chats.any((c) => c.id == chat) ? true : null,
    );
    return chat;
  } finally {
    await way.close();
  }
}

/// Changes a line in the configuration of the bridge and starts it again.
Future<void> setUpBridge(String key, String value) async {
  final container = Platform.environment['BRIDGE_CONTAINER']!;
  final done = await Process.run('docker', [
    ...['exec', container, 'sh', '-c'],
    "sed -i 's/^\\( *$key:\\) .*/\\1 $value/' /data/config.yaml && "
        "grep -c '^ *$key: $value\$' /data/config.yaml",
  ]);
  if ('${done.stdout}'.trim() != '1') {
    throw StateError('$key: ${done.stdout}${done.stderr}');
  }
  await restartBridge();
}

/// The devices of the bot with their fingerprints, asked for in the database of
/// the bridge with the words that the app gives to whoever runs it.
Future<Map<String, String>> askBridgeForItsDevices([
  String bot = exampleBot,
]) async => {
  for (final line in (await _inBridgeDatabase(
    BridgeSettings.askFingerprint(bot)!,
  )).split('\n'))
    if (line.split('|') case [final device, final key]) device: key,
};

/// Somebody has a device with the same ID as the bridge, which has seen it.
Future<void> imitateBridgeDevice(String user, String device) =>
    _inBridgeDatabase(
      'INSERT INTO crypto_device (user_id, device_id, identity_key, '
      'signing_key, trust, deleted, name) '
      "VALUES ('$user', '$device', 'x', 'y', 0, false, '');",
    );

Future<void> forgetDevicesOf(String user) =>
    _inBridgeDatabase("DELETE FROM crypto_device WHERE user_id = '$user';");

Future<String> _inBridgeDatabase(String query) async {
  final container = Platform.environment['BRIDGE_CONTAINER']!;
  final done = await Process.run('docker', [
    ...['exec', container.replaceFirst('-simulated-', '-postgres-')],
    ...['psql', '-U', 'synapse', '-d', 'simulated', '-At', '-c'],
    query,
  ]);
  if (done.exitCode != 0) throw StateError('${done.stderr}');
  return '${done.stdout}'.trim();
}

/// Sends [content] into [chat] as [ghost], as whoever runs the server can.
Future<void> sendAsGhost(
  String chat,
  String ghost,
  Map<String, Object?> content,
) async {
  final done = await Process.run('docker', [
    ...['exec', Platform.environment['BRIDGE_CONTAINER']!],
    ...['sed', '-n', r's/^ *as_token: *"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p'],
    '/data/config.yaml',
  ]);
  final token = '${done.stdout}'.trim().split('\n').first;
  final answer = await http.put(
    Uri.parse(
      '$homeserver/_matrix/client/v3/rooms/${Uri.encodeComponent(chat)}'
      '/send/m.room.encrypted/${DateTime.now().microsecondsSinceEpoch}',
    ).replace(queryParameters: {'user_id': ghost}),
    headers: {'authorization': 'Bearer $token'},
    body: jsonEncode(content),
  );
  if (answer.statusCode != 200) throw StateError(answer.body);
}
