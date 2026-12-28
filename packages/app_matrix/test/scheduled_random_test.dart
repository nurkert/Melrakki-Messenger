// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Random lives of messages that go out later, with a line that loses and delays
// requests and answers, a server that is started anew and drops messages, a
// clock that is wrong, another device that cancels and changes, and a program that
// ends anywhere. The server is a simple
// one that keeps to its rules, so what is in the chat in the end can be compared
// with what the user was told. A third of the messages are files.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/later_server.dart';
import 'support/storage.dart';

const _minute = Duration(minutes: 1);

/// What the user knows of one message.
final class _Known {
  _Known(this.text);

  /// The words that may be in the chat, and the only ones once a change was
  /// confirmed.
  Set<String> texts = {};

  /// The words of a change that was refused because another device was faster.
  /// They stay for the user, but never go out.
  String? kept;

  /// The former words went out before a change, and the user has sent that as a
  /// message of its own.
  var isSentAnew = false;
  String text;

  /// The app has said that it is cancelled.
  var isCancelled = false;

  /// Nobody was told whether that has worked.
  var isUnsure = false;
}

String? _wordsOf(MessageContent? content) => switch (content) {
  TextContent(:final text) => text,
  AttachmentContent(:final caption) => caption,
  _ => null,
};

void main() {
  setUpAll(loadLibrary);
  // More of them with SEEDS=200.
  final count = int.parse(Platform.environment['SEEDS'] ?? '25');
  final first = int.parse(Platform.environment['SEED'] ?? '0');
  for (var seed = first; seed < first + count; seed++) {
    test('life $seed', () => _live(seed), timeout: Timeout(_minute * 2));
  }
}

Future<void> _live(int seed) async {
  final random = Random(seed);
  bool happens(double chance) => random.nextDouble() < chance;
  final hasSecond = happens(0.5);
  T any<T>(Iterable<T> all) => all.elementAt(random.nextInt(all.length));

  final log = <String>[];
  final server = FakeServer();
  final later = LaterServer(server);
  var device = LaterDevice(later, await Storage.temporary());
  final storages = [device.storage];
  final known = <String, _Known>{};
  var count = 0;
  var files = 0;

  await device.open();
  await device.account.signInTo(server);
  await device.account.receiveChat(server, [text('first')]);
  await device.settle();
  if (hasSecond) device.haveSecond();

  var trouble = 0.0;
  var killIn = -1;
  Storage? left;
  void watch() {
    Future<void> point({required bool isNetwork}) async {
      if (killIn >= 0 && killIn-- == 0) {
        log.add('killed');
        left = device.storage.snapshot();
        device.line.cut();
      }
      if (isNetwork && happens(trouble)) {
        log.add('lost');
        throw const SocketException('lost');
      }
    }

    device
      ..onWritten = (() => point(isNetwork: false))
      ..onFileWritten = (() => point(isNetwork: false))
      ..line.onPoint = (request, {required isAnswered}) {
        if (Platform.environment['TRACE'] != null) {
          log.add(
            '    ${later.now.toIso8601String().substring(11, 19)} '
            '${isAnswered ? 'answer to' : 'asks'} ${request.method} '
            '${request.url.pathSegments.skip(4).join('/')} '
            '${isAnswered ? '${later.waiting.keys} ${later.texts}' : ''}',
          );
        }
        if (!isAnswered && happens(trouble / 2)) {
          log.add('slow');
          device.line.isSlow = true;
        }
        return point(isNetwork: true);
      };
  }

  Future<void> restart() async {
    final storage = left;
    left = null;
    killIn = -1;
    final slow = [...device.line.late];
    await device.account.close();
    device = LaterDevice(later, storage ?? device.storage)
      ..clockError = device.clockError;
    if (storage != null) storages.add(storage);
    await device.open();
    device.line.late.addAll(slow);
    watch();
    await device.account.reaches(AccountState.online);
    if (hasSecond) device.haveSecond();
    log.add('started');
  }

  Future<void> goOn(Duration time) async {
    if (time > _minute * 3) {
      // So late a request can be, but not later.
      later.goOn(_minute * 3);
      await device.line.arrive();
      later.goOn(time - _minute * 3);
    } else {
      later.goOn(time);
      if (time > _minute) await device.line.arrive();
    }
    await device.settle();
  }

  /// Runs what the user does. Null if it ended with the program.
  Future<Object?> act(Future<Object?> Function() action) async {
    Object? result;
    try {
      result = await action() ?? true;
    } on AccountException catch (e) {
      result = e;
    }
    if (left == null) return result;
    await restart();
    return null;
  }

  try {
    watch();
    for (var i = 0; i < 25; i++) {
      trouble = happens(0.5) ? 0.25 : 0;
      killIn = happens(0.25) ? random.nextInt(6) : -1;
      final open = [
        for (final message in device.scheduled.all)
          if (known.containsKey(message.id)) message,
      ];
      switch (random.nextInt(11)) {
        case 0 || 1 || 2:
          final words = 'm${count++}';
          final time = later.now.add(
            Duration(seconds: 90 + random.nextInt(5000)),
          );
          final isFile = happens(0.33);
          if (isFile) files++;
          log.add('add $words $time${isFile ? ' with a file' : ''}');
          final before = {...known.keys};
          final result = await act(
            () async => isFile
                ? (await device.scheduled.addFiles(roomId, time, [
                    NewAttachment(
                      kind: AttachmentKind.file,
                      name: 'plan.bin',
                      bytes: Stream.value(Uint8List(400)),
                      caption: words,
                    ),
                  ])).single
                : await device.scheduled.add(roomId, time, words),
          );
          // Written down, though the user saw no answer.
          final id = result is String
              ? result
              : [
                  for (final message in device.scheduled.all)
                    if (!before.contains(message.id) &&
                        _wordsOf(message.content) == words)
                      message.id,
                ].firstOrNull;
          if (id != null) known[id] = _Known(words)..texts = {words};
        case 3 || 4 when open.isNotEmpty:
          final message = any(open);
          final of = known[message.id]!;
          final words = happens(0.7) ? '${of.text}+' : null;
          final time = happens(0.5)
              ? later.now.add(Duration(seconds: 90 + random.nextInt(5000)))
              : null;
          log.add('change ${of.text} to $words $time (${message.state.name})');
          final result = await act(() async {
            await device.scheduled.change(message.id, text: words, time: time);
            return null;
          });
          final next = words ?? of.text;
          if (result == true) {
            of
              ..text = next
              ..texts = {if (message.isChangeLost) ...of.texts, next}
              ..isSentAnew |= message.isChangeLost;
          } else if (result == null ||
              result is AccountException &&
                  result.failure == AccountFailure.unreachable) {
            of
              ..text = next
              ..texts = {...of.texts, next}
              ..isSentAnew |= message.isChangeLost;
          } else if (result is AccountException &&
              result.failure == AccountFailure.wrongState &&
              device.scheduled.all.any(
                (m) => m.id == message.id && m.state == ScheduleState.gone,
              )) {
            of
              ..text = next
              ..kept = next;
          }
          log.add('  $result');
        case 5 when open.isNotEmpty:
          final message = any(open);
          log.add('cancel ${known[message.id]!.text} (${message.state.name})');
          final result = await act(() => device.scheduled.cancel(message.id));
          if (result is MessageContent) {
            // Where the former words are in the chat, only a change is put
            // away.
            known[message.id]!.isCancelled = !message.isChangeLost;
          } else if (result == null ||
              result is AccountException &&
                  result.failure == AccountFailure.unreachable) {
            known[message.id]!.isUnsure = true;
          }
          log.add('  $result');
        case 6 when open.isNotEmpty:
          final message = any(open);
          log.add('now ${known[message.id]!.text} (${message.state.name})');
          final of = known[message.id]!;
          final result = await act(() async {
            await device.scheduled.sendNow(message.id);
            return null;
          });
          if (result is! AccountException) {
            of
              ..texts = {...of.texts, ?of.kept}
              ..isSentAnew |= message.isChangeLost;
          }
          log.add('  $result');
        case 7:
          log.add('the server starts anew');
          later.restart();
          device.line.late.clear();
        case 8:
          later.drops = happens(0.3);
          device.clockError = happens(0.5)
              ? Duration.zero
              : Duration(minutes: random.nextInt(200) - 100);
          log.add('drops: ${later.drops}, clock: ${device.clockError}');
        case 9 when hasSecond && later.waiting.isNotEmpty:
          final event = any(later.waiting.values);
          log.add('elsewhere ${event.content['body']} is cancelled');
          later.waiting.remove(event.id);
        case _:
          final time = _minute * random.nextInt(40);
          log.add('$time go by');
          await act(() async {
            await goOn(time);
            return null;
          });
      }
      await act(() async {
        await device.settle();
        return null;
      });
      _expectOnce(later, known, log);
    }

    // Everything works again.
    trouble = 0;
    killIn = -1;
    later.drops = false;
    device.clockError = Duration.zero;
    log.add('the end');
    for (final time in [Duration.zero, _minute * 11, _minute, _minute * 100]) {
      await goOn(time);
      for (var i = 0; i < 6; i++) {
        await goOn(_minute);
      }
    }
    // The usual queue tries again after a pause of its own.
    for (var i = 0; i < 200; i++) {
      final unsent = await device.client.store.unsentIds();
      if (unsent.values.every((ids) => ids.isEmpty)) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (i % 10 == 0) await device.settle();
    }
    _expectOnce(later, known, log);
    expect(later.waiting, isEmpty, reason: log.join('\n'));
    final told = {
      for (final message in device.scheduled.all) message.id: message,
    };
    for (final MapEntry(key: id, value: of) in known.entries) {
      final reason = [...log, '${of.text}: ${told[id]?.state}'].join('\n');
      final isOut = later.texts.any(of.texts.contains);
      final message = told[id];
      if (of.isCancelled) {
        expect(isOut, isFalse, reason: reason);
        expect(message, isNull, reason: reason);
      } else if (isOut) {
        expect(
          message == null ||
              message.isChangeLost ||
              message.state == ScheduleState.sentEarly,
          isTrue,
          reason: reason,
        );
      } else if (!of.isUnsure) {
        expect(message, isNotNull, reason: reason);
        expect(message!.state.needsUser, isTrue, reason: reason);
        expect(
          {...of.texts, ?of.kept},
          contains(_wordsOf(message.content)),
          reason: reason,
        );
      }
    }
    // Each file is here as long as its message, and none was sent for nothing.
    await device.client.files.store.cleaned;
    expect(
      {
        for (final file in await device.files())
          if (file.isUnsent) file.messageId,
      },
      {
        for (final message in device.scheduled.all)
          if (message.content is AttachmentContent &&
              message.state != ScheduleState.sentEarly)
            message.id,
      },
      reason: log.join('\n'),
    );
    final losses = log.where(
      (l) => l == 'killed' || l == 'lost' || l == 'slow',
    );
    expect(
      server.called('/_matrix/media/v3/upload').length,
      lessThanOrEqualTo(files + losses.length),
      reason: log.join('\n'),
    );
  } finally {
    await device.account.close();
    for (final storage in storages) {
      storage.delete();
    }
  }
}

void _expectOnce(
  LaterServer later,
  Map<String, _Known> known,
  List<String> log,
) {
  for (final _Known(:texts, :text, :isSentAnew) in known.values) {
    // Any version of it.
    final root = text.replaceAll('+', '');
    final out = [
      for (final words in later.texts)
        if ('$words'.replaceAll('+', '') == root) words,
    ];
    final reason = [...log, '$out'].join('\n');
    expect(out.toSet(), hasLength(out.length), reason: reason);
    expect(out.length, lessThan(isSentAnew ? 3 : 2), reason: reason);
    expect(
      texts.containsAll(out.cast<String>()),
      isTrue,
      reason: [...log, '$out of $texts'].join('\n'),
    );
  }
}
