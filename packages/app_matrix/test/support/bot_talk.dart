// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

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
