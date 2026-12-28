// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_mail/src/sender/key_records.dart';
import 'package:app_mail/src/sender/sender_limits.dart';
import 'package:app_mail_native/app_mail_native.dart';
import 'package:test/test.dart';

import '../support/signed.dart';

void main() {
  final asked = <String>[];
  final answers = <Completer<TxtAnswer>>[];
  final ends = <Completer<void>>[];
  var now = DateTime(2026, 12);

  KeyRecords records() => KeyRecords(
    ask: (name, {required limit}) {
      asked.add(name);
      answers.add(Completer());
      ends.add(Completer());
      return (answer: answers.last.future, done: ends.last.future);
    },
    now: () => now,
  );

  setUp(() {
    asked.clear();
    answers.clear();
    ends.clear();
    now = DateTime(2026, 12);
  });

  test('a name is asked for once, and remembered for a while', () async {
    final keys = records();
    final both = Future.wait([
      keys.of(['a.b.c.']),
      keys.of(['a.b.c.', 'A.b.c.']),
    ]);
    answers.single.complete(foundTxt(['p=A']));
    ends.single.complete();
    final [first, second] = await both;
    expect(first['a.b.c.']!.state, TxtState.found);
    expect(second.keys, ['a.b.c.', 'A.b.c.']);
    await keys.of(['a.b.c.']);
    expect(asked, ['a.b.c.']);

    now = now.subtract(const Duration(days: 1));
    unawaited(keys.of(['a.b.c.']));
    expect(asked, hasLength(2), reason: 'the clock was set back');
  });

  test('that there is none is remembered, silence is not', () async {
    final keys = records();
    Future<TxtState> ask(TxtAnswer answer) async {
      final asking = keys.of(['a.b.c.']);
      if (!answers.last.isCompleted) {
        answers.last.complete(answer);
        ends.last.complete();
      }
      return (await asking)['a.b.c.']!.state;
    }

    expect(await ask(noTxtAnswer), TxtState.noAnswer);
    expect(await ask(noTxt), TxtState.none);
    expect(asked, hasLength(2));
    expect(await ask(noTxtAnswer), TxtState.none);
    expect(asked, hasLength(2));
    now = now.add(SenderLimits.remembered);
    expect(await ask(noTxtAnswer), TxtState.noAnswer);
  });

  test('questions that hang keep their places', () async {
    final keys = records();
    const most = SenderLimits.questions;
    final waiting = keys.of([for (var i = 0; i < most + 2; i++) 'a.b.c$i.']);
    expect(asked, hasLength(most));
    // Answered, but the system still holds on to it.
    answers.first.complete(noTxt);
    await pumpEventQueue();
    expect(asked, hasLength(most));
    ends.first.complete();
    await pumpEventQueue();
    expect(asked, hasLength(most + 1));
    for (var i = 1; i < most + 2; i++) {
      answers[i].complete(noTxt);
      ends[i].complete();
      await pumpEventQueue();
    }
    expect(await waiting, hasLength(most + 2));
  });

  test('not more is remembered than has room', () async {
    final keys = records();
    for (var i = 0; i <= SenderLimits.answers; i++) {
      final asking = keys.of(['a.b.c$i.']);
      answers.last.complete(noTxt);
      ends.last.complete();
      await asking;
    }
    final before = asked.length;
    await keys.of(['a.b.c1.']);
    expect(asked, hasLength(before));
    unawaited(keys.of(['a.b.c0.']));
    expect(asked, hasLength(before + 1));
  });
}
