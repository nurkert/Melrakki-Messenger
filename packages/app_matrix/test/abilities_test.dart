// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bridged_world.dart';
import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const _dm = '!dm:example.test';
const _type = 'com.beeper.room_features';
const _key = 'example.test/whatsapp';

/// What a bridge says that takes everything.
final _everything = <String, Object?>{
  'reaction': 2,
  'reply': 2,
  'edit': 2,
  'delete': 2,
  'poll': 2,
  'poll_end': 2,
  'location_message': 2,
  'file': {
    for (final kind in ['m.image', 'm.file', 'm.sticker'])
      kind: {
        'mime_types': {'*/*': 2},
        'caption': 2,
      },
  },
};

Uint8List _png(int size) => Uint8List.fromList([
  ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
  for (var i = 8; i < size; i++) i % 251,
]);

/// What the service behind a chat takes, from the events of a server to what
/// leaves this device. What the words of a bridge mean is tested in
/// `app_bridges`.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    account = await storage.openAccount(
      httpClient: server,
      loadProfiles: loadBook,
    );
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Map<String, Object?> features(
    Map<String, Object?> content, {
    String by = bot,
    String? key = _key,
  }) => event(_type, content, sender: by, stateKey: key);

  /// A private chat of a confirmed bridge.
  Future<ChatTimeline> chat({
    Map<String, Object?>? says,
    List<Map<String, Object?>> timeline = const [],
    bool isConfirmed = true,
  }) async {
    server.push({
      'rooms': {
        'join': {
          _dm: world.room(
            _dm,
            marks: [markBy(bot), if (says != null) features(says)],
            timeline: timeline,
          ),
        },
      },
    });
    await account.signInTo(server);
    if (isConfirmed) {
      await account.confirm();
      await account.looks(_dm, (chat) => chat.isDirect);
    }
    return account.openTimeline(_dm);
  }

  /// Something happens in the chat, and [timeline] has taken it in.
  Future<TimelineState> after(
    ChatTimeline timeline,
    List<Map<String, Object?>> events,
  ) async {
    final marker = text('marker', sender: lena);
    world.happens(_dm, events: [...events, marker]);
    await timeline.shows(
      (s) => s.messages.any((m) => m.id == marker['event_id']),
    );
    return timeline.state;
  }

  Iterable<Call> sent() => server.calls.where((c) => c.path.contains('/send/'));

  Future<void> until(bool Function() test) async {
    while (!test()) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  NewAttachment picture({int size = 100, String caption = ''}) => NewAttachment(
    kind: AttachmentKind.picture,
    name: 'a.png',
    bytes: Stream.value(_png(size)),
    caption: caption,
    isCleaned: true,
  );

  group('sent later', () {
    late LaterServer later;
    setUp(() {
      LaterServer.startNow();
      later = LaterServer(server);
    });

    Future<void> begin(Map<String, Object?> file) async {
      await chat(
        says: {
          'file': {
            'm.image': {
              'mime_types': {'*/*': 2},
              ...file,
            },
          },
          'max_text_length': 120,
        },
      );
      await until(() => account.scheduled.limits != null);
    }

    DateTime time() => later.now.add(const Duration(hours: 1));
    Future<List<String>> add(List<NewAttachment> files) =>
        account.scheduled.addFiles(_dm, time(), files);
    List<MessageContent?> all() => [
      for (final message in account.scheduled.all) message.content,
    ];

    test('a file that the service does not take is refused with all others, '
        'and nothing stays', () async {
      await begin({'max_size': 90000});
      await expectLater(
        add([picture(), picture(size: 90001)]),
        failsBecause(RefusalReason.tooLong),
      );
      expect(all(), isEmpty);
      final files = await storage.opened['matrix_files']!.query('files');
      expect(files, isEmpty);
      expect(server.called('/_matrix/media/v3/upload'), isEmpty);
    });

    test('words that the service does not take below a file are a message of '
        'their own, and nobody can give it others', () async {
      await begin({'caption': -1});
      final ids = await add([picture(caption: 'Look')]);
      expect(ids, hasLength(2));
      expect((all().first! as AttachmentContent).caption, '');
      expect(all().last, const TextContent('Look'));
      await until(() => later.waiting.length == 2);
      await expectLater(
        account.scheduled.change(ids.first, text: 'words'),
        failsBecause(RefusalReason.tooLong),
      );
      await expectLater(
        account.scheduled.change(ids.last, text: 'x' * 121),
        failsBecause(RefusalReason.tooLong),
      );
      expect(later.waiting, hasLength(2));
    });
  });

  group('told to the bridge once', () {
    const block = {'com.beeper.user_blocked': true};

    /// The mark of the bot, as it says it anew.
    Map<String, Object?> mark([Map<String, Object?> channel = const {}]) {
      final all = markBy(bot);
      final content = all['content']! as Map<String, Object?>;
      content['channel'] = {...content['channel']! as Map, ...channel};
      return all;
    }

    /// What becomes of everything that is sent into the chat.
    void answers((int, Object)? Function(Call call) send) {
      final others = server.overrides['/rooms/']!;
      server.overrides['/rooms/'] = (call) =>
          call.path.contains('/send/') ? send(call) : others(call);
    }

    Iterable<Call> told() =>
        sent().where((call) => call.path.contains('com.beeper.block_user'));

    test('a lost answer is no failure if the bridge says that it is so, and '
        'nothing goes out again', () async {
      final timeline = await chat(says: {'block_user': true});
      answers((_) {
        Timer.run(() => world.happens(_dm, events: [mark(block)]));
        throw const SocketException('the answer is lost');
      });
      expect(await timeline.blockThere(isBlocked: true), isTrue);
      expect(timeline.state.abilities.standing.isBlocked, isTrue);
      expect(told(), hasLength(1));
    });

    test('nobody says that it worked once the bridge counts no more', () async {
      final timeline = await chat(says: {'block_user': true});
      await after(timeline, [mark(block)]);
      expect(timeline.state.abilities.standing.canUnblock, isTrue);
      final isSo = timeline.blockThere(isBlocked: false);
      await until(() => told().isNotEmpty);
      final registry = await account.bridgeRegistry();
      await registry.remove(registry.bridges.single.bridge.id);
      await account.looks(_dm, (chat) => chat.bridge == null);
      world.happens(_dm, events: [text('later', sender: lena)]);
      expect(await isSo, isFalse);
    });
  });

  group('what the bridge says', () {
    test('counts at once, and is still known after a restart', () async {
      final timeline = await chat();
      expect(timeline.state.abilities.source, AbilitySource.unsaid);
      expect(timeline.state.abilities.service, 'WhatsApp');
      final state = await after(timeline, [
        features({'reaction': 2, 'thread': 2, 'max_text_length': 500}),
      ]);
      expect(state.abilities.source, AbilitySource.bridge);
      expect(state.abilities.longestText, 500);
      expect(state.rights.sendsThreads, isTrue);
      await account.close();
      server.isOnline = false;
      account = await storage.openAccount(
        httpClient: server,
        loadProfiles: loadBook,
      );
      expect(
        (await account.openTimeline(_dm)).state.abilities,
        state.abilities,
      );
    });

    test('counts also if nothing else happens', () async {
      final timeline = await chat(says: _everything);
      // What the opening has begun is over then.
      await after(timeline, []);
      world.happens(
        _dm,
        events: [
          features({..._everything, 'max_text_length': 700}),
        ],
      );
      await timeline.shows((s) => s.abilities.longestText == 700);
    });

    test('is not taken from what came with an invitation', () async {
      await account.signInTo(server);
      await account.bridgeRegistry();
      Map<String, Object?> stripped(Map<String, Object?> event) => {
        for (final key in ['type', 'content', 'sender', 'state_key'])
          key: event[key],
      };
      server.push({
        'rooms': {
          'invite': {
            _dm: {
              'invite_state': {
                'events': [
                  stripped(being(userId, 'invite')),
                  // Whoever invites can put any sender into it.
                  stripped(features(const {'reaction': -2, 'edit': -2})),
                ],
              },
            },
          },
        },
      });
      server.push({
        'rooms': {
          'join': {
            _dm: world.room(_dm, marks: [markBy(bot)]),
          },
        },
      });
      await account.looks(_dm, (chat) => true);
      await account.confirm();
      await account.looks(_dm, (chat) => chat.isDirect);
      final timeline = await account.openTimeline(_dm);
      expect(timeline.state.abilities.source, AbilitySource.unsaid);
      expect(timeline.state.abilities.reaction, Support.unknown);
    });

    test('is not taken from anybody else, nor from a message', () async {
      final timeline = await chat(says: _everything);
      final before = timeline.state.abilities;
      expect(before.source, AbilitySource.bridge);
      const lie = {'reaction': -2, 'max_text_length': 100};
      final state = await after(timeline, [
        features(lie, by: lena, key: 'other'),
        features(lie, by: mallory, key: 'x'),
        features(lie, key: null),
      ]);
      expect(state.abilities, before);
      // Somebody who may change the room takes the place of the real one: then
      // it is as if nothing had been said.
      expect(
        (await after(timeline, [features(lie, by: lena)])).abilities.source,
        AbilitySource.unsaid,
      );
    });

    test('means nothing before the user has confirmed the bridge', () async {
      final timeline = await chat(
        says: {'reaction': -2, 'edit': -2, 'thread': 2},
        isConfirmed: false,
      );
      final TimelineState(:abilities, :rights) = timeline.state;
      expect(abilities, const ChatAbilities(source: AbilitySource.unsaid));
      expect(rights.sendsThreads, isTrue);
      await account.confirm();
      await timeline.shows((s) => s.abilities.source == AbilitySource.bridge);
      expect(timeline.state.abilities.reaction, Support.refused);
    });

    test('is not there in an ordinary chat', () async {
      await account.signInTo(server);
      await account.receiveChat(
        server,
        [text('hello')],
        state: [
          features(const {'edit': -2}, by: lena),
        ],
      );
      final timeline = await account.openTimeline(roomId);
      expect(timeline.state.abilities, ChatAbilities.all);
      expect(timeline.state.canEdit(timeline.state.messages.first), isTrue);
    });

    test('that changes without end ends as the last word has it', () async {
      final timeline = await chat(says: _everything);
      var states = 0;
      final listening = timeline.states.listen((state) {
        states++;
        // Never something between two of them.
        expect(state.abilities.source, AbilitySource.bridge);
        expect(state.rights.canSend, isTrue);
      });
      final state = await after(timeline, [
        for (var i = 0; i < 2000; i++)
          features({..._everything, 'max_text_length': 1000 + i % 2}),
      ]);
      expect(state.abilities.longestText, 1001);
      expect(states, lessThanOrEqualTo(2002));
      await listening.cancel();
    });
  });

  group('goes out as what arrives:', () {
    test('a poll as a text', () async {
      final timeline = await chat(says: {..._everything, 'poll': 0});
      expect(timeline.state.rights.canStartPoll, isTrue);
      await timeline.sendNew(
        NewPoll(question: 'Where to?', options: const ['Hut', 'Lake']),
      );
      await until(() => sent().isNotEmpty);
      expect(sent().single.path, contains('m.room.message'));
      expect(sent().single.body['body'], 'Where to?\n1. Hut\n2. Lake');
    });

    test('a poll without what the service does not know', () async {
      final timeline = await chat(
        says: {..._everything, 'poll_hidden_votes': 0, 'poll_max_options': 2},
      );
      NewPoll poll(List<String> options) =>
          NewPoll(question: 'q', options: options, results: PollResults.hidden);
      await expectLater(
        timeline.sendNew(poll(['a', 'b', 'c'])),
        failsBecause(RefusalReason.tooLong),
      );
      await timeline.sendNew(poll(['a', 'b']));
      await until(() => sent().isNotEmpty);
      final body = sent().single.body['org.matrix.msc3381.poll.start']! as Map;
      expect(body['kind'], 'org.matrix.msc3381.poll.disclosed');
    });

    test('a place as a link', () async {
      final timeline = await chat(
        says: {..._everything, 'location_message': 0},
      );
      await timeline.sendNew(NewPlace(GeoPoint.tryParse('geo:47.5,11.25')!));
      await until(() => sent().isNotEmpty);
      expect(sent().single.body['msgtype'], 'm.text');
      expect(
        sent().single.body['body'],
        startsWith('https://www.openstreetmap.org/?mlat=47.5'),
      );
    });

    test('a sticker as a picture', () async {
      final timeline = await chat(
        says: {
          ..._everything,
          'file': {
            'm.image': {
              'mime_types': {'image/png': 2},
            },
          },
        },
      );
      expect(timeline.state.rights.canSendStickers, isTrue);
      await timeline.sendNew(NewSticker(name: 'Fox', picture: picture()));
      await until(() => sent().isNotEmpty);
      expect(sent().single.path, contains('m.room.message'));
      expect(sent().single.body['msgtype'], 'm.image');
      expect('${sent().single.body}', isNot(contains('Fox')));
    });

    test('words that would be lost as a message of their own', () async {
      final timeline = await chat(
        says: {
          ..._everything,
          'file': {
            'm.image': {
              'mime_types': {'image/png': 2},
              'caption': -1,
            },
          },
        },
      );
      await timeline.attachments.send([picture(caption: 'Look'), picture()]);
      await until(() => sent().length == 3);
      expect(
        [for (final call in sent()) (call.body['msgtype'], call.body['body'])],
        equals([
          ('m.image', 'a.png'),
          ('m.image', 'a.png'),
          ('m.text', 'Look'),
        ]),
      );
    });

    test('a picture that is too large for one as a file', () async {
      final timeline = await chat(
        says: {
          ..._everything,
          'file': {
            'm.image': {
              'mime_types': {'image/png': 2},
              'max_size': 70000,
            },
            'm.file': {
              'mime_types': {'*/*': 2},
              'max_size': 90000,
            },
          },
        },
      );
      await timeline.attachments.send([picture(size: 80000)]);
      await until(() => sent().isNotEmpty);
      expect(sent().single.body['msgtype'], 'm.file');
      await expectLater(
        timeline.attachments.send([picture(), picture(size: 90001)]),
        failsBecause(RefusalReason.tooLong),
      );
      expect(sent(), hasLength(1), reason: 'none of them, not half');
    });
  });

  group('what cannot arrive stays with whoever wrote it:', () {
    test('a text that is too long', () async {
      final timeline = await chat(
        says: {..._everything, 'max_text_length': 100},
      );
      await expectLater(
        timeline.send('x' * 101),
        failsBecause(RefusalReason.tooLong),
      );
      expect(timeline.state.messages.where((m) => m.isMine), isEmpty);
      await timeline.send('x' * 100);
      await until(() => sent().isNotEmpty);
    });

    test('a change that comes too late or too often', () async {
      final old = text('old')
        ..['origin_server_ts'] = DateTime.now()
            .subtract(const Duration(minutes: 16))
            .millisecondsSinceEpoch;
      final often = text('often');
      final timeline = await chat(
        says: {..._everything, 'edit_max_age': 900, 'edit_max_count': 2},
        timeline: [
          old,
          often,
          edit(often['event_id'], 'one'),
          edit(often['event_id'], 'two'),
        ],
      );
      Message find(Map<String, Object?> event) =>
          timeline.state.messages.firstWhere((m) => m.id == event['event_id']);
      expect(timeline.state.editBarrier(find(old)), EditBarrier.tooOld);
      expect(find(often).edit!.count, 2);
      expect(timeline.state.editBarrier(find(often)), EditBarrier.tooOften);
      for (final event in [old, often]) {
        expect(timeline.state.mayEdit(find(event)), isTrue);
        await expectLater(
          timeline.edit(find(event).id, 'new'),
          failsWith(AccountFailure.refused),
        );
        // Never kept from anybody.
        expect(timeline.state.canDelete(find(event)), isTrue);
      }
      expect(sent(), isEmpty);
    });
  });

  group('the time for a change goes by the server:', () {
    const limit = {'edit_max_age': 900};
    Map<String, Object?> sentAt(DateTime time) =>
        text('mine')..['origin_server_ts'] = time.millisecondsSinceEpoch;

    for (final (name, error) in [
      ('ahead', const Duration(hours: -1)),
      ('behind', const Duration(hours: 1)),
    ]) {
      test('a clock here that is $name changes nothing', () async {
        final now = DateTime.now().add(error);
        server.date = now;
        final (young, old) = (
          sentAt(now.subtract(const Duration(minutes: 5))),
          sentAt(now.subtract(const Duration(minutes: 16))),
        );
        final timeline = await chat(
          says: {..._everything, ...limit},
          timeline: [old, young],
        );
        EditBarrier? of(Map<String, Object?> event) =>
            timeline.state.editBarrier(
              timeline.state.messages.firstWhere(
                (m) => m.id == event['event_id'],
              ),
            );
        await timeline.shows((s) => s.clockError.abs().inMinutes >= 59);
        expect(of(young), isNull);
        expect(of(old), EditBarrier.tooOld);
      });
    }

    test('one that waited too long fails, and keeps its words', () async {
      final start = DateTime.now();
      server.date = start;
      final mine = sentAt(start);
      final id = mine['event_id']! as String;
      final timeline = await chat(
        says: {..._everything, ...limit},
        timeline: [mine],
      );
      Message now() => timeline.state.messages.firstWhere((m) => m.id == id);
      server.isOnline = false;
      await timeline.edit(id, 'better');
      await timeline.shows((_) => now().pending.isNotEmpty);
      // Twenty minutes later there is a connection again.
      server
        ..date = start.add(const Duration(minutes: 20))
        ..isOnline = true;
      await timeline.shows(
        (_) => now().pending.any((c) => c.delivery == Delivery.failed),
      );
      expect(sent(), isEmpty, reason: 'nobody there would get it');
      expect(now().pending.single.text, 'better');
      expect((now().content as TextContent).text, 'mine');
    });

    test('an ordinary chat knows nothing of it', () async {
      server.date = DateTime.now().add(const Duration(hours: 1));
      await account.signInTo(server);
      await account.receiveChat(server, [
        text('old')..['origin_server_ts'] = 1000,
      ]);
      final timeline = await account.openTimeline(roomId);
      await timeline.edit(timeline.state.messages.single.id, 'new');
      await until(() => sent().isNotEmpty);
      expect(timeline.state.clockError, Duration.zero);
    });
  });

  test('a reaction takes the place of the one before', () async {
    final said = text('hello', sender: lena);
    final timeline = await chat(
      says: {
        ..._everything,
        'reaction_count': 1,
        'allowed_reactions': ['👍', '🎉'],
      },
      timeline: [said],
    );
    final id = said['event_id']! as String;
    Set<String> own() => {
      for (final reaction
          in timeline.state.messages.firstWhere((m) => m.id == id).reactions)
        if (reaction.isMine) reaction.symbol,
    };
    await timeline.react(id, '👍');
    await timeline.shows((_) => own().contains('👍'));
    await until(() => sent().length == 1);
    await timeline.react(id, '🎉');
    await timeline.shows((_) => own().length == 1 && own().contains('🎉'));
    await until(() => server.calls.any((c) => c.path.contains('/redact/')));
    await expectLater(
      timeline.react(id, '🦊'),
      failsBecause(RefusalReason.notSupported),
    );
    expect(own(), {'🎉'});
  });

  test(
    'of several reactions only the oldest goes, once there is no room',
    () async {
      final said = text('hello', sender: lena);
      final timeline = await chat(
        says: {..._everything, 'reaction_count': 3},
        timeline: [said],
      );
      final id = said['event_id']! as String;
      Set<String> own() => {
        for (final reaction
            in timeline.state.messages.firstWhere((m) => m.id == id).reactions)
          if (reaction.isMine) reaction.symbol,
      };
      for (final symbol in ['👍', '🎉', '🦊']) {
        await timeline.react(id, symbol);
        await timeline.shows((_) => own().contains(symbol));
      }
      expect(own(), {'👍', '🎉', '🦊'});
      await timeline.react(id, '🌲');
      await timeline.shows((_) => own().contains('🌲') && own().length == 3);
      expect(own(), {'🎉', '🦊', '🌲'});
    },
  );

  test('polls, reactions and answers follow what is taken', () async {
    final poll = event('org.matrix.msc3381.poll.start', {
      'org.matrix.msc3381.poll.start': {
        'question': {'org.matrix.msc1767.text': 'q'},
        'kind': 'org.matrix.msc3381.poll.disclosed',
        'answers': [
          for (final id in ['a', 'b'])
            {'id': id, 'org.matrix.msc1767.text': id},
        ],
      },
    });
    final timeline = await chat(says: _everything, timeline: [poll]);
    Message find(TimelineState state) =>
        state.messages.firstWhere((m) => m.id == poll['event_id']);
    bool Function(Message) on(bool Function(Message) test) => test;
    var state = timeline.state;
    final own = find(state);
    expect(on(state.canEndPoll)(own), isTrue);
    expect(state.canVote(own), isTrue);
    expect(state.canChangePoll(own), isFalse, reason: 'no bridge passes it on');
    expect(state.canReply(own), isTrue);
    state = await after(timeline, [
      features({'poll': 2, 'edit': 2}),
    ]);
    final now = find(state);
    expect(state.canEndPoll(now), isFalse);
    expect(state.canVote(now), isTrue);
    expect(state.canReact(now), isFalse);
    expect(state.canReply(now), isFalse);
    expect(state.mayReply(now), isTrue);
    state = await after(timeline, [
      features({'poll': -2, 'reaction': 1}),
    ]);
    expect(state.canVote(find(state)), isFalse);
    expect(state.canReact(find(state)), isTrue);
  });
}
