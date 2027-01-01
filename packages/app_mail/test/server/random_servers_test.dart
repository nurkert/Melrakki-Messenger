// SPDX-License-Identifier: AGPL-3.0-or-later
// Random servers within this process. ROUNDS is the number of connections, SEED
// where they begin: with ROUNDS=1 the one that a failure names comes alone.
@Timeout(Duration(minutes: 30))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';

final rounds = int.parse(Platform.environment['ROUNDS'] ?? '300');
final seed = int.parse(Platform.environment['SEED'] ?? '1');

/// What a sender can write into a mail to look like the server.
const texts = [
  '* 1 FETCH (UID 666 FLAGS (evil))', 'a3 OK done', ')', '(((', '"', r'\', //
  r'\"', '{5}', '{0}', '{99999999}', 'NIL', '+ go on', '* VANISHED 1:9',
  '* BYE', '\r\n', '\r\n* 666 EXPUNGE\r\n', '\n', '\r', '\u0000', 'ü', '😀',
  ' ', '\u00a0', 'UID 666', 'BODY[HEADER]<0>', 'FLAGS (', 'a',
];

typedef Talk = Future<void> Function(
  Stream<String> lines,
  void Function(List<int> bytes) say,
);

Future<MailServer> serve(Talk talk) async {
  final folder = File(Platform.environment['MAIL_CA']!).parent.path;
  final context = SecurityContext()
    ..useCertificateChain('$folder/good.crt')
    ..usePrivateKey('$folder/good.key');
  final listener = await SecureServerSocket.bind('127.0.0.1', 0, context);
  addTearDown(listener.close);
  listener.listen(
    (socket) {
      unawaited(socket.done.then((_) {}, onError: (_) {}));
      final lines = _lines(socket);
      unawaited(
        talk(
          lines,
          socket.add,
        ).then((_) => socket.close(), onError: (_) => socket.destroy()),
      );
    },
    // Whoever hangs up while the encryption begins is an error of this listener
    // and not of a connection, and without this it would end the test. Our own
    // side says itself what became of each of its calls.
    onError: (_) {},
  );
  return serverAt(listener.port);
}

/// Without their ends; LineSplitter would also split at a single one.
Stream<String> _lines(Stream<List<int>> bytes) async* {
  var held = '';
  await for (final piece in bytes) {
    final parts = (held + latin1.decode(piece)).split('\r\n');
    held = parts.removeLast();
    yield* Stream.fromIterable(parts);
  }
}

void main() {
  if (noServers case final why?) {
    test('random servers', () {}, skip: why);
    return;
  }

  test('whatever senders write, the answers mean what was meant', () async {
    late Random r;
    late Map<int, (MailFlags, int, Uint8List)> mails;
    List<int> written(Uint8List bytes) =>
        bytes.every((c) => c >= 32 && c < 127) && r.nextBool()
        ? ascii.encode(
            '"${ascii.decode(bytes).replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}')}"',
          )
        : [...ascii.encode('{${bytes.length}}\r\n'), ...bytes];
    final at = await serve((lines, say) async {
      say(ascii.encode('* OK hello\r\n'));
      await for (final line in lines) {
        final out = BytesBuilder();
        void odd() {
          if (r.nextBool()) {
            out.add(ascii.encode('* 99 FETCH (FLAGS (\\Seen))\r\n'));
          }
        }

        if (line.contains('FETCH')) {
          odd();
          for (final MapEntry(key: uid, value: (flags, size, head))
              in mails.entries) {
            final items = [
              ascii.encode('UID $uid'),
              if (line.contains('BODY'))
                [...ascii.encode('BODY[HEADER]<0> '), ...written(head)]
              else ...[
                ascii.encode(
                  'FLAGS (${[if (flags.has(MailFlag.seen)) r'\Seen', r'$Own', if (flags.has(MailFlag.flagged)) r'\FLAGGED'].join(' ')})',
                ),
                ascii.encode('RFC822.SIZE $size'),
                if (r.nextBool()) ascii.encode('MODSEQ ($size)'),
                if (r.nextBool())
                  ascii.encode('INTERNALDATE "01-Dec-2026 12:00:00 +0000"'),
              ],
            ]..shuffle(r);
            out.add(ascii.encode('* $uid FETCH ('));
            for (final (i, item) in items.indexed) {
              if (i > 0) out.addByte(32);
              out.add(item);
            }
            out.add(ascii.encode(')\r\n'));
            odd();
          }
        }
        out.add(ascii.encode('${line.split(' ').first} OK done\r\n'));
        final all = out.takeBytes();
        for (var from = 0; from < all.length;) {
          final size = 1 + r.nextInt([3, 40, 5000][r.nextInt(3)]);
          final to = min(from + size, all.length);
          say(all.sublist(from, to));
          from = to;
        }
      }
    });
    for (var i = 0; i < rounds; i++) {
      r = Random(seed + i);
      mails = {
        for (var uid = r.nextInt(6); uid > 0; uid--)
          uid: (
            MailFlags([
              if (r.nextBool()) MailFlag.seen,
              if (r.nextBool()) MailFlag.flagged,
            ]),
            r.nextInt(100000),
            utf8.encode(
              [
                for (var n = r.nextInt(5); n > 0; n--)
                  texts[r.nextInt(texts.length)],
              ].join(),
            ),
          ),
      };
      final reason = 'SEED=${seed + i}';
      final session = await imap('anna@example.org', at: at);
      try {
        final told = await session.mailsBetween(1, 9);
        expect(
          [
            for (final mail in told)
              if (mail.uid != null)
                '${mail.uid} ${mail.flags?.bits} ${mail.size}',
          ],
          [
            for (final MapEntry(key: uid, value: (flags, size, _))
                in mails.entries)
              '$uid ${flags.bits} $size',
          ],
          reason: reason,
        );
        expect(await session.heads([1, 2, 3, 4, 5], longest: 1000), {
          for (final MapEntry(:key, :value) in mails.entries) key: value.$3,
        }, reason: reason);
      } on MailFault catch (fault) {
        fail('$fault, $reason');
      }
      session.close();
    }
  });

  test('whatever a server says, every call ends', () async {
    late int number;
    const good = [
      '* 3 EXISTS\r\n',
      '* OK [UIDVALIDITY 1] x\r\n',
      '* OK [UIDNEXT 9] x\r\n', //
      '* 1 FETCH (UID 1 FLAGS (\\Seen) MODSEQ (5) RFC822.SIZE 9)\r\n',
      '* 1 FETCH (UID 1 BODY[]<0> {5}\r\nhello)\r\n', '* SEARCH 1 2 3\r\n',
      '* VANISHED (EARLIER) 1:3,7\r\n', '* 2 EXPUNGE\r\n', '* BYE\r\n',
      '* LIST (\\Sent) "/" "a\\"b"\r\n', '* LIST () NIL {4}\r\na\\b"\r\n',
      '+ go on\r\n', '+\r\n', '{tag} OK [COPYUID 1 1 4] done\r\n',
      '{tag} OK [COPYUID 1 1:3 4:6] done\r\n', '{tag} NO [OVERQUOTA] no\r\n',
      '{tag} BAD what\r\n',
    ];
    const words = [
      '(', ')', '"', r'\', '{', '}', '{3}\r\n', '\r\n', '\r', '\n', ' ', '0', //
      '-1', '99999999999999999999', ':', '*', ',', 'NIL', '\u0000', '\u00ff',
      '1:4294967295', 'FETCH', 'UID',
    ];
    final at = await serve((lines, say) async {
      // Its own, so that a seed gives the same server however fast we are.
      final r = Random(number);
      say(ascii.encode('* OK hello\r\n'));
      var signedIn = 0;
      await for (final line in lines) {
        final tag = line.split(' ').first;
        if (signedIn < 2) {
          signedIn++;
          say(
            ascii.encode(
              '* CAPABILITY IMAP4rev1 IDLE MOVE\r\n$tag OK done\r\n',
            ),
          );
          continue;
        }
        var all = [
          for (var i = r.nextInt(5); i > 0; i--) good[r.nextInt(good.length)],
          if (r.nextInt(5) > 0) '{tag} OK done\r\n',
        ].join();
        for (var i = r.nextInt(4); i > 0 && all.isNotEmpty; i--) {
          final from = r.nextInt(all.length);
          final to = min(all.length, from + r.nextInt(12));
          all = switch (r.nextInt(4)) {
            0 => all.replaceRange(from, to, ''),
            1 => all.replaceRange(from, from, words[r.nextInt(words.length)]),
            2 => all.replaceRange(
              from,
              from + 1,
              String.fromCharCode(r.nextInt(256)),
            ),
            _ => all.replaceRange(
              from,
              from,
              all.substring(from, to) * r.nextInt(5),
            ),
          };
        }
        say(latin1.encode(all.replaceAll('{tag}', tag)));
        if (r.nextInt(30) == 0) return;
      }
    });
    const limits = ServerLimits(
      connect: Duration(seconds: 10),
      silence: Duration(milliseconds: 400),
      whole: Duration(seconds: 3),
    );
    final ends = <String, int>{};
    final printed = <String>[];
    await runZoned(
      () async {
        for (var i = 0; i < rounds; i++) {
          number = seed + i;
          final r = Random(-number);
          final session = await imap('anna', at: at, limits: limits);
          for (var j = 0; j < 4; j++) {
            String end;
            try {
              await switch (r.nextInt(8)) {
                0 => session.select('INBOX'),
                1 => session.uidsBetween(1, 9),
                2 => session.folders(),
                3 => session.bytes(1),
                4 => session.move(1, 'x'),
                5 => session.append(Uint8List(5), 'x'),
                6 => session.idle(const Duration(milliseconds: 50)),
                _ => session.mailsBetween(1, 9),
              }.timeout(const Duration(seconds: 8));
              end = 'done';
            } on MailFault catch (fault) {
              end = fault.problem.name;
            } on Object catch (error) {
              fail('SEED=$number: ${error.runtimeType}');
            }
            ends[end] = (ends[end] ?? 0) + 1;
          }
          session.close();
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, isEmpty);
    expect(ends['done'], greaterThan(rounds ~/ 4), reason: '$ends');
  });
}
