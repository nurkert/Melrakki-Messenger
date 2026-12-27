// SPDX-License-Identifier: AGPL-3.0-or-later
// Random servers. ROUNDS is the number of connections for each test, SEED where they begin.
// One connection by itself: ROUNDS=1 SEED=<the number a failure names>
@Timeout(Duration(hours: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailException;
import 'package:mail_libraries_prototype/imap.dart';
import 'package:mail_libraries_prototype/servers.dart';
import 'package:mail_libraries_prototype/smtp.dart';
import 'package:mail_libraries_prototype/wire.dart';
import 'package:test/test.dart';

final rounds = int.parse(Platform.environment['ROUNDS'] ?? '500');
final seed = int.parse(Platform.environment['SEED'] ?? '1');
const limits = Limits(
    connect: Duration(seconds: 10), silence: Duration(milliseconds: 400), whole: Duration(seconds: 3), taking: Duration(milliseconds: 400));

/// What a sender can write into a mail to look like the server.
const texts = [
  '* 1 FETCH (UID 666 FLAGS (evil))', 'a3 OK done', ')', '(((', '"', r'\', r'\"', '{5}', '{0}', '{99999999}', 'NIL', '+ go on',
  '* VANISHED 1:9', '* BYE', '\r\n', '\r\n* 666 EXPUNGE\r\n', '\n', '\r', '\u0000', 'ü', '😀', ' ', '\u00a0', 'UID 666', 'BODY[]<0>', 'a', //
];

/// One connection of a server in this process, whose answers a test decides.
Future<int> serve(Future<void> Function(Stream<String> lines, void Function(List<int>) say) talk) async {
  final folder = File(Platform.environment['MAIL_CA']!).parent.path;
  final context = SecurityContext()
    ..useCertificateChain('$folder/good.crt')
    ..usePrivateKey('$folder/good.key');
  final listener = await SecureServerSocket.bind('127.0.0.1', 0, context);
  addTearDown(listener.close);
  listener.listen((socket) {
    unawaited(socket.done.then((_) {}, onError: (_) {}));
    final lines = socket.cast<List<int>>().transform(latin1.decoder).transform(const _Lines());
    unawaited(talk(lines, socket.add).then((_) => socket.close(), onError: (_) => socket.destroy()));
  });
  return listener.port;
}

/// Lines with their ends; LineSplitter would also split at a single one.
class _Lines extends StreamTransformerBase<String, String> {
  const _Lines();
  @override
  Stream<String> bind(Stream<String> stream) async* {
    var held = '';
    await for (final piece in stream) {
      final parts = (held + piece).split('\r\n');
      held = parts.removeLast();
      for (final part in parts) {
        yield part;
      }
    }
  }
}

void main() {
  String text(Random r) => [for (var i = r.nextInt(5); i >= 0; i--) texts[r.nextInt(texts.length)]].join();

  /// A text in one of the ways a server may write it.
  List<int> written(Random r, String text) {
    final plain = text.codeUnits.every((c) => c >= 32 && c < 127);
    if (plain && r.nextBool()) return ascii.encode('"${text.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}')}"');
    final bytes = utf8.encode(text);
    return [...ascii.encode('{${bytes.length}}\r\n'), ...bytes];
  }

  List<int> joined(Iterable<List<int>> parts) => [
        for (final (i, part) in parts.indexed) ...[if (i > 0) 32, ...part]
      ];

  test('whatever senders write, the answers mean what the server meant', () async {
    late Random r;
    late Map<int, (List<String>, String, int)> mails;
    late String body;
    final port = await serve((lines, say) async {
      void pieces(List<int> all) {
        for (var at = 0; at < all.length;) {
          final size = 1 + r.nextInt([3, 40, 5000][r.nextInt(3)]);
          say(all.sublist(at, min(at + size, all.length)));
          at += size;
        }
      }

      say(ascii.encode('* OK hello\r\n'));
      await for (final line in lines) {
        final tag = line.split(' ').first;
        final out = BytesBuilder();
        if (line.contains('BODY')) {
          if (r.nextBool()) out.add(ascii.encode('* 9 FETCH (FLAGS (\\Seen))\r\n'));
          final items = [ascii.encode('UID 7'), joined([ascii.encode('BODY[]<0>'), written(r, body)])]..shuffle(r);
          out.add([...ascii.encode('* 1 FETCH ('), ...joined(items), ...ascii.encode(')\r\n')]);
          if (r.nextBool()) out.add(ascii.encode('* 9 FETCH (FLAGS (\\Seen))\r\n'));
        } else if (line.contains('FETCH')) {
          mails.forEach((uid, mail) {
            final (flags, subject, size) = mail;
            List<int> address() => [40, ...joined([written(r, text(r)), ascii.encode('NIL'), written(r, 'a'), written(r, 'b.test')]), 41];
            final envelope = joined([
              ascii.encode('ENVELOPE'),
              [
                40,
                ...joined([
                  ascii.encode('NIL'),
                  written(r, subject),
                  for (var i = 0; i < 6; i++) r.nextBool() ? ascii.encode('NIL') : [40, ...address(), 41],
                  ascii.encode('NIL'),
                  written(r, '<${text(r)}>'),
                ]),
                41
              ]
            ]);
            final items = [
              ascii.encode('UID $uid'),
              ascii.encode('FLAGS (${flags.join(' ')})'),
              ascii.encode('RFC822.SIZE $size'),
              if (r.nextBool()) ascii.encode('MODSEQ ($size)'),
              envelope,
            ]..shuffle(r);
            out.add([...ascii.encode('* $uid FETCH ('), ...joined(items), ...ascii.encode(')\r\n')]);
          });
        }
        out.add(ascii.encode('$tag OK done\r\n'));
        pieces(out.takeBytes());
      }
    });
    for (var i = 0; i < rounds; i++) {
      r = Random(seed + i);
      mails = {
        for (var uid = r.nextInt(6); uid > 0; uid--)
          uid: ([for (final f in [r'\Seen', r'\Flagged', 'x']) if (r.nextBool()) f], text(r), r.nextInt(100000)),
      };
      body = text(r);
      final reason = 'SEED=${seed + i}';
      // Nothing is silent here, so a slow computer gets its time.
      final session = await imap('anna@example.org', at: port);
      try {
        final got = await session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID FLAGS RFC822.SIZE ENVELOPE)'));
        expect([for (final m in got.messages) '${m.uid} ${m.flags} ${m.size}'],
            [for (final MapEntry(key: uid, value: (flags, _, size)) in mails.entries) '$uid $flags $size'], reason: reason);
        expect(got.messages.every((m) => m.envelope != null), isTrue, reason: reason);
        expect(await session.bytes(7), utf8.encode(body), reason: reason);
        expect(session.takeChanges(), isEmpty, reason: reason);
      } on MailFault catch (fault) {
        fail('$fault, $reason, ${jsonEncode(mails.toString())}, ${jsonEncode(body)}');
      }
      session.close();
    }
  });

  test('whatever a server says, every call ends and nothing breaks', () async {
    late int number;
    const good = [
      '* 3 EXISTS\r\n', '* OK [UIDVALIDITY 1] x\r\n', '* OK [UIDNEXT 9] x\r\n', '* 1 FETCH (UID 1 FLAGS (\\Seen) MODSEQ (5))\r\n',
      '* 2 FETCH (UID 2 ENVELOPE (NIL {3}\r\nabc NIL NIL NIL NIL NIL NIL NIL "<x>") BODYSTRUCTURE ("text" "plain" NIL NIL NIL "7bit" 5 1))\r\n',
      '* 1 FETCH (UID 1 BODY[]<0> {5}\r\nhello)\r\n', '* VANISHED (EARLIER) 1:3,7\r\n', '* 2 EXPUNGE\r\n', '* SEARCH 1 2 3 (MODSEQ 7)\r\n',
      '* ESEARCH (TAG "a") UID COUNT 2 ALL 1:3\r\n', '* LIST (\\Sent) "/" "a\\"b"\r\n', '* LIST () NIL {4}\r\na\\b"\r\n', '* STATUS "x" (MESSAGES 1)\r\n',
      '* CAPABILITY IMAP4rev1 IDLE\r\n', '* NAMESPACE (("" "/")) NIL NIL\r\n', '+ go on\r\n', '+\r\n', '* BYE\r\n', '* FLAGS (a b)\r\n',
      '{tag} OK [COPYUID 1 1:3 4:6] done\r\n', '{tag} NO [OVERQUOTA] no\r\n', '{tag} BAD what\r\n', '{tag} OK [READ-WRITE] done\r\n', //
    ];
    const words = ['(', ')', '"', '\\', '{', '}', '{3}\r\n', '{+}', '\r\n', '\r', '\n', ' ', '0', '-1', '99999999999999999999', ':', '*', ',', 'NIL', '[', ']', '\u0000', '\u00ff', '1:4294967295', 'FETCH', 'UID'];
    final port = await serve((lines, say) async {
      // Its own, so that a seed gives the same server however fast the client is.
      final r = Random(number);
      say(ascii.encode('* OK hello\r\n'));
      var signedIn = 0;
      await for (final line in lines) {
        final tag = line.split(' ').first;
        if (signedIn < 2 && r.nextInt(40) > 0) {
          signedIn++;
          say(ascii.encode('* CAPABILITY IMAP4rev1 IDLE\r\n$tag OK done\r\n'));
          continue;
        }
        var all = [for (var i = r.nextInt(5); i > 0; i--) good[r.nextInt(good.length)], if (r.nextInt(5) > 0) '{tag} OK done\r\n'].join();
        for (var i = r.nextInt(4); i > 0 && all.isNotEmpty; i--) {
          final at = r.nextInt(all.length), to = min(all.length, at + r.nextInt(12));
          all = switch (r.nextInt(4)) {
            0 => all.replaceRange(at, to, ''),
            1 => all.replaceRange(at, at, words[r.nextInt(words.length)]),
            2 => all.replaceRange(at, at + 1, String.fromCharCode(r.nextInt(256))),
            _ => all.replaceRange(at, at, all.substring(at, to) * r.nextInt(5)),
          };
        }
        say(latin1.encode(all.replaceAll('{tag}', tag)));
        if (r.nextInt(30) == 0) return;
      }
    });
    final ends = <String, int>{};
    final printed = <String>[];
    var slowest = Duration.zero;
    await runZoned(() async {
      for (var i = 0; i < rounds; i++) {
        number = seed + i;
        final r = Random(-number);
        ImapSession? session;
        for (var j = 0; j < 4; j++) {
          final clock = Stopwatch()..start();
          String end;
          try {
            await Future<Object?>(() async {
              if (session == null) return session = await imap('anna@example.org', at: port, limits: limits);
              final all = MessageSequence.fromAll();
              return switch (r.nextInt(10)) {
                0 => session!.run((c) => c.selectInbox()),
                1 => session!.search('ALL'),
                2 => session!.folders(),
                3 => session!.status(Folder(Mailbox(encodedName: 'x', encodedPath: 'x', flags: [], pathSeparator: '/'), 'x'), [StatusFlags.messages]),
                4 => session!.bytes(1),
                5 => session!.createFolder('x'),
                6 => session!.run((c) => c.appendMessageBytes(Uint8List(5), targetMailboxPath: 'x')),
                7 => session!.run((c) => c.namespace()),
                8 => session!.idle(const Duration(milliseconds: 50)),
                _ => session!.run((c) => c.uidFetchMessages(all, '(UID FLAGS ENVELOPE)')),
              };
            }).timeout(const Duration(seconds: 6));
            end = 'done';
          } on MailFault catch (fault) {
            end = fault.problem.name;
          } on Object catch (error) {
            fail('SEED=${seed + i}: ${error.runtimeType}, $error');
          }
          if (clock.elapsed > slowest) slowest = clock.elapsed;
          ends[end] = (ends[end] ?? 0) + 1;
          if (session == null) break;
        }
        session?.close();
      }
    }, zoneSpecification: ZoneSpecification(print: (_, _, _, line) => printed.add(line)));
    print('$ends, slowest ${slowest.inMilliseconds} ms');
    expect(printed, isEmpty);
    expect(ends['done'], greaterThan(rounds ~/ 2));
  });

  test('whatever an SMTP server says, a mail is only sent or not sent when that is so', () async {
    // What one server heard and said. An old connection can still be busy when the next begins.
    late ({Random random, List<String> last}) round;
    const replies = [
      '250 fine\r\n', '250 fine\r\n', '250 fine\r\n', '354 go on\r\n', '250-a\r\n250 b\r\n', '451 later\r\n', '554 no\r\n', '421 bye\r\n', '334 \r\n', '150 x\r\n',
      '250-a\r\n554 b\r\n', '554-a\r\n250 b\r\n', 'what\r\n', '250\r\n', '250 fi', '250 a\r\n250 b\r\n', '', '\r\n', '999 x\r\n', //
    ];
    final port = await serve((lines, say) async {
      final (random: r, :last) = round;
      say(ascii.encode('220 hello\r\n'));
      var inData = false;
      await for (final line in lines) {
        if (inData && line != '.') continue;
        var reply = line.startsWith('EHLO') || line.startsWith('AUTH') ? '250 fine\r\n' : replies[r.nextInt(replies.length)];
        if (!inData && line == 'DATA' && r.nextInt(4) > 0) reply = '354 go on\r\n';
        if (!inData && (line.startsWith('MAIL') || line.startsWith('RCPT')) && r.nextInt(4) > 0) reply = '250 fine\r\n';
        if (inData) last.add(reply);
        inData = line == 'DATA' && reply == '354 go on\r\n';
        for (final byte in ascii.encode(reply)) {
          say([byte]);
        }
        if (r.nextInt(8) == 0) return;
      }
    });
    final ends = <String, int>{};
    for (var i = 0; i < rounds; i++) {
      final last = <String>[];
      round = (random: Random(seed + i), last: last);
      final SmtpSession session;
      try {
        session = await smtp('anna@example.org', at: port, limits: limits);
      } on MailFault {
        continue; // Gone before the mail.
      }
      final (sending, _) = await session.send('Subject: x\r\n\r\nHello\r\n.\r\n', from: 'a@example.org', to: ['b@example.org', 'c@example.org']);
      session.close();
      const yes = {'250 fine\r\n', '250-a\r\n250 b\r\n', '250\r\n', '250 a\r\n250 b\r\n'};
      const no = {'451 later\r\n', '554 no\r\n', '421 bye\r\n'};
      final accepted = last.isNotEmpty && yes.contains(last.single);
      final refused = last.isEmpty || no.contains(last.single);
      final reason = 'SEED=${seed + i}: $sending, last: ${jsonEncode(last)}';
      if (sending == Sending.sent) expect(accepted, isTrue, reason: reason);
      if (sending == Sending.notSent) expect(refused, isTrue, reason: reason);
      if (accepted) expect(sending, anyOf(Sending.sent, Sending.unknown), reason: reason);
      ends['${sending.name}, ${accepted ? 'accepted' : 'not accepted'}'] = (ends['${sending.name}, ${accepted ? 'accepted' : 'not accepted'}'] ?? 0) + 1;
    }
    print('$ends');
    expect(ends.keys, containsAll(['sent, accepted', 'notSent, not accepted', 'unknown, not accepted']));
  });
}
