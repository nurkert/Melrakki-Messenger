// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/bridged_chats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bridged_world.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _dm = '!dm:example.test';
const _group = '!group:example.test';
const _talk = '!talk:example.test';

/// How the rooms of a confirmed bridge look, against a server that names only
/// the people who write. The rules alone are tested in `app_bridges`.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;

  Future<void> open({Storage? from}) async => account = await (from ?? storage)
      .openAccount(httpClient: server, loadProfiles: loadBook);

  setUpAll(loadLibrary);
  final patience = BridgedChats.patience;
  setUp(() async {
    // Nobody wants to wait for the real one.
    BridgedChats.patience = const Duration(seconds: 3);
    storage = await Storage.temporary();
    server = FakeServer();
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    await open();
  });
  tearDown(() async {
    BridgedChats.patience = patience;
    await account.close();
    storage.delete();
  });

  /// Signs in with [rooms], and the bridge is confirmed.
  Future<ConfirmedBridge> start(Map<String, Map<String, Object?>> rooms) async {
    server.push({
      'rooms': {'join': rooms},
    });
    await account.signInTo(server);
    return account.confirm();
  }

  void expectPrivate(Chat chat, {String contact = lena, String? named}) {
    expect(chat.isDirect, isTrue);
    expect(chat.contactId, contact);
    expect(chat.people, [named ?? names[contact]]);
    expect(chat.bridge!.hidden.map((p) => p.id), contains(bot));
    expect(chat.bridge!.people, {contact});
  }

  void expectEverybody(Chat chat) {
    expect(chat.isDirect, isFalse);
    expect(chat.contactId, isNull);
    expect(chat.bridge?.hidden ?? const <Person>[], isEmpty);
    expect(chat.bridge?.people ?? const <String>{}, isEmpty);
  }

  /// Lets everything come to rest that a sync has begun.
  Future<void> settle([MatrixAccount? of]) async {
    final done = '!done${server.calls.length}:example.test';
    world.push({
      done: world.room(done, others: [ben], marks: [], creator: ben),
    });
    await until(
      (of ?? account).chatUpdates.map((_) => (of ?? account).chat(done)),
      () => (of ?? account).chat(done),
      (chat) => chat != null,
    );
    await comesToRest(() => server.calls.length);
  }

  group('after signing in', () {
    test('a private chat and a group look right, with one question', () async {
      await start({
        _dm: world.room(_dm),
        for (var i = 0; i < 5; i++)
          '!$i:example.test': world.room('!$i:example.test'),
        _group: world.room(
          _group,
          others: [bot, lena, ben],
          marks: [markBy(bot, type: 'default')],
          name: null,
        ),
      });
      expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
      final group = await account.looks(
        _group,
        (chat) => chat.bridge?.people.isNotEmpty ?? false,
      );
      expect(group.isDirect, isFalse);
      expect(group.people, ['Lena', 'Ben']);
      final bridge = group.bridge!;
      expect((bridge.service, bridge.name), ('whatsapp', 'WhatsApp'));
      expect(bridge.bot, const Person(bot, 'WhatsApp bridge bot'));
      expect(bridge.hidden, [bridge.bot]);
      expect(world.questions, hasLength(1));

      // After a restart it is so from the first moment, without a question and
      // without a connection.
      await account.close();
      server.isOnline = false;
      await open();
      expectPrivate(account.chat(_dm)!);
      expect(account.chat(_group)!.people, ['Lena', 'Ben']);
      expect(world.questions, hasLength(1));
    });

    test('a chat that came through a person has no bot to hide', () async {
      await start({
        _dm: world.room(_dm, others: [lena], marks: [markBy(lena)]),
      });
      final chat = await account.looks(_dm, (chat) => chat.isDirect);
      expect(chat.contactId, lena);
      expect(chat.people, ['Lena']);
      expect(chat.bridge!.hidden, isEmpty);
      expect(chat.bridge!.bot.id, bot);
    });

    test(
      'one of a bridge that nobody has confirmed is known as such',
      () async {
        const plain = '!plain:example.test';
        server.push({
          'rooms': {
            'join': {
              _dm: world.room(_dm),
              // Whoever sets such a mark, leaving is not what it seems.
              _group: world.room(_group, others: [ben], marks: [markBy(ben)]),
              plain: world.room(plain, others: [ben], marks: []),
            },
          },
        });
        await account.signInTo(server);
        await settle();
        expect(account.chat(_dm)!.bridge, isNull);
        expect(await account.isFromBridge(_dm), isTrue);
        expect(await account.isFromBridge(_group), isTrue);
        expect(await account.isFromBridge(plain), isFalse);
        expect(server.calls.where((c) => '$c'.contains('leave')), isEmpty);
      },
    );

    test('nothing is known without the profiles', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      await account.close();
      account = await storage.openAccount(
        httpClient: server,
        loadProfiles: () async => throw const BridgesUnavailable(),
      );
      expect(account.chat(_dm)!.bridge, isNull);
      await expectLater(
        account.bridgeRegistry(),
        throwsA(isA<BridgesUnavailable>()),
      );
      await account.close();
      account = await storage.openAccount(httpClient: server);
      expect(account.chat(_dm)!.bridge, isNull);
    });

    test('everybody is shown until the server says who is there', () async {
      world.answers = false;
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.bridge != null);
      await settle();
      expectEverybody(account.chat(_dm)!);
      expect(world.questions, isNotEmpty);
      world.answers = true;
      server.goOffline();
      await account.reaches(AccountState.offline);
      server.isOnline = true;
      expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
    });

    test('an answer that never fits is not asked for endlessly', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      world.questions.clear();
      // The server counts one more than it names.
      server.pushOther('join', _dm, {
        'summary': {'m.joined_member_count': 4},
      });
      await account.looks(_dm, (chat) => !chat.isDirect);
      await settle();
      expect(world.questions, hasLength(3));
      expectEverybody(account.chat(_dm)!);
    });
  });

  group('before the server has said who is there', () {
    Map<String, Object?> says(String sender, String id, String words) => {
      ...text(words, sender: sender),
      'event_id': id,
    };

    /// As a server sends a room: with whoever has written lately.
    Map<String, Object?> written(
      String id, {
      List<String> others = const [bot, lena],
      List<Map<String, Object?>>? marks,
      List<String> by = const [lena],
    }) {
      final room = world.room(
        id,
        others: others,
        marks: marks,
        timeline: [for (final who in by) says(who, '\$$who', 'Hello')],
      );
      ((room['state']! as Map)['events']! as List).addAll(
        <Map<String, Object?>>[for (final who in by) being(who)],
      );
      return room;
    }

    bool isNamed(Chat chat) => chat.namesSenderOf(chat.lastMessage!);

    void expectLikely(Chat chat) {
      expectEverybody(chat);
      expect(chat.looksDirect, isTrue);
      expect(chat.likelyId, lena);
      expect(chat.name, isNull);
      expect(chat.people, ['Lena']);
      expect(isNamed(chat), isFalse);
      // Those who read along are counted all the same.
      expect(chat.count, 3);
    }

    Future<void> startUnknown({
      List<String> others = const [bot, lena],
      List<Map<String, Object?>>? marks,
      List<String> by = const [lena],
    }) async {
      world.answers = false;
      await start({_dm: written(_dm, others: others, marks: marks, by: by)});
      await settle();
    }

    test('a private chat looks like one, also after a start', () async {
      await startUnknown();
      expectLikely(account.chat(_dm)!);
      await account.close();
      server.isOnline = false;
      await open();
      // In the first list that is there at all.
      expectLikely(account.chat(_dm)!);
    });

    test('nothing of it changes once everybody is known', () async {
      await startUnknown();
      final before = account.chat(_dm)!;
      world.answers = true;
      server.goOffline();
      await account.reaches(AccountState.offline);
      server.isOnline = true;
      final after = await account.looks(_dm, (chat) => chat.isDirect);
      expectPrivate(after);
      expect(after.likelyId, isNull);
      (Object?, Object?, String, Object?, bool) look(Chat chat) => (
        chat.personId,
        chat.name,
        chat.people.join(),
        chat.pictureId,
        isNamed(chat),
      );
      expect(look(after), look(before));
    });

    for (final (what, others, marks, by) in [
      ('the mark is forged', [bot, lena], [markBy(mallory)], [lena]),
      (
        'a stranger has written',
        [bot, lena, mallory],
        [markBy(bot)],
        [lena, mallory],
      ),
      (
        'a stranger is only counted',
        [bot, lena, mallory],
        [markBy(bot)],
        [lena],
      ),
      (
        'a second person has written',
        [bot, lena, ben],
        [markBy(bot)],
        [ben, lena],
      ),
      ('it is a group', [bot, lena], [markBy(bot, type: 'default')], [lena]),
    ]) {
      test('everybody is named if $what', () async {
        await startUnknown(others: others, marks: marks, by: by);
        final chat = account.chat(_dm)!;
        expectEverybody(chat);
        expect(chat.looksDirect, isFalse);
        expect(isNamed(chat), isTrue);
      });
    }

    for (final who in [mallory, ben]) {
      for (final writes in [true, false]) {
        test('names are back at once when $who '
            '${writes ? 'writes' : 'joins'}', () async {
          await startUnknown();
          expectLikely(account.chat(_dm)!);
          final seen = <Chat>[];
          final updates = account.chatUpdates.listen(
            (_) => seen.add(account.chat(_dm)!),
          );
          addTearDown(updates.cancel);
          world.happens(
            _dm,
            changes: {who: 'join'},
            events: [if (writes) says(who, r'$new', 'I am here')],
          );
          await account.looks(_dm, (chat) => !chat.looksDirect);
          await settle();
          expectEverybody(account.chat(_dm)!);
          expect(account.chat(_dm)!.looksDirect, isFalse);
          // Never for a moment without the name of whoever it is.
          for (final chat in seen) {
            if (chat.lastMessage!.senderId == who) {
              expect(isNamed(chat), isTrue);
            }
          }
        });
      }
    }

    test('names are back when somebody writes whom nobody has named', () async {
      await startUnknown();
      // The server need not say who that is, and has counted nobody more.
      world.happens(_dm, events: [says(mallory, r'$odd', 'I am here')]);
      final chat = await account.looks(
        _dm,
        (chat) => chat.lastMessage!.senderId == mallory,
      );
      expect(isNamed(chat), isTrue);
      await settle();
      expectEverybody(account.chat(_dm)!);
      expect(account.chat(_dm)!.looksDirect, isFalse);
    });

    test('the user can have everybody shown as Matrix has it', () async {
      await startUnknown();
      account.hidesBots = false;
      expect(account.chat(_dm)!.looksDirect, isFalse);
    });
  });

  group('older messages', () {
    /// A page of them, in which somebody who is long gone wrote, and in which
    /// Lena was called otherwise.
    Object page() => {
      'chunk': [
        text('an old one', sender: lena),
        text('I was here', sender: mallory),
        being(mallory),
        being(mallory, 'invite'),
      ],
      'state': [
        for (final old in [being(mallory), being(lena, 'join', 'Lena of old')])
          {...old, 'origin_server_ts': 1000},
      ],
      'start': 'before',
    };

    for (final afterStart in [true, false]) {
      test('change nothing about who is there '
          '(${afterStart ? 'after a start' : 'in one go'})', () async {
        await start({
          _dm: world.room(_dm, former: [mallory]),
        });
        await account.looks(_dm, (chat) => chat.isDirect);
        await settle();
        if (afterStart) {
          await account.close();
          await open();
        }
        server.overrides['/rooms/'] = (call) => call.path.endsWith('/messages')
            ? (200, page())
            : world.membersOf(call);
        final seen = <Chat>[];
        final updates = account.chatUpdates.listen(
          (_) => seen.add(account.chat(_dm)!),
        );
        addTearDown(updates.cancel);
        final timeline = await account.openTimeline(_dm);
        await timeline.loadOlder();
        await settle();
        expect(
          timeline.state.messages.map((m) => m.content),
          contains(const TextContent('I was here')),
        );
        await timeline.close();
        for (final chat in [...seen, account.chat(_dm)!]) {
          expectPrivate(chat);
        }
      });
    }
  });

  group('a person for whom the bridge had another user before', () {
    const byNumber = '@whatsapp_4915550100:example.test';

    /// Newest first, as a server gives older ones.
    List<Map<String, Object?>> talk(String former) => [
      text('the last one', sender: lena),
      text('from my phone', sender: self),
      text('a stranger', sender: mallory),
      event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'an answer',
        'm.relates_to': {
          'm.in_reply_to': {'event_id': r'$asked'},
        },
      }, sender: former),
      {...text('a question', sender: former), 'event_id': r'$asked'},
    ];

    for (final (former, now) in [(byNumber, lena), (lena, byNumber)]) {
      for (final called in ['Lena', 'Lena Brandt']) {
        for (final isNamed in [true, false]) {
          test('$former as $called, '
              '${isNamed ? 'who has left' : 'of whom nobody tells'}', () async {
            world.called.addAll({former: called, now: 'Lena'});
            final mark = markBy(bot, account: '49155509');
            final room = world.room(
              _dm,
              others: [bot, now, self],
              former: [if (isNamed) former],
              marks: [
                mark,
                serviceBy(bot, [self, bot]),
              ],
            );
            server.overrides['/rooms/'] = (call) =>
                call.path.endsWith('/messages')
                ? (
                    200,
                    {
                      'chunk': [
                        for (final said in talk(former))
                          said['sender'] == lena && former != lena
                              ? said
                              : {
                                  ...said,
                                  if (said['content'] case {
                                    'body': 'the last one',
                                  })
                                    'sender': now,
                                },
                      ],
                      'state': [
                        for (final who in [former, mallory])
                          {
                            ...being(
                              who,
                              'join',
                              who == former ? called : null,
                            ),
                            'origin_server_ts': 1000,
                          },
                      ],
                      'start': 'before',
                    },
                  )
                : world.membersOf(call);
            await start({_dm: room});
            await account.looks(_dm, (chat) => chat.isDirect);
            await settle();
            final timeline = await account.openTimeline(_dm);
            await timeline.loadOlder();
            await settle();
            final chat = account.chat(_dm)!;
            expectPrivate(chat, contact: now, named: 'Lena');
            expect(chat.formerIds, [if (isNamed) former]);
            Message of(String body) => timeline.state.messages.firstWhere(
              (m) => m.content == TextContent(body),
            );
            for (final body in ['a question', 'an answer']) {
              final message = of(body);
              expect(message.senderId, now);
              expect(message.senderName, 'Lena');
              expect(message.isNameShared, isFalse);
              expect(chat.namesSenderOf(message), isFalse);
              // The details say who it was.
              expect(message.writer!.id, former);
            }
            expect(of('an answer').replyTo!.message!.sender.id, now);
            expect(of('the last one').writer, isNull);
            expect(of('from my phone').senderId, self);
            expect(of('a stranger').senderId, mallory);
            expect(chat.namesSenderOf(of('a stranger')), isTrue);
            await timeline.close();
          });
        }
      }
    }

    test('is not the one who has the ID of the user', () async {
      await start({
        _dm: world.room(
          _dm,
          others: [bot, lena],
          former: [byNumber],
          marks: [markBy(bot, account: '4915550100')],
          timeline: [text('mine', sender: byNumber)],
        ),
      });
      final chat = await account.looks(
        _dm,
        (chat) => chat.isDirect && chat.lastMessage != null,
      );
      await settle();
      expect(chat.lastMessage!.senderId, byNumber);
      expect(chat.namesSenderOf(chat.lastMessage!), isTrue);
      expect(account.chat(_dm)!.formerIds, isEmpty);
    });

    test('is not somebody else who is there now', () async {
      await start({
        _dm: world.room(_dm, others: [bot, lena, ben], marks: [markBy(bot)]),
      });
      await settle();
      world.happens(_dm, events: [text('Hi', sender: ben)]);
      final chat = await account.looks(
        _dm,
        (chat) => chat.lastMessage?.senderId == ben,
      );
      expect(chat.looksDirect, isFalse);
      expect(chat.lastMessage!.writer, isNull);
    });

    test('stays joined', () async {
      const other = '!other:example.test';
      await start({
        _dm: world.room(_dm, others: [bot, byNumber]),
        other: world.room(other, others: [bot, ben]),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      await account.looks(other, (chat) => chat.isDirect);
      await account.joins.join([byNumber, ben]);
      world.happens(_dm, changes: {byNumber: 'leave', lena: 'join'});
      await account.looks(_dm, (chat) => chat.contactId == lena);
      await settle();
      expect(account.joins.now.all.single.contacts, [lena, ben]);
      // Once the user has said no it stays so.
      await account.joins.separate(lena);
      await settle();
      expect(account.joins.now.all, isEmpty);
    });
  });

  test('a name by hand goes along to the new user of a person', () async {
    const byNumber = '@whatsapp_4915550100:example.test';
    await start({
      _dm: world.room(_dm, others: [bot, byNumber]),
    });
    await account.looks(_dm, (chat) => chat.isDirect);
    await account.joins.rename({byNumber}, 'Aunt Lena');
    world.happens(_dm, changes: {byNumber: 'leave', lena: 'join'});
    await account.looks(_dm, (chat) => chat.contactId == lena);
    await settle();
    expect(account.joins.now.names[lena], 'Aunt Lena');
    // Taken away it does not come back.
    await account.joins.rename({lena}, null);
    await settle();
    expect(account.joins.now.names[lena], isNull);
    expect(account.joins.now.names[byNumber], isNull);
  });

  test('a call is no message, but only by the word of the bridge', () async {
    const said = 'Incoming call. Use the WhatsApp app to answer.';
    await start({
      _dm: world.room(_dm, timeline: [text(said, sender: lena)]),
      _group: world.room(
        _group,
        others: [bot, lena, mallory],
        marks: [markBy(bot)],
        timeline: [text(said, sender: mallory)],
      ),
    });
    final chat = await account.looks(
      _dm,
      (chat) => chat.lastMessage?.content is CallContent,
    );
    expect(
      chat.lastMessage!.content,
      const CallContent(
        step: CallStep.incoming,
        service: 'WhatsApp',
        said: said,
      ),
    );
    await settle();
    expect(account.chat(_group)!.lastMessage!.content, const TextContent(said));
  });

  group('forged', () {
    /// Everything that a stranger can write into a room, in any order.
    List<Map<String, Object?>> forgeries(String by, Random random) => [
      markBy(by, key: '$by/1'),
      markBy(by, names: by, key: '$by/2'),
      markBy(by, event_: 'uk.half-shot.bridge', key: '$by/3', older: 'dm'),
      markBy(by, type: null, older: 'dm', key: '$by/4'),
      event(
        'io.element.functional_members',
        {
          'service_members': [bot, by],
        },
        sender: by,
        stateKey: '',
      ),
      event(
        'com.beeper.room_type.v2',
        {'type': 'dm'},
        sender: by,
        stateKey: '',
      ),
      event('m.room.create', {'type': 'dm'}, sender: by, stateKey: 'x'),
    ]..shuffle(random);

    for (final stranger in [mallory, abroad, '@signal_1:example.test']) {
      test('signs of $stranger hide nobody, alone or together', () async {
        final random = Random(6);
        const count = 24;
        String id(int i) => '!$i:example.test';
        await start({
          for (var i = 0; i < count; i++)
            id(i): world.room(
              id(i),
              others: [
                bot,
                lena,
                // Also one who has written it and is gone again.
                if (i.isEven) stranger,
              ]..shuffle(random),
              former: [if (i.isOdd) stranger],
              marks: forgeries(
                stranger,
                random,
              ).take(1 + random.nextInt(7)).toList(),
            ),
          // Beside what the real bridge has written.
          for (var i = count; i < 2 * count; i++)
            id(i): world.room(
              id(i),
              others: [bot, lena, stranger]..shuffle(random),
              marks: [markBy(bot), ...forgeries(stranger, random)]
                ..shuffle(random),
            ),
          _dm: world.room(_dm),
        });
        await account.looks(_dm, (chat) => chat.isDirect);
        await settle();
        for (var i = 0; i < 2 * count; i++) {
          expectEverybody(account.chat(id(i))!);
          expect(account.botChat(id(i)), isNull);
          expect(account.chat(id(i))!.bridge != null, i >= count);
        }
      });
    }

    test('signs that come later change nothing either', () async {
      await start({
        _dm: world.room(_dm, marks: []),
        _group: world.room(_group, others: [bot, lena, mallory]),
      });
      final random = Random(7);
      for (var i = 0; i < 6; i++) {
        for (final id in [_dm, _group]) {
          world.happens(
            id,
            events: forgeries(mallory, random).take(4).toList(),
          );
        }
      }
      await settle();
      expectEverybody(account.chat(_dm)!);
      expectEverybody(account.chat(_group)!);
    });

    test('service members alone hide nobody', () async {
      await start({
        _dm: world.room(
          _dm,
          marks: [
            event(
              'io.element.functional_members',
              {
                'service_members': [bot],
              },
              sender: bot,
              stateKey: '',
            ),
          ],
        ),
      });
      await settle();
      expectEverybody(account.chat(_dm)!);
      expect(account.chat(_dm)!.bridge, isNull);
    });
  });

  group('at once', () {
    /// Every look of the chat from now on.
    List<Chat> watch(String id) {
      final seen = <Chat>[];
      final updates = account.chatUpdates.listen(
        (_) => seen.add(account.chat(id)!),
      );
      addTearDown(updates.cancel);
      return seen;
    }

    for (final membership in ['join', 'invite']) {
      test('everybody is shown when a stranger comes ($membership)', () async {
        await start({_dm: world.room(_dm)});
        await account.looks(_dm, (chat) => chat.isDirect);
        await settle();
        final seen = watch(_dm);
        world.happens(
          _dm,
          changes: {mallory: membership},
          events: [text('Hello', sender: mallory)],
        );
        await account.looks(_dm, (chat) => !chat.isDirect);
        // Never the message of the stranger beside a chat of two.
        for (final chat in seen) {
          expect(chat.isDirect, isFalse);
          expect(chat.bridge?.hidden ?? const <Person>[], isEmpty);
        }
        world.happens(_dm, changes: {mallory: 'leave'});
        expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
      });
    }

    test('a private chat becomes a group and the other way round', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      world.happens(_dm, changes: {ben: 'join'});
      final group = await account.looks(_dm, (chat) => !chat.isDirect);
      expect(group.bridge!.hidden.single.id, bot);
      expect(group.people, ['Lena', 'Ben']);
      world.happens(_dm, changes: {ben: 'leave'});
      await account.looks(_dm, (chat) => chat.isDirect);
      // The bridge says something else about it, or nothing any more.
      world.happens(_dm, events: [markBy(bot, type: 'default')]);
      await account.looks(_dm, (chat) => !chat.isDirect);
      world.happens(_dm, events: [markBy(bot)]);
      await account.looks(_dm, (chat) => chat.isDirect);
      world.happens(
        _dm,
        events: [
          event('m.bridge', {}, sender: bot, stateKey: 'example.test/whatsapp'),
        ],
      );
      expectEverybody(await account.looks(_dm, (chat) => chat.bridge == null));
    });

    test('somebody else writes over the mark', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      world.happens(_dm, events: [markBy(mallory)]);
      expectEverybody(await account.looks(_dm, (chat) => chat.bridge == null));
    });

    test('a bridge stops, is confirmed again, and goes', () async {
      final bridge = await start({
        _dm: world.room(_dm),
        _talk: world.room(_talk, others: [bot], marks: [], name: null),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      await until(
        account.chatUpdates.map((_) => account.botChat(_talk)),
        () => account.botChat(_talk),
        (chat) => chat != null,
      );
      final registry = await account.bridgeRegistry();
      // Its bot calls itself something else.
      world.happens(
        _dm,
        events: [markBy(bot, protocol: 'signal', key: 'other')],
      );
      expectEverybody(await account.looks(_dm, (chat) => chat.bridge == null));
      await account.looks(_talk, (_) => true);
      expect(account.botChat(_talk), isNull);

      await registry.confirmAgain(
        bridge.id,
        seen: registry.bridges.single.stop!,
      );
      // Both marks are its own now, and both call it a private chat.
      expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
      expect(account.chat(_talk), isNull);

      await registry.remove(bridge.id);
      expectEverybody(await account.looks(_dm, (chat) => chat.bridge == null));
      await account.looks(_talk, (_) => true);
      await account.confirm();
      expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
    });

    test('somebody at the service takes another name', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      final renamed = being(lena);
      (renamed['content']! as Map)['displayname'] = 'Lena Brandt';
      world.happens(_dm, events: [renamed]);
      await account.looks(_dm, (chat) => chat.people.single == 'Lena Brandt');
      expect(account.chat(_dm)!.contactId, lena);
    });

    test('a chat that is left is gone', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      server.pushOther('leave', _dm);
      await until(
        account.chatUpdates,
        () => account.chats,
        (all) => all.isEmpty,
      );
      // Coming back, nothing of before counts.
      world.answers = false;
      world.push({
        _dm: world.room(_dm, others: [bot, lena, mallory]),
      });
      await account.looks(_dm, (chat) => chat.bridge != null);
      expectEverybody(account.chat(_dm)!);
    });
  });

  group('a gap in the sync', () {
    test(
      'keeps the look for a moment, until the server has answered',
      () async {
        await start({_dm: world.room(_dm)});
        await account.looks(_dm, (chat) => chat.isDirect);
        final looks = <bool>{};
        final updates = account.chatUpdates.listen(
          (_) => looks.add(account.chat(_dm)!.isDirect),
        );
        final asked = world.questions.length;
        world.happens(_dm, hasGap: true, events: [text('later', sender: lena)]);
        await settle();
        await updates.cancel();
        expect(world.questions, hasLength(asked + 1));
        expect(looks, {true}, reason: 'nothing flickers');
      },
    );

    test('a stranger who took the place of somebody in it is seen', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      // The count is the same, and the sync says nothing about either.
      world.happens(
        _dm,
        hasGap: true,
        changes: {lena: 'leave', mallory: 'join'},
        events: [text('later', sender: bot)],
      );
      expectEverybody(await account.looks(_dm, (chat) => !chat.isDirect));
    });

    test('everybody is shown if the server does not say', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      world.answers = false;
      world.happens(
        _dm,
        hasGap: true,
        changes: {lena: 'leave', mallory: 'join'},
        events: [text('later', sender: bot)],
      );
      final watch = Stopwatch()..start();
      expectEverybody(await account.looks(_dm, (chat) => !chat.isDirect));
      expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    });

    // The question about the people is not answered, and nobody waits for it.
    for (final (what, changes, writer) in [
      ('one more is there', {mallory: 'join'}, bot),
      ('one more is invited', {mallory: 'invite'}, bot),
      ('a stranger writes', {lena: 'leave', mallory: 'join'}, mallory),
    ]) {
      test('everybody is shown at once if $what', () async {
        await start({_dm: world.room(_dm)});
        await account.looks(_dm, (chat) => chat.isDirect);
        world.answers = false;
        final watch = Stopwatch()..start();
        world.happens(
          _dm,
          hasGap: true,
          changes: changes,
          events: [text('later', sender: writer)],
        );
        expectEverybody(await account.looks(_dm, (chat) => !chat.isDirect));
        expect(watch.elapsed, lessThan(const Duration(milliseconds: 2500)));
      });
    }

    test('gaps one after the other do not keep the look any longer', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      world.answers = false;
      var isOver = false;
      final watch = Stopwatch()..start();
      world.happens(_dm, hasGap: true, changes: {lena: 'leave', ben: 'join'});
      final shown = account
          .looks(_dm, (chat) => !chat.isDirect)
          .whenComplete(() => isOver = true);
      while (!isOver && watch.elapsed < const Duration(seconds: 20)) {
        world.happens(_dm, hasGap: true, events: [text('x', sender: bot)]);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      expectEverybody(await shown);
      expect(watch.elapsed, lessThan(const Duration(seconds: 12)));
    });

    test('keeps the look while the server is slow', () async {
      BridgedChats.patience = patience;
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      final looks = <bool>{};
      final updates = account.chatUpdates.listen(
        (_) => looks.add(account.chat(_dm)!.isDirect),
      );
      final gate = Completer<void>();
      world.holds = gate.future;
      world.happens(_dm, hasGap: true, events: [text('later', sender: lena)]);
      await staysSo(
        () => account.chat(_dm)!.isDirect,
        isTrue,
        time: const Duration(seconds: 5),
      );
      gate.complete();
      await settle();
      await updates.cancel();
      expect(looks, {true});
    });

    group('in which the app was closed', () {
      /// Closes the app before the server has said who is there.
      Future<void> restart(Map<String, String> changes) async {
        await start({_dm: world.room(_dm)});
        await account.looks(_dm, (chat) => chat.isDirect);
        world.answers = false;
        world.happens(
          _dm,
          hasGap: true,
          changes: changes,
          events: [text('later', sender: bot)],
        );
        await account.looks(
          _dm,
          (chat) => chat.lastMessage?.content == const TextContent('later'),
        );
        await account.close();
        server.isOnline = false;
        await open();
      }

      test('keeps the look from the first moment', () async {
        BridgedChats.patience = patience;
        await restart({});
        expectPrivate(account.chat(_dm)!);
        final looks = <bool>{};
        final updates = account.chatUpdates.listen(
          (_) => looks.add(account.chat(_dm)!.isDirect),
        );
        world.answers = true;
        server.isOnline = true;
        await account.reaches(AccountState.online);
        await settle();
        await updates.cancel();
        expect(looks, {true});
      });

      test('shows everybody once the server names a stranger', () async {
        await restart({lena: 'leave', mallory: 'join'});
        world.answers = true;
        server.isOnline = true;
        expectEverybody(await account.looks(_dm, (chat) => !chat.isDirect));
      });

      test('shows everybody at once where one more is counted', () async {
        await restart({mallory: 'join'});
        expectEverybody(account.chat(_dm)!);
      });

      test('shows everybody if the server never says', () async {
        await restart({lena: 'leave', mallory: 'join'});
        server.isOnline = true;
        expectEverybody(await account.looks(_dm, (chat) => !chat.isDirect));
      });
    });
  });

  group('the user themself at the service', () {
    test('is shown until they say so, and is not news', () async {
      await start({
        _dm: world.room(_dm, others: [bot, lena, self]),
      });
      final before = await account.looks(
        _dm,
        (chat) => chat.bridge?.people.isNotEmpty ?? false,
      );
      expect(before.isDirect, isFalse);
      expect(before.people, ['Lena', 'Alice (WA)']);
      await account.setOwnAtService(_dm, self, isOwn: true);
      final chat = account.chat(_dm)!;
      expectPrivate(chat);
      expect(chat.bridge!.own, {self});
      expect(chat.bridge!.hidden.map((p) => p.id), {bot, self});

      final news = <String>[];
      final all = account.news.listen(
        (one) => news.addAll([
          for (final chat in one.chats)
            for (final message in chat.unread)
              if (chat.chat.tellsOf(message)) message.senderId,
        ]),
      );
      world.happens(
        _dm,
        events: [
          text('from my phone', sender: self),
          text('Hi', sender: lena),
        ],
      );
      world.push({
        _dm: {
          'unread_notifications': {'notification_count': 2},
        },
      });
      await account.looks(_dm, (chat) => chat.unread > 0);
      await settle();
      expect(news.toSet(), {lena});
      await all.cancel();

      await account.setOwnAtService(_dm, self, isOwn: false);
      expect(account.chat(_dm)!.isDirect, isFalse);
    });

    group('is told by the bridge in a private chat', () {
      Map<String, Object?> room({
        String by = bot,
        List<String> service = const [self, bot],
        List<String> others = const [bot, lena, self],
        List<String> former = const [],
      }) => world.room(
        _dm,
        others: others,
        former: former,
        marks: [
          markBy(bot, account: '4915550100'),
          serviceBy(by, service),
        ],
      );

      test('and it holds for all its chats, until the user says no', () async {
        await start({
          _dm: room(),
          _group: world.room(
            _group,
            others: [bot, lena, ben, self],
            marks: [markBy(bot, type: 'default')],
          ),
        });
        expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
        final group = await account.looks(
          _group,
          (chat) => chat.bridge?.people.length == 2,
        );
        expect(group.bridge!.own, {self});

        await account.setOwnAtService(_dm, self, isOwn: false);
        world.happens(_dm, events: [text('Hi', sender: lena)]);
        await settle();
        expect(account.chat(_dm)!.isDirect, isFalse);
        await account.close();
        await open();
        expect(account.chat(_dm)!.isDirect, isFalse);
      });

      test('but by nobody else', () async {
        for (final MapEntry(key: what, value: told) in {
          'a stranger wrote it': room(by: mallory),
          'a person wrote it': room(by: lena),
          'it names a person behind the bot': room(service: [bot, lena]),
          'somebody else had the chat before': room(former: [mallory]),
          'a stranger is there': room(others: [bot, lena, self, mallory]),
        }.entries) {
          await start({_dm: told});
          await account.looks(_dm, (chat) => chat.bridge != null);
          await settle();
          final chat = account.chat(_dm)!;
          expect(chat.bridge!.own, isEmpty, reason: what);
          expect(chat.isDirect, isFalse, reason: what);
          await account.close();
          storage.delete();
          storage = await Storage.temporary();
          await open();
        }
      });
    });

    test('is not counted with what they write there', () async {
      await start({
        _dm: world.room(_dm, others: [bot, lena, self]),
      });
      await account.looks(_dm, (c) => c.bridge?.people.isNotEmpty ?? false);
      await account.setOwnAtService(_dm, self, isOwn: true);
      Future<void> writes(String sender, int count) async {
        world.push({
          _dm: {
            'timeline': {
              'events': [text('$count', sender: sender)],
            },
            'unread_notifications': {'notification_count': count},
          },
        });
        await account.looks(
          _dm,
          (chat) => chat.lastMessage?.content == TextContent('$count'),
        );
        await settle();
      }

      await writes(self, 1);
      expect(account.chat(_dm)!.unread, 0);
      await writes(lena, 2);
      expect(account.chat(_dm)!.unread, 1);
      // The bot stands in the chat with what it says, such as that something
      // did not arrive. So it counts.
      await writes(bot, 3);
      expect(account.chat(_dm)!.unread, 2);
      await account.setOwnAtService(_dm, self, isOwn: false);
      await account.looks(_dm, (chat) => chat.unread == 3);
      await account.setOwnAtService(_dm, self, isOwn: true);
      await account.looks(_dm, (chat) => chat.unread == 2);
      account.hidesBots = false;
      await account.looks(_dm, (chat) => chat.unread == 3);
    });

    test('is nobody else', () async {
      await start({
        _dm: world.room(_dm),
        _group: world.room(_group, marks: [], others: [mallory]),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      for (final user in [mallory, bot, userId, abroad]) {
        await expectLater(
          account.setOwnAtService(_dm, user, isOwn: true),
          failsBecause(RefusalReason.notAllowed),
        );
      }
      await expectLater(
        account.setOwnAtService(_group, lena, isOwn: true),
        failsWith(AccountFailure.wrongState),
      );
    });
  });

  group('a chat with a bot', () {
    test('is in no list, no search and no news, but can be opened', () async {
      final news = <String>[];
      final all = account.news.listen(
        (one) => news.addAll(one.chats.map((chat) => chat.chat.id)),
      );
      await start({
        _dm: world.room(_dm),
        _talk: world.room(
          _talk,
          others: [bot],
          marks: [],
          name: null,
          creator: userId,
          timeline: [text('needle in the talk', sender: bot)],
        ),
      });
      await until<Object?>(
        account.chatUpdates.map((_) => account.botChat(_talk)),
        () => account.botChat(_talk),
        (chat) => chat != null,
      );
      expect(account.botChat(_talk)!.people, ['WhatsApp bridge bot']);
      expect(account.chat(_talk), isNull);
      expect(
        (await account.looks(_dm, (c) => c.isDirect)).bridge!.botChatId,
        _talk,
      );
      news.clear();
      world
        ..happens(_talk, events: [text('another needle', sender: bot)])
        ..happens(_dm, events: [text('a needle for me', sender: lena)]);
      await account.looks(_dm, (chat) => chat.lastMessage != null);
      await settle();
      expect(news, isNot(contains(_talk)));
      await all.cancel();
      await storage.isIndexed(account);
      final hits = await account.search.find(SearchQuery('needle'));
      expect(hits.hits.map((hit) => hit.chatId), {_dm});
      // What is typed to a bot can be a secret.
      await account.saveDraft(_talk, const Draft('login'));
      expect(account.draftOf(_talk), isNull);

      final timeline = await account.openTimeline(_talk);
      expect(
        timeline.state.messages.map((m) => m.content),
        contains(const TextContent('needle in the talk')),
      );
      await timeline.close();
    });

    // The server names nobody in a room that has a name, and an old room can be
    // without a count.
    for (final (what, name, hasSummary) in [
      ('a name', 'WhatsApp bridge bot', true),
      ('no count of its people', null, false),
      ('a name and no count', 'WhatsApp bridge bot', false),
    ]) {
      test('is in no list if it has $what, without being opened', () async {
        final talk = world.room(
          _talk,
          others: [bot],
          marks: [],
          name: name,
          creator: userId,
        );
        if (!hasSummary) talk.remove('summary');
        server.push({
          'rooms': {
            'join': {_dm: world.room(_dm), _talk: talk},
          },
        });
        // The account is older than the yes to the bridge.
        await account.signInTo(server);
        await settle();
        expect(account.chat(_talk), isNotNull);
        await account.confirm();
        await until<Object?>(
          account.chatUpdates.map((_) => account.botChat(_talk)),
          () => account.botChat(_talk),
          (chat) => chat != null,
        );
        expect(account.chat(_talk), isNull);

        // From then on it is never seen, also not in the first moment.
        await account.close();
        await open();
        final seen = <String>{};
        final all = account.chatUpdates.listen(
          (_) => seen.addAll(account.chats.map((chat) => chat.id)),
        );
        seen.addAll(account.chats.map((chat) => chat.id));
        await settle();
        expect(seen, contains(_dm));
        expect(seen, isNot(contains(_talk)));
        await all.cancel();
      });
    }

    group('after a gap in the sync', () {
      Future<Set<String>> begin() async {
        await start({
          _dm: world.room(_dm),
          _talk: world.room(
            _talk,
            others: [bot],
            marks: [],
            name: 'WhatsApp bridge bot',
            creator: userId,
          ),
        });
        await until<Object?>(
          account.chatUpdates.map((_) => account.botChat(_talk)),
          () => account.botChat(_talk),
          (chat) => chat != null,
        );
        final seen = <String>{};
        final all = account.chatUpdates.listen(
          (_) => seen.addAll(account.chats.map((chat) => chat.id)),
        );
        addTearDown(all.cancel);
        return seen;
      }

      test('stays out of the list while the server is slow', () async {
        BridgedChats.patience = patience;
        final seen = await begin();
        world.answers = false;
        world.happens(
          _talk,
          hasGap: true,
          events: [text('much was said', sender: bot)],
        );
        await settle();
        // Longer than a chat with people keeps its look.
        await staysSo(
          () => seen,
          isNot(contains(_talk)),
          time: const Duration(seconds: 4),
        );
        await settle();
        expect(seen, isNot(contains(_talk)));
      });

      test('comes back at once if somebody else is there', () async {
        await begin();
        world.answers = false;
        world.happens(
          _talk,
          hasGap: true,
          changes: {mallory: 'join'},
          events: [text('later', sender: bot)],
        );
        await account.looks(_talk, (_) => true);
        expect(account.botChat(_talk), isNull);
      });

      test(
        'comes back at once if a stranger writes in place of the bot',
        () async {
          await begin();
          world.answers = false;
          final watch = Stopwatch()..start();
          world.happens(
            _talk,
            hasGap: true,
            changes: {bot: 'leave', mallory: 'join'},
            events: [text('later', sender: mallory)],
          );
          await account.looks(_talk, (_) => true);
          expect(watch.elapsed, lessThan(const Duration(milliseconds: 2500)));
        },
      );

      test(
        'comes back soon if the server neither counts nor answers',
        () async {
          final talk = world.room(
            _talk,
            others: [bot],
            marks: [],
            name: null,
            creator: userId,
          )..remove('summary');
          await start({_dm: world.room(_dm), _talk: talk});
          await until<Object?>(
            account.chatUpdates.map((_) => account.botChat(_talk)),
            () => account.botChat(_talk),
            (chat) => chat != null,
          );
          world.answers = false;
          world.people[_talk]![mallory] = 'join';
          final watch = Stopwatch()..start();
          world.happens(_talk, hasGap: true, events: [text('x', sender: bot)]);
          await account.looks(_talk, (_) => true);
          expect(watch.elapsed, lessThan(const Duration(seconds: 12)));
        },
      );

      test('comes back if somebody was there meanwhile', () async {
        await begin();
        world.happens(
          _talk,
          hasGap: true,
          changes: {mallory: 'leave'},
          events: [text('later', sender: bot)],
        );
        await account.looks(_talk, (_) => true);
        expect(account.botChat(_talk), isNull);
      });
    });

    test('people in a chat with a name are asked for once', () async {
      server.push({
        'rooms': {
          'join': {
            // Cannot be the chat with a bot, whoever is in it.
            _group: world.room(
              _group,
              others: [mallory],
              marks: [],
              creator: mallory,
            ),
            for (var i = 0; i < 5; i++)
              '!named$i:example.test': world.room(
                '!named$i:example.test',
                others: [mallory],
                marks: [],
              ),
          },
        },
      });
      await account.signInTo(server);
      await settle();
      world.questions.clear();
      await account.confirm();
      await settle();
      expect(world.questions, hasLength(1));
      final body = server.calls
          .lastWhere((call) => call.path.endsWith('/filter'))
          .body;
      expect((body['room']! as Map)['rooms'], hasLength(5));
      await account.close();
      world.questions.clear();
      await open();
      await settle();
      expect(world.questions, isEmpty);
      expect(account.chats, hasLength(greaterThanOrEqualTo(5)));
    });

    test('is an ordinary chat if somebody else was in it', () async {
      // Whoever invites the bot into a chat and leaves must not hide it.
      await start({
        _group: world.room(
          _group,
          others: [bot],
          former: [mallory],
          marks: [],
          name: null,
          creator: userId,
        ),
        _talk: world.room(
          _talk,
          others: [bot],
          marks: [],
          name: null,
          creator: mallory,
        ),
        _dm: world.room(_dm),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      await settle();
      expect(account.chatsWithBots, isEmpty);
      expect(account.chat(_group), isNotNull);
      expect(account.chat(_talk), isNotNull);
    });
  });

  test('a private chat without its person yet is no chat with a bot', () async {
    // Signal knows only a number, so the bot is alone there with the user.
    await start({
      _dm: world.room(_dm, others: [bot], name: '+4915550101'),
      _group: world.room(_group, others: [bot], name: null),
    });
    await account.looks(_group, (chat) => chat.bridge != null);
    await settle();
    expect(account.chatsWithBots, isEmpty);
    expect(account.chat(_dm)!.name, '+4915550101');
    expect(account.chat(_group)!.people, ['WhatsApp bridge bot']);
    for (final id in [_dm, _group]) {
      expectEverybody(account.chat(id)!);
      expect(account.chat(id)!.isWithBot, isFalse);
    }
    // Once the person is there, it is a private chat like any other.
    world.happens(_dm, changes: {lena: 'join'});
    expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
  });

  test('the chat with a bot comes back once its bridge is removed', () async {
    final bridge = await start({
      // Not one that would be recognised by itself.
      _talk: world.room(_talk, others: [bot], name: 'WhatsApp'),
    });
    await account.close();
    await storage.inspect(
      'matrix_work',
      (db) =>
          db.insert('bot_chats', {'chat_id': _talk, 'bot': bot, 'is_used': 1}),
    );
    await open();
    expect(account.chat(_talk), isNull);
    expect(account.botChat(_talk), isNotNull);
    await (await account.bridgeRegistry()).remove(bridge.id);
    await account.looks(_talk, (_) => true);
    expect(account.chatsWithBots, isEmpty);
    await account.close();
    await open();
    expect(account.chat(_talk), isNotNull);
  });

  test('chats look native on a workplace device as well', () async {
    await account.close();
    account = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {_dm},
      httpClient: server,
      loadProfiles: loadBook,
    );
    // It asks for the state of its chats with all members.
    final room = world.room(_dm);
    ((room['state']! as Map)['events']! as List<Map<String, Object?>>).addAll([
      being(bot),
      being(lena),
    ]);
    await start({_dm: room});
    expectPrivate(await account.looks(_dm, (chat) => chat.isDirect));
    world.happens(_dm, changes: {mallory: 'join'});
    expectEverybody(await account.looks(_dm, (chat) => !chat.isDirect));
  });

  group('everybody is shown if the user wants that', () {
    test('at once, for all bridges, and the other way round', () async {
      await start({
        _dm: world.room(_dm, others: [bot, lena, self]),
        _group: world.room(
          _group,
          others: [bot, lena, ben],
          marks: [markBy(bot, type: 'default')],
          name: null,
        ),
        _talk: world.room(
          _talk,
          others: [bot],
          marks: [],
          name: null,
          timeline: [text('needle in the talk', sender: bot)],
        ),
      });
      await account.looks(
        _dm,
        (chat) => chat.bridge?.people.isNotEmpty ?? false,
      );
      await account.setOwnAtService(_dm, self, isOwn: true);
      expectPrivate(account.chat(_dm)!);
      expect(account.hidesBots, isTrue);
      server.overrides['/user_directory/search'] = (_) => (
        200,
        {
          'results': [
            {'user_id': bot},
          ],
        },
      );
      expect(await account.directory.findPeople('bot'), isEmpty);

      account.hidesBots = false;
      expectEverybody(account.chat(_dm)!);
      expect(account.chat(_dm)!.bridge!.own, isEmpty);
      expect(account.chat(_group)!.people, contains('WhatsApp bridge bot'));
      expect(await account.directory.findPeople('bot'), hasLength(1));
      // It is listed, without a word of what was said there.
      expect(account.chatsWithBots, isEmpty);
      final talk = account.chat(_talk)!;
      expect(talk.isWithBot, isTrue);
      expect(talk.lastMessage, isNull);
      expect(talk.unread, 0);
      final news = <String>[];
      final all = account.news.listen(
        (one) => news.addAll(one.chats.map((chat) => chat.chat.id)),
      );
      world.happens(_talk, events: [text('needle again', sender: bot)]);
      await settle();
      expect(news, isNot(contains(_talk)));
      expect(account.chat(_talk)!.lastMessage, isNull);
      await all.cancel();
      await storage.isIndexed(account);
      final hits = await account.search.find(SearchQuery('needle'));
      expect(hits.hits, isEmpty);

      account.hidesBots = true;
      expectPrivate(account.chat(_dm)!);
      expect(account.chat(_talk), isNull);
      expect(account.botChat(_talk), isNotNull);
    });

    test('an open chat follows', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      final timeline = await account.openTimeline(_dm);
      Set<String> typing() => {for (final p in timeline.state.typing) p.id};
      server.pushOther('join', _dm, {
        'ephemeral': {
          'events': [
            {
              'type': 'm.typing',
              'content': {
                'user_ids': [bot, lena],
              },
            },
          ],
        },
      });
      await until(timeline.states, () => timeline.state, (_) {
        return typing().isNotEmpty;
      });
      expect(typing(), {lena}, reason: 'a bot does not write');
      account.hidesBots = false;
      expect(typing(), {bot, lena});
      account.hidesBots = true;
      expect(typing(), {lena});
      await timeline.close();
    });
  });

  test('an answer about the people that is overtaken does not count', () async {
    await start({_dm: world.room(_dm)});
    await account.looks(_dm, (chat) => chat.isDirect);
    // The server says who is there, and before that arrives, Mallory joins in
    // place of Lena in a sync with a gap, which need not bring any message.
    final gate = Completer<void>();
    world.holds = gate.future;
    final asked = world.questions.length;
    world.happens(_dm, hasGap: true, events: [text('later', sender: bot)]);
    for (var i = 0; world.questions.length == asked && i < 500; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    world.happens(_dm, hasGap: true, changes: {lena: 'leave', mallory: 'join'});
    // The chat of another room shows that it has arrived.
    world.push({
      _group: world.room(_group, others: [ben], marks: []),
    });
    await account.looks(_group, (_) => true);
    world
      ..holds = null
      ..answers = false;
    gate.complete();
    // Now nobody answers again, so the old answer is all there is.
    await Future<void>.delayed(const Duration(seconds: 4));
    expectEverybody(account.chat(_dm)!);
    final members = await storage.opened['matrix']!.query('known_people');
    expect(members.map((row) => row['room']), isNot(contains(_dm)));
  });

  // After a start the SDK has nobody in memory, and only the look knows them.
  for (final isAgain in [false, true]) {
    test('a new name is told in every order, also while a look runs'
        '${isAgain ? ', after a start' : ''}', () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.people.contains('Lena'));
      if (isAgain) {
        await account.close();
        await open();
        await account.looks(_dm, (chat) => chat.people.contains('Lena'));
      }
      // Not a name: the next place that has one counts, so that one old name left
      // anywhere is seen.
      const without = 'whatsapp_lid-1';
      final random = Random(3);
      for (var round = 0; round < 15; round++) {
        for (final name in ['Lena', without]) {
          final person = being(lena, 'join', name);
          final chat = event(
            'm.room.name',
            {'name': name},
            sender: bot,
            stateKey: '',
          );
          // Another look at the same room begins with each of them, and with a
          // gap the server is asked who is there, some of it before the new name.
          final again = markBy(bot);
          if (round % 5 == 4) {
            final gate = Completer<void>();
            world
              ..holds = gate.future
              ..happens(
                _dm,
                hasGap: true,
                events: [text('later', sender: bot)],
              );
            unawaited(
              Future<void>.delayed(
                Duration(milliseconds: random.nextInt(30)),
                gate.complete,
              ),
            );
            await Future<void>.delayed(
              Duration(milliseconds: random.nextInt(20)),
            );
          }
          world.called[lena] = name;
          final order = [person, chat, again]..shuffle(random);
          final parts = switch (round % 3) {
            0 => [order],
            1 => [
              for (final one in order) [one],
            ],
            _ => [order.sublist(0, 2), order.sublist(2)],
          };
          for (final part in parts) {
            world.happens(_dm, events: part);
            final wait = random.nextInt(4);
            if (wait > 0) {
              await Future<void>.delayed(Duration(milliseconds: wait * 3));
            }
          }
          final people = [if (name != without) name];
          await account.looks(
            _dm,
            (chat) => chat.people.length == people.length,
          );
          await comesToRest(() => server.calls.length);
          expect(account.chat(_dm)!.people, people, reason: 'round $round');
        }
      }
    }, timeout: const Timeout(Duration(minutes: 4)));
  }

  test('that a bot joins, is no message and no news', () async {
    await start({
      _dm: world.room(_dm, others: [lena], marks: [markBy(lena)]),
    });
    await account.looks(_dm, (chat) => chat.isDirect);
    final news = <Message>[];
    final all = account.news.listen(
      (one) => news.addAll(one.chats.expand((chat) => chat.unread)),
    );
    world.happens(_dm, changes: {bot: 'join'});
    await account.looks(_dm, (chat) => chat.bridge?.hidden.isNotEmpty ?? false);
    expectPrivate(account.chat(_dm)!);
    expect(account.chat(_dm)!.lastMessage, isNull);
    expect(news, isEmpty);
    await all.cancel();
    final timeline = await account.openTimeline(_dm);
    expect(timeline.state.messages, isEmpty);
    await timeline.close();
  });

  test('only the person has read a message, not the bot', () async {
    await start({_dm: world.room(_dm)});
    await account.looks(_dm, (chat) => chat.isDirect);
    final mine = text('Hello');
    world.happens(_dm, events: [mine]);
    final timeline = await account.openTimeline(_dm);
    await until(
      timeline.states,
      () => timeline.state,
      (state) => state.messages.isNotEmpty,
    );
    Future<void> reads(String user) async {
      server.pushOther('join', _dm, {
        'ephemeral': {
          'events': [
            {
              'type': 'm.receipt',
              'content': {
                mine['event_id']: {
                  'm.read': {
                    user: {'ts': 1},
                  },
                },
              },
            },
          ],
        },
      });
      await settle();
    }

    await reads(bot);
    expect(timeline.state.seenUpToOf, isEmpty);
    expect(timeline.state.messages.single.readBy, isEmpty);
    // It can mean that the service has the message, so it is not lost.
    final receipts = account.sdkClient!.rooms
        .firstWhere((room) => room.id == _dm)
        .receiptState
        .global
        .otherUsers;
    expect(receipts[bot]?.eventId, mine['event_id']);
    await reads(lena);
    expect(timeline.state.seenUpToOf, {null: mine['event_id']});
    expect(timeline.state.messages.single.readBy.single.person.id, lena);
    // Beside a stranger the bot is one of all who have read it.
    world.happens(_dm, changes: {mallory: 'join'});
    await until(
      timeline.states,
      () => timeline.state,
      (state) => state.messages.single.readBy.length == 2,
    );
    expect(timeline.state.seenUpToOf, isEmpty);
    await timeline.close();
  });

  test('hiding makes nothing safer than it is', () async {
    await start({_dm: world.room(_dm, isEncrypted: true)});
    final chat = await account.looks(_dm, (chat) => chat.isDirect);
    expect(chat.isEncrypted, isTrue);
    // The one identity that could be compared would not be that of the person.
    expect(account.ownIdentity.personIn(_dm), isNull);
    server.overrides['/keys/query'] = (call) => (
      200,
      {
        'device_keys': {
          for (final user in (call.body['device_keys']! as Map).keys)
            user: <String, Object?>{},
        },
      },
    );
    final timeline = await account.openTimeline(_dm);
    await settle();
    // That nobody can read along is said, although the bot is hidden.
    final state = await until(
      timeline.states,
      () => timeline.state,
      (state) => state.unreached != null,
    );
    expect(state.unreached, Unreached.everybody);
    expect(state.bridge!.bot.id, bot);
    expect(state.bridge!.trust, BridgeTrust.noDevice);
    await timeline.close();
    final settings = await account.openSettings(_dm);
    await settings.loadMembers();
    expect(settings.state.members.map((m) => m.person.id), {userId, bot, lena});
    expect(settings.state.memberCount, 3);
    await settings.close();
  });

  test(
    'writing to somebody at the service leads to the chat there is',
    () async {
      await start({_dm: world.room(_dm)});
      await account.looks(_dm, (chat) => chat.isDirect);
      expect(await account.directory.startChat(lena), _dm);
      expect(server.called('/createRoom'), isEmpty);
      server.overrides['/user_directory/search'] = (_) => (
        200,
        {
          'results': [
            {'user_id': bot},
            {'user_id': ben},
          ],
        },
      );
      final found = await account.directory.findPeople('whatsapp');
      expect(found.map((one) => one.person.id), [ben]);
    },
  );

  test(
    'a chat that is opened looks from the first moment as it stays',
    () async {
      BridgedChats.patience = patience;
      final others = [
        for (var i = 10; i < 139; i++) '@whatsapp_lid-$i:example.test',
      ];
      await start({
        _dm: world.room(
          _dm,
          others: [bot, lena, self],
          marks: [
            markBy(bot, account: '4915550100'),
            serviceBy(bot, const [self, bot]),
          ],
          timeline: [
            text('Hi', sender: lena),
            text('Hello', sender: self),
          ],
        ),
        _group: world.room(
          _group,
          others: [bot, ...others],
          marks: [markBy(bot, type: 'default')],
          name: 'Many',
          timeline: [
            for (final id in others.take(20)) text('by $id', sender: id),
          ],
        ),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      await account.looks(_group, (chat) => chat.bridge?.people.length == 129);
      await settle();
      // While nobody looked much was said, and the app was closed in it.
      final gate = Completer<void>();
      world.holds = gate.future;
      for (final (id, by) in [(_dm, lena), (_group, others[3])]) {
        world.happens(id, hasGap: true, events: [text('later', sender: by)]);
        await account.looks(
          id,
          (chat) => chat.lastMessage?.content == const TextContent('later'),
        );
      }
      await account.close();
      await open();
      for (final id in [_dm, _group]) {
        String look(ChatTimeline timeline) {
          final chat = account.chat(id)!;
          return [
            (chat.isDirect, chat.name, chat.people, chat.count),
            (chat.bridge!.hidden, chat.bridge!.own, chat.bridge!.people.length),
            timeline.state.bridge,
            timeline.state.abilities.service,
            for (final message in timeline.state.messages)
              (message.senderName, message.isMine, message.content),
          ].join('\n');
        }

        final timeline = await account.openTimeline(id);
        final first = look(timeline);
        final looks = {first};
        final updates = [
          timeline.states.listen((_) => looks.add(look(timeline))),
          account.chatUpdates.listen((_) => looks.add(look(timeline))),
        ];
        await comesToRest(() => server.calls.length);
        if (id == _group) {
          gate.complete();
          await settle();
        }
        expect(looks, {first});
        for (final one in updates) {
          await one.cancel();
        }
        await timeline.close();
      }
    },
  );

  Future<void> startLarge(int count) => start({
    _group: world.room(
      _group,
      others: [
        bot,
        for (var i = 0; i < count; i++) '@whatsapp_${100 + i}:example.test',
      ],
      marks: [markBy(bot, type: 'default')],
      name: 'Many',
    ),
  });

  test('a large group is known before it is opened', () async {
    await startLarge(160);
    await account.looks(_group, (chat) => chat.bridge?.people.length == 160);
    expect(world.questions, hasLength(1));
    // And from the first moment after a start.
    await account.close();
    server.isOnline = false;
    await open();
    expect(account.chat(_group)!.bridge!.people, hasLength(160));
    expect(account.chat(_group)!.bridge!.hidden.single.id, bot);
  });

  test('a very large group is asked for once it is opened', () async {
    await startLarge(1100);
    await account.looks(_group, (chat) => chat.bridge != null);
    await settle();
    expect(world.questions, isEmpty);
    expectEverybody(account.chat(_group)!);
    final timeline = await account.openTimeline(_group);
    final chat = await account.looks(
      _group,
      (chat) => chat.bridge!.people.isNotEmpty,
    );
    expect(chat.bridge!.people, hasLength(1100));
    expect(chat.bridge!.hidden.single.id, bot);
    expect(world.questions, hasLength(1));
    await timeline.close();
  });

  group('many rooms at once', () {
    String id(int i) => '!$i:example.test';
    Map<String, Map<String, Object?>> rooms() => {
      for (var i = 0; i < 300; i++)
        // The newest one comes last.
        id(i): world.room(
          id(i),
          timeline: [
            {
              ...text('Hi', sender: lena),
              'origin_server_ts': DateTime(2026)
                  .add(Duration(minutes: i))
                  .millisecondsSinceEpoch,
            },
          ],
        ),
    };

    test('need two questions in all, the newest rooms first', () async {
      await start(rooms());
      await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.length == 300 && chats.every((chat) => chat.isDirect),
      );
      expect(world.questions, hasLength(2));
      expect(world.questions.map((call) => call.path), ['/sync', '/sync']);
      expect(world.asked.first.toSet(), {
        for (var i = 260; i < 300; i++) id(i),
      });
      expect(world.asked.last, hasLength(260));
    });

    test('do not hold up the one that is opened', () async {
      final answered = Completer<void>();
      world.holdsMany = answered.future;
      await start(rooms());
      await until(
        account.chatUpdates.map((_) => world.asked.length),
        () => world.asked.length,
        (count) => count == 1,
      );
      final timeline = await account.openTimeline(id(3));
      expectPrivate(await account.looks(id(3), (chat) => chat.isDirect));
      expect(account.chat(id(299))!.isDirect, isFalse);
      answered.complete();
      await account.looks(id(0), (chat) => chat.isDirect);
      await timeline.close();
    });
  });

  test('all orders of what can happen end in the same look', () async {
    await start({_dm: world.room(_dm)});
    await account.looks(_dm, (chat) => chat.isDirect);
    final random = Random(20261227);
    for (var round = 0; round < 25; round++) {
      final others = {
        for (final user in [bot, lena, ben, self, mallory, abroad])
          user: random.nextInt(3) > 0 ? 'leave' : 'join',
      };
      final steps = [
        for (final MapEntry(:key, :value) in others.entries)
          () => world.happens(
            _dm,
            changes: {key: value},
            hasGap: random.nextInt(4) == 0,
            events: [text('x', sender: bot)],
          ),
        () => world.happens(_dm, events: [markBy(mallory, key: 'm')]),
        () => world.happens(_dm, events: [markBy(bot)]),
      ]..shuffle(random);
      for (final step in steps) {
        step();
        if (random.nextBool()) await Future<void>.delayed(Duration.zero);
      }
      final present = {
        for (final MapEntry(:key, :value) in others.entries)
          if (value == 'join') key,
      };
      final people = present.difference({bot});
      final isShown = people.isEmpty || !{lena, ben, self}.containsAll(people);
      bool isRight(Chat chat) {
        final bridge = chat.bridge;
        if (bridge == null) return false;
        return isShown
            ? bridge.hidden.isEmpty && !chat.isDirect
            : bridge.people.length == people.length &&
                  bridge.people.containsAll(people) &&
                  chat.isDirect == (people.length == 1);
      }

      // However long it takes, and then it stays.
      await account.looks(_dm, isRight);
      await settle();
      expect(
        isRight(account.chat(_dm)!),
        isTrue,
        reason: 'round $round: $present',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('a chat that was replaced', () {
    const next = '!next:example.test';
    Map<String, Object?> end(String by) => event(
      'm.room.tombstone',
      {'body': 'moved', 'replacement_room': next},
      sender: by,
      stateKey: '',
    );

    /// Where [_dm] goes on, once the bridge is confirmed.
    Future<String?> after(
      String by, {
      List<Map<String, Object?>>? marks,
      Map<String, Object?>? predecessor,
      Map<String, Object?>? back,
    }) async {
      final to = world.room(next, marks: marks);
      final events = (to['state']! as Map)['events'] as List;
      if (predecessor != null) {
        ((events.first as Map)['content'] as Map)['predecessor'] = predecessor;
      }
      if (back != null) events.add(back);
      final from = world.room(_dm);
      ((from['state']! as Map)['events'] as List).add(end(by));
      await start({_dm: from, next: to});
      await account.looks(_dm, (chat) => chat.bridge != null);
      await settle();
      return account.chat(_dm)!.goesOnIn;
    }

    test('goes on where its bot says', () async {
      expect(await after(bot), next);
      expect(account.chat(_dm)!.isFolded, isTrue);
      expect(account.chat(next)!.isFolded, isFalse);
    });

    test('stays if somebody else says so', () async {
      expect(await after(lena), isNull);
    });

    test('stays if the bot of another bridge says so', () async {
      const other = '@signalbot:example.test';
      final from = world.room(_dm);
      ((from['state']! as Map)['events'] as List).add(end(other));
      await start({
        _dm: from,
        next: world.room(
          next,
          others: [other, ben],
          marks: [
            markBy(
              other,
              names: other,
              protocol: 'signal',
              key: 'example.test/signal',
            ),
          ],
          creator: other,
        ),
      });
      await account.confirm(bot: other, service: const ServiceId('signal'));
      await account.looks(_dm, (chat) => chat.bridge != null);
      await account.looks(next, (chat) => chat.bridge != null);
      await settle();
      expect(account.chat(_dm)!.goesOnIn, isNull);
    });

    test('goes on if both name each other', () async {
      expect(await after(userId, predecessor: {'room_id': _dm}), next);
    });

    test('stays if the other is no chat of the bridge', () async {
      expect(
        await after(bot, marks: [], predecessor: {'room_id': _dm}),
        isNull,
      );
    });

    test('two that name each other as the next both stay', () async {
      expect(
        await after(
          bot,
          back: event(
            'm.room.tombstone',
            {'body': 'moved', 'replacement_room': _dm},
            sender: bot,
            stateKey: '',
          ),
        ),
        isNull,
      );
    });
  });
}
