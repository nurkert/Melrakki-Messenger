// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart' show MatrixClient;
import 'package:flutter_test/flutter_test.dart';

import '../support/bot_talk.dart' show Entries, goThrough;
import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/reached.dart' show callChat, callGhost;
import '../support/storage.dart';
import '../support/test_accounts.dart';

const _lena = '@example_15550111:matrix.test';
const _ben = '@example_15550112:matrix.test';
const _example = ServiceId('example');

/// How the rooms look that a real bridge has made, started by
/// server/with_bridge.py.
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

  Future<MatrixAccount> open(Storage storage) async {
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    return account;
  }

  Future<Chat> looks(
    MatrixAccount account,
    String id,
    bool Function(Chat chat) test,
  ) => eventually('the look of $id', () async {
    final chat = account.chats.where((chat) => chat.id == id).firstOrNull;
    return chat != null && test(chat) ? chat : null;
  });

  Future<(BridgeRegistry, ConfirmedBridge)> confirm(
    MatrixAccount account,
  ) async {
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, _example);
    return (registry, await registry.confirm(one!, accepted: one.warnings));
  }

  Future<ApiOpening> openWith(
    MatrixAccount account,
    ConfirmedBridge bridge,
    WatchedLine line, {
    bool Function()? holds,
  }) {
    final address = ApiAddress(
      bridgeApi!,
      isNamedByServer: true,
      allowLoopback: true,
    );
    return openApi(
      bridge: bridge,
      address: address,
      profile: book['example']!,
      line: line,
      tokens: account.apiTokens,
      holds: holds ?? () => true,
      looksLikeOwnKey: (_) => false,
      hasPasskeys: false,
      consent: ApiConsent(
        bridge: bridge.id,
        bot: bridge.bot,
        address: address.value,
        risks: const {ApiRisk.newAddress},
      ),
    );
  }

  /// Signs in at the service, with a telephone number that nobody else uses.
  Future<(BridgeRegistry, ConfirmedBridge, BridgeConnector, LoginId)> connect(
    MatrixAccount account, {
    bool Function()? holds,
  }) async {
    final (registry, bridge) = await confirm(account);
    final opening = await openWith(
      account,
      bridge,
      WatchedLine(),
      holds: holds ?? () => registry.holds(bridge),
    );
    final connector = way = (opening as ApiOpened).connector;
    final done = await goThrough(
      await connector.signIn(
        const SignInMethod(id: 'phone', kind: SignInKind.phone),
      ),
      Entries(DateTime.now().microsecondsSinceEpoch % 10000000),
    );
    final login = (done as SignInDone).login.id;
    return (registry, bridge, connector, login);
  }

  String path(String room) => '/rooms/${Uri.encodeComponent(room)}';

  test('a private chat and a group look right, here and on a new device, '
      'until a stranger comes', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    final user = await register('bridged');
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    final me = account.identity!.userId;
    final (registry, bridge, connector, login) = await connect(account);
    final private = await connector.people!.startChat(login, '15550111');
    final group = (await connector.groups!.create(login, [
      _lena,
      _ben,
    ], name: 'Hiking')).chat;

    // The bridge has the user join by itself.
    final chat = await looks(
      account,
      private,
      (chat) => chat.bridge?.people.isNotEmpty ?? false,
    );
    expect(chat.isEncrypted, isTrue);
    final members = await RawUser.of(account.sdkClient!)
        .call('GET', '${path(private)}/joined_members');
    final inIt = (members['joined']! as Map).keys.toSet();
    expect(inIt, containsAll([me, exampleBot, _lena]));

    // Asked for the number, the bridge names a person who is called otherwise.
    // That alone proves nothing.
    await learnOwn(registry, connector, [login]);
    expect(registry.ownOf(bridge), isEmpty);
    final now = await looks(account, private, (chat) => chat.isDirect);
    expect(now.contactId, _lena);
    expect(now.people.single, startsWith('Person'));
    expect(now.bridge!.name, 'Example');
    expect({
      for (final person in now.bridge!.hidden) person.id,
    }, {...inIt}..removeAll([me, _lena]));
    final hiking = await looks(
      account,
      group,
      (chat) => chat.bridge?.people.length == 2,
    );
    expect(hiking.isDirect, isFalse);
    // The invented service gives it no name, so its people do.
    expect(hiking.people, hasLength(2));
    expect(hiking.bridge!.people, {_lena, _ben});
    expect(hiking.bridge!.hidden.map((p) => p.id), contains(exampleBot));

    // Whoever is hidden stays in the list of all members.
    final settings = await account.openSettings(private);
    await settings.loadMembers();
    expect({
      for (final member in settings.state.members)
        if (member.state == MemberState.joined) member.person.id,
    }, inIt);
    await settings.close();

    // A device that has just signed in was told of hardly anybody.
    final second = await open(await accounts.newStorage());
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await looks(second, private, (chat) => chat.bridge == null);
    final (its, same) = await confirm(second);
    final there = await looks(second, private, (chat) => chat.isDirect);
    expect(there.contactId, _lena);
    await looks(second, group, (chat) => chat.bridge?.people.length == 2);

    // After a restart it is so at once, whatever the server says.
    await account.close();
    final started = await open(storage);
    expect(
      started.chats.firstWhere((chat) => chat.id == private).contactId,
      _lena,
    );

    // Somebody is invited, joins and goes again.
    final mallory = await RawUser.signUp('mallory');
    await RawUser.of(second.sdkClient!)
        .call('POST', '${path(group)}/invite', {'user_id': mallory.id});
    for (final account in [started, second]) {
      final seen = await looks(
        account,
        group,
        (chat) => chat.bridge?.people.isEmpty ?? false,
      );
      expect(seen.bridge!.hidden, isEmpty);
    }
    await mallory.join(group);
    await mallory.call('POST', '${path(group)}/leave');
    for (final account in [started, second]) {
      await looks(account, group, (chat) => chat.bridge?.people.length == 2);
    }

    // The bridge goes, and nothing of it is hidden any more.
    await its.remove(same.id);
    final plain = await looks(second, private, (chat) => chat.bridge == null);
    expect(plain.isDirect, isFalse);
  });

  test('somebody without a number in their ID gets it from the API', () async {
    const inner = '@example_lid-91827364550111:matrix.test';
    const silent = '@example_lid-91827364550112:matrix.test';
    final storage = await accounts.newStorage();
    late final MatrixAccount account;
    final lines = <WatchedLine>[];
    Future<BridgeConnector?> openWay(ConfirmedBridge bridge) async {
      final line = WatchedLine();
      lines.add(line);
      final opening = await openWith(account, bridge, line);
      return opening is ApiOpened ? opening.connector : null;
    }

    account = await storage.openAccount(
      loadProfiles: () async => book,
      openBridgeApi: openWay,
    );
    accounts.accounts.add(account);
    await account.signInAs(await register('numbers'));
    await account.reaches(AccountState.online);
    final (registry, bridge, connector, login) = await connect(account);
    final chatId = await connector.people!.startChat(
      login,
      'lid-91827364550111',
    );
    final other = await connector.people!.startChat(
      login,
      'lid-91827364550112',
    );
    for (final (id, person) in [(chatId, inner), (other, silent)]) {
      final chat = await looks(account, id, (chat) => chat.isDirect);
      expect(chat.contactId, person);
      expect(chat.number, isNull);
    }
    expect(lines, isEmpty);

    String? kept;
    account.numbers!
      ..use(null, keep: (text) => kept = text)
      ..ask();
    await looks(account, chatId, (chat) => chat.number == '+4915550100200');
    await looks(account, other, (chat) => chat.number == null);
    expect(lines.single.paths.where((path) => path.endsWith('/contacts')), [
      '/v3/contacts',
    ]);
    expect(kept, contains(inner));

    await registry.remove(bridge.id);
    await looks(account, chatId, (chat) => chat.number == null);
    await eventually('the end of it', () async => kept == null ? true : null);
  });

  test('without double puppeting the bridge says who the user is', () async {
    final account = await open(await accounts.newStorage());
    // The bridge may not act as a user of such a name, see
    // server/config/doublepuppet.yaml.in.
    final user = await register('alone');
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    final (registry, bridge, connector, login) = await connect(account);
    final own = '@example_lid-${login.value}:matrix.test';
    Future<void> enter(MatrixAccount account, String room) async {
      await eventually(
        'the invitation',
        () async =>
            account.directory.entries.invitations.any((i) => i.chatId == room)
            ? true
            : null,
      );
      await account.directory.accept(room);
    }

    final private = await connector.people!.startChat(login, '15550111');
    // The bridge is confirmed, so its invitation is no question.
    final chat = await looks(account, private, (chat) => chat.isDirect);
    expect(chat.contactId, _lena);
    expect(chat.bridge!.hidden.map((p) => p.id), {exampleBot, own});
    expect(registry.ownOf(bridge), {own});

    final group = (await connector.groups!.create(login, [
      _lena,
      _ben,
    ], name: 'Hiking')).chat;
    final hiking = await looks(
      account,
      group,
      (chat) => chat.bridge?.people.length == 2,
    );
    expect(hiking.bridge!.people, {_lena, _ben});
    expect(hiking.bridge!.hidden.map((p) => p.id), {exampleBot, own});

    // Another device learns it by itself.
    final second = await open(await accounts.newStorage());
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await looks(second, private, (_) => true);
    await confirm(second);
    await looks(second, private, (chat) => chat.contactId == _lena);
    await looks(second, group, (chat) => chat.bridge?.people.length == 2);

    // Whoever is invited into such a chat by its owner is not that owner, also
    // once they are gone.
    final other = await open(await accounts.newStorage());
    await other.signInAs(await register('guest'));
    await other.reaches(AccountState.online);
    final (its, same) = await confirm(other);
    final owner = RawUser.of(account.sdkClient!);
    await owner.call('POST', '${path(private)}/invite', {
      'user_id': other.identity!.userId,
    });
    await enter(other, private);
    await owner.call('POST', '${path(private)}/leave');
    await looks(
      other,
      private,
      (chat) => chat.bridge?.people.contains(own) ?? false,
    );
    expect(its.ownOf(same), isEmpty);
  });

  test('people have clean names here, and get them late', () async {
    final account = await open(await accounts.newStorage());
    final user = await register('named');
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    final (registry, bridge, connector, login) = await connect(account);
    final private = await connector.people!.startChat(login, '15550123');
    const ghost = '@example_15550123:matrix.test';
    await looks(account, private, (chat) => chat.isDirect);
    Future<Chat> names(MatrixAccount account, String id, String name) async {
      try {
        return await looks(account, id, (chat) => chat.people.contains(name));
      } on StateError {
        final now = account.chats.where((chat) => chat.id == id).firstOrNull;
        fail('$name: ${now?.name} ${now?.people} ${now?.nameless.length}');
      }
    }

    Future<Chat> isCalled(String name) => names(account, private, name);

    // Without a name the server calls them by their ID, which is a telephone
    // number at this service. The bridge says who they are for the chat as well.
    await callGhost(ghost, 'example_15550123');
    await isCalled('Person [15550123](x) *y*');
    await callChat(exampleBot, private, 'example_15550123');
    final before = await isCalled('+155 501 23');
    expect(before.name, isNull);
    // As from the service.
    for (final (said, shown) in [
      ('Lena (EX)', 'Lena'),
      ('Unknown user (EX)', '+155 501 23'),
      ('@mallory:matrix.test (EX)', '+155 501 23'),
      ('+1 202 555 0143 (EX)', '+155 501 23'),
      ('Lena Brandt (EX)', 'Lena Brandt'),
    ]) {
      await callGhost(ghost, said);
      await callChat(exampleBot, private, said);
      await isCalled(shown);
    }

    // A group with a person whose ID says nothing, on a new device.
    final group = (await connector.groups!.create(login, [
      ghost,
      _ben,
    ], name: 'Hiking')).chat;
    // Making it, the bridge has said its own name for them again.
    await names(account, group, 'Person [15550123](x) *y*');
    await callGhost(ghost, 'Lena Brandt (EX)');
    await names(account, group, 'Lena Brandt');
    final second = await open(await accounts.newStorage());
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await looks(second, group, (_) => true);
    for (final chat in second.chats) {
      expect(
        '${chat.name} ${chat.people} ${chat.lastMessage?.senderName}',
        isNot(contains('example_')),
      );
    }
    await confirm(second);
    final there = await names(second, group, 'Lena Brandt');
    expect(there.nameless, isEmpty);
    expect(registry.holds(bridge), isTrue);
  });

  test('who wrote last is asked for by a real server', () async {
    final account = await open(await accounts.newStorage());
    await account.signInAs(await register('asks'));
    await account.reaches(AccountState.online);
    final mallory = await RawUser.signUp('writer');
    final rooms = <String>[];
    for (var i = 0; i < 4; i++) {
      final room = await mallory.createRoom(
        invite: [account.identity!.userId],
        name: 'Room $i',
      );
      await eventually(
        'the invitation',
        () async =>
            account.directory.entries.invitations.any((i) => i.chatId == room)
            ? true
            : null,
      );
      await account.directory.accept(room);
      rooms.add(room);
    }
    final client = account.sdkClient! as MatrixClient;
    final asked = await client.fetchPeople({...rooms}, writers: {mallory.id});
    expect(asked, {...rooms});
    // Nobody else is known by that.
    final known = await client.store.people.of(rooms);
    expect(known.values.map((people) => people.isWhole), everyElement(isFalse));
    expect(
      known.values.map((people) => people.present.keys),
      everyElement(contains(mallory.id)),
    );
  });

  test('chats that waited for the yes stand below what was said', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    // The bridge has to invite this one, see above.
    final user = await register('alone');
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    final me = account.identity!.userId;
    final alice = await RawUser.signUp('alice');
    final talked = await alice.createRoom(name: 'Talked', invite: [me]);
    await eventually(
      'the invitation of a person',
      () async =>
          account.directory.entries.invitations.any((i) => i.chatId == talked)
          ? true
          : null,
    );
    await account.directory.accept(talked);
    await alice.send(talked, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'before the bridge',
    });
    await looks(account, talked, (chat) => chat.lastMessage != null);

    // The bridge makes chats while the app does not trust it.
    final (registry, bridge, connector, login) = await connect(
      account,
      holds: () => true,
    );
    await registry.remove(bridge.id);
    final brought = [
      for (final number in ['15550111', '15550112'])
        await connector.people!.startChat(login, number),
    ];
    await eventually(
      'the invitations of the bridge',
      () async =>
          account.directory.entries.invitations
              .map((i) => i.chatId)
              .toSet()
              .containsAll(brought)
          ? true
          : null,
    );
    final tops = <String>{};
    final listening = account.chatUpdates.listen(
      (chats) => tops.add(chats.first.id),
    );
    await confirm(account);
    for (final id in brought) {
      await looks(account, id, (chat) => !chat.isLastUnknown);
    }
    expect(tops, {talked});
    await listening.cancel();
    expect(account.chats.first.id, talked);

    // Something is said there, and then come more marks than a sync brings.
    final own = RawUser.of(account.sdkClient!);
    final timeline = await account.openTimeline(brought.last);
    await timeline.send('to Ben');
    // The bridge answers at once, so the row shows its words soon.
    final said = await eventually(
      'the sent message',
      () async => timeline.state.messages
          .where(
            (message) =>
                message.content == const TextContent('to Ben') &&
                message.id.startsWith(r'$'),
          )
          .firstOrNull,
    );
    await looks(account, brought.last, (chat) => chat.lastMessage != null);
    expect(account.chats.first.id, brought.last);
    await timeline.close();
    for (var i = 0; i < 30; i++) {
      await own.send(brought.last, 'm.reaction', {
        'm.relates_to': {
          'rel_type': 'm.annotation',
          'event_id': said.id,
          'key': '$i',
        },
      });
    }
    await alice.send(talked, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'after that',
    });
    await looks(
      account,
      talked,
      (chat) => chat.lastMessage?.content == const TextContent('after that'),
    );
    final order = [for (final chat in account.chats) chat.id];
    expect(order.first, talked);
    await account.close();
    final started = await open(storage);
    expect([for (final chat in started.chats) chat.id], order);
    await started.close();

    // A new device is told only of the marks.
    final second = await open(await accounts.newStorage());
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await confirm(second);
    final found = await looks(
      second,
      brought.last,
      (chat) => chat.lastMessage != null && !chat.isLastUnknown,
    );
    expect(found.unread, 0);
    expect(second.chats.first.id, talked);
    expect(second.chats[1].id, brought.last);
  });

  test('the forgeries of a member hide nobody', () async {
    final account = await open(await accounts.newStorage());
    await account.signInAs(await register('target'));
    await account.reaches(AccountState.online);
    await confirm(account);
    final mallory = await RawUser.signUp('mallory');
    final room = await mallory.createRoom(
      invite: [account.identity!.userId, exampleBot],
      name: 'Lena',
      state: [
        for (final type in ['m.bridge', 'uk.half-shot.bridge'])
          {
            'type': type,
            'state_key': 'matrix.test/simulated',
            'content': {
              'bridgebot': exampleBot,
              'protocol': {'id': 'example', 'displayname': 'Example'},
              'com.beeper.room_type': 'dm',
              'com.beeper.room_type.v2': 'dm',
            },
          },
        {
          'type': 'io.element.functional_members',
          'state_key': '',
          'content': {
            'service_members': [mallory.id, exampleBot],
          },
        },
      ],
    );
    await eventually(
      'the invitation',
      () async =>
          account.directory.entries.invitations.any((i) => i.chatId == room)
          ? true
          : null,
    );
    await account.directory.accept(room);
    await looks(account, room, (_) => true);
    await eventually(
      'the marks',
      () async => (await account.bridges.markedRooms())
          .where((one) => one.id == room)
          .firstOrNull,
    );
    final chat = account.chats.firstWhere((chat) => chat.id == room);
    expect(chat.bridge, isNull);
    expect(chat.isDirect, isFalse);
    // Whoever is left alone with the bot has no chat with a bot by that.
    await mallory.call('POST', '${path(room)}/leave');
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(account.chatsWithBots, isEmpty);
    expect(account.chats.map((chat) => chat.id), contains(room));
  });
}
