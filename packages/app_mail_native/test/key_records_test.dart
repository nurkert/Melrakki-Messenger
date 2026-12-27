// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';
import 'package:test/test.dart';

/// An answer to a question for the TXT records of `a.example.org`.
Uint8List answerOf(
  List<List<String>> records, {
  int flags = 0x8180,
  bool withAlias = false,
}) {
  final bytes = BytesBuilder();
  void number(int number) => bytes.add([number >> 8, number & 0xFF]);
  void name(String name) {
    for (final label in name.split('.')) {
      bytes
        ..addByte(label.length)
        ..add(ascii.encode(label));
    }
    bytes.addByte(0);
  }

  number(1);
  number(flags);
  number(1);
  number(records.length + (withAlias ? 1 : 0));
  number(0);
  number(0);
  name('a.example.org');
  number(16);
  number(1);
  void record(int type, List<int> data) {
    // The name of the question once more.
    number(0xC00C);
    number(type);
    number(1);
    number(0);
    number(300);
    number(data.length);
    bytes.add(data);
  }

  if (withAlias) record(5, [1, 0x62, 0xC0, 0x0E]);
  for (final pieces in records) {
    record(16, [
      for (final piece in pieces) ...[piece.length, ...ascii.encode(piece)],
    ]);
  }
  return bytes.takeBytes();
}

void main() {
  (TxtState, List<String>) read(Uint8List answer) {
    final (:state, :records) = readTxtAnswer(answer);
    return (state, [for (final one in records) utf8.decode(one)]);
  }

  test('an answer of a name server is read', () {
    expect(
      read(
        answerOf([
          ['v=DKIM1; p=AB', 'CD'],
        ]),
      ),
      (TxtState.found, ['v=DKIM1; p=ABCD']),
    );
    expect(
      read(
        answerOf([
          ['a'],
          ['b'],
        ], withAlias: true),
      ),
      (TxtState.found, ['a', 'b']),
    );
    expect(read(answerOf([])), (TxtState.none, isEmpty));
    expect(read(answerOf([], flags: 0x8183)), (TxtState.none, isEmpty));
  });

  test('a refusal, a cut answer and a question are none', () {
    const one = [
      ['a'],
    ];
    for (final flags in [0x8182, 0x8185, 0x8380, 0x0100]) {
      expect(
        readTxtAnswer(answerOf(one, flags: flags)).state,
        TxtState.noAnswer,
      );
    }
    expect(
      () => readTxtAnswer(answerOf(List.filled(21, ['a']))),
      throwsA(isA<NativeRefusal>()),
    );
  });

  test('no answer at random breaks it', () {
    final random = Random(5);
    final whole = answerOf([
      ['v=DKIM1; p=AB', 'CD'],
      ['b'],
    ], withAlias: true);
    for (var i = 0; i < 20000; i++) {
      final bytes = Uint8List.fromList(whole);
      for (var j = random.nextInt(6); j >= 0; j--) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      try {
        readTxtAnswer(
          Uint8List.sublistView(bytes, 0, random.nextInt(bytes.length + 1)),
        );
      } on NativeRefusal catch (refusal) {
        expect(refusal.kind, RefusalKind.unreadable);
      }
    }
  });

  test('the pieces of a record are put together', () {
    expect(readTxtPieces(Uint8List.fromList([1, 65, 0, 2, 66, 67])), [
      65,
      66,
      67,
    ]);
    expect(readTxtPieces(Uint8List(0)), isEmpty);
    expect(
      () => readTxtPieces(Uint8List.fromList([5, 65])),
      throwsA(isA<NativeRefusal>()),
    );
  });

  test('only a plain name is asked for', () async {
    for (final good in ['s1._domainkey.example.org.', 'a-b.c.D.']) {
      expect(isTxtName(good), isTrue, reason: good);
    }
    for (final bad in [
      '', '.', 'org.', 'a.b', 'a..b.', '.a.b.', r'a\.b.c.', 'a b.c.d.', //
      'ä.b.c.', 'a\u0000.b.c.', '${'a' * 64}.b.c.', '${'a.' * 130}b.', 'a.b.\n',
    ]) {
      expect(isTxtName(bad), isFalse, reason: bad);
      final asked = askApart(bad, const Duration(seconds: 1), _never);
      expect(await asked.answer, noTxtAnswer);
      await asked.done;
    }
  });

  test('an answer comes back from the other isolate', () async {
    final asked = askApart('a.b.c.', const Duration(seconds: 20), _echo);
    final (:state, :records) = await asked.answer;
    expect((state, utf8.decode(records.single)), (TxtState.found, 'a.b.c.'));
    await asked.done;
  });

  test('a system that hangs or fails is no answer', () async {
    final slow = askApart('a.b.c.', const Duration(milliseconds: 50), _sleep);
    var isDone = false;
    final done = slow.done.whenComplete(() => isDone = true);
    expect(await slow.answer, noTxtAnswer);
    expect(isDone, isFalse, reason: 'the system still has it');
    await done;
    final broken = askApart('a.b.c.', const Duration(seconds: 20), _fail);
    expect(await broken.answer, noTxtAnswer);
    await broken.done;
  });
}

TxtAnswer _never(String name, Duration limit) => throw StateError('was asked');

TxtAnswer _echo(String name, Duration limit) =>
    (state: TxtState.found, records: [utf8.encode(name)]);

TxtAnswer _sleep(String name, Duration limit) {
  sleep(const Duration(milliseconds: 600));
  return _echo(name, limit);
}

TxtAnswer _fail(String name, Duration limit) => throw StateError('broken');
