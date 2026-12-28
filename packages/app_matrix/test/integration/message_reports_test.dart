// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/reached.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// Whether the bridge says of each message what became of it.
final _reports = Platform.environment['BRIDGE_REPORTS'] == 'true';

/// What a real bridge says about messages, started by server/with_bridge.py.
/// With BRIDGE_REPORTS=true it does so by events and receipts, without by its
/// notices alone: whatever failed looks the same in both.
void main() {
  if (bridgeApi == null || homeserver == null || bridgeIsUnsigned) {
    test('a signed bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();

  test('what became of each message', () async {
    final storage = await accounts.newStorage();
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    await account.signInAs(await register('reports'));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    final chat = await openRepeater(account, book);
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    await registry.confirm(one!, accepted: one.warnings);

    final timeline = await account.openTimeline(chat);
    Future<Message> last(String what, bool Function(Message m) test) =>
        eventually(
          what,
          () async => timeline.state.messages.where(test).firstOrNull,
        );
    Future<Message> becomes(
      String words,
      ServiceAnswer? answer, [
      ServiceFault? fault,
    ]) async {
      final message = await last(
        '"$words" as ${answer?.name}',
        (m) =>
            m.content == TextContent(words) &&
            m.isMine &&
            m.delivery == Delivery.sent &&
            m.report?.answer == answer,
      );
      expect(message.report?.fault, fault, reason: words);
      expect(message.unreached, isNull);
      return message;
    }

    void noWordOfTheBot() => expect(
      timeline.state.messages.where((m) => m.senderId == exampleBot),
      isEmpty,
    );

    await eventually(
      'the signed bridge',
      () async =>
          timeline.state.bridge?.trust == BridgeTrust.signed ? true : null,
    );
    await timeline.send('Hello');
    await last(
      'its answer',
      (m) => m.content == const TextContent('Got: Hello'),
    );
    await becomes('Hello', _reports ? ServiceAnswer.arrived : null);

    await timeline.send('Refuse: too large');
    final large = await becomes(
      'Refuse: too large',
      ServiceAnswer.refused,
      ServiceFault.tooLarge,
    );
    expect(timeline.state.canTryAgain(large), isFalse);
    await timeline.send('Refuse: signed out');
    await becomes(
      'Refuse: signed out',
      ServiceAnswer.refused,
      ServiceFault.signedOut,
    );
    await timeline.send('Lose the answer');
    await becomes(
      'Lose the answer',
      ServiceAnswer.unsure,
      _reports ? ServiceFault.unreachable : null,
    );
    noWordOfTheBot();

    // A tap sends it once more, and the first one goes.
    const words = 'Refuse once: please';
    await timeline.send(words);
    final first = await becomes(words, ServiceAnswer.refused);
    expect(timeline.state.canTryAgain(first), isTrue);
    await timeline.sendAgain(first.id);
    await last(
      'the answer to the second one',
      (m) => m.content == const TextContent('Got: $words'),
    );
    await last(
      'the second one alone',
      (m) => m.id == first.id && m.content is RedactedContent,
    );
    expect(
      timeline.state.messages.where(
        (m) => m.isMine && m.content == const TextContent(words),
      ),
      hasLength(1),
    );
    await becomes(words, _reports ? ServiceAnswer.arrived : null);

    // Nobody says anything about it. Whatever comes later is another matter.
    await timeline.send('Say nothing');
    await timeline.send('Afterwards');
    await last(
      'the next answer',
      (m) => m.content == const TextContent('Got: Afterwards'),
    );
    if (!_reports) await becomes('Say nothing', null);
    noWordOfTheBot();

    // The real case: the bridge never got the key.
    final client = account.sdkClient!;
    final id = await client.sendMessage(
      RoomId(chat),
      'm.room.encrypted',
      'invented-without-key',
      {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'ciphertext': 'A' * 200,
        'session_id': 'B' * 43,
        'sender_key': client.identityKey,
        'device_id': client.deviceID,
      },
    );
    final trying = await last(
      'the bridge that tries again',
      (m) => m.id == id && m.report?.answer == ServiceAnswer.trying,
    );
    expect(trying.report!.fault, ServiceFault.noKeys);
    noWordOfTheBot();
    final refused = await last(
      'its end',
      (m) => m.id == id && m.report?.answer == ServiceAnswer.refused,
    );
    expect(refused.report!.fault, ServiceFault.noKeys);
    noWordOfTheBot();
    await eventually('nothing unread but the answers', () async {
      final now = account.chats.firstWhere((one) => one.id == chat);
      final fromPerson = timeline.state.messages
          .where((m) => m.senderId == repeater)
          .length;
      return now.unread <= fromPerson && now.lastMessage!.id == id
          ? true
          : null;
    });

    // The chat says that it takes no changes, so ours does not offer any. One
    // that another app has sent all the same is refused.
    if (_reports) {
      final hello = await becomes('Hello', ServiceAnswer.arrived);
      final room = client.getRoomById(RoomId(chat))!;
      final change = await room.sendEvent({
        'msgtype': 'm.text',
        'body': '* Hello you',
        'm.new_content': {'msgtype': 'm.text', 'body': 'Hello you'},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': hello.id},
      });
      final changed = await last(
        'the refused change',
        (m) => m.id == hello.id && m.pending.isNotEmpty,
      );
      expect(changed.pending.single.id, change);
      expect(changed.pending.single.report!.fault, ServiceFault.notSupported);
      await timeline.delete(large.id);
      await timeline.delete(hello.id);
      final stays = await last(
        'the refused deletion',
        (m) => m.id == hello.id && m.report != null,
      );
      expect(stays.content, isA<RedactedContent>());
      expect(stays.report!.fault, ServiceFault.notSupported);
      expect(
        timeline.state.messages.firstWhere((m) => m.id == large.id).report,
        isNull,
        reason: 'it was never there',
      );
    }
  });
}
