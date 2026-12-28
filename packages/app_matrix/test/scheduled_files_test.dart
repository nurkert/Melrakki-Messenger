// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Files that go out later, case by case. `scheduled_killed_test.dart` ends the
// program at every point, and `scheduled_random_test.dart` lives random lives,
// both with files among the messages.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const hour = Duration(hours: 1), minute = Duration(minutes: 1);

DateTime at(Duration after) => LaterServer.start.add(after);

Uint8List bytes(int seed, [int size = 3000]) =>
    Uint8List.fromList([for (var i = 0; i < size; i++) (i * 7 + seed) % 251]);

NewAttachment file(
  int seed, {
  String caption = '',
  int size = 3000,
  bool hasPreview = false,
}) => NewAttachment(
  kind: AttachmentKind.file,
  name: 'plan $seed.bin',
  bytes: Stream.value(bytes(seed, size)),
  caption: caption,
  preview: hasPreview
      ? AttachmentPreview(
          Uint8List.fromList([
            ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
            ...bytes(seed + 1, 40),
          ]),
          width: 4,
          height: 4,
        )
      : null,
);

void main() {
  late FakeServer server;
  late LaterServer later;
  late LaterDevice device;
  final left = <Storage>[];

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    later = LaterServer(server);
    device = LaterDevice(later, await Storage.temporary());
    left.add(device.storage);
  });
  tearDown(() async {
    await device.account.close();
    for (final storage in left) {
      storage.delete();
    }
    left.clear();
  });

  Future<void> begin({bool isEncrypted = false, int? budget}) async {
    await (budget == null ? device.open() : device.open(fileBudget: budget));
    await device.account.signInTo(server);
    await device.account.receiveChat(
      server,
      [text('first')],
      state: [if (isEncrypted) encryption()],
    );
    await device.settle();
  }

  Future<void> restart([void Function()? between]) async {
    await device.account.close();
    between?.call();
    await device.open();
    if (!server.isOnline) return;
    await device.account.reaches(AccountState.online);
    await device.settle();
  }

  Future<List<String>> add(
    List<NewAttachment> files, {
    Duration after = hour,
    SendTarget target = SendTarget.main,
  }) => device.scheduled.addFiles(roomId, at(after), files, target: target);

  int uploads() => server.called('/_matrix/media/v3/upload').length;
  ScheduledMessage one() => device.scheduled.all.single;
  AttachmentContent content(ScheduledMessage message) =>
      message.content! as AttachmentContent;
  Future<void> tidy() =>
      device.client.files.store.cleaned.then((_) => device.settle());

  for (final isEncrypted in [false, true]) {
    test('goes to the server when it is scheduled, once, and out at its time, '
        'encrypted: $isEncrypted', () async {
      await begin(isEncrypted: isEncrypted);
      final [id] = await add([file(1, caption: 'look', hasPreview: true)]);
      await device.settle();
      expect(one().id, id);
      expect(one().state, ScheduleState.scheduled);
      expect(content(one()).caption, 'look');
      expect(content(one()).hasPreview, isTrue);
      expect(uploads(), 2);
      final sent = [...server.files.values];
      // The server sees the size of an encrypted one, and no name.
      expect(sent.first, hasLength(3000));
      expect(sent.first, isEncrypted ? isNot(bytes(1)) : bytes(1));
      final asked = server.called('/_matrix/media/v3/upload').first;
      expect(
        asked.url.queryParameters['filename'],
        isEncrypted ? null : 'plan 1.bin',
      );
      final waiting = later.waiting.values.single;
      expect(jsonEncode(waiting.content), isNot(contains('waiting_files')));
      if (isEncrypted) {
        expect(waiting.type, 'm.room.encrypted');
        expect(jsonEncode(waiting.content), isNot(contains('mxc:')));
      }

      await restart();
      expect(uploads(), 2);
      await device.goOn(hour + minute * 3);
      expect(device.scheduled.all, isEmpty);
      expect(later.chat, hasLength(1));

      // What was sent from here is not loaded again.
      final timeline = await device.account.openTimeline(roomId);
      final message = (await timeline.shows(
        (state) => state.messages.any((m) => m.content is AttachmentContent),
      )).messages.firstWhere((m) => m.content is AttachmentContent);
      final stored = await timeline.attachments.load(
        message.id,
        AttachmentPart.full,
      );
      expect(await stored!.readAll(), bytes(1));
      expect(server.called('/media/download/'), isEmpty);
      expect(
        (await device.files()).map((f) => (f.messageId, f.isUnsent)).toSet(),
        {(message.id, false)},
      );
      expect(uploads(), 2);
    });
  }

  test('an album goes out whole and in its order', () async {
    await begin();
    final ids = await add([
      for (var i = 0; i < 5; i++) file(i, caption: i == 0 ? 'five' : ''),
    ]);
    await device.settle();
    expect([for (final m in device.scheduled.all) m.id], ids);
    expect(device.scheduled.all.map((m) => m.state).toSet(), {
      ScheduleState.scheduled,
    });
    expect(
      device.scheduled.all.last.time,
      at(hour + const Duration(seconds: 8)),
    );
    await device.goOn(hour + minute);
    expect(
      [for (final event in later.chat) (event['content']! as Map)['filename']],
      [for (var i = 0; i < 5; i++) 'plan $i.bin'],
    );
    await device.goOn(minute * 3);
    expect(device.scheduled.all, isEmpty);
    expect(uploads(), 5);
  });

  test('an album that does not fit into the minute is refused whole, and more '
      'than five go on in the next one', () async {
    await begin();
    await device.scheduled.add(roomId, at(hour), 'before');
    await expectLater(
      add([for (var i = 0; i < 5; i++) file(i)]),
      failsBecause(RefusalReason.timeTaken),
    );
    expect(device.scheduled.all, hasLength(1));
    expect(await device.files(), isEmpty);
    final next = device.scheduled.freeTimes(at(hour), count: 5).first;
    expect(next, at(hour + minute));

    await add([for (var i = 0; i < 7; i++) file(i)], after: hour * 2);
    final times = [for (final m in device.scheduled.all.skip(1)) m.time];
    expect(times[4], at(hour * 2 + const Duration(seconds: 8)));
    expect(times[5], at(hour * 2 + minute));
    await device.settle();
    expect(uploads(), 7);
  });

  test('of two albums at once that do not fit together, one is refused and '
      'leaves nothing', () async {
    await begin();
    final results = await Future.wait([
      for (final first in [0, 3])
        add([for (var i = first; i < first + 3; i++) file(i)])
            .then<Object>((ids) => ids, onError: (Object e) => e),
    ]);
    final ids = results.whereType<List<String>>().single;
    expect(
      results.whereType<AccountException>().single.reason,
      RefusalReason.timeTaken,
    );
    expect(device.scheduled.all.map((m) => m.id), ids);
    expect((await device.files()).map((f) => f.messageId).toSet(), {...ids});
  });

  test('only the first file answers', () async {
    await begin();
    final timeline = await device.account.openTimeline(roomId);
    final first = timeline.state.messages.first.id;
    await add([file(1), file(2)], target: SendTarget(replyTo: first));
    expect(
      [for (final m in device.scheduled.all) m.target.replyTo],
      [first, null],
    );
  });

  test('other words and another time send no file again', () async {
    await begin(isEncrypted: true);
    final [id] = await add([file(1, caption: 'old')]);
    await device.settle();
    await device.scheduled.change(id, text: 'new');
    await device.settle();
    expect(content(one()).caption, 'new');
    await device.scheduled.change(id, time: at(hour * 2));
    await device.settle();
    await device.scheduled.change(id, text: '');
    await device.settle();
    expect(content(one()).caption, '');
    expect(content(one()).name, 'plan 1.bin');
    // Encrypted again for those who are here now.
    await device.scheduled.change(id);
    await device.settle();
    expect(one().state, ScheduleState.scheduled);
    expect(later.waiting, hasLength(1));
    expect(uploads(), 1);
    await device.scheduled.sendNow(id);
    await comes('the message', () => later.chat.length == 1);
    expect(uploads(), 1);
    await comes(
      'the files of the message',
      () async => !(await device.files()).any((f) => f.isUnsent),
    );
  });

  test('cancelled, nothing of it stays here', () async {
    await begin();
    final [first, second] = await add([file(1), file(2, hasPreview: true)]);
    await device.settle();
    final said = await device.scheduled.cancel(first);
    expect((said! as AttachmentContent).name, 'plan 1.bin');
    expect((await device.files()).map((f) => f.messageId).toSet(), {second});
    await device.scheduled.cancel(second);
    await tidy();
    expect(await device.files(), isEmpty);
    final pieces = await device.opened['matrix_files']!.query('pieces');
    expect(pieces, isEmpty);
    expect(later.waiting, isEmpty);
    await device.goOn(hour * 2);
    expect(later.chat, isEmpty);
  });

  test('cancelled while it is sent, the sending ends at once', () async {
    await begin();
    server.readsUploads = false;
    final [id] = await add([file(1)]);
    await comes('the request', () => server.stoppedUploads == 1);
    // Another message does not wait for the file.
    await device.scheduled.add(roomId, at(hour * 2), 'beside');
    await comes('the text', () => later.waiting.length == 1);
    await device.scheduled.cancel(id);
    await device.settle();
    expect(await device.files(), isEmpty);
    expect(one().content, const TextContent('beside'));
  });

  test('sent now while its file is on its way, the file is not sent beside '
      'that', () async {
    await begin();
    server.readsUploads = false;
    final [id] = await add([file(1)]);
    await comes('the request', () => server.stoppedUploads == 1);
    server.readsUploads = true;
    await device.scheduled.sendNow(id);
    // The first request does not go on beside the second one.
    expect(server.endedUploads, 1);
    await comes('the message', () => later.chat.length == 1);
    expect(uploads(), 1);
    expect(device.scheduled.all, isEmpty);
    expect(later.waiting, isEmpty);
  });

  test('a lock ends the sending, and it goes on after it', () async {
    await begin();
    server.readsUploads = false;
    await add([file(1)]);
    await comes('the request', () => server.stoppedUploads == 1);
    final watch = Stopwatch()..start();
    await restart(() => server.readsUploads = true);
    expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
    expect(one().state, ScheduleState.scheduled);
    expect(uploads(), 1);
  });

  test('without a connection it waits, and if its time passes it is told and '
      'the file is kept', () async {
    await begin();
    // The question for news may just be on its way and not hear it.
    while (device.account.state != AccountState.offline) {
      server.goOffline();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final [id] = await add([file(1, caption: 'late')]);
    expect(one().state, ScheduleState.waitingForServer);
    later.goOn(hour * 2);
    server.isOnline = true;
    await restart();
    expect(one().state, ScheduleState.missed);
    expect(uploads(), 0);
    expect(await device.files(), hasLength(1));
    await device.scheduled.change(id, time: at(hour * 4));
    await device.settle();
    expect(one().state, ScheduleState.scheduled);
    expect(uploads(), 1);
  });

  test('one that the server takes no more is told and kept until it is put '
      'away', () async {
    await begin();
    server.overrides['/_matrix/media/v3/upload'] = (_) =>
        (413, {'errcode': 'M_TOO_LARGE'});
    final [id] = await add([file(1)]);
    await device.settle();
    expect(one().state, ScheduleState.notSent);
    expect(one().problem!.reason, RefusalReason.tooLong);
    expect(await device.files(), hasLength(1));
    // The limit went up again.
    server.overrides.remove('/_matrix/media/v3/upload');
    await device.scheduled.change(id);
    await device.settle();
    expect(one().state, ScheduleState.scheduled);

    await device.scheduled.cancel(id);
    expect(await device.files(), isEmpty);
  });

  test('a server in trouble is asked again', () async {
    await begin();
    server.overrides['/_matrix/media/v3/upload'] = (_) => (502, 'no');
    await add([file(1)]);
    await device.settle();
    expect(one().state, ScheduleState.waitingForServer);
    expect(one().problem!.failure, AccountFailure.unreachable);
    server.overrides.remove('/_matrix/media/v3/upload');
    await device.goOn(minute * 6);
    expect(one().state, ScheduleState.scheduled);
    expect(one().problem, isNull);
  });

  test('waits for a new sign-in and goes on after it', () async {
    await begin();
    server.endSession(soft: true);
    await device.account.reaches(AccountState.passwordNeeded);
    await add([file(1)]);
    await staysSo(uploads, 0, time: const Duration(milliseconds: 300));
    expect(one().state, ScheduleState.waitingForServer);
    await device.account.continueSession(password);
    await device.account.reaches(AccountState.online);
    await device.settle();
    expect(one().state, ScheduleState.scheduled);
    expect(uploads(), 1);
  });

  test(
    'a clock that was wrong schedules it once more, with the same file',
    () async {
      await begin();
      await add([file(1)]);
      await device.settle();
      later.setClock(const Duration(minutes: 20));
      await device.settle();
      await device.scheduled.change(one().id, time: at(hour * 3));
      await device.settle();
      expect(later.waiting.values.single.due, at(hour * 3));
      expect(uploads(), 1);
    },
  );

  test(
    'a chat that is encrypted before the file is there gets it encrypted',
    () async {
      await begin();
      await add([file(1)]);
      await device.settle();
      server.pushRoom(timeline: [encryption()]);
      await device.settle();
      expect(one().isStillPlain, isTrue);
      await device.scheduled.change(one().id);
      await device.settle();
      // The plain one stays with the server, and nothing names it any more.
      expect(uploads(), 2);
      expect(later.waiting.values.single.type, 'm.room.encrypted');
      expect(one().isStillPlain, isFalse);
    },
  );

  test('another device cancels: the file stays until the user knows', () async {
    await begin();
    device.haveSecond();
    final [id] = await add([file(1)]);
    await device.settle();
    later.cancelElsewhere(later.waiting.keys.single);
    await device.scheduled.refresh();
    await device.settle();
    expect(one().state, ScheduleState.gone);
    expect(await device.files(), hasLength(1));
    await device.scheduled.sendNow(id);
    await comes('the message', () => later.chat.length == 1);
    expect(uploads(), 1);
  });

  test('one of another device is changed without its file, but not when the '
      'chat was encrypted since', () async {
    await begin();
    later.waiting['other'] = Waiting(
      'other',
      'm.room.message',
      {
        'msgtype': 'm.file',
        'body': 'plan.bin',
        'filename': 'plan.bin',
        'url': 'mxc://example.test/theirs',
        'info': {'size': 7},
      },
      later.now,
      at(hour),
    );
    await device.scheduled.refresh();
    await device.scheduled.change(one().id, text: 'from here');
    await device.settle();
    final content = later.waiting.values.single.content;
    expect(content['url'], 'mxc://example.test/theirs');
    expect(content['body'], 'from here');
    expect(uploads(), 0);

    server.pushRoom(timeline: [encryption()]);
    await device.settle();
    await expectLater(
      device.scheduled.change(one().id),
      failsBecause(RefusalReason.notSupported),
    );
    await expectLater(
      device.scheduled.sendNow(one().id),
      failsBecause(RefusalReason.notSupported),
    );
    expect(later.waiting, hasLength(1));
    await device.scheduled.cancel(one().id);
    expect(later.waiting, isEmpty);
  });

  test(
    'a file that waits is never cleared away and counts for the space',
    () async {
      await begin(budget: 10000);
      server.files['mxc://example.test/big'] = bytes(9, 8000);
      server.pushRoom(
        timeline: [
          event('m.room.message', {
            'msgtype': 'm.file',
            'body': 'big.bin',
            'url': 'mxc://example.test/big',
            'info': {'size': 8000},
          }),
        ],
      );
      await device.settle();
      final timeline = await device.account.openTimeline(roomId);
      final loaded = timeline.state.messages.firstWhere(
        (m) => m.content is AttachmentContent,
      );
      await timeline.attachments.load(loaded.id, AttachmentPart.full);
      expect(await device.files(), hasLength(1));
      final ids = await add([file(1, size: 6000), file(2, size: 6000)]);
      await tidy();
      // The two are more than all of the space, and stay. The other one goes.
      expect((await device.files()).map((f) => f.messageId), ids);
    },
  );

  test('leaving asks first, and then cancels all and keeps no file', () async {
    await begin();
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/leave'] = (_) {
      server.pushLeave();
      return (200, <String, Object?>{});
    };
    await add([file(1)]);
    await device.settle();
    await expectLater(
      device.account.leave(roomId),
      failsWith(AccountFailure.unsentMessages),
    );
    expect(later.waiting, hasLength(1));
    expect(device.account.chats, hasLength(1));

    await device.account.leave(roomId, losesScheduled: true);
    await device.settle();
    expect(later.waiting, isEmpty);
    expect(device.scheduled.all, isEmpty);
    await tidy();
    expect(await device.files(), isEmpty);
  });

  test(
    'leaving also asks because of what another device has scheduled since',
    () async {
      await begin();
      later.waiting['other'] = Waiting(
        'other',
        'm.room.message',
        {'msgtype': 'm.text', 'body': 'from there'},
        later.now,
        at(hour),
      );
      await expectLater(
        device.account.leave(roomId),
        failsWith(AccountFailure.unsentMessages),
      );
    },
  );

  test(
    'put out by others, what waits is taken back and told, with its file',
    () async {
      await begin();
      await add([file(1, caption: 'words')]);
      await device.scheduled.add(roomId, at(hour * 2), 'text');
      await device.settle();
      expect(later.waiting, hasLength(2));
      server.push({
        'rooms': {
          'leave': {
            roomId: {
              'timeline': {
                'events': [
                  event(
                    'm.room.member',
                    {'membership': 'leave'},
                    sender: '@bob:example.test',
                    stateKey: userId,
                  ),
                ],
              },
            },
          },
        },
      });
      await device.settle();
      await device.settle();
      expect(later.waiting, isEmpty);
      for (final message in device.scheduled.all) {
        expect(message.state, ScheduleState.notSent);
        expect(message.problem!.reason, RefusalReason.notFound);
      }
      expect(device.scheduled.all, hasLength(2));
      expect(await device.files(), hasLength(1));
      await device.scheduled.cancel(device.scheduled.all.first.id);
      expect(await device.files(), isEmpty);
    },
  );

  test('signing out can cancel first, and does not end before that', () async {
    await begin();
    server.overrides['/logout'] = (_) => (200, <String, Object?>{});
    await add([file(1), file(2)]);
    await device.settle();
    const path = '/_matrix/client/unstable/org.matrix.msc4140/delayed_events';
    final usual = server.overrides[path]!;
    server.overrides[path] = (call) =>
        call.path.endsWith('/syd_1/cancel') ? (502, 'no') : usual(call);
    await expectLater(
      device.account.signOut(loseKeys: true, cancelsScheduled: true),
      failsWith(AccountFailure.unreachable),
    );
    expect(device.account.state, AccountState.online);
    expect(server.called('/logout'), isEmpty);
    // The other one stays cancelled, and this one goes on by itself.
    expect(one().state, ScheduleState.cancelling);
  });

  for (final cancels in [false, true]) {
    test('signed out, what the server has goes out: ${!cancels}', () async {
      await begin();
      server.overrides['/logout'] = (_) => (200, <String, Object?>{});
      await add([file(1)]);
      await device.settle();
      await device.account.signOut(loseKeys: true, cancelsScheduled: cancels);
      expect(later.waiting, hasLength(cancels ? 0 : 1));
      expect(device.scheduled.all, isEmpty);
      expect(await device.files(), isEmpty);
    });
  }

  test(
    '"Do not send" also counts for what was still on its way, if signing out '
    'fails after that',
    () async {
      await begin();
      server.overrides['/logout'] = (_) => (502, 'no');
      server.readsUploads = false;
      await add([file(1), file(2)]);
      await device.scheduled.add(roomId, at(hour * 2), 'text');
      await comes('the request', () => server.stoppedUploads == 1);
      await comes('the text', () => later.waiting.length == 1);
      await expectLater(
        device.account.signOut(loseKeys: true, cancelsScheduled: true),
        failsWith(AccountFailure.unexpected),
      );
      server.readsUploads = true;
      await device.settle();
      expect(later.waiting, isEmpty);
      expect(device.scheduled.all, isEmpty);
      expect(await device.files(), isEmpty);
      await device.goOn(hour * 3);
      expect(later.chat, isEmpty);
    },
  );

  test(
    'while this device lets go, nothing new goes to the server: it was called '
    'lost',
    () async {
      await begin();
      await device.account.scheduled.letGo(cancels: false, () async {
        await add([file(1)]);
        await device.scheduled.add(roomId, at(hour * 2), 'text');
        await device.settle();
        expect(uploads(), 0);
        expect(later.waiting, isEmpty);
        expect(device.scheduled.all.map((m) => m.mayGoOut), [false, false]);
      });
      // It did not come to that, so it goes on.
      await device.settle();
      expect(later.waiting, hasLength(2));
      expect(device.scheduled.all.map((m) => m.mayGoOut), [true, true]);
    },
  );

  test('a server without a list may have what it did not answer: "Do not send" '
      'does not claim that it is cancelled', () async {
    server.overrides['/logout'] = (_) => (200, <String, Object?>{});
    later.offer(isListed: false);
    await begin();
    device.line.isSlow = true;
    await device.scheduled.add(roomId, at(hour), 'one');
    await comes('the request', () => device.line.late.isNotEmpty);
    await restart();
    expect(one().state, ScheduleState.unclear);
    expect(one().mayGoOut, isTrue);
    await expectLater(
      device.account.signOut(loseKeys: true, cancelsScheduled: true),
      failsWith(AccountFailure.unreachable),
    );
    expect(device.account.state, AccountState.online);
    expect(server.called('/logout'), isEmpty);
  });

  test('what was cancelled without an answer is asked for once more before the '
      'user is signed out', () async {
    await begin();
    server.overrides['/logout'] = (_) => (200, <String, Object?>{});
    final [id] = await add([file(1)]);
    await device.settle();
    const path = '/_matrix/client/unstable/org.matrix.msc4140/delayed_events';
    final usual = server.overrides[path]!;
    server.overrides[path] = (_) => (502, 'no');
    await expectLater(
      device.scheduled.cancel(id),
      failsWith(AccountFailure.unreachable),
    );
    // Now it waits a while before it asks again.
    await device.settle();
    expect(one().state, ScheduleState.cancelling);
    server.overrides[path] = usual;
    await device.account.signOut(loseKeys: true);
    expect(later.waiting, isEmpty);
  });

  test('another time while the file is on its way: it is sent once, and goes '
      'out then', () async {
    await begin();
    server.uploadPause = const Duration(milliseconds: 100);
    final [id] = await add([file(1)]);
    await comes('the upload', () => uploads() == 1);
    await device.scheduled.change(id, time: at(hour * 2));
    server.uploadPause = Duration.zero;
    await device.settle();
    expect(later.waiting.values.single.due, at(hour * 2));
    expect(uploads(), 1);
    await device.goOn(hour + minute);
    expect(later.chat, isEmpty);
    await device.goOn(hour);
    expect(later.chat, hasLength(1));
  });

  test('cancelled and sent now at the same moment, it goes out once or not at '
      'all, and one of the two is told', () async {
    for (final cancelsFirst in [true, false]) {
      await begin();
      final [id] = await add([file(1)]);
      await device.settle();
      final acts = [
        () => device.scheduled.cancel(id),
        () => device.scheduled.sendNow(id),
      ];
      final results = await Future.wait([
        for (final act in cancelsFirst ? acts : acts.reversed)
          act().then<Object?>((_) => 'done', onError: (Object e) => e),
      ]);
      await device.settle();
      expect(results.whereType<AccountException>(), hasLength(1));
      if (!cancelsFirst) {
        await comes('the message', () => later.chat.length == 1);
      }
      await device.goOn(hour * 2);
      expect(later.chat, hasLength(cancelsFirst ? 0 : 1));
      await device.account.close();
      server = FakeServer();
      later = LaterServer(server);
      device = LaterDevice(later, await Storage.temporary());
      left.add(device.storage);
    }
    await device.open();
  });
}
