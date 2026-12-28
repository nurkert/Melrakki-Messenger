// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Messages that go out later on a workplace device, which knows only the chosen
// chats and forgets with the days.
import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/delayed_events.dart'
    show DelayedEventsApi, mostInOneMinute;
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/kept_vault.dart';
import 'support/later_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const _hour = Duration(hours: 1), _minute = Duration(minutes: 1);
const _day = Duration(days: 1);
const _other = '!marmot:example.test';
const _workplace = WorkplaceProfile(KeptDays.one);

DateTime _at(Duration after) => LaterServer.start.add(after);

void main() {
  late FakeServer server;
  late LaterServer later;
  late LaterDevice device;

  setUpAll(loadLibrary);
  setUp(() async {
    LaterServer.startNow();
    server = FakeServer();
    later = LaterServer(server);
    device = LaterDevice(later, await Storage.temporary());
    await device.open(profile: _workplace, chosenChats: {roomId});
    await device.account.signInTo(server);
    await device.account.receiveChat(server, const [], state: [encryption()]);
    await device.settle();
  });
  tearDown(() async {
    await device.account.close();
    device.storage.delete();
  });

  Future<void> restart([void Function()? between]) async {
    await device.account.close();
    between?.call();
    await device.open(profile: _workplace);
    await device.account.reaches(AccountState.online);
    await device.settle();
  }

  Future<String> add(String text, Duration after) async {
    final id = await device.scheduled.add(roomId, _at(after), text);
    await device.account.scheduled.settled();
    return id;
  }

  Waiting elsewhere(String id, {String type = 'm.room.message'}) => Waiting(
    id,
    type,
    {'msgtype': 'm.text', 'body': 'marmot'},
    later.now,
    _at(_hour),
    room: _other,
  );

  test('nothing of other chats is known but that a minute is full', () async {
    for (var i = 0; i < mostInOneMinute; i++) {
      later.waiting['marmot $i'] = elsewhere('marmot $i');
    }
    later.waiting['call'] = elsewhere('call', type: 'm.call.member');
    final api = DelayedEventsApi(device.client, gap: Duration.zero);
    addTearDown(api.close);
    final list = await api.list();
    expect(list.events, isEmpty);
    expect(list.otherTimes, hasLength(mostInOneMinute));
    await device.scheduled.refresh();
    expect(device.scheduled.all, isEmpty);
    expect(device.scheduled.freeTimes(_at(_hour)), [_at(_hour + _minute)]);
    await expectLater(
      device.scheduled.add(roomId, _at(_hour), 'x'),
      failsBecause(RefusalReason.timeTaken),
    );
    await add('x', _hour * 2);
    expect(await device.storage.traces('marmot'), isEmpty);
    expect(later.changes, ['schedule']);
  });

  test('a message that waits longer than the days can still be read', () async {
    await add('zebrafinch', _day * 20);
    // With another key than what is written at once.
    final timeline = await device.account.openTimeline(roomId);
    await timeline.send('usual');
    await timeline.message('usual', Delivery.sent);
    String keyOf(Map<String, Object?> content) => '${content['session_id']}';
    final key = keyOf(later.waiting.values.single.content);
    expect(
      keyOf(later.chat.single['content']! as Map<String, Object?>),
      isNot(key),
    );
    for (var i = 0; i < 4; i++) {
      await restart(() => later.goOn(_day * 5 - _minute));
      final keys = await device.storage.rows('box_inbound_group_session');
      // The other one is too old after a week.
      expect(keys.keys, i == 0 ? contains(key) : [key]);
      expect(device.scheduled.all.single.state, ScheduleState.scheduled);
    }
    await device.goOn(_minute * 4);
    expect(device.scheduled.all, isEmpty);
    final open = await device.account.openTimeline(roomId);
    final arrived = await open.message('zebrafinch', Delivery.sent);
    expect(arrived.protection, Protection.confirmed);
    // From then on it is a message like any other.
    await restart(() => later.goOn(_day * 9));
    expect(await device.storage.traces('zebrafinch'), isEmpty);
  });

  test(
    'one that did not go out waits for the user longer than the days',
    () async {
      await add('one', _hour);
      later.drops = true;
      await restart(() => later.goOn(_day * 5));
      expect(device.scheduled.all.single.state, ScheduleState.notSent);
      await restart(() => later.goOn(_day * 5));
      final message = device.scheduled.all.single;
      expect((message.content! as TextContent).text, 'one');
    },
  );

  test('a chat is taken out only after a question', () async {
    await add('one', _hour);
    final kept = device.account.keptChats!;
    expect((await kept.unsentIn(roomId)).scheduled, 1);
    await expectLater(
      kept.remove(roomId),
      failsWith(AccountFailure.unsentMessages),
    );
    expect(device.scheduled.all, hasLength(1));
    await kept.remove(roomId, loseUnsent: true);
    expect(device.scheduled.all, isEmpty);
    await device.scheduled.refresh();
    expect(device.scheduled.all, isEmpty);
    expect(later.changes, ['schedule'], reason: 'the server still sends it');
    await device.account.close();
    final rows = await device.storage.inspect(
      'matrix_work',
      (db) => db.query('scheduled'),
    );
    expect(rows, isEmpty);
    await device.open(profile: _workplace);
  });

  test('one for a chat that others have ended is still told', () async {
    await add('one', _hour);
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
    await until(
      device.account.directory.entryUpdates,
      () => device.account.directory.entries,
      (entries) => entries.endings.isNotEmpty,
    );
    later.drops = true;
    await restart(() => later.goOn(_hour * 2));
    expect(device.scheduled.all.single.state, ScheduleState.notSent);
    expect(device.scheduled.all.single.problem?.reason, RefusalReason.notFound);
  });

  test('a chat is not taken out before what waits there is cancelled, if the '
      'user wants that', () async {
    await add('one', _hour);
    // The question for news may just be on its way and not hear it.
    while (device.account.state != AccountState.offline) {
      server.goOffline();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final kept = device.account.keptChats!;
    Future<void> remove() =>
        kept.remove(roomId, loseUnsent: true, cancelsScheduled: true);
    await expectLater(remove(), failsWith(AccountFailure.unreachable));
    expect(kept.chosen, contains(roomId));
    expect(device.scheduled.all, hasLength(1));
    server.isOnline = true;
    await device.account.reaches(AccountState.online);
    await remove();
    expect(kept.chosen, isEmpty);
    expect(later.waiting, isEmpty);
    expect(later.chat, isEmpty);
  });

  test('leaving a chat cancels what waits there, and forgets it', () async {
    await add('one', _hour);
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/leave'] = (_) {
      server.pushLeave();
      return (200, <String, Object?>{});
    };
    await device.account.leave(roomId, losesScheduled: true);
    expect(later.waiting, isEmpty);
    expect(device.scheduled.all, isEmpty);
    expect(await device.storage.traces('syd_0'), isEmpty);
  });
}
