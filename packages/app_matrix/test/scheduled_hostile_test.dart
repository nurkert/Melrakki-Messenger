// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Messages that go out later, with a server that lies, loses things or answers
// with nonsense, and with another device of the user that is faster.
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const hour = Duration(hours: 1), minute = Duration(minutes: 1);

void main() {
  late FakeServer server;
  late LaterServer later;
  late LaterDevice device;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    later = LaterServer(server);
    device = LaterDevice(later, await Storage.temporary());
  });
  tearDown(() async {
    await device.account.close();
    device.storage.delete();
  });

  Future<void> begin() async {
    await device.open();
    await device.account.signInTo(server);
    await device.account.receiveChat(server, [text('first')]);
    await device.settle();
  }

  Future<String> add(String text) async {
    final id = await device.scheduled.add(
      roomId,
      LaterServer.start.add(hour),
      text,
    );
    await device.account.scheduled.settled();
    return id;
  }

  List<(String?, ScheduleState)> shown() => [
    for (final message in device.scheduled.all)
      (
        switch (message.content) {
          TextContent(:final text) => text,
          _ => null,
        },
        message.state,
      ),
  ];

  group('one that is gone before its time', () {
    test(
      'stays here with its words, also if there is another device',
      () async {
        await begin();
        device.haveSecond();
        final id = await add('one');
        later.waiting.clear();
        await device.scheduled.refresh();
        expect(shown(), [('one', ScheduleState.gone)]);
        // Most often another device has cancelled it, so nothing rings.
        expect(device.scheduled.all.single.isTold, isTrue);
        await device.scheduled.sendNow(id);
        await device.account.scheduled.settled();
        expect(shown(), isEmpty);
      },
    );

    test('goes without a word if another device has changed it', () async {
      await begin();
      device.haveSecond();
      await add('one');
      final Waiting(:type, :due) = later.waiting.remove('syd_0')!;
      later.goOn(minute);
      Waiting theirs(DateTime since) => Waiting(
        'theirs',
        type,
        {'msgtype': 'm.text', 'body': 'better'},
        since,
        due,
      );
      later.waiting['theirs'] = theirs(later.now);
      await device.scheduled.refresh();
      expect(shown(), [('better', ScheduleState.scheduled)]);
    });

    test('is named beside an older one of another device', () async {
      await begin();
      device.haveSecond();
      later.goOn(minute);
      await add('one');
      final Waiting(:type, :due) = later.waiting.remove('syd_0')!;
      later.waiting['theirs'] = Waiting(
        'theirs',
        type,
        {'msgtype': 'm.text', 'body': 'other'},
        LaterServer.start,
        due,
      );
      await device.scheduled.refresh();
      expect(
        shown(),
        unorderedEquals([
          ('one', ScheduleState.gone),
          ('other', ScheduleState.scheduled),
        ]),
      );
    });

    test('is not gone any more once it comes', () async {
      await begin();
      device.haveSecond();
      await add('one');
      final event = later.waiting.remove('syd_0')!;
      await device.scheduled.refresh();
      later.deliver(event);
      await device.settle();
      expect(shown(), isEmpty);
    });

    test('and comes back is named again, and can be cancelled', () async {
      await begin();
      device.haveSecond();
      await add('one');
      final event = later.waiting.remove('syd_0')!;
      await device.scheduled.refresh();
      later.waiting['syd_0'] = event;
      await device.scheduled.refresh();
      expect(
        shown(),
        unorderedEquals([
          ('one', ScheduleState.gone),
          ('one', ScheduleState.scheduled),
        ]),
      );
      final again = device.scheduled.all.firstWhere((m) => !m.isFromHere);
      await device.scheduled.cancel(again.id);
      expect(later.waiting, isEmpty);
    });

    test('keeps the new words of a change', () async {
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
  });

  test('two devices that change at once do not send it twice where cancelling '
      'again succeeds', () async {
    later
      ..keepsEnds = true
      ..offer(isStable: true);
    await begin();
    final id = await add('one');
    later.cancelElsewhere('syd_0');
    await expectLater(
      device.scheduled.change(id, text: 'two'),
      failsWith(AccountFailure.wrongState),
    );
    await device.settle();
    expect(shown(), [('two', ScheduleState.gone)]);
    expect(later.waiting, isEmpty);
  });

  test('what never left here to cancel gives way to another device', () async {
    await begin();
    final id = await add('one');
    device.line.onPoint = (_, {required isAnswered}) async {
      if (!isAnswered) throw const SocketException('no line');
    };
    await expectLater(
      device.scheduled.change(id, text: 'two'),
      failsWith(AccountFailure.unreachable),
    );
    device.line.onPoint = null;
    later.waiting.clear();
    await device.goOn(minute);
    expect(shown(), [('two', ScheduleState.gone)]);
    expect(later.waiting, isEmpty);
  });

  test(
    'a message that comes after it was given up is not named any more',
    () async {
      await begin();
      await add('one');
      final event = later.waiting['syd_0']!;
      later.drops = true;
      await device.goOn(hour + minute * 3);
      expect(shown(), [('one', ScheduleState.notSent)]);
      later.deliver(event);
      await device.settle();
      expect(shown(), isEmpty);
    },
  );

  group('a list', () {
    test('that is nonsense is not asked for with all news', () async {
      later.lies = (_) => 'nothing';
      await begin();
      final before = server.calls.length;
      for (var i = 0; i < 20; i++) {
        await device.settle();
      }
      final asked = server.calls
          .skip(before)
          .where((call) => call.path.endsWith('/capabilities'));
      expect(asked, isEmpty);
    });

    test('that is nonsense keeps nothing open for ever', () async {
      await begin();
      device.line.onPoint = (request, {required isAnswered}) async {
        if (isAnswered && request.method == 'PUT') {
          throw const SocketException('lost');
        }
      };
      later
        ..lies = ((_) => 'nothing')
        ..drops = true;
      await add('one');
      for (var i = 0; i < 12; i++) {
        await device.goOn(minute * 20);
      }
      expect(shown(), [('one', ScheduleState.notSent)]);
      expect(
        device.scheduled.all.single.problem?.failure,
        AccountFailure.unreachable,
      );
    });

    test('with the last moment of all breaks nothing', () async {
      await begin();
      later.lies = (entries) => [
        ...entries,
        for (final (i, delay) in [8640000000000000, 8639999999999999].indexed)
          {
            'delay_id': 'far $i',
            'room_id': roomId,
            'type': 'm.room.message',
            'delay': delay,
            'running_since': 0,
            'content': {'msgtype': 'm.text', 'body': 'far'},
          },
      ];
      await device.scheduled.refresh();
      await add('one');
      expect(shown(), contains(('one', ScheduleState.scheduled)));
      await device.goOn(hour);
      expect(later.texts, ['one']);
      expect(shown().where((m) => m.$1 == 'one'), isEmpty);
    });

    test(
      'that always names others and is never whole does not fill the memory',
      () async {
        var count = 0;
        later.lies = (_) => [
          'nonsense',
          for (var i = 0; i < 150; i++)
            {
              'delay_id': 'x${count++}',
              'room_id': '!unknown:example.test',
              'type': 'm.room.message',
              'delay': 3600000,
              'running_since': later.now.millisecondsSinceEpoch,
              'content': {'msgtype': 'm.text', 'body': 'x'},
            },
        ];
        await begin();
        for (var i = 0; i < 5; i++) {
          await device.scheduled.refresh();
        }
        expect(device.scheduled.all.length, lessThanOrEqualTo(200));
      },
    );
  });

  test('a server that says for ever that it still has it is told of', () async {
    await begin();
    await add('one');
    final Waiting(:id, :type, :content, :since) = later.waiting['syd_0']!;
    later.waiting['syd_0'] = Waiting(
      id,
      type,
      content,
      since,
      since.add(hour * 1000),
    );
    for (var i = 0; i < 12; i++) {
      await device.goOn(minute * 20);
    }
    expect(shown(), [('one', ScheduleState.notSent)]);
    // It is taken from there first.
    await device.scheduled.sendNow(device.scheduled.all.single.id);
    expect(later.waiting, isEmpty);
  });

  test('an end with an error in a form of its own is told', () async {
    await begin();
    await add('one');
    later.end = {'error': 'no'};
    later.drops = true;
    await device.goOn(hour + minute * 3);
    expect(shown(), [('one', ScheduleState.notSent)]);
  });

  test(
    'a clock that was ahead without a connection makes nobody miss it',
    () async {
      await begin();
      while (device.account.state != AccountState.offline) {
        server.goOffline();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await add('one');
      await device.account.close();
      device.clockError = hour * 5;
      await device.open();
      await until(
        device.scheduled.updates,
        () => device.scheduled.all,
        (all) => all.single.state == ScheduleState.missed,
      );
      server.isOnline = true;
      await device.account.reaches(AccountState.online);
      await device.settle();
      expect(shown(), [('one', ScheduleState.scheduled)]);
      await device.goOn(hour);
      expect(later.texts, ['one']);
    },
  );

  test(
    'cancelling again what is being cancelled does not say it was sent',
    () async {
      await begin();
      device.line.onPoint = (request, {required isAnswered}) async {
        if (!isAnswered && request.method == 'PUT') device.line.isSlow = true;
      };
      final id = await add('one');
      device.line.onPoint = null;
      for (var i = 0; i < 2; i++) {
        await expectLater(
          device.scheduled.cancel(id),
          failsWith(AccountFailure.unreachable),
        );
      }
    },
  );

  test('one put away does not go out if its request gets there late', () async {
    await begin();
    device.line.isSlow = true;
    final schedule =
        server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/']!;
    server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] = (
      _,
    ) => (403, {'errcode': 'M_FORBIDDEN'});
    final id = await add('one');
    await device.goOn(minute);
    expect(shown(), [('one', ScheduleState.notSent)]);
    await device.scheduled.cancel(id);
    server.overrides['/_matrix/client/unstable/org.matrix.msc4140/rooms/'] =
        schedule;
    await device.line.arrive();
    expect(later.waiting, hasLength(1));
    await device.goOn(minute * 5);
    expect(later.waiting, isEmpty);
    await device.goOn(minute * 10);
    expect(shown(), isEmpty);
  });

  test('a state of a newer version keeps nothing closed', () async {
    await begin();
    await add('one');
    await device.account.close();
    final db = await device.storage.open('matrix_work');
    await db.rawUpdate("UPDATE scheduled SET state = 'of later'");
    await db.close();
    await device.open();
    await device.account.reaches(AccountState.online);
    await device.settle();
    // What the server has is named, so nobody believes that it is gone.
    expect(
      shown(),
      unorderedEquals([
        ('one', ScheduleState.notSent),
        ('one', ScheduleState.scheduled),
      ]),
    );
    await device.goOn(hour);
    expect(shown(), isEmpty);
  });

  test('a wrong time is set right again after a change', () async {
    await begin();
    const path = '/_matrix/client/unstable/org.matrix.msc4140/rooms/';
    final works = server.overrides[path]!;
    var jumps = false;
    server.overrides[path] = (call) {
      if (jumps) later.setClock(minute * 5);
      jumps = false;
      return works(call);
    };
    final due = LaterServer.start.add(hour);
    jumps = true;
    final id = await add('one');
    expect(later.waiting.values.single.due, due);
    jumps = true;
    await device.scheduled.change(id, text: 'two');
    await device.account.scheduled.settled();
    expect(later.waiting.values.single.due, due);
  });
}
