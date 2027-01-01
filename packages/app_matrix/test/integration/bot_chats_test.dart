// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_bot_room.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/bot_talk.dart';
import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/pinning.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';
import '../support/waiting.dart';

/// The chat with a bot that does whatever a test wants, against a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  final accounts = TestAccounts();
  late Meddler line;

  Future<MatrixAccount> alice() async {
    line = Meddler();
    final account = await accounts.signIn(await register('alice'), line: line);
    await account.createIdentity();
    return account;
  }

  /// A bot that has signed its device, as bridges should.
  Future<Client> signedBot() async {
    final bot = await accounts.signIn(await register('bot'));
    await bot.createIdentity();
    return bot.sdkClient!;
  }

  /// Comes in as soon as it is invited.
  Future<Room> comesIn(Client bot, {String? greeting}) async {
    final id = await eventually(
      'the invitation',
      () async => bot.rooms
          .where((room) => room.membership == Membership.invite)
          .firstOrNull
          ?.id,
    );
    await enter(bot, id);
    final room = bot.getRoomById(id)!;
    if (greeting != null) {
      // Its keys go to devices that it knows.
      await eventually(
        'the device of the other side',
        () async =>
            room.encrypted &&
                (await room.getUserDeviceKeys()).any(
                  (device) =>
                      device.userId != bot.userID && device.encryptToDevice,
                )
            ? true
            : null,
      );
      await room.sendTextEvent(greeting);
    }
    return room;
  }

  Future<BotChatOpening> open(
    MatrixAccount account,
    Client bot, {
    bool mayBeReadable = false,
    bool Function()? holds,
  }) => account.botChats.open(
    bot.userID!,
    mayBeReadable: mayBeReadable,
    isComplaint: (message) => message.body == 'I cannot read that',
    holds: holds ?? () => true,
  );

  /// The chat of [account] with [bot], once both are in it.
  Future<(MatrixBotRoom, Room)> talking(
    MatrixAccount account,
    Client bot,
  ) async {
    final (opened, there) = await (
      open(account, bot),
      comesIn(bot, greeting: 'Hello'),
    ).wait;
    if (opened is BotChatNotOpened) fail('not opened: ${opened.problem}');
    expect((opened as BotChatOpened).greeting?.body, 'Hello');
    return (opened.room as MatrixBotRoom, there);
  }

  Future<String?> send(
    BotRoom room,
    String text, {
    bool mustVanish = true,
    bool mayBeReadable = false,
    bool Function()? isWanted,
  }) => room.send(
    Secret(text),
    mustVanish: mustVanish,
    mayBeReadable: mayBeReadable,
    isWanted: isWanted ?? () => true,
  );

  Matcher failsFor(FailReason reason) => throwsA(
    isA<BridgeFailure>().having((failure) => failure.reason, 'reason', reason),
  );

  Future<String> bodyAt(Client client, Room room, String id) =>
      eventually('the line $id', () async {
        final event = await room.getEventById(EventId(id));
        return event == null || event.type == EventTypes.Encrypted
            ? null
            : event.body;
      });

  Iterable<Passing> lines() => line.writes('/send/');

  group('the first contact', () {
    test('with a bot that does not come', () async {
      final account = await alice();
      final nobody = await RawUser.signUp('nobody');
      for (var i = 0; i < 2; i++) {
        final none = await contactWith(account, bot: nobody.id) as NoContact;
        expect(none.problem, ContactProblem.notThere);
      }
      // The second time waited in the same chat.
      final joined = await RawUser.of(account.sdkClient!)
          .call('GET', '/joined_rooms');
      expect(joined['joined_rooms'], hasLength(1));
      expect(line.writes('/state/m.room.member'), hasLength(1));
      expect(lines(), isEmpty);
    });

    test('with a bot whose devices are not named at first', () async {
      final account = await alice();
      final bot = await signedBot();
      var lost = 0;
      line.change = (request, json) {
        if (request.path != '/keys/query') return json;
        final named = (json! as Map)['device_keys'] as Map?;
        // What comes by itself once the bot is there is lost as well.
        if ((named?.containsKey(bot.userID) ?? false) && lost < 2) {
          lost++;
          named!.remove(bot.userID);
        }
        return json;
      };
      final (room, _) = await talking(account, bot);
      expect(lost, greaterThan(0));
      expect(await send(room, 'Hello'), isNotNull);
    });

    test('with a bot that comes and stays silent', () async {
      final account = await alice();
      final bot = await signedBot();
      final (contact, _) = await (
        contactWith(account, bot: bot.userID!),
        comesIn(bot),
      ).wait;
      expect((contact as NoContact).problem, ContactProblem.silent);
    });

    test('with a bot that only reacts, which nothing encrypts', () async {
      final account = await alice();
      final bot = await signedBot();
      final (contact, _) = await (
        contactWith(account, bot: bot.userID!),
        comesIn(bot).then((room) async {
          final raw = RawUser.of(bot);
          final page = await raw.call(
            'GET',
            '/rooms/${Uri.encodeComponent(room.id)}/messages?dir=b&limit=1',
          );
          final newest = (page['chunk']! as List).first as Map;
          await raw.send(room.id, 'm.reaction', {
            'm.relates_to': {
              'rel_type': 'm.annotation',
              'event_id': newest['event_id'],
              'key': '👍',
            },
          });
        }),
      ).wait;
      expect((contact as NoContact).problem, ContactProblem.silent);
    });

    test('with a bot that answers without encryption', () async {
      final account = await alice();
      final bot = await signedBot();
      final (contact, _) = await (
        contactWith(account, bot: bot.userID!),
        // As the Discord bridge 0.7.7 does it.
        comesIn(bot).then(
          (room) => RawUser.of(bot).send(room.id, 'm.room.message', {
            'msgtype': 'm.text',
            'body': "Hello, I'm a Example bridge bot.",
          }),
        ),
      ).wait;
      expect((contact as NoContact).problem, ContactProblem.answersReadable);
    });

    test('with a bot that has no keys at all', () async {
      final account = await alice();
      final bot = await RawUser.signUp('plainbot');
      final contact = contactWith(account, bot: bot.id);
      var asked = 0;
      await eventually('the invitation', () async {
        // It gives its old answer to the same question.
        final sync = await bot.call('GET', '/sync?timeout=${asked++}');
        final invited = (sync['rooms'] as Map?)?['invite'] as Map?;
        if (invited == null || invited.isEmpty) return null;
        await bot.join(invited.keys.first as String);
        return true;
      });
      expect((await contact as NoContact).problem, ContactProblem.cannotRead);
      expect(lines(), isEmpty);
    });

    test('with a bot that declines', () async {
      final account = await alice();
      final bot = await signedBot();
      final contact = contactWith(account, bot: bot.userID!);
      final id = await eventually(
        'the invitation',
        () async => bot.rooms.firstOrNull?.id,
      );
      await bot.leaveRoom(id);
      expect((await contact as NoContact).problem, ContactProblem.declined);
      final joined = await RawUser.of(account.sdkClient!)
          .call('GET', '/joined_rooms');
      expect(joined['joined_rooms'], isEmpty);
    });

    test('says when this device is not trusted', () async {
      final account = await alice();
      final bot = await signedBot();
      final contacting = contactWith(account, bot: bot.userID!);
      final there = await comesIn(bot, greeting: 'Hello');
      await eventually(
        'the question',
        () async => there.lastEvent?.senderId == bot.userID ? null : true,
      );
      // As mautrix says it: without encryption.
      await RawUser.of(bot).send(there.id, 'm.room.message', {
        'msgtype': 'm.notice',
        'body':
            '⚠️ Your message was not bridged: your device is not trusted '
            '(unverified)',
      });
      final contact = await contacting as NoContact;
      expect(contact.problem, ContactProblem.deviceNotTrusted);
      expect(contact.text, isNull, reason: 'anybody could have said it');
    });

    test('with a bridge that is not confirmed any more', () async {
      final account = await alice();
      final bot = await signedBot();
      final none = await open(account, bot, holds: () => false);
      expect((none as BotChatNotOpened).problem, ContactProblem.notConfirmed);
      expect(line.writes('/createRoom'), isEmpty);
      // It was stopped while the chat was made.
      var asked = 0;
      final late = await open(account, bot, holds: () => asked++ == 0);
      expect((late as BotChatNotOpened).problem, ContactProblem.notConfirmed);
      expect(line.writes('/state/m.room.member'), isEmpty);
    });

    test('a bot that has not signed its device gets nothing until the user '
        'has compared it', () async {
      final account = await alice();
      final bot = await otherDevice(await register('oldbot'));
      accounts.others.add(bot);
      final (opened, there) = await (open(account, bot), comesIn(bot)).wait;
      opened as BotChatNotOpened;
      expect(opened.problem, ContactProblem.botNotChecked);
      final device = opened.devices.single;
      expect(device.id, bot.deviceID);
      expect(device.fingerprint, bot.fingerprintKey);
      expect((device.isSigned, device.mayRead), (false, false));
      expect(lines(), isEmpty);

      final other = BotDevice(
        id: device.id,
        fingerprint: account.sdkClient!.fingerprintKey,
        isSigned: false,
        mayRead: false,
      );
      expect(await account.botChats.checkByHand(bot.userID!, other), isFalse);
      expect(await account.botChats.checkByHand(bot.userID!, device), isTrue);
      final again = await open(account, bot) as BotChatOpened;
      final said = <BotRoomEvent>[];
      again.room.events.listen(said.add);
      final id = await send(again.room, 'a line for it');
      expect(await bodyAt(bot, there, id!), 'a line for it');
      await there.sendTextEvent('Understood');
      await eventually(
        'the answer',
        () async => said.whereType<BotSaid>().firstOrNull,
      );
      expect((said.first as BotSaid).message.body, 'Understood');
      final (devices, _) = (await account.botChats.botDevices(bot.userID!), 0);
      expect(devices.single.mayRead, isTrue);
    });
  });

  group('somebody else', () {
    /// Brings a third person in, the way [how] says, from another device of
    /// the user: the bot may not invite anybody.
    Future<void> bring(
      MatrixAccount account,
      String chatId,
      RawUser third,
      String how,
    ) async {
      final raw = RawUser.of(account.sdkClient!);
      final path = '/rooms/${Uri.encodeComponent(chatId)}/invite';
      await raw.call('POST', path, {'user_id': third.id});
      if (how == 'joined') await third.join(chatId);
    }

    for (final how in ['invited', 'joined']) {
      test('$how stops a line, a command and an open sign-in', () async {
        final account = await alice();
        final bot = await signedBot();
        final (room, _) = await talking(account, bot);
        final end = Completer<void>();
        room.events.listen((_) {}, onDone: end.complete);
        expect(await send(room, 'before', mustVanish: false), isNotNull);
        final before = lines().length;
        await bring(account, room.chatId, await RawUser.signUp('eve'), how);
        // Asked at once, also before the news of it are here.
        await expectLater(
          send(room, 'secret'),
          failsFor(FailReason.chatNotSafe),
        );
        await expectLater(
          send(room, 'command', mustVanish: false),
          failsFor(FailReason.chatNotSafe),
        );
        expect(lines(), hasLength(before));
        await end.future;
        expect(room.strangers, hasLength(1));
      });

      test('$how without anything being sent ends the talk', () async {
        final account = await alice();
        final bot = await signedBot();
        final (room, _) = await talking(account, bot);
        final end = Completer<void>();
        room.events.listen((_) {}, onDone: end.complete);
        await bring(account, room.chatId, await RawUser.signUp('eve'), how);
        await end.future.timeout(const Duration(seconds: 20));
        await expectLater(
          send(room, 'secret'),
          failsFor(FailReason.chatNotSafe),
        );
        expect(lines(), isEmpty);
        // The next talk is in a chat of its own.
        final (next, _) = await talking(account, bot);
        expect(next.chatId, isNot(room.chatId));
        expect(account.chats, isEmpty);
      });

      test('$how in the last moment, while the line is ready', () async {
        final account = await alice();
        final bot = await signedBot();
        final (room, _) = await talking(account, bot);
        room.events.listen((_) {});
        final eve = await RawUser.signUp('eve');
        await send(room, 'before', mustVanish: false);
        final before = lines().length;
        // The line is encrypted. Before the server is asked, somebody comes.
        var isThere = false;
        line.holdsBefore = (request) {
          if (isThere || !request.path.endsWith('/members')) return null;
          isThere = true;
          return bring(account, room.chatId, eve, how);
        };
        await expectLater(
          send(room, 'secret'),
          failsFor(FailReason.chatNotSafe),
        );
        expect(isThere, isTrue);
        expect(lines(), hasLength(before));
      });

      test('$how after the server has said who is there', () async {
        final account = await alice();
        final bot = await signedBot();
        final (room, _) = await talking(account, bot);
        room.events.listen((_) {});
        final eve = await RawUser.signUp('eve');
        await send(room, 'before', mustVanish: false);
        final before = lines().length;
        // The answer is on its way when somebody comes, and the news of that
        // are faster.
        var isThere = false;
        line.holds = (request) {
          if (isThere || !request.path.endsWith('/members')) return null;
          isThere = true;
          return () async {
            await bring(account, room.chatId, eve, how);
            await eventually('the news', () async => room.isOver ? true : null);
          }();
        };
        await expectLater(
          send(room, 'secret'),
          failsFor(FailReason.chatNotSafe),
        );
        expect(lines(), hasLength(before));
      });
    }

    test(
      'can neither be invited by the bot nor read what came before',
      () async {
        final account = await alice();
        final bot = await signedBot();
        final (room, there) = await talking(account, bot);
        final eve = await accounts.signIn(await register('eve'));
        await eve.createIdentity();
        await expectLater(
          there.invite(UserId(eve.identity!.userId)),
          throwsA(isA<MatrixException>()),
        );
        room.events.listen((_) {});
        final id = await send(room, 'for the bot alone', mustVanish: false);
        await RawUser.of(account.sdkClient!).call(
          'POST',
          '/rooms/${Uri.encodeComponent(room.chatId)}/invite',
          {'user_id': eve.identity!.userId},
        );
        final client = eve.sdkClient!;
        await eventually('it', () async => client.rooms.firstOrNull);
        await enter(client, RoomId(room.chatId));
        final event = await client
            .getRoomById(RoomId(room.chatId))!
            .getEventById(EventId(id!));
        expect(event?.type, EventTypes.Encrypted);
      },
    );
  });

  test('keys of lines go to full devices of the user and to the bot', () async {
    final name = await register('alice');
    line = Meddler();
    final account = await accounts.signIn(name, line: line);
    await account.createIdentity();
    final other = await otherDevice(name);
    accounts.others.add(other);
    other.verificationMethods = {KeyVerificationMethod.emoji};
    final comparison = await compare(account, other);
    expect(comparison.asksOwner, isTrue);
    final bot = await signedBot();
    final (room, there) = await talking(account, bot);
    room.events.listen((_) {});
    final id = RoomId(room.chatId);
    await inside(other, id);

    Future<bool> reads(String event) async {
      final read = await other.getRoomById(id)!.getEventById(EventId(event));
      return read!.type == EventTypes.Message;
    }

    Future<void> hears(
      String event,
    ) => eventually('the line at the other device', () async {
      final found = await RawUser.of(other).call(
        'GET',
        '/rooms/${Uri.encodeComponent(id)}/event/${Uri.encodeComponent(event)}',
      );
      return found;
    });

    // It is signed, so in every other chat it gets the keys.
    final first = await send(room, 'one', mustVanish: false);
    expect(await bodyAt(bot, there, first!), 'one');
    await hears(first);
    expect(await reads(first), isFalse);

    await comparison.setOwner(isMine: true);
    final second = await send(room, 'two', mustVanish: false);
    await eventually(
      'the key of a full device',
      () async => await reads(second!) ? true : null,
    );

    // Taken back: it does not have the key of the next line.
    await account.ownIdentity.setOwner(other.deviceID!, isMine: false);
    final third = await send(room, 'three', mustVanish: false);
    expect(await bodyAt(bot, there, third!), 'three');
    await hears(third);
    expect(await reads(third), isFalse);
  });

  test('a workplace device cannot read what is entered, also if it is signed '
      'and has chosen the chat', () async {
    final name = await register('alice');
    line = Meddler();
    final account = await accounts.signIn(name, line: line);
    await account.createIdentity();
    final client = account.sdkClient!;
    final bot = await signedBot();
    final (room, there) = await talking(account, bot);
    room.events.listen((_) {});

    final storage = await accounts.newStorage();
    final work = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {room.chatId},
    );
    accounts.accounts.add(work);
    await work.signInAs(name);
    await work.reaches(AccountState.online);
    final id = work.sdkClient!.deviceID!;
    DeviceKeys? device() =>
        client.userDeviceKeys[client.userID]?.deviceKeys[id];
    // Another app of the user can sign it, and asks nobody whose it is.
    await eventually('its keys', () async => device());
    await client.encryption!.crossSigning.sign([device()!]);
    await eventually('the signature', () async {
      await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
      return device()!.verified ? true : null;
    });
    await eventually('the device at the bot', () async {
      await bot.updateUserDeviceKeys(additionalUsers: {client.userID!});
      return bot
                  .userDeviceKeys[client.userID]
                  ?.deviceKeys[id]
                  ?.encryptToDevice ??
              false
          ? true
          : null;
    });

    final line_ = await send(room, 'entered-words');
    expect(await bodyAt(bot, there, line_!), 'entered-words');
    final answer = await there.sendTextEvent('words-of-the-bot');
    final chat = work.sdkClient!.getRoomById(RoomId(room.chatId))!;
    // The control, and what the plan says cannot be withheld.
    expect(await bodyAt(work.sdkClient!, chat, answer!), 'words-of-the-bot');
    final event = await chat.getEventById(EventId(line_));
    expect(event!.type, EventTypes.Encrypted);
    await work.close();
    final dump = await storage.dump();
    expect(dump, contains(line_));
    expect(dump, isNot(contains('entered-words')));
  });

  test('keys of the chat never get into the backup', () async {
    final account = await alice();
    final client = account.sdkClient!;
    final bot = await signedBot();
    final (room, there) = await talking(account, bot);
    final said = <BotRoomEvent>[];
    room.events.listen(said.add);
    await send(room, 'secret');
    await there.sendTextEvent('code');
    await eventually('it', () async => said.firstOrNull);
    // The control: a chat like every other.
    final other = await account.createChat([bot.userID!]);
    final timeline = await account.openTimeline(other);
    await timeline.send('words');
    final raw = RawUser.of(client);
    Future<Set<String>> kept() async {
      final version = await raw.call('GET', '/room_keys/version');
      final keys = await raw.call(
        'GET',
        '/room_keys/keys?version=${version['version']}',
      );
      return {...(keys['rooms']! as Map).keys.cast<String>()};
    }

    await eventually(
      'the other key',
      () async => (await kept()).contains(other) ? true : null,
    );
    expect(await kept(), {other});
    // With a new backup the SDK puts all keys into it once more.
    await client.database.markInboundGroupSessionsAsNeedingUpload();
    await client.encryption!.keyManager.uploadInboundGroupSessions();
    expect(await kept(), {other});
    // Nothing waits for it, so a sign-out does not warn.
    expect(await client.database.getInboundGroupSessionsToUpload(), isEmpty);
  });

  test('with many devices the bot gets the key first, and none that is not a '
      'full one', () async {
    final name = await register('alice');
    line = Meddler();
    final account = await accounts.signIn(name, line: line);
    await account.createIdentity();
    final client = account.sdkClient!;
    // While there is only one device: with more, the key of the greeting can
    // come here after the greeting itself, which then counts as unreadable.
    final bot = await signedBot();
    final (room, there) = await talking(account, bot);
    room.events.listen((_) {});
    final devices = <String>{};
    for (var i = 0; i < 22; i++) {
      final other = await otherDevice(name);
      accounts.others.add(other);
      devices.add(other.deviceID!);
      // They only have to be there.
      await other.abortSync();
    }
    final known = await eventually('all devices', () async {
      await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
      final keys = client.userDeviceKeys[client.userID]!.deviceKeys;
      return keys.keys.toSet().containsAll(devices) ? keys : null;
    });
    await client.encryption!.crossSigning.sign([
      for (final id in devices) known[id]!,
    ]);
    await eventually('the signatures', () async {
      await client.updateUserDeviceKeys(additionalUsers: {client.userID!});
      final keys = client.userDeviceKeys[client.userID]!.deviceKeys;
      return devices.every((id) => keys[id]!.verified) ? true : null;
    });
    // Whom each request with keys goes to, in their order.
    List<Map<String, Set<String>>> sent() => [
      for (final request in line.writes('/sendToDevice/m.room.encrypted'))
        {
          for (final MapEntry(:key, :value)
              in ((request.body! as Map)['messages']! as Map).entries)
            '$key': {...(value as Map).keys.cast<String>()},
        },
    ];
    line.passed.clear();
    final first = await send(room, 'one', mustVanish: false);
    expect(await bodyAt(bot, there, first!), 'one');
    // The rest would go out a little later.
    await staysSo(() => sent(), [
      {
        bot.userID!: {bot.deviceID!},
      },
    ], time: const Duration(seconds: 1));

    for (final id in devices) {
      // As after a comparison with each of them.
      await (client as MatrixClient).trust.addFullDevice(
        id,
        client.userDeviceKeys[client.userID]!.deviceKeys[id]!.ed25519Key!,
      );
    }
    line.passed.clear();
    final second = await send(room, 'two', mustVanish: false);
    expect(await bodyAt(bot, there, second!), 'two');
    Set<String> reached() => {for (final one in sent()) ...?one[client.userID]};
    await comes('every device', () => reached().length >= devices.length);
    expect(sent().first, {
      bot.userID!: {bot.deviceID!},
    });
    expect(reached(), devices);
  });

  group('a chat from before', () {
    Future<String> make(
      MatrixAccount account,
      Client bot, {
      bool isEncrypted = true,
      Map<String, Object?>? levels,
      String joinRule = 'invite',
      List<RawUser> others = const [],
      (String, String, Map<String, Object?>)? state,
    }) async {
      final raw = RawUser.of(account.sdkClient!);
      final room = await raw.call('POST', '/createRoom', {
        'preset': 'private_chat',
        'invite': [bot.userID, for (final other in others) other.id],
        'power_level_content_override': ?levels,
        'initial_state': [
          if (isEncrypted)
            {
              'type': 'm.room.encryption',
              'content': {'algorithm': 'm.megolm.v1.aes-sha2'},
            },
          {
            'type': 'm.room.join_rules',
            'content': {'join_rule': joinRule},
          },
        ],
      });
      final id = room['room_id']! as String;
      await enter(bot, RoomId(id));
      await inside(account.sdkClient!, RoomId(id));
      await eventually(
        'the members',
        () async =>
            account.sdkClient!
                    .getRoomById(RoomId(id))!
                    .summary
                    .mJoinedMemberCount ==
                2
            ? true
            : null,
      );
      if (state case (final type, final key, final content)) {
        await raw.call(
          'PUT',
          '/rooms/${Uri.encodeComponent(id)}/state/$type/$key',
          content,
        );
        await eventually('the state', () async {
          final room = account.sdkClient!.getRoomById(RoomId(id))!;
          await room.postLoad();
          return room.getState(type, key);
        });
      }
      return id;
    }

    const mayDelete = {'redact': 0};

    test('is used if it is encrypted, has two people and both may delete, and '
        'is then hidden', () async {
      final account = await alice();
      final bot = await signedBot();
      final id = await make(account, bot, levels: mayDelete);
      await bot.getRoomById(RoomId(id))!.sendTextEvent('invented words');
      await eventually('the chat', () async => account.chats.firstOrNull);
      await eventually(
        'the words',
        () async =>
            (await account.search.find(SearchQuery('invented')))
                .hits
                .firstOrNull,
      );
      await account.saveDraft(id, const Draft('half a password'));

      final opened = await open(account, bot) as BotChatOpened;
      expect((opened.room as MatrixBotRoom).chatId, id);
      expect(opened.isNew, isFalse);
      expect(account.chats, isEmpty);
      expect(
        (await account.search.find(SearchQuery('invented'))).hits,
        isEmpty,
      );

      // Nothing that is said there from now on shows anywhere.
      final news = <AccountNews>[];
      account.news.listen(news.add);
      final said = <BotRoomEvent>[];
      opened.room.events.listen(said.add);
      await bot.getRoomById(RoomId(id))!.sendTextEvent('invented again');
      await eventually('it', () async => said.firstOrNull);
      final storage = accounts.storages.first;
      await storage.isIndexed(account);
      Future<int> count(String table) => storage.inspect(
        'matrix_search',
        (db) async => (await db.query(table)).length,
      );
      expect(await count('meta'), greaterThan(0), reason: 'the control');
      expect(await count('items'), 0);
      expect(
        (await account.search.find(SearchQuery('invented'))).hits,
        isEmpty,
      );
      expect(news.expand((one) => one.chats), isEmpty);
      await account.saveDraft(id, const Draft('a password'));
      expect(account.draftOf(id), isNull);
      await expectLater(account.pin(id, after: null), throwsA(anything));
      expect(
        (await account.directory.findPeople(bot.userID!.split(':').first))
            .map((found) => found.person.id),
        isNot(contains(bot.userID)),
      );
    });

    for (final (what, make_) in [
      (
        'is not encrypted',
        (MatrixAccount a, Client b) =>
            make(a, b, isEncrypted: false, levels: mayDelete),
      ),
      (
        'does not let the bot delete',
        (MatrixAccount a, Client b) => make(a, b),
      ),
      (
        'is open to everybody',
        (MatrixAccount a, Client b) =>
            make(a, b, levels: mayDelete, joinRule: 'public'),
      ),
      (
        'can be read by everybody',
        (MatrixAccount a, Client b) => make(
          a,
          b,
          levels: mayDelete,
          state: (
            'm.room.history_visibility',
            '',
            {'history_visibility': 'world_readable'},
          ),
        ),
      ),
      (
        'was replaced by another',
        (MatrixAccount a, Client b) => make(
          a,
          b,
          levels: mayDelete,
          state: (
            'm.room.tombstone',
            '',
            {'body': 'moved', 'replacement_room': '!other:matrix.test'},
          ),
        ),
      ),
      (
        'was made by the bridge for other people',
        (MatrixAccount a, Client b) => make(
          a,
          b,
          levels: mayDelete,
          state: (
            'm.bridge',
            'example',
            {
              'bridgebot': b.userID,
              'protocol': {'id': 'example', 'displayname': 'Example'},
              'channel': {'id': 'group'},
            },
          ),
        ),
      ),
      (
        'has somebody else invited',
        (MatrixAccount a, Client b) async => make(
          a,
          b,
          levels: mayDelete,
          others: [await RawUser.signUp('eve')],
        ),
      ),
    ]) {
      test('is not used if it $what', () async {
        final account = await alice();
        final bot = await signedBot();
        final id = await make_(account, bot);
        final (room, _) = await talking(account, bot);
        expect(room.chatId, isNot(id));
        expect(account.chats.map((chat) => chat.id), [id]);
      });
    }
  });

  test('a readable chat is made only after a yes, and says so', () async {
    final account = await alice();
    final bot = await RawUser.signUp('plainbot');
    final opening = account.botChats.open(
      bot.id,
      mayBeReadable: true,
      isComplaint: (_) => false,
      holds: () => true,
    );
    var asked = 0;
    final id = await eventually('the invitation', () async {
      final sync = await bot.call('GET', '/sync?timeout=${asked++}');
      final invited = (sync['rooms'] as Map?)?['invite'] as Map?;
      return invited?.keys.firstOrNull as String?;
    });
    await bot.join(id);
    await bot.send(id, 'm.room.message', {'msgtype': 'm.text', 'body': 'Hi'});
    final opened = await opening as BotChatOpened;
    expect(opened.greeting?.body, 'Hi');
    final room = opened.room;
    expect(room.secretTrail, SecretTrail.readableChat);
    await expectLater(send(room, 'secret'), failsFor(FailReason.chatNotSafe));
    expect(lines(), isEmpty);
    expect(await send(room, 'secret', mayBeReadable: true), isNotNull);
    expect(lines().single.body, {'msgtype': 'm.text', 'body': 'secret'});
    // The bot may delete, but bring in nobody.
    final line_ = await leftIn(account.sdkClient!, id);
    await bot.redact(id, line_.firstWhere((l) => l.sender != bot.id).id);
    final refused = await bot.request(
      'POST',
      '/_matrix/client/v3/rooms/${Uri.encodeComponent(id)}/invite',
      {'user_id': bot.id},
    );
    expect(refused.statusCode, 403);
    expect(account.chats, isEmpty);
  });

  group('what the bot says', () {
    test('counts only if its own device has encrypted it', () async {
      final account = await alice();
      final bot = await signedBot();
      final (room, there) = await talking(account, bot);
      final said = <BotRoomEvent>[];
      room.events.listen(said.add);
      final raw = RawUser.of(bot);
      Future<void> plain(String body) => raw.send(there.id, 'm.room.message', {
        'msgtype': 'm.text',
        'body': body,
      });
      await plain('Successfully logged in as Eve');
      await plain('I cannot read that');
      final id = await there.sendTextEvent('Understood');
      final gone = await there.sendTextEvent('Gone');
      await there.redactEvent(EventId(gone!));
      await eventually(
        'the deletion',
        () async => said.whereType<BotDeleted>().firstOrNull,
      );
      expect(said.whereType<BotSaid>().map((one) => one.message.body), [
        'I cannot read that',
        'Understood',
        'Gone',
      ]);
      expect(said.whereType<BotSaid>().elementAt(1).id, id);
      expect(said.whereType<BotDeleted>().single.id, gone);
    });

    test('is marked if its key comes after the next message', () async {
      final account = await alice();
      final bot = await signedBot();
      final (room, there) = await talking(account, bot);
      final said = <BotSaid>[];
      room.events.listen((event) => said.add(event as BotSaid));
      // The keys that the bot sends are held back for a while.
      final held = <Object?>[];
      var isHolding = true;
      line.change = (request, json) {
        if (request.path != '/sync') return json;
        final part = (json! as Map)['to_device'] as Map?;
        final events = part?['events'] as List?;
        if (isHolding) {
          held.addAll(events ?? const []);
          (json as Map).remove('to_device');
        } else if (held.isNotEmpty) {
          (json as Map)['to_device'] = {
            'events': [...held, ...?events],
          };
          held.clear();
        }
        return json;
      };
      await bot.encryption!.keyManager.clearOrUseOutboundGroupSession(
        there.id,
        wipe: true,
      );
      await there.sendTextEvent('first');
      await eventually('its key', () async => held.firstOrNull);
      // As a complaint this one needs no key.
      await RawUser.of(bot).send(there.id, 'm.room.message', {
        'msgtype': 'm.text',
        'body': 'I cannot read that',
      });
      await eventually('the second', () async => said.firstOrNull);
      expect(said.single.isOutOfOrder, isFalse);
      isHolding = false;
      await there.sendTextEvent('third');
      await eventually(
        'all of them',
        () async => said.length == 3 ? true : null,
      );
      expect(
        {for (final one in said) one.message.body: one.isOutOfOrder},
        {'I cannot read that': false, 'first': true, 'third': false},
      );
    });
  });

  group('what has to go', () {
    Future<List<String>> textsIn(MatrixAccount account, String chatId) async =>
        [for (final one in await leftIn(account.sdkClient!, chatId)) one.text];

    Future<void> isGone(MatrixAccount account, String chatId, String word) =>
        eventually(
          '"$word" gone',
          () async =>
              (await textsIn(
                account,
                chatId,
              )).any((text) => text.contains(word))
              ? null
              : true,
        );

    test('goes with every later version, also one that comes after', () async {
      final account = await alice();
      final bot = await signedBot();
      final (room, there) = await talking(account, bot);
      final said = <BotSaid>[];
      room.events.listen((event) {
        if (event is BotSaid) said.add(event);
      });
      final code = EventId((await there.sendTextEvent('code 1'))!);
      await there.sendTextEvent('code 2', editEventId: code);
      await there.sendTextEvent('stays');
      await eventually('all', () async => said.length == 3 ? true : null);
      expect(said[1].message.replaces, code);
      room.delete(code);
      await isGone(account, room.chatId, 'code');
      await there.sendTextEvent('code 3', editEventId: code);
      await eventually('the last', () async => said.length == 4 ? true : null);
      await isGone(account, room.chatId, 'code');
      expect(await textsIn(account, room.chatId), contains(contains('stays')));
      expect((await tidied(room)).isEmpty, isTrue);
    });

    test(
      'goes on its own once nobody listens, until the guard is over',
      () async {
        final account = await alice();
        final bot = await signedBot();
        final (room, there) = await talking(account, bot);
        final said = <BotRoomEvent>[];
        final hearing = room.events.listen(said.add);
        await there.sendTextEvent('stays');
        await eventually('it', () async => said.firstOrNull);
        room.guard();
        await there.sendTextEvent('code 1');
        await eventually('it', () async => said.length == 2 ? true : null);
        await hearing.cancel();
        await there.sendTextEvent('code 2');
        await isGone(account, room.chatId, 'code');
        expect(
          await textsIn(account, room.chatId),
          contains(contains('stays')),
        );

        // The program ends, and the bot goes on.
        final storage = accounts.storages.first;
        await account.close();
        await there.sendTextEvent('code 3');
        final again = await accounts.open(storage);
        await isGone(again, room.chatId, 'code');
        await there.sendTextEvent('code 4');
        await isGone(again, room.chatId, 'code');
        expect(await textsIn(again, room.chatId), contains(contains('stays')));

        // Whoever talks next hears it all the same.
        final next = (await open(again, bot) as BotChatOpened).room;
        final heard = <BotRoomEvent>[];
        next.events.listen(heard.add);
        await there.sendTextEvent('code 5');
        await eventually('it', () async => heard.firstOrNull);
        await isGone(again, room.chatId, 'code');
      },
    );

    test('stays after a release', () async {
      final account = await alice();
      final bot = await signedBot();
      final (room, there) = await talking(account, bot);
      final said = <BotRoomEvent>[];
      final hearing = room.events.listen(said.add);
      room.guard();
      await there.sendTextEvent('an answer');
      await eventually('it', () async => said.firstOrNull);
      room.release();
      await hearing.cancel();
      final storage = accounts.storages.first;
      await account.close();
      final again = await accounts.open(storage);
      await again.reaches(AccountState.online);
      await there.sendTextEvent('another');
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(
        await textsIn(again, room.chatId),
        containsAll([contains('an answer'), contains('another')]),
      );
    });

    test('is found also in what a sync has left out', () async {
      final account = await alice();
      final bot = await signedBot();
      final (room, there) = await talking(account, bot);
      final said = <BotRoomEvent>[];
      room.events.listen(said.add);
      room.guard();
      final code = EventId((await there.sendTextEvent('the first version'))!);
      await eventually('it', () async => said.firstOrNull);
      room.delete(code);
      await isGone(account, room.chatId, 'first version');
      final isOnline = Completer<void>();
      line.holds = (request) =>
          request.path == '/sync' ? isOnline.future : null;
      await there.sendTextEvent('the last version', editEventId: code);
      for (var i = 0; i < 30; i++) {
        await there.sendTextEvent('line $i');
      }
      line.holds = null;
      isOnline.complete();
      await isGone(account, room.chatId, 'last version');
      await eventually(
        'all',
        () async => said.whereType<BotSaid>().length >= 32 ? true : null,
      );
      expect(said.whereType<BotSaid>().any((one) => one.isOutOfOrder), isTrue);
    });

    test('is told if the server does not allow it', () async {
      final account = await alice();
      final bot = await signedBot();
      // The bot has made this chat, so it can change its rules.
      final id = await bot.createRoom(
        preset: CreateRoomPreset.privateChat,
        invite: [UserId(account.identity!.userId)],
        roomVersion: '10',
        powerLevelContentOverride: {
          'users': {bot.userID!: 100},
          'redact': 0,
        },
      );
      await eventually(
        'the invitation',
        () async => account.directory.entries.invitations.firstOrNull,
      );
      await account.directory.accept(id);
      final opened = await open(account, bot) as BotChatOpened;
      final room = opened.room as MatrixBotRoom;
      expect(room.chatId, id);
      room.events.listen((_) {});
      final there = bot.getRoomById(id)!;
      final code = await there.sendTextEvent('code 1');
      await bot.setRoomStateWithKey(id, EventTypes.RoomPowerLevels, '', {
        'users': {bot.userID!: 100},
        'redact': 100,
      });
      room.delete(code!);
      final left = await room.leftovers.firstWhere((left) => left.refused == 1);
      expect(left.waiting, 0);
      // It may be allowed later, and is tried again after a restart.
      await bot.setRoomStateWithKey(id, EventTypes.RoomPowerLevels, '', {
        'users': {bot.userID!: 100},
        'redact': 0,
      });
      final storage = accounts.storages.first;
      await account.close();
      final again = await accounts.open(storage);
      await isGone(again, id, 'code');
    });
  });
}
