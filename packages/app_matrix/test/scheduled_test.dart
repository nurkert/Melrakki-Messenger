// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Messages that go out later, case by case. Two more tests stand beside this
// one: `scheduled_killed_test.dart` ends the program at every point, and
// `scheduled_random_test.dart` lives random lives.
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/delayed_events.dart' show mostInOneMinute;
import 'package:flutter_test/flutter_test.dart';
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const hour = Duration(hours: 1), minute = Duration(minutes: 1);
const second = Duration(seconds: 1);
const bob = '@bob:example.test';

String? textOf(MessageContent? content) => switch (content) {
  TextContent(:final text) => text,
  _ => null,
};

DateTime at(Duration after) => LaterServer.start.add(after);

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

  Future<void> begin({
    bool isEncrypted = false,
    List<Map<String, Object?>> state = const [],
  }) async {
    await device.open();
    await device.account.signInTo(server);
    await device.account.receiveChat(
      server,
      [text('first')],
      state: [if (isEncrypted) encryption(), ...state],
    );
    await device.settle();
  }

  /// Closes the program, lets [between] happen, and opens it again.
  Future<void> restart([void Function()? between]) async {
    await device.account.close();
    between?.call();
    await device.open();
    if (server.isOnline) {
      await device.account.reaches(AccountState.online);
      await device.settle();
    }
  }

  Future<String> add(
    String text, {
    Duration after = hour,
    SendTarget target = SendTarget.main,
  }) async {
    final id = await device.scheduled.add(
      roomId,
      at(after),
      text,
      target: target,
    );
    await device.account.scheduled.settled();
    return id;
  }

  Future<void> goOffline() async {
    // The question for news may just be on its way and not hear it.
    while (device.account.state != AccountState.offline) {
      server.goOffline();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> goOnline() async {
    server.isOnline = true;
    await device.account.reaches(AccountState.online);
    await device.settle();
  }

  ScheduledMessage only() => device.scheduled.all.single;

  List<(String?, ScheduleState)> shown() => [
    for (final message in device.scheduled.all)
      (textOf(message.content), message.state),
  ];

  Map<String, Object?> waiting() => later.waiting.values.single.content;

  group('a message', () {
    for (final isEncrypted in [false, true]) {
      test('goes out at its time, encrypted: $isEncrypted', () async {
        await begin(isEncrypted: isEncrypted);
        final id = await device.scheduled.add(roomId, at(hour), 'later');
        expect(only().id, id);
        await device.account.scheduled.settled();
        expect(shown(), [('later', ScheduleState.scheduled)]);
        expect(only().isFromHere, isTrue);
        expect(only().canChange, isTrue);
        expect(only().time, at(hour));
        expect(only().staleRecipients, isEmpty);
        if (isEncrypted) {
          expect(jsonEncode(waiting()), isNot(contains('later')));
        }
        await device.goOn(minute * 59);
        expect(shown(), [('later', ScheduleState.scheduled)]);
        await device.goOn(minute);
        expect(shown(), isEmpty);
        expect(later.chat, hasLength(1));
        final timeline = await device.account.openTimeline(roomId);
        final arrived = await timeline.message('later', Delivery.sent);
        expect(
          arrived.protection,
          isEncrypted ? Protection.confirmed : Protection.none,
        );
        expect(later.changes, ['schedule']);
      });
    }

    test('goes out while this device is off', () async {
      await begin(isEncrypted: true);
      await add('later');
      await restart(() => later.goOn(hour * 2));
      expect(shown(), isEmpty);
      final timeline = await device.account.openTimeline(roomId);
      await timeline.message('later', Delivery.sent);
    });

    test('keeps its link to itself', () async {
      await begin();
      await add('see https://example.org');
      expect(waiting()['m.url_previews'], isEmpty);
      expect(waiting()['com.beeper.linkpreviews'], isEmpty);
    });

    test('says nothing of itself outside of the vault and the chat', () async {
      await begin(isEncrypted: true);
      await add('zebrafinch');
      expect(
        server.calls.map((c) => '${c.url} ${c.body}'),
        everyElement(isNot(contains('zebrafinch'))),
      );
      expect(device.account.chats.single.lastMessage?.content, isNotNull);
      expect(textOf(device.account.chats.single.lastMessage!.content), 'first');
    });

    test('is refused where it cannot go', () async {
      await begin();
      Future<String> add(Duration after, [String text = 'x', String? chat]) =>
          device.scheduled.add(chat ?? roomId, at(after), text);
      await expectLater(
        add(Duration.zero),
        failsBecause(RefusalReason.timePassed),
      );
      await expectLater(
        add(const Duration(days: 90, seconds: 1)),
        failsBecause(RefusalReason.invalidInput),
      );
      await expectLater(
        add(hour, ' '),
        failsBecause(RefusalReason.invalidInput),
      );
      await expectLater(
        add(hour, 'x', '!other:example.test'),
        failsBecause(RefusalReason.notFound),
      );
      await expectLater(
        add(hour, 'x' * 70000),
        failsBecause(RefusalReason.tooLong),
      );
      expect(device.scheduled.all, isEmpty);
      expect(later.changes, isEmpty);
    });

    test('is refused if the server keeps no more', () async {
      later.offer(most: 2);
      await begin();
      await add('one');
      later.waiting['other'] = Waiting(
        'other',
        'm.room.message',
        {'msgtype': 'm.text', 'body': 'from the phone'},
        later.now,
        at(hour * 2),
      );
      await device.scheduled.refresh();
      expect(device.scheduled.all, hasLength(2));
      await expectLater(
        device.scheduled.add(roomId, at(hour), 'three'),
        failsBecause(RefusalReason.tooManyWaiting),
      );
    });

    test('shares its minute with few others, in their order', () async {
      await begin();
      final ids = [
        for (var i = 0; i < mostInOneMinute; i++)
          await device.scheduled.add(roomId, at(hour), 'm$i'),
      ];
      await device.account.scheduled.settled();
      expect(device.scheduled.all.map((m) => m.id), ids);
      expect(device.scheduled.all.map((m) => m.time), [
        for (var i = 0; i < mostInOneMinute; i++) at(hour + second * 2 * i),
      ]);
      await expectLater(
        device.scheduled.add(roomId, at(hour), 'one more'),
        failsBecause(RefusalReason.timeTaken),
      );
      expect(device.scheduled.freeTimes(at(hour), count: 2), [
        at(hour + minute),
        at(hour + minute + second * 2),
      ]);
      // It gives up its own place.
      await device.scheduled.change(ids.first, text: 'm0 again');
      await device.account.scheduled.settled();
      await device.goOn(hour + minute);
      expect(later.texts, ['m1', 'm2', 'm3', 'm4', 'm0 again']);
    });

    test('two at once see each other', () async {
      await begin();
      await Future.wait([
        for (var i = 0; i < 3; i++)
          device.scheduled.add(roomId, at(hour), 'm$i'),
      ]);
      expect(device.scheduled.all.map((m) => m.time).toSet(), hasLength(3));
    });
  });

  group('without a connection', () {
    test('a message waits here, and goes to the server later', () async {
      await begin();
      await goOffline();
      final id = await add('later');
      expect(shown(), [('later', ScheduleState.waitingForServer)]);
      await device.scheduled.change(id, text: 'better', time: at(hour * 2));
      expect(later.waiting, isEmpty);
      await restart();
      expect(shown(), [('better', ScheduleState.waitingForServer)]);
      expect(device.scheduled.limits, isNotNull, reason: 'known from before');
      await goOnline();
      expect(shown(), [('better', ScheduleState.scheduled)]);
      expect(later.waiting.values.single.due, at(hour * 2));
    });

    test('one whose time passes is not sent, and that is told', () async {
      await begin();
      await goOffline();
      final id = await add('later');
      later.goOn(hour + minute * 3);
      await until(
        device.scheduled.updates,
        () => device.scheduled.all,
        (all) => all.single.state == ScheduleState.missed,
      );
      await goOnline();
      expect(shown(), [('later', ScheduleState.missed)]);
      expect(later.changes, isEmpty);
      await restart();
      expect(shown(), [('later', ScheduleState.missed)]);
      await device.scheduled.sendNow(id);
      expect(device.scheduled.all, isEmpty);
      final timeline = await device.account.openTimeline(roomId);
      await timeline.message('later', Delivery.sent);
      expect(later.texts, ['later']);
    });

    test(
      'one whose time has passed while the app was closed is told',
      () async {
        await begin();
        await goOffline();
        await add('later');
        await device.account.close();
        server.isOnline = true;
        later.goOn(hour * 2);
        await restart();
        expect(shown(), [('later', ScheduleState.missed)]);
        expect(later.changes, isEmpty);
      },
    );

    test(
      'nothing at the server can be changed, and nothing is tried',
      () async {
        await begin();
        final id = await add('later');
        await goOffline();
        final before = server.calls.length;
        for (final act in [
          () => device.scheduled.change(id, text: 'x'),
          () => device.scheduled.sendNow(id),
          () => device.scheduled.cancel(id),
          device.scheduled.refresh,
        ]) {
          await expectLater(act(), failsWith(AccountFailure.offline));
        }
        expect(
          server.calls.skip(before).where((c) => c.path.contains('delayed')),
          isEmpty,
        );
        expect(shown(), [('later', ScheduleState.scheduled)]);
        await goOnline();
        expect(shown(), [('later', ScheduleState.scheduled)]);
        expect(later.changes, ['schedule']);
      },
    );
  });

  group('changing', () {
    test('cancels first, and then schedules what is new', () async {
      await begin(isEncrypted: true);
      final id = await add('one');
      final before = waiting();
      await device.scheduled.change(id, text: 'two', time: at(hour * 2));
      await device.account.scheduled.settled();
      expect(later.changes, ['schedule', 'cancel', 'schedule']);
      expect(shown(), [('two', ScheduleState.scheduled)]);
      expect(only().id, id);
      expect(only().time, at(hour * 2));
      expect(waiting()['ciphertext'], isNot(before['ciphertext']));
      await device.goOn(hour * 2);
      final timeline = await device.account.openTimeline(roomId);
      await timeline.message('two', Delivery.sent);
      expect(later.chat, hasLength(1));
    });

    test('is not possible right before the time', () async {
      await begin();
      final id = await add('one');
      later.goOn(minute * 58 + second);
      await expectLater(
        device.scheduled.change(id, text: 'two'),
        failsWith(AccountFailure.wrongState),
      );
      // Nor to a time that is over or too far away.
      later.setClock(LaterServer.start.difference(later.now));
      for (final time in [at(-hour), at(const Duration(days: 100))]) {
        await expectLater(
          device.scheduled.change(id, time: time),
          throwsA(isA<AccountException>()),
        );
      }
      expect(later.changes, ['schedule']);
      expect(shown(), [('one', ScheduleState.scheduled)]);
    });

    test('says if the message was sent meanwhile', () async {
      await begin();
      final id = await add('one');
      // By another device, and the news of it has not come yet.
      later.deliver(later.waiting.remove('syd_0')!, isTold: false);
      await expectLater(
        device.scheduled.change(id, text: 'two'),
        failsWith(AccountFailure.wrongState),
      );
      await device.settle();
      expect(device.scheduled.all, isEmpty);
      expect(later.texts, ['one']);
      expect(later.waiting, isEmpty);
    });

    test('gives way if another device has cancelled it', () async {
      await begin();
      final id = await add('one');
      later.waiting.clear();
      await expectLater(
        device.scheduled.change(id, text: 'two'),
        failsWith(AccountFailure.wrongState),
      );
      await device.settle();
      expect(shown(), [('two', ScheduleState.gone)]);
      expect(later.waiting, isEmpty);
    });

    test(
      'goes on by itself after a lost answer, also after a restart',
      () async {
        await begin();
        final id = await add('one');
        device.line.onPoint = (_, {required isAnswered}) async {
          if (isAnswered) device.line.cut();
        };
        await expectLater(
          device.scheduled.change(id, text: 'two'),
          failsWith(AccountFailure.unreachable),
        );
        expect(shown(), [('two', ScheduleState.replacing)]);
        expect(only().canChange, isFalse);
        await restart();
        expect(shown(), [('two', ScheduleState.scheduled)]);
        expect(later.waiting, hasLength(1));
      },
    );

    test('that comes too late is told, with the new words', () async {
      await begin();
      final id = await add('one');
      device.line.onPoint = (_, {required isAnswered}) async =>
          device.line.cut();
      await expectLater(
        device.scheduled.change(id, text: 'two', time: at(hour * 3)),
        failsWith(AccountFailure.unreachable),
      );
      await restart(() => later.goOn(hour * 2));
      expect(shown(), [('two', ScheduleState.notSent)]);
      expect(only().isChangeLost, isTrue);
      expect(later.texts, ['one']);
      // It can go out as a message of its own.
      await device.scheduled.sendNow(id);
      final timeline = await device.account.openTimeline(roomId);
      await timeline.message('two', Delivery.sent);
      expect(later.texts, ['one', 'two']);
    });

    test('without anything new encrypts again', () async {
      await begin(isEncrypted: true);
      final id = await add('one');
      final before = waiting()['ciphertext'];
      await device.scheduled.change(id);
      await device.account.scheduled.settled();
      expect(waiting()['ciphertext'], isNot(before));
      expect(shown(), [('one', ScheduleState.scheduled)]);
      expect(only().time, at(hour));
    });
  });

  group('cancelling', () {
    test('gives the words back', () async {
      await begin(isEncrypted: true);
      final id = await add('one');
      expect(textOf(await device.scheduled.cancel(id)), 'one');
      expect(device.scheduled.all, isEmpty);
      expect(later.waiting, isEmpty);
      await expectLater(
        device.scheduled.cancel(id),
        failsWith(AccountFailure.wrongState),
      );
      await device.goOn(hour * 2);
      expect(later.chat, isEmpty);
      expect(device.scheduled.all, isEmpty);
    });

    test('ends the same if another device was faster', () async {
      await begin();
      final id = await add('one');
      later.waiting.clear();
      expect(textOf(await device.scheduled.cancel(id)), 'one');
      expect(device.scheduled.all, isEmpty);
    });

    test('says if it was sent', () async {
      await begin();
      final id = await add('one');
      later.goOn(hour, isTold: false);
      await expectLater(
        device.scheduled.cancel(id),
        failsWith(AccountFailure.wrongState),
      );
      expect(device.scheduled.all, isEmpty);
    });

    test('a request that gets there late cancels what comes', () async {
      await begin();
      device.line.isSlow = true;
      final id = await device.scheduled.add(roomId, at(hour), 'one');
      await device.account.scheduled.settled();
      expect(shown(), [('one', ScheduleState.waitingForServer)]);
      // Nobody can say yet that this has worked.
      await expectLater(
        device.scheduled.cancel(id),
        failsWith(AccountFailure.unreachable),
      );
      expect(shown(), [('one', ScheduleState.cancelling)]);
      await device.line.arrive();
      expect(later.waiting, hasLength(1));
      await device.goOn(minute);
      expect(later.waiting, isEmpty);
      expect(device.scheduled.all, isEmpty);
      await device.goOn(hour * 2);
      expect(later.chat, isEmpty);
      expect(device.scheduled.all, isEmpty);
    });

    test('a request that never gets there is over after ten minutes', () async {
      await begin();
      device.line.isSlow = true;
      final id = await add('one');
      await expectLater(
        device.scheduled.cancel(id),
        failsWith(AccountFailure.unreachable),
      );
      await device.goOn(minute * 9);
      expect(shown(), [('one', ScheduleState.cancelling)]);
      await device.goOn(minute * 6);
      expect(device.scheduled.all, isEmpty);
      expect(later.changes, isEmpty);
    });

    test('without an answer goes on by itself', () async {
      await begin();
      final id = await add('one');
      device.line.onPoint = (request, {required isAnswered}) async {
        if (!isAnswered) device.line.cut();
      };
      await expectLater(
        device.scheduled.cancel(id),
        failsWith(AccountFailure.unreachable),
      );
      expect(shown(), [('one', ScheduleState.cancelling)]);
      expect(later.waiting, hasLength(1));
      await restart();
      expect(device.scheduled.all, isEmpty);
      expect(later.waiting, isEmpty);
    });
  });

  test('sending now makes a usual message of it', () async {
    await begin(isEncrypted: true);
    final id = await add('one');
    await device.scheduled.sendNow(id);
    final timeline = await device.account.openTimeline(roomId);
    await timeline.message('one', Delivery.sent);
    expect(later.changes, ['schedule', 'cancel']);
    expect(later.chat, hasLength(1));
    expect(device.scheduled.all, isEmpty);
    await device.goOn(hour * 2);
    expect(later.chat, hasLength(1));
  });

  group('one that did not go out', () {
    test('is told two minutes after its time, and can be sent then', () async {
      await begin(isEncrypted: true);
      final id = await add('one');
      later.drops = true;
      await device.goOn(hour + minute);
      expect(shown(), [('one', ScheduleState.checking)]);
      expect(only().canChange, isFalse);
      await device.goOn(minute + second);
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(only().problem, isNull, reason: 'nobody knows why');
      expect(only().isTold, isFalse);
      await device.scheduled.markTold([id]);
      await restart();
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(only().isTold, isTrue);
      later.drops = false;
      await device.scheduled.change(id, time: at(hour * 5));
      await device.account.scheduled.settled();
      expect(shown(), [('one', ScheduleState.scheduled)]);
      expect(only().isTold, isFalse);
      await device.goOn(hour * 5);
      expect(later.chat, hasLength(1));
      expect(device.scheduled.all, isEmpty);
    });

    test('is not told if it was deleted right away', () async {
      await begin(isEncrypted: true);
      await add('one');
      await restart(() {
        later.goOn(hour);
        // As the server gives it out from then on.
        final event = later.chat.single;
        event['content'] = <String, Object?>{};
        (event['unsigned']! as Map<String, Object?>)['redacted_because'] = {
          'type': 'm.room.redaction',
          'sender': userId,
          'content': <String, Object?>{},
        };
        later.goOn(minute * 3);
      });
      expect(device.scheduled.all, isEmpty);
    });

    test('is found however much was written since', () async {
      await begin();
      await add('one');
      await restart(() {
        later.goOn(hour, isTold: false);
        for (var i = 0; i < 120; i++) {
          later.deliver(
            Waiting(
              'other $i',
              'm.room.message',
              {'msgtype': 'm.text', 'body': 'one'},
              later.now,
              later.now,
            ),
            isTold: false,
          );
        }
        later.goOn(minute * 3);
      });
      expect(device.scheduled.all, isEmpty);
    });

    test('is not settled while the server cannot be asked', () async {
      await begin();
      await add('one');
      later.drops = true;
      final history = '/rooms/${Uri.encodeComponent(roomId)}/messages';
      final works = server.overrides[history]!;
      server.overrides[history] = (_) => (502, 'no');
      await device.goOn(hour + minute * 3);
      expect(shown(), [('one', ScheduleState.checking)]);
      server.overrides[history] = works;
      await device.goOn(minute * 3);
      expect(shown(), [('one', ScheduleState.notSent)]);
    });

    test('is told at once if the server refuses it', () async {
      await begin();
      server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] = (
        _,
      ) => (403, {'errcode': 'M_FORBIDDEN'});
      await add('one');
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(only().problem?.reason, RefusalReason.notAllowed);
      expect(later.chat, isEmpty);
    });

    test('does not go there again by itself after ten minutes: another device '
        'can have cancelled it', () async {
      await begin();
      device.line.onPoint = (_, {required isAnswered}) async {
        if (isAnswered) device.line.cut();
      };
      await device.scheduled.add(roomId, at(hour), 'one');
      await device.account.scheduled.settled();
      expect(later.waiting, hasLength(1));
      await restart(
        () => later
          ..waiting.clear()
          ..restart()
          ..goOn(minute * 11),
      );
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(only().problem?.failure, AccountFailure.unreachable);
      expect(later.waiting, isEmpty);
    });

    test('is looked for once more before it is sent by hand', () async {
      await begin();
      final id = await add('one');
      final event = later.waiting['syd_0']!;
      later.drops = true;
      await device.goOn(hour + minute * 3);
      expect(shown(), [('one', ScheduleState.notSent)]);
      // The server was only very slow, and the news of it has not come yet.
      later.deliver(event, isTold: false);
      await expectLater(
        device.scheduled.sendNow(id),
        failsWith(AccountFailure.wrongState),
      );
      expect(device.scheduled.all, isEmpty);
      expect(later.texts, ['one']);
    });

    test('is told if the server has lost it before', () async {
      await begin();
      await add('one');
      later.waiting.clear();
      await device.scheduled.refresh();
      expect(shown(), [('one', ScheduleState.notSent)]);
    });

    test('is told if nobody is in the chat any more', () async {
      await begin();
      await add('one');
      server.pushLeave();
      await device.settle();
      expect(shown(), [('one', ScheduleState.scheduled)]);
      later.drops = true;
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/messages'] = (
        _,
      ) => (403, {'errcode': 'M_FORBIDDEN'});
      await device.goOn(hour + minute * 3);
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(only().problem?.reason, RefusalReason.notFound);
      // The words are still there.
      expect(textOf(await device.scheduled.cancel(only().id)), 'one');
      expect(device.scheduled.all, isEmpty);
    });
  });

  group('a server', () {
    test('that cannot do it offers nothing, and keeps nothing back', () async {
      later.offer(isOffered: false);
      await begin();
      expect(device.scheduled.limits, isNull);
      await expectLater(
        device.scheduled.add(roomId, at(hour), 'x'),
        failsBecause(RefusalReason.notSupported),
      );
    });

    test('that stops to do it is found out at the time', () async {
      await begin();
      await add('one');
      await restart(() {
        later
          ..offer(isOffered: false)
          ..waiting.clear();
        for (final path in ['rooms/', 'delayed_events']) {
          server.overrides['/_matrix/client/unstable/org.matrix.msc4140/$path'] =
              (_) => (404, {'errcode': 'M_UNRECOGNIZED'});
        }
      });
      expect(device.scheduled.limits, isNull);
      expect(shown(), [('one', ScheduleState.scheduled)]);
      await device.goOn(hour + minute * 3);
      expect(shown(), [('one', ScheduleState.notSent)]);
    });

    test('that sends at once is found out, and it is told', () async {
      await begin();
      server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] = (
        _,
      ) => (200, {'event_id': r'$atOnce'});
      await add('one');
      expect(shown(), [('one', ScheduleState.sentEarly)]);
      expect(only().state.needsUser, isTrue);
    });

    test('that sends too early is found out, and it is told', () async {
      await begin();
      await add('one');
      later.deliver(later.waiting.remove('syd_0')!);
      await device.settle();
      expect(shown(), [('one', ScheduleState.sentEarly)]);
      await device.goOn(hour * 2);
      expect(shown(), [('one', ScheduleState.sentEarly)]);
      expect(later.chat, hasLength(1));
    });

    test('that sends one twice shows it once', () async {
      await begin(isEncrypted: true);
      await add('one');
      final event = later.waiting['syd_0']!;
      await device.goOn(hour);
      later.deliver(event);
      await device.settle();
      final timeline = await device.account.openTimeline(roomId);
      await timeline.message('one', Delivery.sent);
      expect(
        timeline.state.messages.where((m) => m.content is! TextContent),
        isEmpty,
      );
      expect(timeline.state.messages, hasLength(2));
      expect(device.scheduled.all, isEmpty);
    });

    test('that took one request for two is relieved of the second', () async {
      await begin(isEncrypted: true);
      device.line.isSlow = true;
      await add('one');
      // The first one gets there after the server was started anew.
      final request = [...device.line.late];
      await device.goOn(minute);
      expect(shown(), [('one', ScheduleState.scheduled)]);
      later.restart();
      device.line.late.addAll(request);
      await device.line.arrive();
      expect(later.waiting, hasLength(2));
      await device.scheduled.refresh();
      expect(later.waiting, hasLength(1));
      expect(shown(), [('one', ScheduleState.scheduled)]);
      await device.goOn(hour);
      expect(later.chat, hasLength(1));
      expect(device.scheduled.all, isEmpty);
    });

    test('that asks to wait, while the first request is still on its way, gets '
        'no other message', () async {
      await begin(isEncrypted: true);
      device.line.isSlow = true;
      await add('one');
      const path = '/_matrix/client/unstable/org.matrix.msc4140/rooms/';
      final works = server.overrides[path]!;
      server.overrides[path] = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 86400000});
      await device.goOn(second * 10);
      expect(shown(), [('one', ScheduleState.waitingForServer)]);
      server.overrides[path] = works;
      await device.line.arrive();
      for (var i = 0; i < 4; i++) {
        await device.goOn(minute);
      }
      expect(later.waiting, hasLength(1));
      expect(shown(), [('one', ScheduleState.scheduled)]);
      await device.goOn(hour);
      expect(later.chat, hasLength(1));
      expect(device.scheduled.all, isEmpty);
    });

    test('that names no list is asked for each message', () async {
      later.offer(isListed: false);
      await begin();
      expect(device.scheduled.limits!.isListed, isFalse);
      await add('one');
      expect(shown(), [('one', ScheduleState.scheduled)]);
      await restart();
      expect(shown(), [('one', ScheduleState.scheduled)]);
      await device.goOn(hour);
      expect(device.scheduled.all, isEmpty);
    });

    test('that names no list leaves open what it has not answered', () async {
      later.offer(isListed: false);
      await begin();
      device.line.isSlow = true;
      final id = await add('one');
      final request = [...device.line.late];
      await restart();
      device.line.late.addAll(request);
      expect(shown(), [('one', ScheduleState.unclear)]);
      for (final act in [
        () => device.scheduled.change(id, text: 'x'),
        () => device.scheduled.sendNow(id),
        () => device.scheduled.cancel(id),
      ]) {
        await expectLater(act(), failsWith(AccountFailure.wrongState));
      }
      expect(later.changes, isEmpty, reason: 'it is not asked again');
      await device.line.arrive();
      await device.goOn(hour);
      expect(device.scheduled.all, isEmpty);
      expect(later.texts, ['one']);
    });

    test('that says why it has refused is quoted', () async {
      later.offer(isListed: false);
      await begin();
      await add('one');
      later.drops = true;
      final manage = server.overrides['/delayed_events/']!;
      server.overrides['/delayed_events/'] = (call) => later.now == at(hour * 2)
          ? (
              200,
              {
                'delay_id': 'syd_0',
                'room_id': roomId,
                'type': 'm.room.message',
                'delay_ms': hour.inMilliseconds,
                'delayed_since_ts': LaterServer.start.millisecondsSinceEpoch,
                'finalised': {
                  'error': {'errcode': 'M_FORBIDDEN'},
                },
              },
            )
          : manage(call);
      await device.goOn(hour * 2);
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(only().problem?.reason, RefusalReason.notAllowed);
    });

    test('that gives the same name twice is not believed', () async {
      await begin();
      await add('one');
      final works = server
          .overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/']!;
      server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] = (
        _,
      ) => (200, {'delay_id': 'syd_0'});
      await add('two', after: hour * 2);
      expect(shown().last, ('two', ScheduleState.waitingForServer));
      server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] =
          works;
      await device.goOn(minute);
      expect(shown().last, ('two', ScheduleState.scheduled));
      await device.goOn(hour * 3);
      expect(later.texts, ['one', 'two']);
      expect(device.scheduled.all, isEmpty);
    });
  });

  group('a wrong clock', () {
    for (final minutes in [-12, 12, 300, -300]) {
      test('by $minutes minutes changes nothing', () async {
        device.clockError = minute * minutes;
        await begin();
        expect(device.scheduled.clockError, minute * -minutes);
        await add('one');
        expect(later.waiting.values.single.due, at(hour));
        await device.goOn(minute * 58);
        expect(shown(), [('one', ScheduleState.scheduled)]);
        await device.goOn(minute * 2);
        expect(device.scheduled.all, isEmpty);
        later.drops = true;
        await add('two', after: hour * 2);
        await device.goOn(hour + minute * 3);
        expect(shown(), [('two', ScheduleState.notSent)]);
      });
    }

    test('that is set while one is handed over is made good', () async {
      await begin();
      final works = server
          .overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/']!;
      server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] =
          (call) {
            // The clock of the server jumps ahead in this moment.
            if (later.changes.isEmpty) later.setClock(minute * 10);
            return works(call);
          };
      await add('one');
      expect(later.changes, ['schedule', 'cancel', 'schedule']);
      expect(later.waiting.values.single.due, at(hour));
      expect(shown(), [('one', ScheduleState.scheduled)]);
    });
  });

  group('both changes of the clock in 2027 are right in', () {
    LocalZone changing(String spring, String autumn, int winter) {
      final begins = DateTime.parse(spring), ends = DateTime.parse(autumn);
      return LocalZone(
        (time) =>
            hour *
            (winter + (!time.isBefore(begins) && time.isBefore(ends) ? 1 : 0)),
      );
    }

    // What the systems have, see wall_time_test.dart of app_core.
    for (final (name, zone, cases) in [
      (
        'Berlin',
        changing('2027-03-28T01:00Z', '2027-10-31T01:00Z', 1),
        [
          ((3, 27), (9, 0), '2027-03-27T08:00Z', 1),
          ((3, 28), (2, 30), '2027-03-28T01:30Z', 2), // skipped: 3:30
          ((3, 28), (9, 0), '2027-03-28T07:00Z', 2),
          ((10, 30), (9, 0), '2027-10-30T07:00Z', 2),
          ((10, 31), (2, 30), '2027-10-31T00:30Z', 2), // the first of two
          ((10, 31), (9, 0), '2027-10-31T08:00Z', 1),
        ],
      ),
      (
        'New York',
        changing('2027-03-14T07:00Z', '2027-11-07T06:00Z', -5),
        [
          ((3, 13), (9, 0), '2027-03-13T14:00Z', -5),
          ((3, 14), (2, 30), '2027-03-14T07:30Z', -4),
          ((3, 14), (9, 0), '2027-03-14T13:00Z', -4),
          ((11, 6), (9, 0), '2027-11-06T13:00Z', -4),
          ((11, 7), (1, 30), '2027-11-07T05:30Z', -4),
          ((11, 7), (9, 0), '2027-11-07T14:00Z', -5),
        ],
      ),
    ]) {
      test(name, () async {
        device.zone = zone;
        later.offer(longest: const Duration(days: 365));
        await begin();
        for (final ((month, day), (hours, minutes), instant, offset) in cases) {
          final wish = zone.find(CalendarDay(2027, month, day), (
            hour: hours,
            minute: minutes,
          ));
          final due = DateTime.parse(instant);
          expect(wish.time.toUtc(), due);
          // All of them months before the clock changes.
          await device.scheduled.add(roomId, wish.time, instant);
          await device.account.scheduled.settled();
          final message = device.scheduled.all.last;
          expect(message.time, due);
          expect(message.chosenOffset, hour * offset);
          expect(later.waiting.values.last.due, due);
        }
        for (final (index, (_, _, instant, _)) in cases.indexed) {
          final due = DateTime.parse(instant);
          await device.goOn(due.difference(later.now) - second);
          expect(later.texts, hasLength(index));
          await device.goOn(second);
          expect(later.texts.last, instant);
        }
        expect(shown(), isEmpty);
      });
    }
  });

  group('in a thread', () {
    late ChatTimeline timeline;
    late String root, answer;

    Future<void> open() async {
      await begin();
      timeline = await device.account.openTimeline(roomId);
      final first = text('who drives?', sender: bob);
      root = first['event_id']! as String;
      final second = event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'not me',
        'm.relates_to': {
          'rel_type': 'm.thread',
          'event_id': root,
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': root},
        },
      }, sender: bob);
      answer = second['event_id']! as String;
      server.pushRoom(state: [member(bob)], timeline: [first, second]);
      await timeline.message('not me');
    }

    test('it names what was the last message when it was encrypted', () async {
      await open();
      final id = await add('I do', target: SendTarget(threadId: root));
      expect(only().target, SendTarget(threadId: root));
      expect(waiting()['m.relates_to'], {
        'rel_type': 'm.thread',
        'event_id': root,
        'is_falling_back': true,
        'm.in_reply_to': {'event_id': answer},
      });
      final next = event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'perhaps',
        'm.relates_to': {
          'rel_type': 'm.thread',
          'event_id': root,
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': answer},
        },
      }, sender: bob);
      server.pushRoom(timeline: [next]);
      await timeline.message('perhaps');
      // Encrypted anew it names the one that is last now.
      await device.scheduled.change(id, text: 'I will');
      await device.account.scheduled.settled();
      expect((waiting()['m.relates_to']! as Map)['m.in_reply_to'], {
        'event_id': next['event_id'],
      });
      expect(only().target, SendTarget(threadId: root));
    });

    test('it answers one message there, and says so', () async {
      await open();
      final target = SendTarget(threadId: root, replyTo: answer);
      await timeline.close();
      await add('I do', target: target);
      expect(only().target, target);
      expect(waiting()['m.relates_to'], {
        'rel_type': 'm.thread',
        'event_id': root,
        'is_falling_back': false,
        'm.in_reply_to': {'event_id': answer},
      });
      expect(waiting()['m.mentions'], {
        'user_ids': [bob],
      });
    });

    test('it is a usual one there if what it answers was taken back', () async {
      await open();
      final sends = '/rooms/${Uri.encodeComponent(roomId)}/send/';
      final works = server.overrides[sends]!;
      server.overrides[sends] = (_) => (502, 'no');
      await timeline.send('mine', target: SendTarget(threadId: root));
      final mine = await timeline.message('mine', Delivery.sending);
      await add(
        'I do',
        target: SendTarget(threadId: root, replyTo: mine.id),
      );
      // It cannot name a message that the server does not have.
      expect(shown(), [('I do', ScheduleState.waitingForServer)]);
      await timeline.cancel(mine.id);
      server.overrides[sends] = works;
      await device.settle();
      expect(shown(), [('I do', ScheduleState.scheduled)]);
      expect(waiting()['m.relates_to'], {
        'rel_type': 'm.thread',
        'event_id': root,
        'is_falling_back': true,
        'm.in_reply_to': {'event_id': answer},
      });
    });

    test('it is refused where the two do not belong together', () async {
      await open();
      final other = text('elsewhere', sender: bob);
      server.pushRoom(timeline: [other]);
      await timeline.message('elsewhere');
      await expectLater(
        device.scheduled.add(
          roomId,
          at(hour),
          'x',
          target: SendTarget(
            threadId: root,
            replyTo: other['event_id']! as String,
          ),
        ),
        failsWith(AccountFailure.refused),
      );
      expect(later.changes, isEmpty);
    });
  });

  group('of who can read it', () {
    late PkSigning master, selfSigning;
    late FakeDevice phone;
    late Map<String, Object?> listed;

    setUp(() {
      master = PkSigning();
      selfSigning = PkSigning();
      phone = FakeDevice(bob, 'PHONE');
      listed = {
        'device_keys': {
          bob: {'PHONE': phone.keys(signedBy: selfSigning)},
        },
        'master_keys': {
          bob: crossSigningKey(bob, master, ['master']),
        },
        'self_signing_keys': {
          bob: crossSigningKey(bob, selfSigning, [
            'self_signing',
          ], signedBy: master),
        },
      };
      server.overrides['/keys/query'] = (_) => (200, listed);
      server.overrides['/keys/claim'] = (_) => (200, phone.claim());
    });

    Map<String, Object?> gone(String id) =>
        event('m.room.member', {'membership': 'leave'}, stateKey: id);

    Future<List<(String, StaleReason)>> stale(
      bool Function(List<StaleRecipient> all) matches,
    ) async {
      final all = await until(
        device.scheduled.updates,
        () => device.scheduled.all,
        (all) => matches(all.single.staleRecipients),
        timeout: const Duration(seconds: 10),
        describe: (all) => [
          for (final one in all.single.staleRecipients)
            '${one.person.id} ${one.reason.name}',
        ].join(', '),
      );
      return [
        for (final one in all.single.staleRecipients)
          (one.person.id, one.reason),
      ];
    }

    test('changes are named, and nothing is changed by itself', () async {
      const carol = '@carol:example.test';
      await begin(isEncrypted: true, state: [member(bob, name: 'Bob')]);
      final id = await add('one');
      expect(await stale((all) => all.isEmpty), isEmpty);

      server.pushRoom(
        state: [member(carol, name: 'Carol')],
        timeline: [text('hello', sender: carol)],
      );
      expect(await stale((all) => all.isNotEmpty), [
        (carol, StaleReason.joined),
      ]);
      expect(only().staleRecipients.single.person.name, 'Carol');

      final tablet = FakeDevice(bob, 'TABLET');
      (listed['device_keys']! as Map<String, Object?>)[bob] = {
        'PHONE': phone.keys(signedBy: selfSigning),
        'TABLET': tablet.keys(signedBy: selfSigning),
      };
      server.pushDevicesChanged(bob);
      expect(await stale((all) => all.length == 2), [
        (bob, StaleReason.newDevice),
        (carol, StaleReason.joined),
      ]);

      server.pushRoom(state: [gone(bob), gone(carol)]);
      expect(await stale((all) => all.length == 1), [(bob, StaleReason.left)]);
      expect(later.changes, ['schedule'], reason: 'nothing by itself');
      await restart();
      expect(await stale((all) => all.length == 1), [(bob, StaleReason.left)]);
      expect(later.changes, ['schedule']);

      // Only the user has it encrypted again.
      await device.scheduled.change(id);
      await device.account.scheduled.settled();
      expect(await stale((all) => all.isEmpty), isEmpty);
      expect(later.changes, ['schedule', 'cancel', 'schedule']);
    });

    test('a new identity is named, and stops what is not there yet', () async {
      await begin(isEncrypted: true, state: [member(bob, name: 'Bob')]);
      while (device.client.trust.identityOf(bob) == null) {
        await device.settle();
      }
      final id = await add('one');
      await goOffline();
      await device.scheduled.add(roomId, at(hour * 2), 'two');
      await goOnlineWith(server, () {
        final other = PkSigning();
        listed['master_keys'] = {
          bob: crossSigningKey(bob, other, ['master']),
        };
        server.pushDevicesChanged(bob);
      }, device);
      expect(await stale2(device, id), [(bob, StaleReason.identityChanged)]);
      final second = device.scheduled.all.last;
      expect(second.state, ScheduleState.waitingForServer);
      expect(second.problem?.failure, AccountFailure.identityChanged);
      expect(later.waiting, hasLength(1));
      await expectLater(
        device.scheduled.change(id, text: 'x'),
        failsWith(AccountFailure.identityChanged),
      );
      expect(later.changes, ['schedule']);
      final identity = device.client.changedIdentityOf(bob)!;
      await device.account.confirmIdentity(bob, identity);
      await device.goOn(minute);
      expect(device.scheduled.all.last.state, ScheduleState.scheduled);
      expect(device.scheduled.all.last.problem, isNull);
      expect(later.waiting, hasLength(2));
    });
  });

  test('a chat that is encrypted later is only named', () async {
    await begin();
    final id = await add('one');
    expect(only().isStillPlain, isFalse);
    server.pushRoom(timeline: [encryption()]);
    await until(
      device.scheduled.updates,
      () => device.scheduled.all,
      (all) => all.single.isStillPlain,
    );
    await device.goOn(minute);
    expect(later.changes, ['schedule']);
    await device.scheduled.change(id);
    await device.account.scheduled.settled();
    expect(only().isStillPlain, isFalse);
    expect(waiting()['ciphertext'], isA<String>());
  });

  group('what another device has scheduled', () {
    Future<void> scheduleElsewhere({String type = 'm.room.message'}) async {
      later.waiting['theirs'] = Waiting(
        'theirs',
        type,
        {
          'msgtype': 'm.text',
          'body': 'from the phone',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': r'$answered'},
          },
        },
        later.now,
        at(hour),
      );
      await device.scheduled.refresh();
    }

    test('is listed, and gone when it is sent or cancelled', () async {
      await begin();
      await scheduleElsewhere();
      expect(shown(), [('from the phone', ScheduleState.scheduled)]);
      expect(only().isFromHere, isFalse);
      expect(only().canChange, isTrue);
      expect(only().id, isNot('theirs'));
      expect(only().target, const SendTarget(replyTo: r'$answered'));
      final id = only().id;
      await device.scheduled.refresh();
      expect(only().id, id);
      await device.goOn(hour);
      expect(device.scheduled.all, isEmpty);
      expect(device.scheduled.all.where((m) => m.state.needsUser), isEmpty);
    });

    test('is never stored', () async {
      await begin();
      await scheduleElsewhere();
      await device.account.close();
      expect(await device.storage.dump(), isNot(contains('from the phone')));
      await device.open();
    });

    test('can be cancelled', () async {
      await begin();
      await scheduleElsewhere();
      expect(
        textOf(await device.scheduled.cancel(only().id)),
        'from the phone',
      );
      expect(later.waiting, isEmpty);
      expect(device.scheduled.all, isEmpty);
    });

    test('becomes one from here when it is changed', () async {
      await begin();
      await scheduleElsewhere();
      await device.scheduled.change(only().id, text: 'from the laptop');
      await device.account.scheduled.settled();
      expect(shown(), [('from the laptop', ScheduleState.scheduled)]);
      expect(only().isFromHere, isTrue);
      expect(waiting()['m.relates_to'], {
        'm.in_reply_to': {'event_id': r'$answered'},
      });
      await restart();
      expect(only().isFromHere, isTrue);
    });

    test('stays theirs if it could not be changed', () async {
      await begin();
      await scheduleElsewhere();
      later.goOn(minute * 59);
      await expectLater(
        device.scheduled.change(only().id, text: 'x'),
        failsWith(AccountFailure.wrongState),
      );
      expect(only().isFromHere, isFalse);
      expect(later.waiting, hasLength(1));
    });

    test('is only cancelled where nobody can tell that it is true', () async {
      await begin(isEncrypted: true);
      await scheduleElsewhere();
      expect(only().canChange, isFalse);
      await expectLater(
        device.scheduled.sendNow(only().id),
        failsBecause(RefusalReason.notAllowed),
      );
      expect(later.waiting, hasLength(1));
      await device.scheduled.cancel(only().id);
      expect(later.waiting, isEmpty);
    });
  });

  group('after', () {
    test('signing out nothing of it is left here, and it goes out', () async {
      await begin();
      await add('zebrafinch');
      await device.account.signOut(loseKeys: true);
      expect(device.scheduled.all, isEmpty);
      expect(device.scheduled.limits, isNull);
      await expectLater(
        device.scheduled.add(roomId, at(hour), 'x'),
        failsWith(AccountFailure.wrongState),
      );
      expect(later.waiting, hasLength(1));
      await device.account.close();
      expect(await device.storage.dump(), isNot(contains('zebrafinch')));
      await device.open();
    });

    test(
      'the lock the words are still there, and nothing more goes out',
      () async {
        await begin();
        final slow = Completer<void>();
        device.line.onPoint = (_, {required isAnswered}) => slow.future;
        final id = await device.scheduled.add(roomId, at(hour), 'one');
        await device.account.close();
        slow.complete();
        await staysSo(
          () => later.changes,
          isEmpty,
          time: const Duration(milliseconds: 50),
        );
        await device.open();
        await device.account.reaches(AccountState.online);
        await device.settle();
        expect(only().id, id);
        expect(shown(), [('one', ScheduleState.scheduled)]);
      },
    );

    test(
      'the end of the session elsewhere the words are still there',
      () async {
        await begin();
        await add('one');
        server.endSession(soft: false);
        await device.account.reaches(AccountState.ended);
        expect(textOf(only().content), 'one');
        await expectLater(
          device.scheduled.cancel(only().id),
          failsWith(AccountFailure.wrongState),
        );
      },
    );

    test('leaving the chat it is cancelled', () async {
      await begin();
      await add('one');
      later.waiting['theirs'] = Waiting(
        'theirs',
        'm.room.message',
        {'msgtype': 'm.text', 'body': 'from the phone'},
        later.now,
        at(hour),
      );
      await device.scheduled.refresh();
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/leave'] = (_) {
        server.pushLeave();
        return (200, <String, Object?>{});
      };
      await device.account.leave(roomId);
      await device.account.scheduled.settled();
      await device.settle();
      expect(later.waiting, isEmpty);
      expect(device.scheduled.all, isEmpty);
    });
  });
}

Future<void> goOnlineWith(
  FakeServer server,
  void Function() news,
  LaterDevice device,
) async {
  news();
  server.isOnline = true;
  await device.account.reaches(AccountState.online);
  await device.settle();
}

Future<List<(String, StaleReason)>> stale2(
  LaterDevice device,
  String id,
) async {
  final all = await until(
    device.scheduled.updates,
    () => device.scheduled.all,
    (all) => all.firstWhere((m) => m.id == id).staleRecipients.isNotEmpty,
  );
  return [
    for (final one in all.firstWhere((m) => m.id == id).staleRecipients)
      (one.person.id, one.reason),
  ];
}
