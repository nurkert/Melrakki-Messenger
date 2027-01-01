// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';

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
) => _asBridge(
  ghost,
  '/_matrix/client/v3/rooms/$chat/send/m.room.encrypted/'
  '${DateTime.now().microsecondsSinceEpoch}',
  content,
);

/// Calls the [ghost] of the bridge [name], as the bridge does when it hears of
/// another name at the service. Completes once that stands in every chat of
/// theirs on the server.
///
/// Synapse answers before that, and renames the member in a task of its own. A
/// task that comes while it looks for others waits for the next look, which can
/// be a minute later.
Future<void> callGhost(String ghost, String name) async {
  await _asBridge(ghost, '/_matrix/client/v3/profile/$ghost/displayname', {
    'displayname': name,
  });
  final end = DateTime.now().add(const Duration(seconds: 90));
  while (!await _isCalled(ghost, name)) {
    if (DateTime.now().isAfter(end)) {
      throw StateError('The server did not call $ghost $name');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<bool> _isCalled(String ghost, String name) async {
  final all = await _asBridge(ghost, '/_matrix/client/v3/joined_rooms');
  for (final room in all['joined_rooms']! as List) {
    final member = await _asBridge(
      ghost,
      '/_matrix/client/v3/rooms/$room/state/m.room.member/$ghost',
    );
    if (member['displayname'] != name) return false;
  }
  return true;
}

/// Calls the private chat [room] so. The bridge does that together with
/// [callGhost], as long as `private_chat_portal_meta` is on.
Future<void> callChat(String bot, String room, String name) => _asBridge(
  bot,
  '/_matrix/client/v3/rooms/$room/state/m.room.name/',
  {'name': name},
);

/// What the bridge signs in with at the server.
final Future<String> _bridgeToken = () async {
  final container = Platform.environment['BRIDGE_CONTAINER']!;
  final done = await Process.run('docker', [
    ...['exec', container, 'sh', '-c'],
    r"sed -n 's/^ *as_token: *//p' /data/config.yaml | tr -d '\042\047'",
  ]);
  return '${done.stdout}'.trim();
}();

/// Puts [body] at [path], or only asks for what is there without one.
Future<Map<String, Object?>> _asBridge(
  String user,
  String path, [
  Map<String, Object?>? body,
]) async {
  final token = await _bridgeToken;
  final client = HttpClient();
  try {
    final request = await client.openUrl(
      body == null ? 'GET' : 'PUT',
      Uri.parse(homeserver!)
          .replace(path: path, queryParameters: {'user_id': user}),
    );
    request.headers.set('authorization', 'Bearer $token');
    if (body != null) request.write(jsonEncode(body));
    final answer = await request.close();
    final said = await utf8.decodeStream(answer);
    if (answer.statusCode != 200) throw StateError('${answer.statusCode}');
    return jsonDecode(said) as Map<String, Object?>;
  } finally {
    client.close();
  }
}
