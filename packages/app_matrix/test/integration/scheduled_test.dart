// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 6))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

const _second = Duration(seconds: 1);

/// Messages that go out later, with a real server.
///
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  MatrixClient clientOf(MatrixAccount account) =>
      account.sdkClient! as MatrixClient;

  DateTime after(int seconds) => DateTime.now().toUtc().add(_second * seconds);

  String? textOf(MessageContent? content) => switch (content) {
    TextContent(:final text) => text,
    _ => null,
  };

  Future<void> offers(MatrixAccount account) => until(
    account.scheduled.updates,
    () => account.scheduled.all,
    (_) => account.scheduled.limits != null,
  );

  Future<List<ScheduledMessage>> shows(
    MatrixAccount account,
    bool Function(List<ScheduledMessage> all) matches, {
    Duration timeout = const Duration(minutes: 1),
  }) => until(
    account.scheduled.updates,
    () => account.scheduled.all,
    matches,
    timeout: timeout,
    describe: (all) =>
        [for (final m in all) '${textOf(m.content)} ${m.state.name}']
            .join(', '),
  );

  Future<void> hands(MatrixAccount account) => shows(
    account,
    (all) => all.every((m) => m.state == ScheduleState.scheduled),
  );

  /// What the server has for later, past our own code.
  Future<List<Map<String, Object?>>> waitingFor(MatrixAccount account) async {
    final response = await RawUser.of(account.sdkClient!).request(
      'GET',
      '/_matrix/client/unstable/org.matrix.msc4140/delayed_events',
    );
    expect(response.statusCode, 200, reason: response.body);
    final body = jsonDecode(response.body) as Map<String, Object?>;
    return (body['delayed_events']! as List).cast<Map<String, Object?>>();
  }

  /// How many encrypted messages of [sender] the server has in [chat].
  Future<int> sentTo(MatrixAccount reader, String chat, String sender) async {
    final page = await RawUser.of(reader.sdkClient!).call(
      'GET',
      '/rooms/${Uri.encodeComponent(chat)}/messages?dir=b&limit=200',
    );
    return [
      for (final event in (page['chunk']! as List).cast<Map<String, Object?>>())
        if (event['type'] == EventTypes.Encrypted && event['sender'] == sender)
          event,
    ].length;
  }

  Future<MatrixAccount> person(String name) async {
    final account = await signedIn(await register(name));
    await account.createIdentity();
    return account;
  }

  Future<void> enters(
    MatrixAccount guest,
    MatrixAccount host,
    String chat,
  ) async {
    await enter(guest.sdkClient!, RoomId(chat));
    await eventually('the guest', () async {
      final room = host.sdkClient!.getRoomById(RoomId(chat))!;
      return room
              .getParticipants([Membership.join])
              .any((user) => user.id == guest.identity!.userId)
          ? true
          : null;
    });
  }

  /// Alice and Bob in an encrypted chat.
  Future<(MatrixAccount, MatrixAccount, String)> pair() async {
    final alice = await person('alice');
    final bob = await person('bob');
    final chat = await alice.createChat([bob.identity!.userId]);
    await enters(bob, alice, chat);
    await offers(alice);
    return (alice, bob, chat);
  }

  /// Another device of the user [name], which has all keys.
  Future<MatrixAccount> another(String name, String key, String chat) async {
    final phone = await signedIn(name);
    await phone.ownIdentity.confirmWithKey(key);
    await phone.ownIdentity.shows((s) => s.isComplete);
    await eventually(
      'the chat there',
      () async => phone.sdkClient!.getRoomById(RoomId(chat)),
    );
    await offers(phone);
    return phone;
  }

  test('a message goes out with its device off, in its thread', () async {
    final (alice, bob, chat) = await pair();
    final atBob = await bob.openTimeline(chat);
    await atBob.send('Who drives?');
    final timeline = await alice.openTimeline(chat);
    final root = (await timeline.message('Who drives?')).id;
    final due = after(12);
    await alice.scheduled.add(
      chat,
      due,
      'I do',
      target: SendTarget(threadId: root, replyTo: root),
    );
    await hands(alice);
    final sender = alice.identity!.userId;
    await alice.close();
    expect(DateTime.now().toUtc().isBefore(due), isTrue);
    final arrived = await atBob.message('I do');
    expect(arrived.protection, Protection.confirmed);
    expect(arrived.threadId, root);
    expect(arrived.time.isBefore(due), isFalse);
    expect(await sentTo(bob, chat, sender), 1);
  });

  test('two devices see, change and cancel the same', () async {
    final name = await register('alice');
    final laptop = await signedIn(name);
    final key = await laptop.createIdentity();
    final chat = await laptop.createChat([]);
    await offers(laptop);
    final phone = await another(name, key, chat);
    await eventually('the phone as a confirmed device', () async {
      final own = laptop.sdkClient!.userDeviceKeys[laptop.identity!.userId];
      final device = own?.deviceKeys[phone.sdkClient!.deviceID];
      return device != null && clientOf(laptop).isConfirmed(device)
          ? true
          : null;
    });
    final ids = [
      for (var i = 0; i < 3; i++)
        await laptop.scheduled.add(chat, after(600 + i), 'later $i'),
    ];
    await hands(laptop);
    await phone.scheduled.refresh();
    final there = await shows(
      phone,
      (all) => all.length == 3 && all.every((m) => m.content != null),
    );
    expect(there.map((m) => textOf(m.content)), [
      'later 0',
      'later 1',
      'later 2',
    ]);
    expect(there.every((m) => !m.isFromHere && m.canChange), isTrue);

    // Both at once. The one that is second learns that it is gone.
    final both = await Future.wait([
      for (final cancel in [
        () => laptop.scheduled.cancel(ids.first),
        () => phone.scheduled.cancel(there.first.id),
      ])
        cancel(),
    ]);
    expect(both.map(textOf), ['later 0', 'later 0']);
    expect(await waitingFor(laptop), hasLength(2));

    await phone.scheduled.change(there[1].id, text: 'better');
    await hands(phone);
    for (final account in [laptop, phone]) {
      await account.scheduled.refresh();
      final all = await shows(
        account,
        (all) => all.length == 2 && all.every((m) => m.content != null),
      );
      expect(
        {for (final m in all) (textOf(m.content), m.state)},
        {
          ('better', ScheduleState.scheduled),
          ('later 2', ScheduleState.scheduled),
        },
      );
    }
    // Nobody is told of a failure.
    expect(
      [
        ...laptop.scheduled.all,
        ...phone.scheduled.all,
      ].where((m) => m.state.needsUser),
      isEmpty,
    );
    expect(await waitingFor(laptop), hasLength(2));
  });

  test('joins, leaves and new devices change nothing at the server', () async {
    final alice = await person('alice');
    final bobsName = await register('bob');
    final bob = await signedIn(bobsName);
    final bobsKey = await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await enters(bob, alice, chat);
    await offers(alice);
    final id = await alice.scheduled.add(chat, after(3600), 'later');
    await hands(alice);
    final before = await waitingFor(alice);
    expect(before, hasLength(1));

    Future<Set<(String, StaleReason)>> stale(int count) async {
      final all = await shows(
        alice,
        (all) => all.single.staleRecipients.length == count,
      );
      return {
        for (final one in all.single.staleRecipients)
          (one.person.id, one.reason),
      };
    }

    expect(await stale(0), isEmpty);
    final carol = await person('carol');
    final settings = await alice.openSettings(chat);
    await settings.invite(carol.identity!.userId);
    await enters(carol, alice, chat);
    expect(await stale(1), {(carol.identity!.userId, StaleReason.joined)});

    await another(bobsName, bobsKey, chat);
    expect(await stale(2), {
      (carol.identity!.userId, StaleReason.joined),
      (bob.identity!.userId, StaleReason.newDevice),
    });

    await bob.leave(chat);
    await shows(
      alice,
      (all) => all.single.staleRecipients.any(
        (one) => one.reason == StaleReason.left,
      ),
    );
    expect(await stale(2), {
      (carol.identity!.userId, StaleReason.joined),
      (bob.identity!.userId, StaleReason.left),
    });
    await alice.scheduled.refresh();
    expect(await waitingFor(alice), before, reason: 'the same as before');

    // Only the user changes it, and then it is for who is there now.
    await alice.scheduled.change(id, time: after(130));
    await hands(alice);
    expect(await stale(0), isEmpty);
    await alice.close();
    final atCarol = await carol.openTimeline(chat);
    final state = await until(
      atCarol.states,
      () => atCarol.state,
      (state) => state.messages.any((m) => textOf(m.content) == 'later'),
      timeout: const Duration(minutes: 4),
    );
    expect(
      state.messages.firstWhere((m) => textOf(m.content) == 'later').protection,
      Protection.confirmed,
    );
  });

  test('what the server drops is told, and what was deleted is not', () async {
    // An own timing would skip the two minutes that a server may take.
    final (alice, bob, chat) = await pair();
    final group = await bob.createChat([alice.identity!.userId], name: 'Group');
    await enters(alice, bob, group);
    await eventually(
      'the group',
      () async => alice.chats.any((c) => c.id == group) ? true : null,
    );
    await alice.scheduled.add(chat, after(8), 'deleted');
    await alice.scheduled.add(group, after(12), 'refused');
    await hands(alice);
    final owner = RawUser.of(alice.sdkClient!);
    // From now on only moderators write there.
    final room = Uri.encodeComponent(group);
    final admin = RawUser.of(bob.sdkClient!);
    final levels = await admin.call(
      'GET',
      '/rooms/$room/state/m.room.power_levels/',
    );
    await admin.call('PUT', '/rooms/$room/state/m.room.power_levels/', {
      ...levels,
      'events_default': 50,
    });
    final atBob = await bob.openTimeline(chat);
    final sent = await atBob.message('deleted');
    // On another way than through this device.
    await owner.redact(chat, sent.id);

    final all = await shows(
      alice,
      (all) => all.length == 1 && all.single.state == ScheduleState.notSent,
      timeout: const Duration(minutes: 4),
    );
    expect(textOf(all.single.content), 'refused');
    expect(await sentTo(bob, group, alice.identity!.userId), 0);
    expect(await waitingFor(alice), isEmpty);
    await expectLater(
      alice.scheduled.sendNow(all.single.id),
      throwsA(isA<AccountException>()),
    );
    // The words are not lost.
    expect(textOf(await alice.scheduled.cancel(all.single.id)), 'refused');
  });

  test('a message goes out after its device has signed out', () async {
    final (alice, bob, chat) = await pair();
    await alice.scheduled.add(chat, after(12), 'later');
    await hands(alice);
    await alice.signOut(loseKeys: true);
    final atBob = await bob.openTimeline(chat);
    final arrived = await atBob.message('later');
    // Nobody can prove any more whose device it was.
    expect(arrived.protection, isNotNull);
    // ignore: avoid_print
    print('after signing out: ${arrived.protection}');
  });

  test(
    'ended at every point, nothing goes out twice and all is told',
    () async {
      const scenarios = [
        'add',
        'change',
        'cancel',
        'send now',
        'add a file',
        'change a file',
        'send a file now',
      ];
      final results = await Future.wait([
        for (final scenario in scenarios)
          for (var point = 0; point < 8; point++)
            _endedAt(scenario, point, until: shows),
      ]);
      final tried = results.nonNulls.toList();
      // ignore: avoid_print
      print('ended at ${tried.length} points: ${tried.join(', ')}');
      // Before and after each request, so some of them for each act.
      expect(tried.length, greaterThanOrEqualTo(20));
    },
  );
}

/// The way of a device to the server, which ends at one point.
final class _Line extends http.BaseClient {
  _Line(this._onPoint);

  final _inner = http.Client();
  final Future<void> Function() _onPoint;
  var isCut = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final isWatched =
        path.contains('delayed_event') ||
        path.contains('/send/') ||
        path.endsWith('/upload') && path.contains('/media/');
    if (isWatched) await _onPoint();
    if (isCut) throw const SocketException('cut');
    final answer = await _inner.send(request);
    if (isWatched) await _onPoint();
    if (isCut) throw const SocketException('cut');
    return answer;
  }
}

/// Ends the app at the request or answer number [point] of [scenario], opens it
/// again from what it has left, and waits until its time is over. Null if there
/// is no such point.
Future<String?> _endedAt(
  String scenario,
  int point, {
  required Future<List<ScheduledMessage>> Function(
    MatrixAccount account,
    bool Function(List<ScheduledMessage> all) matches, {
    Duration timeout,
  })
  until,
}) async {
  final storage = await Storage.temporary();
  Storage? left;
  addTearDown(() {
    storage.delete();
    left?.delete();
  });
  var isWatching = false;
  var passed = 0;
  final ended = Completer<void>();
  late final _Line line;
  line = _Line(() async {
    if (!isWatching || passed++ != point || ended.isCompleted) return;
    left = storage.snapshot();
    line.isCut = true;
    ended.complete();
  });
  final name = await register('alice$point');
  final account = await storage.openAccount(httpClient: line);
  await account.signInAs(name);
  await account.createIdentity();
  final chat = await account.createChat([]);
  await until(account, (_) => account.scheduled.limits != null);
  await eventually(
    'the chat',
    () async => account.chats.any((c) => c.id == chat) ? true : null,
  );
  final due = DateTime.now().toUtc().add(_second * 150);
  String? id;
  final isFile = scenario.contains('file');
  Future<String> add() async => isFile
      ? (await account.scheduled.addFiles(chat, due, [
          NewAttachment(
            kind: AttachmentKind.file,
            name: 'plan.bin',
            bytes: Stream.value(List.filled(3000, 7)),
            caption: 'one',
          ),
        ])).single
      : await account.scheduled.add(chat, due, 'one');
  if (!scenario.startsWith('add')) {
    id = await add();
    await until(account, (all) => all.single.state == ScheduleState.scheduled);
  }
  isWatching = true;
  final done = switch (scenario) {
    'add' || 'add a file' => add(),
    'change' || 'change a file' => account.scheduled.change(id!, text: 'two'),
    'cancel' => account.scheduled.cancel(id!),
    _ => account.scheduled.sendNow(id!),
  };
  unawaited(done.then<void>((_) {}, onError: (_) {}));
  await Future.any([
    ended.future,
    Future<void>.delayed(const Duration(seconds: 12)),
  ]);
  await account.close();
  if (!ended.isCompleted) return null;

  final next = await left!.openAccount();
  try {
    await next.reaches(AccountState.online);
    await Future<void>.delayed(due.difference(DateTime.now()) + _second * 5);
    // Everything that the user has not cancelled is in the chat or told.
    final all = await until(
      next,
      (all) => all.every((m) => m.state.needsUser),
      timeout: const Duration(minutes: 3),
    );
    final page = await RawUser.of(next.sdkClient!).call(
      'GET',
      '/rooms/${Uri.encodeComponent(chat)}/messages?dir=b&limit=50',
    );
    final sent = [
      for (final event in (page['chunk']! as List).cast<Map<String, Object?>>())
        if (event['type'] == EventTypes.Encrypted) event,
    ];
    final reason = '$scenario, ended at $point: ${sent.length} sent, told $all';
    expect(
      sent.length + all.length,
      scenario == 'cancel' ? 0 : 1,
      reason: reason,
    );
    return '$scenario $point';
  } finally {
    await next.close();
  }
}
