// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/fresh_tokens.dart';
import 'package:app_matrix/src/matrix_bot_room.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show FixedTimeoutHttpClient;

import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _bot = '@bot:example.test';
final _room = '/rooms/${Uri.encodeComponent(roomId)}';

/// What the chat with a bot does when the server lies, fails or falls silent.
/// The chat is a readable one: the invented server knows no keys. Encryption is
/// tested against a real one in `integration/bot_chats_test.dart`.
void main() {
  setUpAll(loadLibrary);

  late FakeServer server;
  late Storage storage;
  late MatrixAccount account;
  var now = DateTime.now();

  /// Who is in the chat, as the server says when it is asked.
  late List<Map<String, Object?>> members;

  /// What the server has of the chat, newest first.
  late List<Map<String, Object?>> chunk;

  setUp(() async {
    now = DateTime.now();
    server = FakeServer();
    storage = await Storage.temporary();
    members = [member(userId), member(_bot)];
    chunk = [];
    server.overrides['$_room/members'] = (_) => (200, {'chunk': members});
    server.overrides['$_room/messages'] = (_) =>
        (200, {'start': 'here', 'chunk': chunk});
    server.overrides['$_room/state/m.room.join_rules'] = (_) =>
        (200, {'join_rule': 'invite'});
    server.overrides['$_room/state/m.room.power_levels'] = (_) =>
        (200, {'redact': 0});
    account = await storage.openAccount(httpClient: server, now: () => now);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Map<String, Object?> update({
    List<Map<String, Object?>> state = const [],
    List<Map<String, Object?>> timeline = const [],
    String? gapUntil,
  }) => {
    'rooms': {
      'join': {
        roomId: {
          'summary': {
            'm.joined_member_count': 2,
            'm.invited_member_count': 0,
            'm.heroes': [_bot],
          },
          'state': {'events': state},
          'timeline': {
            'events': timeline,
            'limited': gapUntil != null,
            'prev_batch': ?gapUntil,
          },
        },
      },
    },
  };

  Future<MatrixBotRoom> open({bool mayBeReadable = true}) async {
    final opened = await account.botChats.open(
      _bot,
      mayBeReadable: mayBeReadable,
      isComplaint: (_) => false,
      holds: () => true,
    );
    if (opened is BotChatNotOpened) fail('not opened: ${opened.problem}');
    return (opened as BotChatOpened).room as MatrixBotRoom;
  }

  /// The chat with the bot, which was there before.
  Future<MatrixBotRoom> talking() async {
    await account.signInTo(server);
    server.push(
      update(
        state: [
          event('m.room.create', {'room_version': '10'}, stateKey: ''),
          member(userId),
          member(_bot),
        ],
        timeline: [text('Hello', sender: _bot)],
      ),
    );
    await until(account.chatUpdates, () => account.chats, (c) => c.isNotEmpty);
    return open();
  }

  Future<String?> send(
    BotRoom room, {
    String line = 'secret',
    bool mustVanish = true,
    bool mayBeReadable = true,
    bool Function()? isWanted,
  }) => room.send(
    Secret(line),
    mustVanish: mustVanish,
    mayBeReadable: mayBeReadable,
    isWanted: isWanted ?? () => true,
  );

  Iterable<Call> lines() => server.called('$_room/send/');
  Iterable<Call> deletions() => server.called('$_room/redact/');

  /// The IDs of the events that were deleted.
  List<String> deleted() => [
    for (final call in deletions())
      Uri.decodeComponent(call.path.split('/')[4]),
  ];

  Future<List<Map<String, Object?>>> noted() async =>
      storage.opened['matrix_work']!.query('bot_deletions');

  Future<void> happens(String what, FutureOr<bool> Function() test) async {
    for (var i = 0; i < 500; i++) {
      if (await test()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('Timed out waiting for $what');
  }

  Future<Leftovers> tidied(BotRoom room) => room.leftovers
      .firstWhere((left) => left.waiting == 0)
      .timeout(const Duration(seconds: 20));

  Matcher failsFor(FailReason reason) => throwsA(
    isA<BridgeFailure>().having((failure) => failure.reason, 'reason', reason),
  );
  final isUnknown = throwsA(isA<SendingUnknown>());

  /// The program ends and starts again.
  Future<void> restart() async {
    await account.close();
    account = await storage.openAccount(httpClient: server, now: () => now);
  }

  group('the ways out', () {
    test('the ID, and the line is noted before it leaves', () async {
      final room = await talking();
      List<Map<String, Object?>>? before;
      server.overrides['$_room/send/'] = (_) async {
        before = await noted();
        return (200, {'event_id': r'$line'});
      };
      expect(await send(room), r'$line');
      expect(lines().single.body, {'msgtype': 'm.text', 'body': 'secret'});
      expect(before!.single['event_id'], isNull);
      expect(
        before!.single['transaction_id'],
        lines().single.path.split('/').last,
      );
      expect('$before', isNot(contains('secret')));
      expect(deletions(), isEmpty);
      room.delete(r'$line');
      await happens('the deletion', () => deletions().isNotEmpty);
      expect(deleted(), [r'$line']);
      await happens('no note', () async => (await noted()).isEmpty);
    });

    for (final (what, answer) in <(String, Answer)>[
      ('refused', (_) => (403, {'errcode': 'M_FORBIDDEN'})),
      ('too much', (_) => (429, {'errcode': 'M_LIMIT_EXCEEDED'})),
      (
        'the session has ended',
        (_) => (401, {'errcode': 'M_UNKNOWN_TOKEN', 'soft_logout': true}),
      ),
      (
        'no connection',
        (_) => throw const SocketException("Failed host lookup: 'x'"),
      ),
      (
        'nobody there',
        (_) => throw SocketException(
          'Connection refused',
          osError: OSError('', switch (Platform.operatingSystem) {
            'macos' => 61,
            _ => 111,
          }),
        ),
      ),
    ]) {
      test('nothing was sent: $what', () async {
        final room = await talking();
        server.overrides['$_room/send/'] = answer;
        await expectLater(send(room), failsFor(FailReason.unreachable));
        await happens('no note', () async => (await noted()).isEmpty);
        // Now or never.
        server.overrides.remove('$_room/send/');
        await restart();
        await account.reaches(AccountState.online);
        await staysSo(
          () => lines(),
          hasLength(1),
          time: const Duration(milliseconds: 300),
        );
        expect(deletions(), isEmpty);
      });
    }

    for (final (what, answer) in <(String, Answer)>[
      ('a fault of the server', (_) => (500, {'errcode': 'M_UNKNOWN'})),
      ('a page before the server', (_) => (403, '<html>')),
      ('an answer without an ID', (_) => (200, {'event': 1})),
      ('an odd ID', (_) => (200, {'event_id': 'm123'})),
      ('no answer at all', (_) => throw const SocketException('Reset by peer')),
    ]) {
      test('nobody knows: $what', () async {
        final room = await talking();
        server.overrides['$_room/send/'] = answer;
        await expectLater(send(room), isUnknown);
        await expectLater(send(room, mustVanish: false), isUnknown);
        expect(lines(), hasLength(2));
        expect((await noted()).single['event_id'], isNull);
      });
    }

    test('nobody knows when the talk ends meanwhile', () async {
      final room = await talking();
      room.events.listen((_) {});
      server.overrides['$_room/send/'] = (_) => Completer<Never>().future;
      final sending = send(room);
      unawaited(
        happens('it', () => lines().isNotEmpty).then((_) => room.close()),
      );
      await expectLater(sending, isUnknown);
      await expectLater(send(room), failsFor(FailReason.unreachable));
    });

    test('nobody knows after a while without an answer', () async {
      final room = await talking();
      server.overrides['$_room/send/'] = (_) => Completer<Never>().future;
      final watch = Stopwatch()..start();
      await expectLater(send(room), isUnknown);
      // A talk waits for thirty.
      expect(watch.elapsed.inSeconds, inInclusiveRange(19, 28));
    });
  });

  group('right before a line leaves', () {
    test('the order is kept, and nothing comes in between', () async {
      final room = await talking();
      final order = <String>[];
      room.events.listen((event) => order.add('event'));
      final client = account.sdkClient! as MatrixClient;
      server.overrides['$_room/members'] = (_) async {
        // News that have just arrived, but nobody has read them yet.
        unawaited(
          client.store.transaction(
            () => Future.delayed(const Duration(milliseconds: 300)),
          ),
        );
        server.push(update(timeline: [text('What?', sender: _bot)]));
        while (!client.hasUnreadNews && order.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        return (200, {'chunk': members});
      };
      server.overrides['$_room/send/'] = (_) {
        order.add('sent');
        return (200, {'event_id': r'$line'});
      };
      await send(
        room,
        isWanted: () {
          order.add('wanted');
          // The next turn already finds the line on its way.
          Timer.run(() => order.add('turn with ${lines().length}'));
          return true;
        },
      );
      expect(order.take(3), ['event', 'wanted', 'turn with 1']);
    });

    test('no line waits for a new token once it was wanted', () async {
      final room = await talking();
      final client = account.sdkClient! as MatrixClient;
      final line = (client.httpClient as FixedTimeoutHttpClient).inner;
      final usual = (line as FreshTokens).token!;
      final order = <String>[];
      server.overrides['$_room/send/'] = (_) {
        order.add('sent');
        return (200, {'event_id': r'$line'});
      };
      await send(
        room,
        isWanted: () {
          // The sync has just heard that the token has ended.
          line.token = () async {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            order.add('new token');
            return usual();
          };
          return true;
        },
      );
      expect(order.first, 'sent');
      line.token = usual;
    });

    test('a line that is not wanted any more does not leave', () async {
      final room = await talking();
      expect(await send(room, isWanted: () => false), isNull);
      expect(lines(), isEmpty);
      await happens('no note', () async => (await noted()).isEmpty);
    });

    test('without consent nothing secret goes into a readable chat', () async {
      final room = await talking();
      expect(room.secretTrail, SecretTrail.readableChat);
      await expectLater(
        send(room, mayBeReadable: false),
        failsFor(FailReason.chatNotSafe),
      );
      expect(lines(), isEmpty);
      // A command holds nothing.
      await send(room, mustVanish: false, mayBeReadable: false);
      expect(lines(), hasLength(1));
    });

    for (final (what, who) in <(String, List<Map<String, Object?>>)>[
      ('the bot is gone', [member(userId)]),
      ('the user is gone', [member(_bot)]),
      ('nobody is named', []),
      (
        'somebody is invited',
        [
          member(userId),
          member(_bot),
          event('m.room.member', {
            'membership': 'invite',
          }, stateKey: '@eve:example.test'),
        ],
      ),
      (
        'somebody has an odd membership',
        [
          member(userId),
          member(_bot),
          event('m.room.member', {'membership': 7}, stateKey: '@eve:x.test'),
        ],
      ),
    ]) {
      test('it is refused if $what', () async {
        final room = await talking();
        members = who;
        await expectLater(
          send(room, mustVanish: false),
          failsFor(FailReason.chatNotSafe),
        );
        expect(lines(), isEmpty);
      });
    }

    test('it is refused if the server does not say who is there', () async {
      final room = await talking();
      server.overrides['$_room/members'] = (_) => (500, {'errcode': 'M_X'});
      await expectLater(send(room), failsFor(FailReason.unreachable));
      expect(lines(), isEmpty);
    });

    test('nothing leaves if it cannot be noted', () async {
      final room = await talking();
      await storage.opened['matrix_work']!.execute('DROP TABLE bot_deletions');
      await expectLater(send(room), failsFor(FailReason.unreachable));
      expect(lines(), isEmpty);
    });

    test('nothing leaves if the guard cannot be noted', () async {
      final room = await talking();
      final db = storage.opened['matrix_work']!;
      await db.execute('ALTER TABLE bot_chats RENAME TO away');
      room.guard();
      await expectLater(send(room), failsFor(FailReason.unreachable));
      // The answer to a mere command can be a code.
      await expectLater(
        send(room, mustVanish: false),
        failsFor(FailReason.unreachable),
      );
      expect(lines(), isEmpty);
      // Once it works again, all of it is written.
      await db.execute('ALTER TABLE away RENAME TO bot_chats');
      expect(await send(room), isNotNull);
      final chat = (await db.query('bot_chats')).single;
      expect(chat['guard_since'], isNotNull);
    });
  });

  group('the talk ends if', () {
    for (final (what, type, content) in [
      ('others may come in', 'm.room.join_rules', {'join_rule': 'public'}),
      ('others may knock', 'm.room.join_rules', {'join_rule': 'knock'}),
      (
        'everybody may read along',
        'm.room.history_visibility',
        {'history_visibility': 'world_readable'},
      ),
    ]) {
      for (final isLimited in [false, true]) {
        test('$what${isLimited ? ', told only as state' : ''}', () async {
          final room = await talking();
          final end = Completer<void>();
          room.events.listen((_) {}, onDone: end.complete);
          final change = [event(type, content, stateKey: '')];
          server.push(
            isLimited ? update(state: change) : update(timeline: change),
          );
          await end.future.timeout(const Duration(seconds: 10));
          await expectLater(send(room), failsFor(FailReason.chatNotSafe));
          expect(lines(), isEmpty);
        });
      }
    }
  });

  group('what a sync has left out', () {
    late Map<String, Object?> hello;

    List<String> bodies(List<BotRoomEvent> said) => [
      for (final one in said.whereType<BotSaid>()) ?one.message.body,
    ];

    Future<Object?> guarded() async =>
        (await storage.opened['matrix_work']!.query('bot_chats'))
            .single['guard_since'];

    /// A chat in which a deletion was the last that happened here. The server
    /// puts it behind what is on its way.
    Future<(MatrixBotRoom, List<BotRoomEvent>)> afterDeletion() async {
      final room = await talking();
      hello = text('Hello', sender: _bot);
      final code = text('code', sender: _bot);
      server.push(update(timeline: [hello, code]));
      final said = <BotRoomEvent>[];
      room.events.listen(said.add);
      server.overrides['$_room/redact/'] = (_) =>
          (200, {'event_id': r'$deletion'});
      await happens('the code', () => bodies(said).contains('code'));
      room.delete(code['event_id']! as String);
      await tidied(room);
      said.clear();
      chunk = [
        text('missed', sender: _bot),
        code,
        hello,
        {
          ...member(_bot),
          'content': {'membership': 'invite'},
          'sender': userId,
        },
      ];
      return (room, said);
    }

    Map<String, Object?> gap() => update(
      timeline: [text('after it', sender: _bot)],
      gapUntil: 'before',
    );

    test('is read up to the last sync, not up to a deletion of our '
        'own', () async {
      final (room, said) = await afterDeletion();
      room.guard();
      final before = deleted();
      server.push(gap());
      await happens('both', () => bodies(said).contains('missed'));
      expect(room.isOver, isFalse);
      expect(bodies(said), isNot(contains('Hello')));
      expect(deleted(), before);
    });

    test('is found after a restart, behind a deletion of our own', () async {
      await afterDeletion();
      await restart();
      final room = await open();
      final said = <BotRoomEvent>[];
      room.events.listen(said.add);
      server.push(gap());
      await happens('both', () => bodies(said).contains('missed'));
      expect(room.isOver, isFalse);
      expect(bodies(said), isNot(contains('Hello')));
    });

    test('is asked for again if the server fails', () async {
      final (_, said) = await afterDeletion();
      var tries = 0;
      server.overrides['$_room/messages'] = (_) => tries++ == 0
          ? (500, {'errcode': 'M_UNKNOWN'})
          : (200, {'start': 'here', 'chunk': chunk});
      server.push(gap());
      await happens('it', () => bodies(said).contains('missed'));
    });

    test('goes too if it cannot be read before a sign-in is over', () async {
      final (room, _) = await afterDeletion();
      final isBack = Completer<void>();
      server.overrides['$_room/messages'] = (_) async {
        await isBack.future;
        return (200, {'chunk': chunk});
      };
      room.guard();
      server.push(gap());
      await happens(
        'the question',
        () => server.called('$_room/messages').isNotEmpty,
      );
      room.release();
      await happens('the note of it', () async => await guarded() != null);
      expect(deleted(), hasLength(1));
      isBack.complete();
      await happens('the missed one', () => deleted().length == 2);
      expect(deleted().last, chunk.first['event_id']);
      await happens('no guard', () async => await guarded() == null);
      expect(room.isOver, isFalse);
    });

    test('stays if it was read before a sign-in is over', () async {
      final (room, said) = await afterDeletion();
      room.guard();
      server.push(gap());
      await happens('it', () => bodies(said).contains('missed'));
      final before = deleted();
      room.release();
      await happens('no guard', () async => await guarded() == null);
      await staysSo(deleted, before, time: const Duration(milliseconds: 300));
    });

    test('goes too if the program ends before it is read', () async {
      final (room, _) = await afterDeletion();
      server.overrides['$_room/messages'] = (_) => Completer<Never>().future;
      room.guard();
      server.push(gap());
      await happens(
        'the question',
        () => server.called('$_room/messages').isNotEmpty,
      );
      room.release();
      await happens('the note of it', () async => await guarded() != null);
      server.overrides['$_room/messages'] = (_) => (200, {'chunk': chunk});
      await restart();
      await happens('the missed one', () => deleted().length == 2);
      expect(deleted().last, chunk.first['event_id']);
      await happens('no guard', () async => await guarded() == null);
    });

    test('goes too if it comes after the time of a guard', () async {
      final (room, _) = await afterDeletion();
      room
        ..guard()
        ..close();
      final all = chunk;
      chunk = all.sublist(1);
      await happens(
        'the first look',
        () => server.called('$_room/messages').isNotEmpty,
      );
      // The computer sleeps meanwhile.
      now = now.add(const Duration(hours: 1));
      chunk = all;
      server.push(gap());
      await happens(
        'the missed one',
        () => deleted().contains(all.first['event_id']),
      );
      expect(deleted(), isNot(contains(hello['event_id'])));
      await happens('no guard', () async => await guarded() == null);
    });

    test('ends nothing and deletes nothing if its end is not there', () async {
      final (room, said) = await afterDeletion();
      final before = deleted();
      chunk = [...chunk]..removeAt(1);
      server.push(gap());
      await happens('what came with it', () => said.isNotEmpty);
      await staysSo(() => [room.isOver, bodies(said), deleted()], [
        false,
        ['after it'],
        before,
      ], time: const Duration(milliseconds: 300));
    });

    test('is handed out although something odd stands in it', () async {
      final (_, said) = await afterDeletion();
      final all = chunk;
      server.overrides['$_room/messages'] = (_) => (
        200,
        {
          'chunk': [
            {'type': 7},
            'odd',
            ...all,
          ],
        },
      );
      server.push(gap());
      await happens('it', () => bodies(said).contains('missed'));
    });

    test('is read once for each of several gaps', () async {
      final (_, said) = await afterDeletion();
      final between = text('between', sender: _bot);
      final all = chunk;
      server.overrides['$_room/messages'] = (call) => (
        200,
        {
          'chunk': call.url.queryParameters['from'] == 'before'
              ? all
              : [text('second', sender: _bot), between, ...all],
        },
      );
      server
        ..push(update(timeline: [between], gapUntil: 'before'))
        ..push(
          update(
            timeline: [text('end', sender: _bot)],
            gapUntil: 'later',
          ),
        );
      await happens('all', () => bodies(said).length == 4);
      expect(
        bodies(said),
        unorderedEquals(['missed', 'between', 'second', 'end']),
      );
    });

    test('is not asked for any more once the user has left', () async {
      await afterDeletion();
      server.overrides['$_room/messages'] = (_) =>
          (403, {'errcode': 'M_FORBIDDEN'});
      int asked() => server.called('$_room/messages').length;
      final before = asked();
      server.push(gap());
      await happens('the question', () => asked() > before);
      server.push({
        'rooms': {
          'leave': {roomId: <String, Object?>{}},
        },
      });
      await happens('no chat', () => account.chats.isEmpty);
      final then = asked();
      await staysSo(asked, then, time: const Duration(milliseconds: 2500));
    });

    test('a chat of which only deletions are here keeps the rest', () async {
      final (_, _) = await afterDeletion();
      Map<String, Object?> deletion(String id) => {
        ...event('m.room.redaction', {}, sender: _bot),
        'event_id': id,
        'redacts': r'$other',
      };
      final others = [deletion(r'$one'), deletion(r'$two')];
      server.push(update(timeline: others, gapUntil: 'before'));
      await happens(
        'only them',
        () async =>
            '${(await storage.opened['matrix']!.query('box_timeline_fragments', where: 'k LIKE ?', whereArgs: ['%$roomId%'])).map((row) => row['v'])}'
                .contains(r'$two'),
      );
      await restart();
      final room = await open();
      final hearing = room.events.listen((_) {});
      final code = text('new code', sender: _bot);
      chunk = [code, ...others.reversed, ...chunk];
      final before = deleted();
      room.guard();
      await hearing.cancel();
      await happens('the code', () => deleted().contains(code['event_id']));
      await tidied(room);
      expect(deleted(), [...before, code['event_id']]);
    });
  });

  group('a line of which nobody knows', () {
    Map<String, Object?> line(String id, {String? transaction}) => {
      ...event(
        'm.room.message',
        {'msgtype': 'm.text', 'body': 'secret'},
        unsigned: {'transaction_id': ?transaction},
      ),
      'event_id': id,
    };

    /// Sends one and loses the answer. Returns its transaction.
    Future<String> lost(BotRoom room) async {
      server.overrides['$_room/send/'] = (_) => (502, 'gone');
      await expectLater(send(room), isUnknown);
      return lines().last.path.split('/').last;
    }

    test('is deleted when it turns up', () async {
      final room = await talking();
      final transaction = await lost(room);
      server.push(
        update(
          timeline: [
            line(r'$other', transaction: 'another'),
            line(r'$mine', transaction: transaction),
          ],
        ),
      );
      await happens('the deletion', () => deletions().isNotEmpty);
      expect(deleted(), [r'$mine']);
      expect((await tidied(room)).isEmpty, isTrue);
    });

    test('is found after a restart', () async {
      final room = await talking();
      final transaction = await lost(room);
      chunk = [line(r'$mine', transaction: transaction)];
      await restart();
      await happens('the deletion', () => deletions().isNotEmpty);
      expect(deleted(), [r'$mine']);
      await happens('no note', () async => (await noted()).isEmpty);
    });

    test('is found after a day, when the server has forgotten how it was '
        'sent', () async {
      final room = await talking();
      await lost(room);
      chunk = [line(r'$mine')];
      now = now.add(const Duration(days: 2));
      await restart();
      await happens('the deletion', () => deletions().isNotEmpty);
      expect(deleted(), [r'$mine']);
    });

    test('is not mistaken after a day for what the user has written '
        'since', () async {
      final room = await talking();
      await lost(room);
      await expectLater(send(room), isUnknown);
      chunk = [
        for (final id in [r'$byHand', r'$second', r'$first']) line(id),
      ];
      now = now.add(const Duration(days: 2));
      await restart();
      await happens('no note', () async => (await noted()).isEmpty);
      expect(deleted(), unorderedEquals([r'$first', r'$second']));
    });

    test('is given up if it never came', () async {
      final room = await talking();
      final left = <int>[];
      room.leftovers.listen((one) => left.add(one.waiting));
      await lost(room);
      await happens(
        'a look',
        () => server.called('$_room/messages').isNotEmpty,
      );
      expect(await noted(), hasLength(1));
      now = now.add(const Duration(minutes: 3));
      await happens('no note', () async => (await noted()).isEmpty);
      expect(left, [0, 1, 0]);
      expect(deletions(), isEmpty);
    });
  });

  group('deleting', () {
    test('goes on after a fault, and is told', () async {
      final room = await talking();
      final left = <(int, int)>[];
      room.leftovers.listen((one) => left.add((one.waiting, one.refused)));
      var tries = 0;
      server.overrides['$_room/redact/'] = (_) => switch (tries++) {
        0 => (500, {'errcode': 'M_UNKNOWN'}),
        1 => (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 100}),
        _ => (200, {'event_id': r'$redaction'}),
      };
      room
        ..noteForDeletion(r'$a')
        ..delete(r'$a');
      await happens('all', () => left.length == 3);
      expect(left, [(0, 0), (1, 0), (0, 0)]);
      expect(deleted(), [r'$a', r'$a', r'$a']);
      room.delete(r'$a');
      await staysSo(
        () => deletions(),
        hasLength(3),
        time: const Duration(milliseconds: 100),
        reason: 'it is gone',
      );
    });

    test('is done here as well, before the server tells of it', () async {
      final room = await talking();
      final code = text('hidden code', sender: _bot);
      final said = <BotRoomEvent>[];
      room.events.listen(said.add);
      server.push(update(timeline: [code]));
      await happens('it', () => said.isNotEmpty);
      room.delete(code['event_id']! as String);
      await tidied(room);
      await account.close();
      final dump = await storage.dump();
      expect(dump, contains('Hello'));
      expect(dump, isNot(contains('hidden code')));
      account = await storage.openAccount(httpClient: server, now: () => now);
    });

    test('takes a message that the server does not have for gone', () async {
      final room = await talking();
      server.overrides['$_room/redact/'] = (_) =>
          (404, {'errcode': 'M_NOT_FOUND'});
      room.delete(r'$a');
      await happens('it', () => deletions().isNotEmpty);
      expect((await tidied(room)).isEmpty, isTrue);
    });

    test('takes every version first, from all pages', () async {
      final room = await talking();
      server.overrides['$_room/relations/'] = (call) => (
        200,
        call.url.queryParameters['from'] == null
            ? {
                'chunk': [
                  {...text('one', sender: _bot), 'event_id': r'$v1'},
                  'odd',
                  {'type': 7},
                ],
                'next_batch': 'more',
              }
            : {
                'chunk': [
                  {...text('two', sender: _bot), 'event_id': r'$v2'},
                ],
              },
      );
      room.delete(r'$a');
      await tidied(room);
      expect(deleted(), [r'$v1', r'$v2', r'$a']);
    });

    test('happens after a restart for all that was only noted', () async {
      final room = await talking();
      room
        ..noteForDeletion(r'$a')
        ..noteForDeletion(r'$b');
      await happens('the notes', () async => (await noted()).length == 2);
      expect(deletions(), isEmpty);
      await restart();
      await happens('both', () => deletions().length == 2);
      expect(deleted(), [r'$a', r'$b']);
    });

    test('ends with its time, also if the clock is set back', () async {
      final room = await talking();
      final hearing = room.events.listen((_) {});
      room.guard();
      await send(room, mustVanish: false);
      now = now.add(const Duration(minutes: 29, seconds: 58));
      await hearing.cancel();
      await happens(
        'the look at what was said',
        () => server.called('$_room/messages').isNotEmpty,
      );
      now = now.subtract(const Duration(days: 365));
      await Future<void>.delayed(const Duration(seconds: 3));
      server.push(update(timeline: [text('News', sender: _bot)]));
      await staysSo(
        () => deletions(),
        isEmpty,
        time: const Duration(milliseconds: 500),
      );
    });

    test('is tried once more before the user signs out', () async {
      final room = await talking();
      room.events.listen((_) {});
      room.guard();
      await send(room, mustVanish: false);
      room.noteForDeletion(r'$entry');
      chunk = [
        {...text('code', sender: _bot), 'event_id': r'$code'},
      ];
      await account.signOut(loseKeys: true);
      expect(deleted(), unorderedEquals([r'$entry', r'$code']));
      expect(room.isOver, isTrue);
    });

    test('does not hold up a sign-out for ever', () async {
      final room = await talking();
      server.overrides['$_room/redact/'] = (_) => Completer<Never>().future;
      room.delete(r'$a');
      final watch = Stopwatch()..start();
      await account.signOut(loseKeys: true);
      expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
    });

    test('ends the guard of a program that was closed for long', () async {
      final room = await talking();
      room.events.listen((_) {});
      room.guard();
      chunk = [
        {...text('code', sender: _bot), 'event_id': r'$code'},
      ];
      await send(room, mustVanish: false);
      now = now.add(const Duration(days: 1));
      await restart();
      await happens('the code', () => deletions().isNotEmpty);
      await happens(
        'no guard',
        () async =>
            (await storage.opened['matrix_work']!.query('bot_chats'))
                .single['guard_since'] ==
            null,
      );
      server.push(update(timeline: [text('News', sender: _bot)]));
      await staysSo(() => deleted(), [
        r'$code',
      ], time: const Duration(milliseconds: 300));
    });
  });

  test('a lock waits neither for a deletion nor for a line', () async {
    final room = await talking();
    room.events.listen((_) {});
    server.overrides['$_room/redact/'] = (_) => Completer<Never>().future;
    server.overrides['$_room/send/'] = (_) => Completer<Never>().future;
    room.delete(r'$a');
    final sending = expectLater(send(room), isUnknown);
    await happens('both', () => deletions().isNotEmpty && lines().isNotEmpty);
    final watch = Stopwatch()..start();
    await account.close();
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    await sending;
    // Both go on after the unlock.
    server.overrides.remove('$_room/redact/');
    final transaction = lines().single.path.split('/').last;
    chunk = [
      {
        ...event(
          'm.room.message',
          {'msgtype': 'm.text', 'body': 'secret'},
          unsigned: {'transaction_id': transaction},
        ),
        'event_id': r'$mine',
      },
    ];
    account = await storage.openAccount(httpClient: server, now: () => now);
    await happens('both', () => deletions().length == 3);
    expect(deleted().skip(1), unorderedEquals([r'$a', r'$mine']));
  });

  test('a stranger ends the talk also after a line has left', () async {
    final room = await talking();
    room.events.listen((_) {});
    await send(room);
    server.push(update(timeline: [member('@eve:example.test')]));
    await happens('the end', () => room.isOver);
    await expectLater(send(room), failsFor(FailReason.chatNotSafe));
  });

  test('a workplace device never writes to a bot', () async {
    await account.close();
    storage.delete();
    storage = await Storage.temporary();
    account = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      httpClient: server,
    );
    await account.signInTo(server);
    final opened = await account.botChats.open(
      _bot,
      mayBeReadable: false,
      isComplaint: (_) => false,
      holds: () => true,
    );
    expect((opened as BotChatNotOpened).problem, ContactProblem.notAllowedHere);
    expect(server.called('/createRoom'), isEmpty);
  });

  test('everything about it goes with the chat and at sign-out', () async {
    final room = await talking();
    room
      ..guard()
      ..noteForDeletion(r'$a');
    await happens('the note', () async => (await noted()).isNotEmpty);
    server.pushLeave();
    await happens('no note', () async => (await noted()).isEmpty);
    final db = storage.opened['matrix_work']!;
    expect(await db.query('bot_chats'), isEmpty);
    expect(room.isOver, isTrue);
    await db.insert('bot_devices', {
      'bot': _bot,
      'device_id': 'BOT',
      'ed25519_key': 'key',
    });
    await account.signOut(loseKeys: true);
    expect(await db.query('bot_devices'), isEmpty);
  });
}
