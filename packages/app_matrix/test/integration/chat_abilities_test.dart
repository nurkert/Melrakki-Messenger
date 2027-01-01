// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/bot_talk.dart' show Entries, goThrough;
import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

const _example = ServiceId('example');

/// What the unchanged framework of the mautrix bridges states and refuses,
/// started by server/with_bridge.py. What each word means is tested in
/// `app_bridges`.
void main() {
  if (bridgeApi == null || homeserver == null) {
    test('the simulated bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();
  BridgeConnector? way;
  tearDown(() async {
    await way?.close();
    way = null;
  });

  /// A private chat at the invented service.
  Future<(MatrixAccount, String)> connect() async {
    final storage = await accounts.newStorage();
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    await account.signInAs(await register('able'));
    await account.reaches(AccountState.online);
    // The bridge reads only what comes from a signed device.
    await account.createIdentity();
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, _example);
    final bridge = await registry.confirm(one!, accepted: one.warnings);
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
      holds: () => registry.holds(bridge),
      looksLikeOwnKey: (_) => false,
      hasPasskeys: false,
      consent: ApiConsent(
        bridge: bridge.id,
        bot: bridge.bot,
        address: address.value,
        risks: const {ApiRisk.newAddress},
      ),
    );
    final connector = way = (opening as ApiOpened).connector;
    final done = await goThrough(
      await connector.signIn(
        const SignInMethod(id: 'phone', kind: SignInKind.phone),
      ),
      Entries(DateTime.now().microsecondsSinceEpoch % 10000000),
    );
    final login = (done as SignInDone).login.id;
    final chat = await connector.people!.startChat(login, '15550111');
    await eventually(
      'the look of the chat',
      () async =>
          account.chats.any((c) => c.id == chat && c.isDirect) ? true : null,
    );
    return (account, chat);
  }

  test(
    'blocking and letting somebody in count there once the bridge says so',
    () async {
      final (account, chat) = await connect();
      final timeline = await account.openTimeline(chat);
      StandingThere standing() => timeline.state.abilities.standing;
      int heard(String text) => timeline.state.messages
          .where((m) => !m.isMine && m.content == TextContent(text))
          .length;
      Future<void> says(String what, bool Function() isSo) =>
          eventually(what, () async => isSo() ? true : null);

      bool isQuiet() => account.chats.firstWhere((c) => c.id == chat).isQuiet;
      await account.setQuiet(chat, isQuiet: true);
      await says('that it is put aside', isQuiet);
      await account.setQuiet(chat, isQuiet: false);
      await says('that it is back', () => !isQuiet());

      // Nothing was stated, so nothing is sent.
      await expectLater(
        timeline.blockThere(isBlocked: true),
        failsWith(AccountFailure.refused),
      );
      await timeline.send(
        '!ex take ${jsonEncode({
          'block_user': true,
          'message_request': {'accept_with_button': 2},
        })}',
      );
      await says('what it can', () => standing().canBlock);
      expect(standing(), const StandingThere(canBlock: true, canUnblock: true));

      expect(await timeline.blockThere(isBlocked: true), isTrue);
      expect(standing().isBlocked, isTrue);
      await says('that it came', () => heard('Blocked: true') == 1);
      expect(await timeline.blockThere(isBlocked: false), isTrue);
      expect(standing().isBlocked, isFalse);
      await says('that it came', () => heard('Blocked: false') == 1);

      // It arrives and is refused there: nobody says that it worked, and it is
      // not sent again.
      await timeline.send('Refuse the next block');
      await says(
        'that it heard',
        () => heard('Got: Refuse the next block') == 1,
      );
      expect(await timeline.blockThere(isBlocked: true), isFalse);
      expect(standing().isBlocked, isFalse);
      expect(heard('Blocked: true'), 2);

      await timeline.send('Become a request');
      await says('that it asks', () => standing().isRequest);
      expect(standing().canAccept, isTrue);
      expect(await timeline.acceptThere(), isTrue);
      expect(standing().isRequest, isFalse);
      await says('that it came', () => heard('Accepted') == 1);
      // None of it stands in the chat as a message of ours.
      expect(
        timeline.state.messages.where((m) => m.isMine).map((m) => m.content),
        everyElement(isA<TextContent>()),
      );
      await timeline.close();
    },
  );

  test('what the bridge states is offered, and the rest arrives as what it '
      'becomes', () async {
    final (account, chat) = await connect();
    final timeline = await account.openTimeline(chat);
    // The person at the service repeats whatever has arrived there.
    Future<void> arrives(String text) => eventually(
      text,
      () async =>
          timeline.state.messages.any(
            (m) => !m.isMine && m.content == TextContent(text),
          )
          ? true
          : null,
    );
    Message own(String text) => timeline.state.messages.firstWhere(
      (m) => m.isMine && m.content == TextContent(text),
    );

    expect(timeline.state.abilities.source, AbilitySource.unsaid);
    await timeline.send(
      '!ex take ${jsonEncode({
        'reaction': 2,
        'edit': 2,
        'edit_max_count': 1,
        'edit_max_age': 3600,
        'delete': 2,
        'location_message': -2,
        'max_text_length': 100,
        'file': {
          'm.image': {
            'mime_types': {'image/png': 2},
            'caption': -2,
            'max_size': 70000,
          },
        },
      })}',
    );
    await arrives('Taken');
    await eventually(
      'its word',
      () async =>
          timeline.state.abilities.source == AbilitySource.bridge ? true : null,
    );
    final abilities = timeline.state.abilities;
    expect(abilities.service, 'Example');
    expect(abilities.longestText, 100);
    expect(abilities.mostEdits, 1);
    expect(abilities.editsFor, const Duration(hours: 1));
    expect(abilities.poll.works, isFalse);
    expect(timeline.state.rights.sendsThreads, isFalse);

    await timeline.sendNew(
      NewPoll(question: 'Where to?', options: const ['Hut', 'Lake']),
    );
    await arrives('Got: Where to?\n1. Hut\n2. Lake');

    // As the app would not send it, a place is refused without a word at the
    // other side. The next message shows that it has not come.
    await account.sdkClient!.getRoomById(RoomId(chat))!.sendEvent({
      'msgtype': 'm.location',
      'body': 'raw place',
      'geo_uri': 'geo:47.5,11.25',
    });
    await timeline.sendNew(NewPlace(GeoPoint.tryParse('geo:47.5,11.25')!));
    await eventually(
      'the link',
      () async =>
          timeline.state.messages.any(
            (m) =>
                !m.isMine &&
                switch (m.content) {
                  TextContent(:final text) => text.startsWith(
                    'Got: https://www.openstreetmap.org/',
                  ),
                  _ => false,
                },
          )
          ? true
          : null,
    );
    expect(
      timeline.state.messages.map((m) => m.content),
      isNot(contains(const TextContent('Got: raw place'))),
    );

    await timeline.send('first');
    await arrives('Got: first');
    expect(timeline.state.canEdit(own('first')), isTrue);
    await timeline.edit(own('first').id, 'second');
    await arrives('Changed: second');
    expect(timeline.state.editBarrier(own('second')), EditBarrier.tooOften);
    await expectLater(
      timeline.edit(own('second').id, 'third'),
      failsWith(AccountFailure.refused),
    );
    await expectLater(
      timeline.send('x' * 101),
      failsBecause(RefusalReason.tooLong),
    );

    NewAttachment picture(int size) => NewAttachment(
      kind: AttachmentKind.picture,
      name: 'a.png',
      bytes: Stream.value(
        Uint8List(size)..setAll(0, [137, 80, 78, 71, 13, 10, 26, 10]),
      ),
      caption: 'Look',
      isCleaned: true,
    );
    await expectLater(
      timeline.attachments.send([picture(70001)]),
      failsBecause(RefusalReason.tooLong),
    );
    // With its words on it the bridge would refuse the picture.
    await timeline.attachments.send([picture(1000)]);
    await arrives('Got: a.png');
    await arrives('Got: Look');
    await timeline.close();
  });
}
