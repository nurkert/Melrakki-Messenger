// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:matrix/matrix.dart';

import 'bridge_book.dart';
import 'homeserver.dart';

const simulatedBot = '@examplebot:matrix.test';

/// The bot at [bot] as the user confirms it, whatever speaks against it.
Future<(BridgeRegistry, ConfirmedBridge)> confirmBot(
  MatrixAccount account, {
  String bot = simulatedBot,
}) async {
  final book = simulatedBook();
  final registry = await BridgeRegistry.open(
    account.bridges,
    account.bridges,
    book,
  );
  final candidate = await BridgeSearch(
    account.bridges,
    book,
    registry,
  ).typed(bot, const ServiceId('example'));
  return (
    registry,
    await registry.confirm(candidate!, accepted: candidate.warnings),
  );
}

/// The first contact after the choice.
Future<FirstContact> contactWith(
  MatrixAccount account, {
  String bot = simulatedBot,
  bool mayBeReadable = false,
}) async {
  final (registry, bridge) = await confirmBot(account, bot: bot);
  final book = simulatedBook();
  return FirstContact.make(
    bridge: bridge,
    registry: registry,
    profile: book['example']!,
    book: book,
    chats: account.botChats,
    looksLikeOwnKey: (_) => false,
    mayBeReadable: mayBeReadable,
  );
}

/// What one message of a chat says that is not deleted, as the server has it.
typedef Left = ({String id, String sender, String type, String text});

/// Everything that is still in the chat [chatId], opened with the keys here.
Future<List<Left>> leftIn(Client client, String chatId) async {
  final raw = RawUser.of(client);
  final room = client.getRoomById(RoomId(chatId))!;
  final result = <Left>[];
  String? from;
  while (true) {
    final page = await raw.call(
      'GET',
      '/rooms/${Uri.encodeComponent(chatId)}/messages?dir=b&limit=100'
          '${from == null ? '' : '&from=${Uri.encodeQueryComponent(from)}'}',
    );
    for (final json in (page['chunk']! as List).cast<Map<String, Object?>>()) {
      if (json.containsKey('state_key')) continue;
      final event = Event.fromMatrixEvent(MatrixEvent.fromJson(json), room);
      if (event.type == EventTypes.Redaction || event.content.isEmpty) continue;
      final session = event.content['session_id'];
      final keys = client.encryption!.keyManager;
      if (session is String) {
        await keys.loadInboundGroupSession(room.id, session);
      }
      final opened = await client.encryption!.decryptRoomEvent(event);
      result.add((
        id: event.eventId,
        sender: event.senderId,
        type: opened.type,
        text: '${opened.content}',
      ));
    }
    final next = page['end'];
    if (next is! String || next == from) return result;
    from = next;
  }
}

/// What a person enters for each question of the simulated bridge: first
/// something wrong where it would ask again, then what is right.
final class Entries {
  Entries(int seed)
    : phone = '+1555${'$seed'.padLeft(7, '0')}',
      nickname = 'nickname-$seed';

  final String phone;
  final String nickname;
  static const code = '12345', password = 'right horse';
  static const wrongCode = '98765', wrongPassword = 'wrong donkey';
  static const cookies = {'sessionid': 'invented-right', 'csrftoken': 'cs-rf'};

  final _asked = <String>{};

  /// What was entered until now, and the codes that the bot has shown.
  final entered = <String>{};
  final shown = <String>{};

  Map<String, Secret> forStep(SignInStep step) {
    final values = switch (step) {
      AskStep(:final fields) => {
        for (final field in fields)
          field.id: switch (field.label.value) {
            'Phone number' => phone,
            'Code' => _asked.add('code') ? wrongCode : code,
            'Password' => _asked.add('password') ? wrongPassword : password,
            'Nickname' => nickname,
            _ => field.options.first.value,
          },
      },
      WebStep() => cookies,
      _ => const <String, String>{},
    };
    entered.addAll(values.values.where((value) => value != 'sms'));
    return {
      for (final MapEntry(:key, :value) in values.entries) key: Secret(value),
    };
  }
}

/// Goes through a sign-in as a person would, until it is over. [before] is
/// called with every step before it is answered.
Future<SignInStep> goThrough(
  SignIn signIn,
  Entries entries, {
  FutureOr<void> Function(SignInStep step)? before,
}) async {
  await for (final step in signIn.steps) {
    if (step is ShowStep) entries.shown.add(step.data.use((code) => code));
    await before?.call(step);
    if (step is SignInDone || step is SignInFailed) return step;
    if (step is AskStep || step is WebStep) {
      await signIn.answer(step.id, SignInAnswer(entries.forStep(step)));
    }
  }
  throw StateError('without an end');
}

/// Whether [text] holds [secret] as a word of its own. Numbers of other things
/// can have the same digits inside.
bool holds(String text, String secret) => RegExp(
  '(?<![0-9A-Za-z])${RegExp.escape(secret.replaceFirst('+', ''))}'
  '(?![0-9A-Za-z])',
).hasMatch(text);

/// Waits until nothing is left to be deleted.
Future<Leftovers> tidied(BotRoom room) => room.leftovers
    .firstWhere((left) => left.waiting == 0)
    .timeout(const Duration(seconds: 40));

/// The log of the simulated bridge. The starter does not tell its name.
Future<String> bridgeLog() async {
  final port = Uri.parse(homeserver!).port;
  Future<String> docker(List<String> arguments) async {
    final done = await Process.run('docker', arguments);
    if (done.exitCode != 0) throw StateError('${done.stderr}');
    return '${done.stdout}${done.stderr}'.trim();
  }

  const project = 'com.docker.compose.project';
  final name = await docker([
    ...['ps', '--filter', 'publish=$port'],
    ...['--format', '{{.Label "$project"}}'],
  ]);
  final bridge = await docker([
    ...['ps', '-q', '--filter', 'label=$project=$name'],
    ...['--filter', 'label=com.docker.compose.service=simulated'],
  ]);
  return docker(['logs', bridge]);
}
