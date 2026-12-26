// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const hour = Duration(hours: 1), minute = Duration(minutes: 1);

String? textOf(MessageContent? content) => switch (content) {
  TextContent(:final text) => text,
  _ => null,
};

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

  Future<void> begin({bool isEncrypted = false}) async {
    await device.open();
    await device.account.signInTo(server);
    await device.account.receiveChat(
      server,
      [text('first')],
      state: [if (isEncrypted) encryption()],
    );
    await device.settle();
  }

  DateTime at(Duration after) => LaterServer.start.add(after);

  List<(String?, ScheduleState)> shown() => [
    for (final message in device.scheduled.all)
      (textOf(message.content), message.state),
  ];

  group('a message', () {
    for (final isEncrypted in [false, true]) {
      test('goes out at its time, encrypted: $isEncrypted', () async {
        await begin(isEncrypted: isEncrypted);
        final id = await device.scheduled.add(roomId, at(hour), 'later');
        expect(device.scheduled.all.single.id, id);
        await device.account.scheduled.settled();
        expect(shown(), [('later', ScheduleState.scheduled)]);
        final message = device.scheduled.all.single;
        expect(message.isFromHere, isTrue);
        expect(message.canChange, isTrue);
        expect(message.time, at(hour));
        expect(later.waiting, hasLength(1));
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
  });
}
