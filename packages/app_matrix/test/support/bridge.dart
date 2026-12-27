// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';

import 'homeserver.dart';

/// Set by server/with_bridge.py.
final bridgeApi = Platform.environment['BRIDGE_API'];
final _container = Platform.environment['BRIDGE_CONTAINER'];

const exampleBot = '@examplebot:matrix.test';

/// The profiles of the app and the one of the invented service.
ProfileBook testProfiles() {
  const package = '../app_bridges';
  return ProfileBook.read(
    {
      for (final file in Directory('$package/profiles').listSync())
        if (file.path.endsWith('.json') && !file.path.endsWith('schema.json'))
          file.uri.pathSegments.last: (file as File).readAsStringSync(),
    },
    added: {
      'example.json': File('$package/test/data/example.json')
          .readAsStringSync(),
    },
  );
}

/// A confirmed bridge, all in one place.
Future<ConfirmedBridge> bridgeFor(
  String account, {
  String bot = exampleBot,
}) async => ConfirmedBridge(
  id: const BridgeId('bridge-1'),
  account: account,
  bot: bot,
  service: const ServiceId('example'),
  confirmedAt: DateTime(2026),
);

/// Everything that the bridge has written to its log.
Future<String> bridgeLog() async {
  final done = await Process.run('docker', ['logs', _container!]);
  return '${done.stdout}${done.stderr}';
}

Future<void> restartBridge() async {
  final done = await Process.run('docker', [
    'restart',
    '--time',
    '2',
    _container!,
  ]);
  if (done.exitCode != 0) throw StateError('${done.stderr}');
}

/// Hands everything on and remembers what has left.
final class WatchedLine implements ApiLine {
  WatchedLine() : _line = BridgeApiLine(allowLoopback: true);

  final BridgeApiLine _line;
  final paths = <String>[];
  final tokens = <String>{};

  @override
  Future<ApiReply> send(ApiRequest request) {
    paths.add(request.address.path.split('/provision').last);
    request.token?.use(tokens.add);
    return _line.send(request);
  }

  @override
  void close() => _line.close();
}

/// The real chat with the real bot, held by the talking program of
/// server/simulated: it encrypts with the other library, so this shows what the
/// chat connector says and not how the app will encrypt it.
final class TalkRoom implements BotRoom {
  TalkRoom._(this._process) {
    _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: _events.close);
    _process.stderr.transform(utf8.decoder).listen(_faults.write);
  }

  static Future<TalkRoom> open(String user) async {
    final talk = [
      'rm -f /tmp/talk.db*; exec /usr/bin/talk',
      '-user $user -password $testPassword -bot $exampleBot',
      '-encrypted -trusted',
    ].join(' ');
    final process = await Process.start('docker', [
      ...['exec', '-i', _container!, 'sh', '-c', talk],
    ]);
    final room = TalkRoom._(process);
    process.stdin.writeln('invite');
    await room._greeted.future.timeout(const Duration(seconds: 40));
    // The program waits a little after the greeting.
    await Future<void>.delayed(const Duration(seconds: 3));
    return room;
  }

  final Process _process;
  final _events = StreamController<BotRoomEvent>();
  final _greeted = Completer<void>();
  final _faults = StringBuffer();
  Completer<String>? _sending;

  /// What the bot has said, for looking at it afterwards.
  final said = <String>[];

  void _onLine(String line) {
    final json = jsonDecode(line) as Map<String, Object?>;
    if (json['id'] is! String) return;
    final id = json['id']! as String;
    final content = (json['content'] as Map?)?.cast<String, Object?>();
    if (json['isBot'] != true) {
      if (json['type'] == 'm.room.message') _sending?.complete(id);
      return;
    }
    if (json['type'] == 'm.room.redaction') {
      final gone = json['redacts'] ?? content?['redacts'];
      if (gone is String && gone.isNotEmpty) _events.add(BotDeleted(gone));
      return;
    }
    if (content == null) return;
    said.add('${content['body']}');
    if (!_greeted.isCompleted) _greeted.complete();
    _events.add(BotSaid(id, BotMessage.fromContent(content)));
  }

  @override
  Stream<BotRoomEvent> get events => _events.stream;

  @override
  SecretTrail get secretTrail => SecretTrail.encryptedChat;

  @override
  Future<String?> send(
    Secret line, {
    required bool mustVanish,
    required bool mayBeReadable,
    required bool Function() isWanted,
  }) async {
    if (!isWanted()) return null;
    final sending = _sending = Completer<String>();
    line.use((text) => _process.stdin.writeln('>> $text'));
    try {
      return await sending.future.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw StateError('$_faults');
    } finally {
      _sending = null;
    }
  }

  // Deleting is not what this is about.
  @override
  void guard() {}
  @override
  void release() {}
  @override
  void noteForDeletion(String id) {}
  @override
  void delete(String id) {}
  @override
  Stream<Leftovers> get leftovers => Stream.value(const Leftovers());

  Future<void> close() async {
    await _process.stdin.close();
    _process.kill();
    await _process.exitCode;
  }
}
