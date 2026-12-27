// SPDX-License-Identifier: AGPL-3.0-or-later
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
Future<Map<String, String>> askBridgeForItsDevices() async {
  final container = Platform.environment['BRIDGE_CONTAINER']!;
  final done = await Process.run('docker', [
    ...['exec', container.replaceFirst('-simulated-', '-postgres-')],
    ...['psql', '-U', 'synapse', '-d', 'simulated', '-At', '-c'],
    BridgeSettings.askFingerprint(exampleBot),
  ]);
  if (done.exitCode != 0) throw StateError('${done.stderr}');
  return {
    for (final line in '${done.stdout}'.trim().split('\n'))
      line.split('|').first: line.split('|').last,
  };
}
