// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Ends the program at every point of what can happen to a message that goes out
// later: before and after each write, before each request and after the server
// has done it. Whatever comes then, nothing goes out twice, and what does not go
// out is told.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/storage.dart';

const _minute = Duration(minutes: 1), _hour = Duration(hours: 1);
final _due = LaterServer.start.add(_hour);

/// What happens between the end of the program and its next start.
typedef _Pause = ({String name, void Function(LaterServer later) go});

final _pauses = <_Pause>[
  (name: 'at once', go: (_) {}),
  (name: 'after the server was started anew', go: (later) => later.restart()),
  (
    name: 'half an hour later',
    go: (later) => later
      ..restart()
      ..goOn(_minute * 30),
  ),
  (
    name: 'when the time is over',
    go: (later) => later
      ..restart()
      ..goOn(_hour * 3),
  ),
  (
    name: 'after another device has cancelled what waited',
    go: (later) => later
      ..waiting.clear()
      ..goOn(_minute),
  ),
];

typedef _Scenario = ({
  String name,

  /// What is there before. Nothing is killed in it.
  Future<void> Function(LaterDevice device)? before,
  Future<void> Function(LaterDevice device) act,

  /// The words of which at most one may be in the chat in the end.
  Set<String> texts,

  /// Whether the user has given the message up.
  bool isCancelled,
});

Future<String> _add(LaterDevice device, [String text = 'one']) =>
    device.scheduled.add(roomId, _due, text);

final _scenarios = <_Scenario>[
  (
    name: 'scheduling',
    before: null,
    act: _add,
    texts: {'one'},
    isCancelled: false,
  ),
  (
    name: 'changing',
    before: _add,
    act: (device) => device.scheduled.change(
      device.scheduled.all.single.id,
      text: 'two',
      time: _due.add(_minute * 10),
    ),
    texts: {'one', 'two'},
    isCancelled: false,
  ),
  (
    name: 'sending now',
    before: _add,
    act: (device) =>
        device.scheduled.sendNow(device.scheduled.all.single.id),
    texts: {'one'},
    isCancelled: false,
  ),
  (
    name: 'cancelling',
    before: _add,
    act: (device) => device.scheduled.cancel(device.scheduled.all.single.id),
    texts: {'one'},
    isCancelled: true,
  ),
  (
    name: 'sending now what was dropped',
    before: (device) async {
      await _add(device);
      await device.account.scheduled.settled();
      device.later.drops = true;
      await device.goOn(_hour + _minute * 3);
      device.later.drops = false;
      expect(device.scheduled.all.single.state, ScheduleState.notSent);
    },
    act: (device) =>
        device.scheduled.sendNow(device.scheduled.all.single.id),
    texts: {'one'},
    isCancelled: false,
  ),
  (
    name: 'its time',
    before: _add,
    act: (device) => device.goOn(_hour + _minute * 3),
    texts: {'one'},
    isCancelled: false,
  ),
  (
    name: 'its time, when the server drops it',
    before: (device) async {
      await _add(device);
      device.later.drops = true;
    },
    act: (device) => device.goOn(_hour + _minute * 3),
    texts: {'one'},
    isCancelled: false,
  ),
];

void main() {
  setUpAll(loadLibrary);

  for (final isEncrypted in [false, true]) {
    for (final scenario in _scenarios) {
      // Plain chats are the harder ones, as the same words can be there twice.
      for (final pause in isEncrypted ? [_pauses.first, _pauses[3]] : _pauses) {
        test(
          'ended at every point of ${scenario.name}, and started again '
          '${pause.name}, encrypted: $isEncrypted',
          () async {
            var point = 0;
            while (await _killedAt(point, scenario, pause, isEncrypted)) {
              point++;
            }
            // Or nothing was tried.
            expect(point, greaterThan(0));
          },
          timeout: const Timeout(Duration(minutes: 3)),
        );
      }
    }
  }
}

/// False if there is no such point.
Future<bool> _killedAt(
  int point,
  _Scenario scenario,
  _Pause pause,
  bool isEncrypted,
) async {
  final server = FakeServer();
  final later = LaterServer(server);
  final device = LaterDevice(later, await Storage.temporary());
  Storage? left;
  try {
    await device.open();
    await device.account.signInTo(server);
    await device.account.receiveChat(
      server,
      [text('first')],
      state: [if (isEncrypted) encryption()],
    );
    await device.settle();
    await scenario.before?.call(device);
    await device.account.scheduled.settled();

    var passed = 0;
    final killed = Completer<void>();
    Future<void> onPoint() async {
      if (passed++ != point || killed.isCompleted) return;
      left = device.storage.snapshot();
      device.line.isCut = true;
      killed.complete();
    }

    device
      ..onWritten = onPoint
      ..line.onPoint = (_, {required isAnswered}) => onPoint();
    final done = scenario
        .act(device)
        .then((_) => device.account.scheduled.settled())
        // Whoever is ended hears of nothing.
        .then<void>((_) {}, onError: (_) {});
    await Future.any([done, killed.future]);
    await device.account.close();
    if (!killed.isCompleted) return false;

    pause.go(later);
    final next = LaterDevice(later, left!);
    await next.open();
    try {
      await next.account.reaches(AccountState.online);
      await next.settle();
      // It gets every chance to do too much.
      for (final time in [
        Duration.zero,
        _minute * 5,
        _minute * 11,
        _hour,
        _minute * 3,
        _hour * 5,
        _minute * 3,
      ]) {
        await next.goOn(time);
        await next.goOn(Duration.zero);
      }
      final reason = 'at point $point: ${later.changes} ${later.texts}';
      final out = [
        for (final event in later.chat)
          await _wordsOf(next, event, isEncrypted: isEncrypted),
      ];
      expect(out.length, lessThan(2), reason: reason);
      expect(scenario.texts.containsAll(out), isTrue, reason: '$reason $out');
      final told = [
        for (final message in next.scheduled.all)
          if (message.state.needsUser) message,
      ];
      expect(next.scheduled.all, hasLength(told.length), reason: reason);
      expect(later.waiting, isEmpty, reason: reason);
      final words = {
        for (final message in told)
          if (message.content case TextContent(:final text)) text,
      };
      // Never before it was written down: then the user was not told either
      // that it is scheduled.
      final isKnown = point > 0 || scenario.before != null;
      if (scenario.isCancelled) {
        expect(told, isEmpty, reason: reason);
      } else if (out.isEmpty && isKnown) {
        final isGivenUp =
            pause == _pauses.last && later.changes.contains('schedule');
        if (!isGivenUp) expect(words, isNotEmpty, reason: reason);
      } else if (out.isNotEmpty) {
        // Only a change that came too late.
        for (final message in told) {
          expect(message.isChangeLost, isTrue, reason: reason);
        }
      }
    } finally {
      await next.account.close();
    }
    return true;
  } finally {
    device.storage.delete();
    left?.delete();
  }
}

Future<String?> _wordsOf(
  LaterDevice device,
  Map<String, Object?> event, {
  required bool isEncrypted,
}) async {
  if (!isEncrypted) return (event['content']! as Map)['body'] as String?;
  final timeline = await device.account.openTimeline(roomId);
  try {
    final id = event['event_id'];
    final state = await timeline.shows(
      (state) => state.messages.any((m) => m.id == id),
    );
    final content = state.messages.firstWhere((m) => m.id == id).content;
    return content is TextContent ? content.text : '$content';
  } finally {
    await timeline.close();
  }
}
