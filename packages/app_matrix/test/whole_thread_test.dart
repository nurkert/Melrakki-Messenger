// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/thread_server.dart';
import 'support/waiting.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

String idOf(Map<String, Object?> event) => event['event_id']! as String;

String wordsOf(Message? message) => switch (message?.content) {
  null => 'nothing',
  TextContent(:final text) => text,
  RedactedContent() => 'deleted',
  UndecryptableContent() => 'locked',
  final other => '${other.runtimeType}',
};

void main() {
  late FakeServer server;
  late ThreadServer threads;
  late Storage storage;
  MatrixAccount? account;

  /// Everything happens one second after the other, long ago.
  var clock = DateTime.utc(2026, 3).millisecondsSinceEpoch;
  Map<String, Object?> at(Map<String, Object?> event) => {
    ...event,
    'origin_server_ts': clock += 1000,
  };
  Map<String, Object?> said(String body, {String sender = bob}) =>
      at(text(body, sender: sender));
  Map<String, Object?> inThread(
    Object? root,
    String body, {
    String sender = bob,
  }) => at(
    event('m.room.message', {
      'msgtype': 'm.text',
      'body': body,
      'm.relates_to': {
        'rel_type': 'm.thread',
        'event_id': root,
        'is_falling_back': true,
        'm.in_reply_to': {'event_id': root},
      },
    }, sender: sender),
  );

  setUpAll(loadLibrary);
  setUp(() async {
    clock = DateTime.utc(2026, 3).millisecondsSinceEpoch;
    server = FakeServer();
    threads = ThreadServer(server);
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  /// The chat as somebody finds it who only gets what is new: the [last] events
  /// of the server.
  Future<ChatTimeline> chat({
    int last = 1,
    List<Map<String, Object?>> state = const [],
  }) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    server.pushRoom(
      state: [
        event('m.room.create', {}, stateKey: ''),
        member(userId, name: 'Alice'),
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        event('m.room.power_levels', {
          'users': {userId: 100},
        }, stateKey: ''),
        ...state,
      ],
      timeline: threads.events.skip(threads.events.length - last).toList(),
      gapFrom: 'm$last',
    );
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.isNotEmpty,
    );
    return account!.openTimeline(roomId);
  }

  ThreadHistory? whole(ChatTimeline timeline, String root) =>
      timeline.state.threads[root];
  List<String> words(ChatTimeline timeline, String root) => [
    for (final message in whole(timeline, root)?.messages ?? const <Message>[])
      wordsOf(message),
  ];
  Future<ThreadHistory> reaches(
    ChatTimeline timeline,
    String root,
    bool Function(ThreadHistory) fits,
  ) async {
    await until(
      timeline.states,
      () => timeline.state,
      (s) => s.threads[root] != null && fits(s.threads[root]!),
      describe: (s) => '${s.threads[root]?.reach} ${words(timeline, root)}',
    );
    return whole(timeline, root)!;
  }

  /// A message for the chat that comes with the next sync.
  void arrive(Map<String, Object?> event) {
    threads.events.add(event);
    server.pushRoom(timeline: [event]);
  }

  /// The main list must be the same as without any thread.
  void expectUntouched(ChatTimeline timeline, List<Message> before) {
    expect(timeline.state.messages, before);
    expect(timeline.state.hasOlder, isTrue);
  }

  /// A thread, and [beside] messages after it.
  String begin({int answers = 5, int beside = 300}) {
    final root = said('root');
    threads.events
      ..add(said('long before'))
      ..add(root);
    for (var i = 0; i < answers; i++) {
      threads.events.add(inThread(idOf(root), 'answer $i'));
    }
    for (var i = 0; i < beside; i++) {
      threads.events.add(said('beside $i', sender: carol));
    }
    return idOf(root);
  }

  group('a thread that is far back', () {
    test('opens whole, with everything that belongs to it', () async {
      final root = begin(answers: 120);
      String answer(int i) => idOf(
        threads.events.firstWhere(
          (e) => (e['content']! as Map)['body'] == 'answer $i',
        ),
      );
      final gone = answer(7);
      threads.events
        ..add(at(edit(answer(3), 'first change', sender: bob)))
        ..add(at(edit(answer(3), 'changed', sender: bob)))
        ..add(at(edit(answer(4), 'forged', sender: carol)))
        ..add(at(reaction(answer(5), '👍', sender: carol)))
        ..add(at(reaction(root, '🎉', sender: bob)))
        ..add(at(edit(root, 'root, changed', sender: bob)))
        ..add(said('newest'));
      threads.delete(gone);
      final timeline = await chat();
      final before = timeline.state.messages;
      await timeline.send('mine', target: SendTarget(threadId: root));
      await timeline.message('mine', Delivery.sent);

      await timeline.loadThread(root);
      final thread = whole(timeline, root)!;
      expect(thread.reach, ThreadReach.whole);
      expect(thread.hasAllChanges, isTrue);
      expect(wordsOf(thread.root), 'root, changed');
      expect(thread.root!.reactions.single.symbol, '🎉');
      expect(words(timeline, root), [
        'mine',
        for (var i = 119; i >= 0; i--)
          if (i != 7) i == 3 ? 'changed' : 'answer $i',
      ]);
      final changed = thread.messages.firstWhere((m) => m.id == answer(3));
      expect(changed.edit, isNotNull);
      expect(timeline.versionsOf(changed.id), hasLength(3));
      expect(
        thread.messages
            .firstWhere((m) => m.id == answer(5))
            .reactions
            .single
            .people
            .single
            .id,
        carol,
      );
      // The chat itself knows nothing of it.
      expect(timeline.state.messages.skip(1), before);
      expect(timeline.state.hasOlder, isTrue);
      expect(timeline.state.messages.any((m) => m.id == root), isFalse);

      timeline.closeThread(root);
      await pumpEventQueue();
      expect(timeline.state.threads, isEmpty);
      expect(timeline.state.messages.skip(1), before);
    });

    test('an own message that is not sent stands at its end', () async {
      final root = begin();
      final timeline = await chat();
      await timeline.loadThread(root);
      server.goOffline();
      await timeline.send('waits', target: SendTarget(threadId: root));
      final thread = await reaches(
        timeline,
        root,
        (t) => t.messages.length == 6,
      );
      expect(wordsOf(thread.messages.first), 'waits');
      expect(thread.messages.first.delivery, Delivery.sending);
    });

    test('goes on while messages, edits and deletions arrive', () async {
      final root = begin(beside: 40);
      final answers = [
        for (final e in threads.events)
          if ('${(e['content']! as Map)['body']}'.startsWith('answer')) idOf(e),
      ];
      final timeline = await chat();
      final gate = Completer<void>();
      threads.wait = gate.future;
      final loading = timeline.loadThread(root);
      final live = inThread(root, 'live');
      arrive(live);
      await timeline.message('live');
      gate.complete();
      await loading;
      expect(words(timeline, root), [
        'live',
        for (var i = 4; i >= 0; i--) 'answer $i',
      ]);
      arrive(at(edit(answers[1], 'changed', sender: bob)));
      arrive(at(reaction(answers[2], '👍', sender: bob)));
      threads.events.add(
        at(redaction(answers[0], sender: bob, reason: 'wrong')),
      );
      server.pushRoom(timeline: [threads.events.last]);
      final thread = await reaches(
        timeline,
        root,
        (t) => t.messages.last.content is RedactedContent,
      );
      expect(words(timeline, root), [
        'live',
        'answer 4',
        'answer 3',
        'answer 2',
        'changed',
        'deleted',
      ]);
      expect(thread.messages[3].reactions.single.symbol, '👍');
      expect((thread.messages.last.content as RedactedContent).reason, 'wrong');
    });

    test('things are done with its messages as with any other', () async {
      final root = begin();
      threads.events.insert(3, inThread(root, 'own', sender: userId));
      final timeline = await chat();
      await timeline.loadThread(root);
      final own = whole(timeline, root)!.messages.firstWhere((m) => m.isMine);
      final other = whole(timeline, root)!.messages.first;
      await timeline.react(other.id, '👍');
      await timeline.edit(own.id, 'own, changed');
      await timeline.send(
        'an answer',
        target: SendTarget(threadId: root, replyTo: other.id),
      );
      await reaches(
        timeline,
        root,
        (t) =>
            t.messages.any((m) => wordsOf(m) == 'own, changed') &&
            t.messages.any((m) => m.reactions.isNotEmpty) &&
            wordsOf(t.messages.first) == 'an answer',
      );
      expect(whole(timeline, root)!.messages.first.replyTo?.id, other.id);
      await timeline.delete(own.id);
      await reaches(
        timeline,
        root,
        (t) => t.messages.any((m) => m.content is RedactedContent),
      );
    });
  });

  test('pictures, polls, quotes and pins of it work', () async {
    final root = begin(answers: 2);
    Map<String, Object?> relation(Object? type, Object? id) => {
      'm.relates_to': {'rel_type': type, 'event_id': id},
    };
    server.files['mxc://example.test/file0'] = [0xff, 0xd8, 0xff, 0xe0, 1, 2];
    final picture = at(
      event('m.room.message', {
        'msgtype': 'm.image',
        'body': 'x.jpg',
        'url': 'mxc://example.test/file0',
        'info': {'mimetype': 'image/jpeg', 'size': 6},
        ...relation('m.thread', root),
      }, sender: bob),
    );
    final poll = at(
      event('org.matrix.msc3381.poll.start', {
        'org.matrix.msc3381.poll.start': {
          'question': {'org.matrix.msc1767.text': 'Lunch?'},
          'kind': 'org.matrix.msc3381.poll.disclosed',
          'max_selections': 1,
          'answers': [
            {'id': 'a', 'org.matrix.msc1767.text': 'Soup'},
            {'id': 'b', 'org.matrix.msc1767.text': 'Bread'},
          ],
        },
        ...relation('m.thread', root),
      }, sender: bob),
    );
    final vote = at(
      event('org.matrix.msc3381.poll.response', {
        'org.matrix.msc3381.poll.response': {
          'answers': ['a'],
        },
        ...relation('m.reference', idOf(poll)),
      }, sender: carol),
    );
    final quote = at(reply(idOf(picture), 'look', sender: carol));
    threads.events
      ..insert(4, picture)
      ..insert(5, poll)
      ..insert(6, vote)
      ..add(quote);
    final timeline = await chat();
    await timeline.loadThread(root);
    final id = idOf(picture);

    await timeline.attachments.load(id, AttachmentPart.full);
    final file = await timeline.attachments
        .watch(id, AttachmentPart.full)
        .firstWhere((s) => s.file != null);
    expect(await file.file!.readAll(), hasLength(6));
    expect(
      timeline.state.messages.first.replyTo?.message?.content,
      isA<AttachmentContent>(),
    );

    PollTally? tally() => switch (whole(
      timeline,
      root,
    )!.messages.firstWhere((m) => m.id == idOf(poll)).content) {
      PollContent(:final tally) => tally,
      _ => null,
    };
    timeline.polls.loadVotes(idOf(poll));
    await reaches(timeline, root, (_) => tally()?.voters['a']?.single == carol);
    await timeline.polls.vote(idOf(poll), {'b'});
    await reaches(
      timeline,
      root,
      (_) => tally()?.voters['b']?.single == userId,
    );

    await timeline.pin(id);
    await timeline.shows((s) => s.pins.any((p) => p.message.id == id));
    timeline.closeThread(root);
    await pumpEventQueue();
    // What is quoted and pinned outlives it.
    expect(
      timeline.state.pins.single.message.message?.content,
      isA<AttachmentContent>(),
    );
  });

  test('an own message is deleted also once its thread is closed', () async {
    final root = begin();
    final own = inThread(root, 'own', sender: userId);
    final other = inThread(root, 'other');
    threads.events
      ..insert(3, own)
      ..insert(4, other);
    final timeline = await chat();
    await timeline.loadThread(root);
    timeline.closeThread(root);
    await pumpEventQueue();
    await timeline.delete(idOf(own));
    Iterable<Call> sent() =>
        server.calls.where((c) => c.path.contains('/redact/'));
    for (var i = 0; i < 200 && sent().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(sent().single.path, contains(Uri.encodeComponent(idOf(own))));
  });

  group('a server that lies', () {
    test('and never ends is asked twenty times', () async {
      final root = begin(answers: 1);
      var asked = 0;
      Answer endless(String type) => (call) {
        asked++;
        return (
          200,
          {
            'chunk': [
              for (var i = 0; i < 50; i++)
                {...inThread(root, 'more $asked $i'), 'room_id': roomId},
            ],
            'next_batch': 'again$asked',
            'recursion_depth': 3,
          },
        );
      };
      final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
      server.overrides[room] = endless('m.thread');
      final timeline = await chat();
      final before = timeline.state.messages;
      server.calls.clear();
      await timeline.loadThread(root);
      expect(threads.asked.length, lessThanOrEqualTo(20));
      expect(whole(timeline, root)!.reach, ThreadReach.more);
      expect(whole(timeline, root)!.hasOlder, isTrue);
      final count = whole(timeline, root)!.messages.length;
      await pumpEventQueue();
      expect(threads.asked.length, lessThanOrEqualTo(20));
      // Only who asks gets more, and never without an end.
      for (var i = 0; i < 12; i++) {
        await timeline.loadThread(root, further: true);
      }
      expect(whole(timeline, root)!.messages.length, greaterThan(count));
      expect(whole(timeline, root)!.messages.length, lessThanOrEqualTo(5000));
      expect(whole(timeline, root)!.reach, ThreadReach.tooLong);
      expectUntouched(timeline, before);
    });

    test('or goes round in a circle is not followed', () async {
      final root = begin(answers: 60);
      threads.pageSize = 30;
      final timeline = await chat();
      final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
      final real = server.overrides[room]!;
      server.overrides[room] = (call) async {
        final answer = (await real(call))!;
        return (
          answer.$1,
          {...answer.$2 as Map<String, Object?>, 'next_batch': 'p0'},
        );
      };
      server.calls.clear();
      await timeline.loadThread(root);
      expect(threads.asked.length, lessThan(8));
      expect(whole(timeline, root)!.reach, ThreadReach.more);
    });

    test('gets nothing in that does not belong there', () async {
      final root = begin(answers: 2);
      final other = said('another root');
      final bad = <Object?>[
        null,
        7,
        'text',
        <String, Object?>{},
        {...inThread(root, 'other room'), 'room_id': '!other:example.test'},
        {...inThread(root, 'odd room'), 'room_id': 7},
        {...inThread(root, 'no sender'), 'sender': 'nobody'},
        {...inThread(root, 'no id'), 'event_id': 'x'},
        {...inThread(root, 'odd time'), 'origin_server_ts': 'now'},
        inThread(idOf(other), 'other thread'),
        said('no thread at all'),
        {...inThread(root, 'state'), 'state_key': ''},
        inThread(root, 'x' * 70000),
        at(reaction(root, '👍')),
        // Would take words of the chat away.
        {
          ...redaction(idOf(threads.events.last), sender: carol),
          'content': {
            'redacts': idOf(threads.events.last),
            'm.relates_to': {'rel_type': 'm.thread', 'event_id': root},
          },
        },
        {
          ...inThread(root, 'gone'),
          'unsigned': {'redacted_because': <String, Object?>{}},
        },
        {
          ...inThread(root, 'fine'),
          'unsigned': {
            'transaction_id': r'$event1',
            'm.relations': {
              'm.replace': {...said('forged by nobody'), 'sender': carol},
            },
          },
        },
      ];
      final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
      server.overrides[room] = (_) => (200, {'chunk': bad});
      final timeline = await chat();
      final before = timeline.state.messages;
      await timeline.loadThread(root);
      expect(words(timeline, root), ['fine']);
      expectUntouched(timeline, before);
      await timeline.send(
        'answered',
        target: SendTarget(replyTo: before[0].id),
      );
      expect(
        (await timeline.message('answered', Delivery.sent)).replyTo?.message,
        isNotNull,
      );
      for (final answer in <Object>[
        {'chunk': 7},
        <String, Object?>{},
        [1],
        'nothing',
      ]) {
        timeline.closeThread(root);
        server.overrides[room] = (_) => (200, answer);
        await timeline.loadThread(root);
        expect(whole(timeline, root)!.reach, ThreadReach.stored);
        expect(whole(timeline, root)!.failure, isNotNull);
      }
    });

    test('cannot name the message of another chat as the first one', () async {
      final root = begin(answers: 2);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/event/';
      server.overrides[path] = (_) => (
        200,
        {
          ...said('from elsewhere'),
          'event_id': root,
          'room_id': '!other:example.test',
        },
      );
      final timeline = await chat();
      await timeline.loadThread(root);
      expect(whole(timeline, root)!.root, isNull);
      expect(words(timeline, root), ['answer 1', 'answer 0']);
      // One that stands in a thread itself begins none.
      timeline.closeThread(root);
      server.overrides[path] = (_) =>
          (200, {...inThread(r'$else', 'not first'), 'event_id': root});
      await timeline.loadThread(root);
      expect(whole(timeline, root)!.root, isNull);
    });

    test('cannot fill the memory with one answer', () async {
      final root = begin(answers: 1);
      final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
      server.overrides[room] = (_) => (
        200,
        Stream.fromIterable([
          for (var i = 0; i < 100; i++) List.filled(100 * 1000, 0x20),
        ]),
      );
      final timeline = await chat();
      await timeline.loadThread(root);
      expect(whole(timeline, root)!.reach, ThreadReach.stored);
      expect(whole(timeline, root)!.failure, AccountFailure.unexpected);
    });
  });

  group('without the server', () {
    test('what is stored is shown, and the rest follows', () async {
      final root = begin(beside: 40);
      // This device saw three of them before a gap.
      final timeline = await chat(last: threads.events.length - 4);
      server.pushRoom(timeline: [threads.events.last], gapFrom: 'm1');
      await timeline.shows((s) => s.messages.length == 1);
      await timeline.close();
      server.goOffline();
      final again = await account!.openTimeline(roomId);
      await until(
        account!.states,
        () => account!.state,
        (s) => s == AccountState.offline,
      );
      unawaited(again.loadThread(root));
      final thread = await reaches(
        again,
        root,
        (t) => t.reach == ThreadReach.stored,
      );
      expect(words(again, root), ['answer 4', 'answer 3', 'answer 2']);
      expect(thread.root, isNull);
      expect(thread.failure, AccountFailure.unreachable);
      server.isOnline = true;
      await reaches(again, root, (t) => t.reach == ThreadReach.whole);
      expect(words(again, root), [for (var i = 4; i >= 0; i--) 'answer $i']);
      expect(wordsOf(whole(again, root)!.root), 'root');
    });

    test('nobody is asked until it can be reached again', () async {
      final root = begin();
      final timeline = await chat();
      server.goOffline();
      await until(
        account!.states,
        () => account!.state,
        (s) => s == AccountState.offline,
      );
      await pumpEventQueue();
      server.calls.clear();
      await timeline.loadThread(root);
      expect(whole(timeline, root)!.reach, ThreadReach.stored);
      expect(whole(timeline, root)!.failure, AccountFailure.unreachable);
      expect(threads.asked, isEmpty);
      server.isOnline = true;
      final thread = await reaches(
        timeline,
        root,
        (t) => t.reach == ThreadReach.whole,
      );
      expect(thread.messages, hasLength(5));
    });

    test('a thread that is here in one piece needs none', () async {
      final root = begin(beside: 60);
      final timeline = await chat(last: threads.events.length);
      final before = timeline.state.messages.length;
      server
        ..goOffline()
        ..calls.clear();
      await timeline.loadThread(root);
      expect(whole(timeline, root)!.reach, ThreadReach.whole);
      expect(words(timeline, root), hasLength(5));
      expect(wordsOf(whole(timeline, root)!.root), 'root');
      expect(timeline.state.messages, hasLength(before));
    });

    test('what was deleted during a gap does not come back', () async {
      final root = begin(beside: 40);
      final gone = idOf(threads.events[4]);
      final kept = idOf(threads.events[5]);
      final timeline = await chat(last: threads.events.length);
      // The chat is loaded no further than the last page.
      threads.delete(gone);
      server.pushRoom(timeline: [threads.events.last], gapFrom: 'm1');
      await timeline.shows((s) => s.messages.length == 1);
      await timeline.loadThread(root);
      final thread = whole(timeline, root)!;
      expect(thread.reach, ThreadReach.whole);
      expect(words(timeline, root), [
        'answer 4',
        'answer 3',
        'deleted',
        'answer 1',
        'answer 0',
      ]);
      expect(thread.messages.any((m) => m.id == kept), isTrue);
    });
  });

  test('after a gap an open thread stays, and is read anew', () async {
    final root = begin(beside: 40);
    final timeline = await chat();
    await timeline.loadThread(root);
    arrive(inThread(root, 'before the gap'));
    await reaches(timeline, root, (t) => t.messages.length == 6);
    final missed = inThread(root, 'in the gap');
    final after = inThread(root, 'after the gap');
    threads.events
      ..add(missed)
      ..add(after);
    final seen = <List<String>>[];
    final watching = timeline.states.listen(
      (_) => seen.add(words(timeline, root)),
    );
    server.pushRoom(timeline: [after], gapFrom: 'm1');
    await reaches(
      timeline,
      root,
      (t) => t.messages.length == 8 && t.reach == ThreadReach.whole,
    );
    await watching.cancel();
    expect(words(timeline, root), [
      'after the gap',
      'in the gap',
      'before the gap',
      for (var i = 4; i >= 0; i--) 'answer $i',
    ]);
    // Nothing that somebody reads goes away meanwhile.
    for (final state in seen) {
      expect(state, containsAll(['before the gap', 'answer 0']));
    }
    expect(timeline.state.messages.map(wordsOf), ['after the gap']);
    // The chat goes on below it as always.
    await timeline.loadOlder();
    final ids = [for (final m in timeline.state.messages) m.id];
    expect(ids.toSet(), hasLength(ids.length));
    expect(timeline.state.messages.map(wordsOf).take(3), [
      'after the gap',
      'in the gap',
      'before the gap',
    ]);
    final thread = [for (final m in whole(timeline, root)!.messages) m.id];
    expect(thread.toSet(), hasLength(8));
    expect(thread, hasLength(8));
  });

  test('what goes during a gap goes from an open thread', () async {
    final root = begin(beside: 40);
    final answers = [for (final e in threads.events.skip(2).take(5)) idOf(e)];
    final liked = at(reaction(answers[3], '👍', sender: carol));
    threads.events.add(liked);
    final timeline = await chat();
    await timeline.loadThread(root);
    expect(whole(timeline, root)!.messages[1].reactions, hasLength(1));
    // Nobody tells this device of the three that go now.
    threads
      ..delete(answers[1])
      ..delete(answers[4])
      ..delete(idOf(liked));
    final after = inThread(root, 'after the gap');
    threads.events.add(after);
    server.pushRoom(timeline: [after], gapFrom: 'm1');
    final thread = await reaches(
      timeline,
      root,
      (t) => wordsOf(t.messages.first) == 'after the gap' && !t.hasOlder,
    );
    expect(words(timeline, root), [
      'after the gap',
      'deleted',
      'answer 3',
      'answer 2',
      'deleted',
      'answer 0',
    ]);
    expect(thread.messages[2].reactions, isEmpty);
    // Whatever goes in the next one stays in its place.
    threads.delete(answers[2]);
    final later = inThread(root, 'after another gap');
    threads.events.add(later);
    server.pushRoom(timeline: [later], gapFrom: 'm1');
    await reaches(
      timeline,
      root,
      (t) => wordsOf(t.messages.first) == 'after another gap' && !t.hasOlder,
    );
    expect(words(timeline, root), [
      'after another gap',
      'after the gap',
      'deleted',
      'answer 3',
      'deleted',
      'deleted',
      'answer 0',
    ]);
  });

  test('quotes of messages that are nowhere ask only so often', () async {
    final root = begin(answers: 1);
    for (var i = 0; i < 120; i++) {
      threads.events.add(
        at(
          event('m.room.message', {
            'msgtype': 'm.text',
            'body': 'quote $i',
            'm.relates_to': {
              'rel_type': 'm.thread',
              'event_id': root,
              'is_falling_back': false,
              'm.in_reply_to': {'event_id': '\$nowhere$i'},
            },
          }, sender: bob),
        ),
      );
    }
    threads.events.add(said('newest'));
    final timeline = await chat();
    await timeline.loadThread(root);
    Iterable<Call> asked() =>
        threads.asked.where((c) => c.path.contains('nowhere'));
    await comes('every question', () => asked().length >= 50);
    await staysSo(
      asked,
      hasLength(50),
      time: const Duration(milliseconds: 200),
    );
    expect(whole(timeline, root)!.messages, hasLength(121));
  });

  test('a server that asks for a rest gets it', () async {
    final root = begin(beside: 40);
    final other = said('other root');
    threads.events
      ..add(other)
      ..add(inThread(idOf(other), 'other answer'))
      ..add(said('newest'));
    final timeline = await chat();
    final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
    final real = server.overrides[room]!;
    server.overrides[room] = (_) =>
        (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 700});
    await timeline.loadThread(root);
    expect(whole(timeline, root)!.failure, AccountFailure.tooManyAttempts);
    server.overrides[room] = real;
    server.calls.clear();
    // Neither a gap, nor opening it or another one again asks before.
    final after = said('after the gap');
    threads.events.add(after);
    server.pushRoom(timeline: [after], gapFrom: 'm1');
    await timeline.message('after the gap');
    timeline.closeThread(root);
    await timeline.loadThread(root);
    await timeline.loadThread(idOf(other));
    expect(whole(timeline, root)!.failure, AccountFailure.tooManyAttempts);
    expect(server.calls.where((c) => c.path.contains('/relations/')), isEmpty);
    await reaches(timeline, root, (t) => t.reach == ThreadReach.whole);
    await reaches(timeline, idOf(other), (t) => t.reach == ThreadReach.whole);
  });

  test('a gap is filled although the thread was further back', () async {
    final root = begin(answers: 950, beside: 40);
    final timeline = await chat();
    await timeline.loadThread(root);
    expect(whole(timeline, root)!.reach, ThreadReach.more);
    final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
    final real = server.overrides[room]!;
    server.overrides[room] = (_) => (500, {'errcode': 'M_UNKNOWN'});
    final missed = inThread(root, 'in the gap');
    final after = inThread(root, 'after the gap');
    threads.events
      ..add(missed)
      ..add(after);
    server.pushRoom(timeline: [after], gapFrom: 'm1');
    await reaches(timeline, root, (t) => t.reach == ThreadReach.stored);
    server.overrides[room] = real;
    await timeline.loadThread(root, further: true);
    await reaches(timeline, root, (t) => t.reach != ThreadReach.loading);
    expect(words(timeline, root).take(3), [
      'after the gap',
      'in the gap',
      'answer 949',
    ]);
  });

  test('a server without relations: the chat is loaded that far', () async {
    final root = begin(beside: 100);
    threads.knowsRelations = false;
    final timeline = await chat();
    await timeline.loadThread(root);
    final thread = whole(timeline, root)!;
    expect(thread.reach, ThreadReach.whole);
    expect(words(timeline, root), hasLength(5));
    expect(wordsOf(thread.root), 'root');
    expect(timeline.state.messages.any((m) => m.id == root), isTrue);
    expect(
      server.calls.where((c) => c.path.contains('/messages')).length,
      lessThanOrEqualTo(20),
    );
  });

  test('a server that does not look deeper: that is said', () async {
    final root = begin();
    threads
      ..knowsRecursion = false
      ..events.add(at(edit(idOf(threads.events[2]), 'changed', sender: bob)));
    final timeline = await chat();
    await timeline.loadThread(root);
    final thread = whole(timeline, root)!;
    expect(thread.reach, ThreadReach.whole);
    expect(thread.hasAllChanges, isFalse);
    // The newest words come beside the message.
    expect(wordsOf(thread.messages.last), 'changed');
  });

  test('a key that comes late opens what is loaded', () async {
    final device = FakeDevice(bob, 'DEVICE');
    final session = device.newSession();
    final root = said('root');
    final id = idOf(root);
    Map<String, Object?> hidden(String body) => at(
      session.hide(
        'm.room.message',
        {'msgtype': 'm.text', 'body': body},
        sender: bob,
        relation: {'rel_type': 'm.thread', 'event_id': id},
      ),
    );
    threads.events
      ..add(root)
      ..add(hidden('one'))
      ..add(hidden('two'));
    for (var i = 0; i < 40; i++) {
      threads.events.add(said('beside $i'));
    }
    final timeline = await chat(state: [encryption()]);
    await timeline.loadThread(id);
    expect(words(timeline, id), ['locked', 'locked']);
    device.share(session, server);
    await reaches(
      timeline,
      id,
      (t) => t.messages.every((m) => wordsOf(m) != 'locked'),
    );
    expect(words(timeline, id), ['two', 'one']);
  });

  test('a key that comes while the rest is loading opens it too', () async {
    final device = FakeDevice(bob, 'DEVICE');
    final session = device.newSession();
    final root = said('root');
    final id = idOf(root);
    threads.events.add(root);
    for (var i = 0; i < 4; i++) {
      threads.events.add(
        at(
          session.hide(
            'm.room.message',
            {'msgtype': 'm.text', 'body': '$i'},
            sender: bob,
            relation: {'rel_type': 'm.thread', 'event_id': id},
          ),
        ),
      );
    }
    for (var i = 0; i < 40; i++) {
      threads.events.add(said('beside $i'));
    }
    threads.pageSize = 2;
    final timeline = await chat(state: [encryption()]);
    final gate = Completer<void>();
    final room = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
    final real = server.overrides[room]!;
    server.overrides[room] = (call) async {
      if (call.url.queryParameters['from'] != null) await gate.future;
      return real(call);
    };
    final loading = timeline.loadThread(id);
    await reaches(timeline, id, (t) => t.messages.length == 2);
    expect(words(timeline, id), ['locked', 'locked']);
    device.share(session, server);
    await reaches(
      timeline,
      id,
      (t) => t.messages.every((m) => wordsOf(m) != 'locked'),
    );
    gate.complete();
    await loading;
    expect(words(timeline, id), ['3', '2', '1', '0']);
  });

  test('nobody who is ignored is shown', () async {
    final root = begin(answers: 2);
    threads.events.insert(4, inThread(root, 'from Carol', sender: carol));
    final timeline = await chat();
    await timeline.loadThread(root);
    expect(words(timeline, root), contains('from Carol'));
    server.pushAccountDataOfAll('m.ignored_user_list', {
      'ignored_users': {carol: <String, Object?>{}},
    });
    await reaches(timeline, root, (t) => t.messages.length == 2);
    expect(words(timeline, root), ['answer 1', 'answer 0']);
  });

  test('receipts count only what the chat has', () async {
    final root = begin();
    final timeline = await chat();
    await timeline.loadThread(root);
    final before = timeline.state;
    server.pushEphemeral('m.receipt', {
      idOf(threads.events[3]): {
        'm.read': {
          userId: {'ts': 1, 'thread_id': root},
          bob: {'ts': 1},
        },
      },
    });
    arrive(said('later'));
    await timeline.message('later');
    // The receipt is far above: what is new since stays unread.
    expect(timeline.state.unreadOf, {null: before.unreadOf[null]! + 1});
    expect(timeline.state.readUpTo, isNull);
    expect(timeline.state.readUpToOf, isEmpty);
  });

  test('a receipt for its newest message is no place in the chat', () async {
    final root = begin();
    final timeline = await chat() as MatrixTimeline;
    await timeline.loadThread(root);
    expect(timeline.canHaveOlderUnread, isTrue);
    server.pushEphemeral('m.receipt', {
      whole(timeline, root)!.messages.first.id: {
        'm.read': {
          userId: {'ts': 1},
        },
      },
    });
    arrive(said('later'));
    await timeline.message('later');
    // It says nothing about what lies between.
    expect(timeline.canHaveOlderUnread, isTrue);
  });

  group('on a workplace device', () {
    test('nothing older than it may keep, and nothing is stored', () async {
      final now = DateTime.utc(2026, 3, 20, 12);
      Map<String, Object?> days(int ago, Map<String, Object?> event) => {
        ...event,
        'origin_server_ts': now
            .subtract(Duration(days: ago))
            .millisecondsSinceEpoch,
      };
      final root = days(12, text('mark-root', sender: bob));
      final id = idOf(root);
      threads.events
        ..add(root)
        ..add(days(10, inThread(id, 'mark-old')))
        ..add(days(2, inThread(id, 'mark-new')))
        ..add(days(1, text('newest', sender: bob)));
      account = await storage.openAccount(
        httpClient: server,
        profile: const WorkplaceProfile(KeptDays.seven),
        chosenChats: {roomId},
        now: () => now,
      );
      await account!.signInTo(server);
      server.pushRoom(
        state: [
          event('m.room.create', {}, stateKey: ''),
          member(userId, name: 'Alice'),
          member(bob, name: 'Bob'),
        ],
        timeline: [threads.events.last],
        gapFrom: 'm1',
      );
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.isNotEmpty,
      );
      final timeline = await account!.openTimeline(roomId);
      await timeline.loadThread(id);
      expect(whole(timeline, id)!.reach, ThreadReach.kept);
      expect(whole(timeline, id)!.root, isNull);
      expect(words(timeline, id), ['mark-new']);
      final page = await timeline.threads();
      expect(page.threads.single.root, isNull);
      expect(wordsOf(page.threads.single.last), 'mark-new');
      final rows = await storage.inspect(
        'matrix',
        (db) => db.query('box_events'),
      );
      expect(jsonEncode(rows), isNot(contains('mark-')));
      expect(jsonEncode(rows), contains('newest'));
    });
  });

  group('the threads of a chat', () {
    test('come from the server, with its numbers and no others', () async {
      final first = begin(answers: 3, beside: 10);
      final second = said('second root', sender: carol);
      threads.events
        ..add(second)
        ..add(inThread(idOf(second), 'only answer', sender: userId))
        ..add(inThread(first, 'the newest', sender: carol))
        ..add(at(edit(first, 'root, changed', sender: bob)))
        ..add(said('end'));
      final timeline = await chat();
      final page = await timeline.threads();
      expect(page.isStored, isFalse);
      expect(page.next, isNull);
      expect(page.threads.map((t) => t.rootId), [first, idOf(second)]);
      final thread = page.threads.first;
      expect(wordsOf(thread.root), 'root, changed');
      expect(wordsOf(thread.last), 'the newest');
      expect(thread.answers, 4);
      expect(thread.people.map((p) => p.name), ['Bob', 'Carol']);
      expect(thread.hasMorePeople, isTrue);
      expect(page.threads.last.answers, 1);
      expect(timeline.state.messages, hasLength(1));
    });

    test('a number that is none is left out', () async {
      final room = '/rooms/${Uri.encodeComponent(roomId)}/threads';
      final timeline = await (() {
        begin(beside: 1);
        return chat();
      })();
      for (final count in [null, -3, 0, '12', 1.5, 1 << 40]) {
        final root = said('root');
        server.overrides[room] = (_) => (
          200,
          {
            'chunk': [
              {
                ...root,
                'unsigned': {
                  'm.relations': {
                    'm.thread': {
                      'count': count,
                      'latest_event': inThread(idOf(root), 'last'),
                    },
                  },
                },
              },
              // The same again, one from elsewhere, one that is no thread.
              root,
              {
                ...said('elsewhere'),
                'room_id': '!other:example.test',
                'unsigned': {
                  'm.relations': {'m.thread': <String, Object?>{}},
                },
              },
            ],
            'next_batch': 'more',
          },
        );
        final page = await timeline.threads();
        expect(page.threads.single.answers, isNull, reason: '$count');
        expect(page.next, 'more');
      }
    });

    test('without the server they are those of this device', () async {
      final root = begin(answers: 2, beside: 3);
      final timeline = await chat(last: threads.events.length);
      threads.knowsRelations = false;
      for (final failure in [
        AccountFailure.refused,
        AccountFailure.unreachable,
      ]) {
        final page = await timeline.threads();
        expect(page.isStored, isTrue);
        expect(page.failure, failure);
        expect(page.threads.single.rootId, root);
        expect(page.threads.single.answers, isNull);
        expect(wordsOf(page.threads.single.root), 'root');
        expect(wordsOf(page.threads.single.last), 'answer 1');
        expect(page.threads.single.people.map((p) => p.name), ['Bob']);
        server.goOffline();
      }
    });

    test('a stored message tells its thread, also a deleted one', () async {
      final root = begin(answers: 2, beside: 40);
      final answer = threads.events[2];
      final timeline = await chat(last: threads.events.length);
      expect(await timeline.threadOf(idOf(answer)), root);
      expect(await timeline.threadOf(root), isNull);
      expect(await timeline.threadOf(r'$unknown'), isNull);
      arrive(redaction(idOf(answer), sender: bob));
      arrive(said('after'));
      await timeline.message('after');
      expect(await timeline.threadOf(idOf(answer)), root);
    });
  });
}
