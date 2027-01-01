// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';
import 'package:app_mail_native/src/key_records.dart';
import 'package:test/test.dart';

/// An answer to a question for the TXT records of `a.example.org`.
Uint8List answerOf(
  List<List<String>> records, {
  int flags = 0x8180,
  bool withAlias = false,
  List<(int, List<int>)> others = const [],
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
  number(records.length + others.length + (withAlias ? 1 : 0));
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
  for (final (type, data) in others) {
    record(type, data);
  }
  return bytes.takeBytes();
}

/// The data of a record as it stands in an answer, with its whole name.
List<int> serverData(List<int> numbers, String name) => [
  for (final number in numbers) ...[number >> 8, number & 0xFF],
  for (final label in name.split('.')) ...[
    if (label.isNotEmpty) label.length,
    ...ascii.encode(label),
  ],
  0,
];

void main() {
  String read(Uint8List answer) {
    final (:state, :records) = readTxtAnswer(answer);
    return '${state.name} ${records.map(utf8.decode).join('|')}';
  }

  test('an answer of a name server is read', () {
    expect(
      read(
        answerOf([
          ['v=DKIM1; p=AB', 'CD'],
        ]),
      ),
      'found v=DKIM1; p=ABCD',
    );
    expect(
      read(
        answerOf([
          ['a'],
          ['b'],
        ], withAlias: true),
      ),
      'found a|b',
    );
    expect(read(answerOf([])), 'none ');
    expect(read(answerOf([], flags: 0x8183)), 'none ');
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

  group('servers', () {
    final mx = [
      (15, serverData([10], 'mx1.example.net')),
      (15, serverData([5], 'mx2.example.net')),
    ];
    final srv = [
      (33, serverData([0, 1, 993], 'imap.example.org')),
      (33, serverData([0, 0, 0], '')),
    ];
    const servers = [
      (order: 10, weight: 0, port: 0, host: 'mx1.example.net'),
      (order: 5, weight: 0, port: 0, host: 'mx2.example.net'),
      (order: 0, weight: 1, port: 993, host: 'imap.example.org'),
      (order: 0, weight: 0, port: 0, host: ''),
    ];
    List<NamedServer> read(TxtAnswer answer) => [
      for (final one in answer.records) readServer(one),
    ];

    test('of a whole answer are read, each kind by itself', () {
      final answer = answerOf(
        [
          ['text'],
        ],
        withAlias: true,
        others: [...mx, ...srv],
      );
      expect(read(readRecords(answer, RecordKind.mx)), servers.take(2));
      expect(read(readRecords(answer, RecordKind.srv)), servers.skip(2));
      expect(readTxtAnswer(answer).records, hasLength(1));
      final none = readRecords(answerOf([]), RecordKind.srv);
      expect(none.state, TxtState.none);
      expect(
        readRecords(answerOf([], flags: 0x8182), RecordKind.mx).state,
        TxtState.noAnswer,
      );
      expect(
        () => readRecords(
          answerOf([], others: List.filled(21, mx.first)),
          RecordKind.mx,
        ),
        throwsA(isA<NativeRefusal>()),
      );
    });

    test('of single records are read, and broken ones refused', () {
      expect([
        for (final (type, data) in [...mx, ...srv])
          readServer(
            readRecordData(
              Uint8List.fromList(data),
              type == 15 ? RecordKind.mx : RecordKind.srv,
            ),
          ),
      ], servers);
      final random = Random(7);
      for (var i = 0; i < 20000; i++) {
        final (type, data) = [...mx, ...srv][random.nextInt(4)];
        final bytes = Uint8List.fromList(data);
        for (var j = random.nextInt(4); j >= 0; j--) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        try {
          readServer(
            readRecordData(
              Uint8List.sublistView(bytes, 0, random.nextInt(bytes.length + 1)),
              type == 15 ? RecordKind.mx : RecordKind.srv,
            ),
          );
        } on NativeRefusal catch (refusal) {
          expect(refusal.kind, RefusalKind.unreadable);
        }
      }
    });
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
