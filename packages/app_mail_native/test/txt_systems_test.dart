// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:app_mail_native/src/key_records.dart';
import 'package:app_mail_native/src/txt_systems.dart';
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

import 'key_records_test.dart' show answerOf, serverData;

const _limit = Duration(seconds: 20);

String shown(TxtAnswer answer) =>
    '${answer.state.name} ${answer.records.map(utf8.decode).join('|')}';

void main() {
  final one = answerOf([
    ['v=DKIM1; p=AB', 'CD'],
  ]);

  test('the system of this computer is asked and lets go again', () async {
    // RFC 6761: whoever sees "localhost" answers by itself and asks nobody.
    final asked = askForTxt('nothing.nowhere.localhost.', limit: _limit);
    final answer = await asked.answer;
    expect(answer.state, isNot(TxtState.found));
    expect(answer.records, isEmpty);
    await asked.done;
  });

  test('the system is asked for servers, and knows none there', () async {
    for (final kind in [RecordKind.mx, RecordKind.srv]) {
      final answer = await askForServers(
        '_imaps._tcp.nowhere.localhost.',
        kind,
        limit: _limit,
      );
      expect(answer.state, isNot(TxtState.found));
      expect(answer.servers, isEmpty);
    }
  });

  group('on Linux', () {
    /// As glibc 2.41 and musl 1.2 did it with a name server of our own.
    TxtAnswer asked(int size, List<int> bytes) =>
        askLinux('a.b.c.', (name, kind, type, answer, room) {
          expect((name.toDartString(), kind, type), ('a.b.c.', 1, 16));
          answer.asTypedList(room).setAll(0, bytes);
          return size;
        });

    test('an answer is read', () {
      expect(shown(asked(one.length, one)), 'found v=DKIM1; p=ABCD');
    });

    test('servers are asked for and read', () {
      final bytes = answerOf(
        [],
        others: [
          (33, serverData([1, 2, 993], 'imap.example.org')),
        ],
      );
      final answer = askLinux('a.b.c.', (_, _, type, answer, room) {
        expect(type, 33);
        answer.asTypedList(room).setAll(0, bytes);
        return bytes.length;
      }, kind: RecordKind.srv);
      expect(readServer(answer.records.single).host, 'imap.example.org');
    });

    test('"none" and "nobody has answered" are told apart', () {
      Uint8List head(int second, int third) => Uint8List.fromList([
        0x10, 0xAD, second, third, 0, 1, 0, 0, 0, 0, 0, 0, //
      ]);
      expect(asked(-1, head(0x81, 0x80)).state, TxtState.none);
      expect(asked(-1, head(0x81, 0x83)).state, TxtState.none);
      expect(asked(-1, head(0x81, 0x85)).state, TxtState.noAnswer);
      expect(asked(-1, head(0x81, 0x82)).state, TxtState.noAnswer);
      expect(asked(-1, head(0x83, 0x80)).state, TxtState.noAnswer);
      expect(asked(-1, Uint8List(12)).state, TxtState.noAnswer);
      expect(asked(65536, one).state, TxtState.noAnswer);
    });
  });

  group('with a file to wait for', () {
    final libc = DynamicLibrary.process();
    final pipe = libc
        .lookupFunction<
          Int32 Function(Pointer<Int32>),
          int Function(Pointer<Int32>)
        >('pipe');
    final write = libc
        .lookupFunction<
          IntPtr Function(Int32, Pointer<Uint8>, Size),
          int Function(int, Pointer<Uint8>, int)
        >('write');
    final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
      'close',
    );

    /// The replies of Apple's function, all in one go, each with its flags, error,
    /// type and data.
    TxtAnswer askedApple(
      List<(int, int, int, List<int>)> replies, {
      bool isReady = true,
      int begun = 0,
      int processed = 0,
      RecordKind wanted = RecordKind.txt,
    }) => using((arena) {
      final ends = arena<Int32>(2);
      expect(pipe(ends), 0);
      if (isReady) write(ends[1], arena<Uint8>(), 1);
      late final void Function(
        Pointer<Void>,
        int,
        int,
        int,
        Pointer<Utf8>,
        int,
        int,
        int, //
        Pointer<Uint8>,
        int,
        Pointer<Void>,
      )
      reply;
      var isFreed = false;
      final answer = askApple(
        'a.b.c.',
        isReady ? _limit : const Duration(milliseconds: 100),
        (service, _, _, name, type, kind, callback, _) {
          expect(
            (name.toDartString(), type, kind),
            ('a.b.c.', wanted.number, 1),
          );
          reply = callback.asFunction();
          return begun;
        },
        (_) => ends[0],
        (_) {
          for (final (flags, error, type, data) in replies) {
            final bytes = arena<Uint8>(data.length + 1);
            bytes.asTypedList(data.length).setAll(0, data);
            reply(
              nullptr,
              flags,
              0,
              error,
              nullptr,
              type,
              1,
              data.length, //
              bytes,
              60,
              nullptr,
            );
          }
          return processed;
        },
        (_) => isFreed = true,
        kind: wanted,
      );
      expect(isFreed, begun == 0);
      close(ends[0]);
      close(ends[1]);
      return answer;
    });

    test('on Apple, the replies are put together', () {
      expect(
        shown(
          askedApple([
            // Another name for this one, and nothing more yet.
            (2, 0, 5, [1, 98, 0]),
            (3, 0, 16, [2, 97, 98, 1, 99]),
            // Taken back.
            (1, 0, 16, [1, 120]),
            (2, 0, 16, [1, 100]),
          ]),
        ),
        'found abc|d',
      );
      expect(askedApple([(2, -65554, 16, [])]).state, TxtState.none);
      expect(askedApple([(2, -65538, 16, [])]).state, TxtState.none);
      expect(askedApple([(2, -65537, 16, [])]).state, TxtState.noAnswer);
      expect(
        askedApple(List.filled(30, (2, 0, 16, [1, 97]))).state,
        TxtState.noAnswer,
      );
      expect(askedApple([], isReady: false).state, TxtState.noAnswer);
      expect(askedApple([], begun: -65563).state, TxtState.noAnswer);
      expect(askedApple([], processed: -65563).state, TxtState.noAnswer);
    });

    test('on Apple, servers are read from their bare data', () {
      final answer = askedApple([
        (3, 0, 15, serverData([5], 'mx.example.net')),
        (2, 0, 16, [1, 97]),
        (2, 0, 15, serverData([9], 'mx2.example.net')),
      ], wanted: RecordKind.mx);
      expect(
        [for (final one in answer.records) readServer(one).host],
        ['mx.example.net', 'mx2.example.net'],
      );
    });

    /// With an answer that is ready, or never comes.
    (TxtAnswer, List<int>) asked(
      int size,
      List<int> bytes, {
      bool isReady = true,
      Duration limit = _limit,
    }) => using((arena) {
      final ends = arena<Int32>(2);
      expect(pipe(ends), 0);
      if (isReady) write(ends[1], arena<Uint8>(), 1);
      final cancelled = <int>[];
      final answer = askAndroid(
        'a.b.c.',
        limit,
        (network, name, kind, type, flags) {
          expect((network, name.toDartString()), (0, 'a.b.c.'));
          expect((kind, type, flags), (1, 16, 0));
          return ends[0];
        },
        (file, code, answer, room) {
          expect(file, ends[0]);
          answer.asTypedList(room).setAll(0, bytes);
          return size;
        },
        cancelled.add,
      );
      close(ends[0]);
      close(ends[1]);
      return (answer, cancelled);
    });

    test('on Android an answer is read, a failure is none', () {
      expect(shown(asked(one.length, one).$1), 'found v=DKIM1; p=ABCD');
      expect(asked(-110, const []).$1.state, TxtState.noAnswer);
      final refused = askAndroid(
        'a.b.c.',
        _limit,
        (_, _, _, _, _) => -1,
        (_, _, _, _) => fail('has nothing to read'),
        (_) => fail('has nothing to end'),
      );
      expect(refused, noTxtAnswer);
    });

    test('on Android a question without an answer is taken back', () {
      final clock = Stopwatch()..start();
      final (answer, cancelled) = asked(
        one.length,
        one,
        isReady: false,
        limit: const Duration(milliseconds: 100),
      );
      expect(answer.state, TxtState.noAnswer);
      expect(cancelled, hasLength(1));
      expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(100));
    });
  }, testOn: '!windows');

  group('on Windows', () {
    /// A list as DnsQuery_W makes it: the type, the section and the pieces.
    TxtAnswer asked(
      int error, [
      List<(int, int, List<String>)> records = const [],
    ]) => using((arena) {
      var first = nullptr.cast<WindowsRecord>();
      for (final (type, section, pieces) in records.reversed) {
        final bytes = arena<Uint8>(windowsPieces + 8 * pieces.length);
        final places = (bytes + windowsPieces).cast<Pointer<Utf16>>();
        for (final (i, piece) in pieces.indexed) {
          places[i] = piece.toNativeUtf16(allocator: arena);
        }
        first = bytes.cast<WindowsRecord>()
          ..ref.next = first
          ..ref.type = type
          ..ref.flags = section
          ..ref.count = pieces.length;
      }
      var isFreed = false;
      final answer = askWindows(
        'a.b.c.',
        (name, type, _, _, found, _) {
          expect((name.toDartString(), type), ('a.b.c.', 16));
          found.value = first;
          return error;
        },
        (list, kind) {
          expect((list, kind), (first, 1));
          isFreed = true;
        },
      );
      expect(isFreed, error == 0);
      return answer;
    });

    test('the fields are where Windows has them', () {
      expect(sizeOf<WindowsRecord>(), 40);
    });

    test('servers are read from where they stand', () {
      final answer = using((arena) {
        final bytes = arena<Uint8>(windowsName + 16);
        final record = bytes.cast<WindowsRecord>()
          ..ref.next = nullptr
          ..ref.type = 33
          ..ref.flags = 1;
        final name = (bytes + windowsName).cast<Pointer<Utf16>>();
        name.value = 'imap.example.org'.toNativeUtf16(allocator: arena);
        (name + 1).cast<Uint16>().asTypedList(3).setAll(0, [1, 2, 993]);
        return askWindows(
          'a.b.c.',
          (_, type, _, _, found, _) {
            expect(type, 33);
            found.value = record;
            return 0;
          },
          (_, _) {},
          kind: RecordKind.srv,
        );
      });
      expect(readServer(answer.records.single), (
        order: 1,
        weight: 2,
        port: 993,
        host: 'imap.example.org',
      ));
    });

    test('a list of records is read', () {
      expect(
        shown(
          asked(0, [
            (5, 1, ['another name']),
            (16, 1, ['v=DKIM1; p=AB', 'CD']),
            (16, 3, ['beside it']),
            (16, 1, ['b']),
          ]),
        ),
        'found v=DKIM1; p=ABCD|b',
      );
      expect(
        shown(
          asked(0, [
            (5, 1, const ['x']),
          ]),
        ),
        'none ',
      );
      expect(asked(0, List.filled(21, (16, 1, ['a']))), noTxtAnswer);
      expect(asked(9003).state, TxtState.none);
      expect(asked(9501).state, TxtState.none);
      expect(asked(1460).state, TxtState.noAnswer);
    });
  });
}
