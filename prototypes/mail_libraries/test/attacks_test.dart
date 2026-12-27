// SPDX-License-Identifier: AGPL-3.0-or-later
// Written by the reviewer to break the layer: what stays within its limits, comes at the wrong
// time, or looks different to enough_mail than to us.
@Timeout(Duration(seconds: 120))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailException;
import 'package:mail_libraries_prototype/hostile.dart';
import 'package:mail_libraries_prototype/imap.dart';
import 'package:mail_libraries_prototype/servers.dart';
import 'package:mail_libraries_prototype/smtp.dart';
import 'package:mail_libraries_prototype/wire.dart';
import 'package:test/test.dart';

const quick = Limits(connect: Duration(seconds: 3), silence: Duration(seconds: 2), whole: Duration(seconds: 30), taking: Duration(seconds: 2));

void main() {
  Future<Fault> server(Map<String, Object?> plan) async {
    final made = await Fault.open(plan);
    addTearDown(made.shut);
    return made;
  }

  Map<String, Object?> script(List<Object?> more) => {
        'greeting': '* OK hello\r\n',
        'script': [...imapStart, ...more, [r'^\S+ LIST', '* LIST () "/" INBOX\r\n{tag} OK done\r\n']],
      };
  const selected = [r'^\S+ SELECT', '* 3 EXISTS\r\n* OK [UIDVALIDITY 1] x\r\n* OK [UIDNEXT 9] x\r\n{tag} OK [READ-WRITE] done\r\n'];

  Future<ImapSession> connect(Map<String, Object?> plan, {Limits limits = quick, bool select = false}) async {
    final session = await imap('anna@example.org', at: (await server(plan)).port, limits: limits);
    addTearDown(session.close);
    if (select) await session.run((c) => c.selectInbox());
    return session;
  }

  Future<String> outcome(Future<Object?> Function() act) async {
    try {
      return 'done: ${await act()}';
    } on MailFault catch (fault) {
      return fault.problem.name;
    }
  }

  Future<FetchImapResult> fetch(ImapSession session) =>
      session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID ENVELOPE)'));

  group('within the limits', () {
    // Everything here ends as it should, so no limit is passed; it must not be dear either.
    final dear = <String, Object?>{
      'empty literals alone on their lines': ['* 1 FETCH (UID 1 ENVELOPE (', {'repeat': ' {0}\r\n', 'times': 1900}, '))\r\n{tag} OK done\r\n'],
      'empty literals behind a word': ['* 1 FETCH (UID 1 ENVELOPE (', {'repeat': 'a {0}\r\n', 'times': 1900}, '))\r\n{tag} OK done\r\n'],
      'one long line of flags': ['* 1 FETCH (UID 1 FLAGS (a', {'repeat': ' abc', 'times': 250000}, '))\r\n{tag} OK done\r\n'],
      'a quoted text of 1 MB': ['* 1 FETCH (UID 1 BODY[]<0> "', {'repeat': 'a', 'times': 1000000}, '")\r\n{tag} OK done\r\n'],
      'escapes of 1 MB': ['* 1 FETCH (UID 1 ENVELOPE ("', {'repeat': r'\"', 'times': 500000}, '"))\r\n{tag} OK done\r\n'],
      'STATUS of 1 MB': ['* STATUS a (', {'repeat': 'A 1 ', 'times': 140000}, ')\r\n{tag} OK done\r\n'],
      'STATUS of 1 MB that is wrong': ['* STATUS a (', {'repeat': 'A 1 ', 'times': 140000}, '!\r\n{tag} OK done\r\n'],
      'VANISHED of 1 MB': ['* VANISHED (EARLIER) 1', {'repeat': ',1', 'times': 500000}, '\r\n{tag} OK done\r\n'],
      'VANISHED of 8 MB': [for (var i = 0; i < 7; i++) ...['* VANISHED (EARLIER) 1', {'repeat': ',1', 'times': 500000}, '\r\n'], '{tag} OK done\r\n'],
      'SEARCH of 1 MB': ['* SEARCH', {'repeat': ' 1', 'times': 280000}, '\r\n{tag} OK done\r\n'],
      '19,000 short answers': [{'numbers': '* {n} FETCH (UID {n} FLAGS (\\Seen))\r\n', 'times': 19000}, '{tag} OK done\r\n'],
      '10,000 answers with 4 literals': [
        {'numbers': '* {n} FETCH (UID {n} ENVELOPE ({1}\r\na {1}\r\nb {1}\r\nc {1}\r\nd))\r\n', 'times': 9000}, '{tag} OK done\r\n'
      ],
      'ranges of 16,000,000 in a row': ['* ESEARCH (TAG "a") UID ALL 1:16000000', {'repeat': ',1:16000000', 'times': 20}, '\r\n{tag} OK done\r\n'],
    };
    for (final MapEntry(key: name, value: answer) in dear.entries) {
      test(name, () async {
        final session = await connect(script([[r'^\S+ UID', answer]]), limits: const Limits());
        // The longest time in which nothing else could run, such as a time limit or the interface.
        final clock = Stopwatch()..start();
        var longest = Duration.zero;
        final tick = Timer.periodic(const Duration(milliseconds: 1), (_) {
          if (clock.elapsed > longest) longest = clock.elapsed;
          clock.reset();
        });
        final memory = ProcessInfo.currentRss;
        final heard = await outcome(() => name.startsWith('SEARCH') || name.startsWith('ranges')
            ? session.run((c) => c.uidSearchMessages(searchCriteria: 'ALL')).then((r) => r.matchingSequence?.toList().length)
            : name.startsWith('a quoted text') ? session.bytes(1, length: 1 << 20).then((b) => b?.length) : fetch(session).then((r) => r.messages.length));
        await Future<void>.delayed(const Duration(milliseconds: 5));
        tick.cancel();
        final more = (ProcessInfo.currentRss - memory) ~/ 1000000;
        print('$name: $heard, stood still for ${longest.inMilliseconds} ms, $more MB');
        expect(longest, lessThan(const Duration(seconds: 2)));
      });
    }
  });

  group('left at the limit, not when the server is done', () {
    // Each server falls silent after what is too much; who waited for more would end as "silent".
    final much = <String, Object>{
      'a literal of 3 MB': '* 1 FETCH (UID 1 BODY[] {3000000}\r\n',
      '20,001 answers': [{'repeat': '* 1 EXISTS\r\n', 'times': 20001}],
      '2,001 literals': ['* 1 FETCH (UID 1 ENVELOPE (', {'repeat': 'a {0}\r\n', 'times': 2001}],
      '101 brackets': ['* 1 FETCH ', {'repeat': '(', 'times': 101}],
      '300,001 words': ['* 1 FETCH (FLAGS (', {'repeat': 'a ', 'times': 300001}],
      'a line of 2 MB': ['* OK ', {'repeat': 'a', 'times': 2100000}],
      '9 MB in all': [{'repeat': '* OK ${'a' * 1000}\r\n', 'times': 9000}],
    };
    much.forEach((name, answer) => test(name, () async {
          final session = await connect(script([[r'^\S+ UID', answer]]));
          expect(await outcome(() => fetch(session)), 'tooMuch');
        }));

    for (final (name, answer) in [('a line of 65 KB', {'repeat': 'a', 'times': 66000}), ('20,001 lines', {'repeat': '250-a\r\n', 'times': 20001})]) {
      test('SMTP: $name', () async {
        final made = await server(smtpPlan('MAIL', ['250-', answer]));
        final session = await smtp('anna@example.org', at: made.port, limits: quick);
        final (sending, fault) = await session.send('Subject: x\r\n\r\nx', from: 'a@example.org', to: ['b@example.org']);
        expect((sending, fault?.problem), (Sending.notSent, MailProblem.tooMuch));
      });
    }
  });

  group('what enough_mail would read differently', () {
    for (final (name, answer) in [
      ('a space before the star', ' * VANISHED 1:16000000\r\n* SEARCH 1\r\n'),
      ('a tab before the star', '\t* 1 FETCH (UID x FLAGS (\\Seen))\r\n* SEARCH 1\r\n'),
      ('a hard space before the star', '\u00a0* 1 FETCH (UID x FLAGS (\\Seen))\r\n* SEARCH 1\r\n'),
      ('small letters', '* 1 fetch (UID 1 FLAGS (\\Seen))\r\n* SEARCH 1\r\n'),
      ('no SEARCH at all', ''),
      ('SEARCH with a word', '* SEARCH 1 x 3\r\n'),
      ('SEARCH too large', '* SEARCH 1 99999999999999999999 3\r\n'),
      ('OK without a space', '{tag} OK\r\n'),
      ('no such word', '{tag} OKAY done\r\n'),
    ]) {
      test(name, () async {
        final session = await connect(script([[r'^\S+ UID', '$answer{tag} OK done\r\n']]));
        expect(await outcome(() => session.search('ALL')), 'unreadable');
      });
    }

    // The text of a literal belongs to a sender. Read as a line it would be an answer of the server.
    for (final before in ['', ' ', '  ', '\t', '\u00a0']) {
      test('a literal after ${before.length} spaces (${utf8.encode(before)})', () async {
        const text = ')\r\n* BYE ';
        final session = await connect(script([
          [r'^\S+ UID', '* 1 FETCH (UID 1 ENVELOPE ({1}\r\na$before{9}\r\n$text NIL NIL NIL NIL NIL NIL NIL NIL))\r\n{tag} OK done\r\n'],
        ]));
        final heard = await outcome(() => fetch(session).then((r) => [for (final m in r.messages) (m.uid, m.envelope?.subject)]));
        expect(heard, 'done: [(1, $text)]');
      });
    }

    test('a folder whose name comes as a literal', () async {
      final session = await connect(script([
        [r'^\S+ LIST', '* LIST () "/" {10}\r\nback\\slash\r\n* LIST () "/" "a\\\\b"\r\n* LIST () "/" {7}\r\nx\r\nNOOP\r\n{tag} OK done\r\n'],
      ]));
      expect([for (final f in await session.folders()) f.path], [r'back\slash', r'a\b']);
    });
  });

  group('bytes of a mail', () {
    Future<String> bytes(String answer) async {
      final session = await connect(script([[r'^\S+ UID', '$answer{tag} OK done\r\n']]));
      return outcome(() => session.bytes(7, length: 5).then((b) => b == null ? null : latin1.decode(b)));
    }

    test('a change of another mail that comes with them', () async {
      const flags = '* 5 FETCH (FLAGS (\\Seen))\r\n';
      const mail = '* 1 FETCH (UID 7 BODY[]<0> {5}\r\nhello)\r\n';
      expect(await bytes('$mail$flags'), 'done: hello');
      expect(await bytes('$flags$mail'), 'done: hello');
      expect(await bytes(flags), 'done: null');
      expect(await bytes('* 1 FETCH (BODY[]<0> {5}\r\nhello UID 7)\r\n'), 'done: hello');
      expect(await bytes('* 1 FETCH (UID 7 BODY[]<0> "he\\"l")\r\n'), 'done: he"l');
      expect(await bytes('* 1 FETCH (UID 7 BODY[]<0> NIL)\r\n'), 'done: ');
    });

    test('those of another mail, another place, or more than asked', () async {
      expect(await bytes('* 1 FETCH (UID 8 BODY[]<0> {5}\r\nhello)\r\n'), isNot(contains('hello')));
      expect(await bytes('* 1 FETCH (UID 7 BODY[]<3> {5}\r\nhello)\r\n'), 'unreadable');
      expect(await bytes('* 1 FETCH (UID 7 BODY[]<0> {6}\r\nhello!)\r\n'), 'unreadable');
      expect(await bytes('* 1 FETCH (UID 7 BODY[]<0> {5}\r\nhello)\r\n* 1 FETCH (UID 7 BODY[]<0> {5}\r\nother)\r\n'), 'unreadable');
    });
  });

  test('a range that is short to write does not become a long list', () async {
    final session = await connect(
        script([
          selected,
          [r'^\S+ UID MOVE', '{tag} OK [COPYUID 1 1:16000000,1:16000000 1:16000000,1:16000000] done\r\n'],
        ]),
        select: true);
    expect(await outcome(() => session.run((c) => c.uidMove(MessageSequence.fromId(1, isUid: true), targetMailboxPath: 'x'))), 'tooMuch');
  });

  test('nothing gets into a command through a flag, a part or a search', () async {
    final made = await server(script([selected, ['.', '{tag} OK done\r\n']]));
    for (final attempt in <Future<Object?> Function(ImapSession)>[
      (s) => s.run((c) => c.uidStore(MessageSequence.fromId(1, isUid: true), ['x)\r\na9 DELETE Archive'])),
      (s) => s.run((c) => c.uidSearchMessages(searchCriteria: 'TEXT "x\r\na9 DELETE Archive')),
      (s) => s.run((c) => c.uidSearchMessages(searchCriteria: 'TEXT "x\na9 DELETE Archive')),
      (s) => s.bytes(1, part: '1]\r\na9 DELETE Archive'),
      (s) => s.createFolder('x\r\na9 DELETE Archive'),
      (s) => s.run((c) => c.uidMove(MessageSequence.fromId(1, isUid: true), targetMailboxPath: 'x\r\na9 DELETE Archive')),
      (s) => s.run((c) => c.appendMessageBytes(Uint8List(3), targetMailboxPath: 'INBOX', flags: ['x)\r\na9 DELETE Archive'])),
    ]) {
      final session = await imap('anna@example.org', at: made.port, limits: quick);
      await session.run((c) => c.selectInbox());
      await expectLater(attempt(session), throwsA(anything));
      session.close();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final one in await made.records()) {
      expect(one['heard'], isNot(contains('DELETE')));
    }
  });

  group('IDLE', () {
    test('refused', () async {
      final session = await connect(script([selected, [r'^\S+ IDLE', '{tag} NO not here\r\n']]), select: true);
      expect(await outcome(() => session.idle(const Duration(seconds: 1))), 'refused');
      expect(session.isOpen, isFalse);
    });

    test('its end is not answered: silence, not a refusal', () async {
      final session = await connect(script([selected, [r'^\S+ IDLE', '+ idling\r\n']]),
          select: true, limits: const Limits(silence: Duration(seconds: 6)));
      expect(await outcome(() => session.idle(const Duration(milliseconds: 100))), 'silent');
      expect(session.isOpen, isFalse);
    });

    test('no other command goes out meanwhile', () async {
      final session = await connect(script([selected, [r'^\S+ IDLE', '+ idling\r\n']]), select: true);
      final idle = outcome(() => session.idle(const Duration(seconds: 1)));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(() => session.run((c) => c.noop()), throwsStateError);
      session.close();
      expect(await idle, 'cancelled');
    });
  });

  test('the answers of old commands are not kept', () async {
    final session = await connect(
        script([[r'^\S+ UID', ['* 1 FETCH (UID 1 ENVELOPE (NIL "', {'repeat': 'a', 'times': 500000}, '" NIL NIL NIL NIL NIL NIL NIL NIL))\r\n{tag} OK done\r\n']]]),
        limits: const Limits());
    final kept = <WeakReference<FetchImapResult>>[];
    for (var i = 0; i < 60; i++) {
      kept.add(WeakReference(await fetch(session)));
      await Future<void>.delayed(Duration.zero);
    }
    expect(kept.take(30).where((one) => one.target != null).length, lessThan(5));
  });

  test('a slow line is not silence: 12 MB up in more than the time for silence', () async {
    final to = someone('slow');
    final slow = await server({'to': 'smtps', 'slowUp': .03});
    final session = await smtp('anna@example.org', at: slow.port, limits: const Limits(silence: Duration(seconds: 2)));
    addTearDown(session.close);
    final clock = Stopwatch()..start();
    final (sending, fault) = await session.send(invented('large', to: to, body: '${'a' * 70}\r\n' * 170000), from: 'anna@example.org', to: [to]);
    print('$sending, $fault after ${clock.elapsed}');
    expect(clock.elapsed, greaterThan(const Duration(seconds: 4)), reason: 'too fast to show anything');
    expect(sending, Sending.sent);
  });

  test('a reply nobody asked for is not kept for the next question', () async {
    for (final (more, expected) in [('250 fine\r\n', 'unreadable'), ('421 closing\r\n', 'lost')]) {
      final made = await server({
        'greeting': '220 hello\r\n',
        'script': [['^EHLO', '250 AUTH PLAIN\r\n$more'], ['.', '235 fine\r\n']],
      });
      expect(await outcome(() => smtp('anna@example.org', at: made.port, limits: quick)), expected);
    }
  });

  group('what became of a mail', () {
    Future<(Sending, String?, String)> send(Object? mail, Object? data, Object? end,
        {String text = 'Subject: x\r\n\r\nHello\r\n', List<String> to = const ['b@example.org'], Object ehlo = '250-example.org\r\n250 AUTH PLAIN LOGIN\r\n', Limits limits = quick}) async {
      final made = await server({
        'greeting': '220 hello\r\n',
        'script': [
          ['^EHLO', ehlo],
          ['^AUTH', '235 fine\r\n'],
          ['^MAIL', mail ?? '250 fine\r\n'],
          ['^RCPT TO:<no', '550 no\r\n'],
          ['^RCPT', '250 fine\r\n'],
          ['^DATA', data ?? '354 go on\r\n'],
          ['^RSET', '250 fine\r\n'],
          [r'^\.$', end ?? '250 taken\r\n'],
        ],
      });
      final session = await smtp('anna@example.org', at: made.port, limits: limits);
      final (sending, fault) = await session.send(text, from: 'a@example.org', to: to);
      session.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return (sending, fault?.toString(), (await made.records()).single['heard'] as String);
    }

    for (final (name, end, expected) in <(String, Object, Sending)>[
      ('250', '250 taken\r\n', Sending.sent),
      ('250 without a word', '250\r\n', Sending.sent),
      ('250 in two lines', '250-taken\r\n250 as 1\r\n', Sending.sent),
      ('451', '451 later\r\n', Sending.notSent),
      ('554', '554 no\r\n', Sending.notSent),
      ('421', '421 closing\r\n', Sending.notSent),
      ('a second 354', '354 go on\r\n', Sending.unknown),
      ('334', '334 \r\n', Sending.unknown),
      ('150', '150 wait\r\n', Sending.unknown),
      ('999', '999 what\r\n', Sending.unknown),
      ('two codes in one reply', '250-taken\r\n554 no\r\n', Sending.unknown),
      ('two codes the other way', '554-no\r\n250 taken\r\n', Sending.unknown),
      ('no code', 'taken\r\n', Sending.unknown),
      ('half a reply', ['250 tak', {'close': true}], Sending.unknown),
      ('half a refusal', ['554 n', {'reset': true}], Sending.unknown),
      ('nothing, and the end', [{'close': true}], Sending.unknown),
      ('too late', [{'sleep': 4}, '250 taken\r\n'], Sending.unknown),
    ]) {
      test('the mail is answered with $name', () async {
        final (sending, fault, heard) = await send(null, null, end);
        expect(heard, contains('Hello'));
        expect(sending, expected, reason: fault);
      });
    }

    test('DATA is answered with something else', () async {
      for (final data in ['250 fine\r\n', '334 \r\n', '554 no\r\n', '250-354\r\n354 go on\r\n']) {
        final (sending, fault, heard) = await send(null, data, null);
        expect(sending, Sending.notSent, reason: '$data $fault');
        expect(heard, isNot(contains('Hello')));
      }
      expect((await send('354 go on\r\n', null, null)).$1, Sending.notSent);
    });

    test('one of several is refused: nothing goes out', () async {
      final (sending, fault, heard) = await send(null, null, null, to: ['a@example.org', 'no@example.org', 'c@example.org']);
      expect((sending, fault), (Sending.notSent, 'MailFault(refused, 550)'));
      expect(heard, isNot(contains('DATA')));
    });

    test('no line of a mail can be its end, whatever its line ends are', () async {
      for (final end in ['\r\n.\r\n', '\n.\n', '\r.\r', '\n.\r\n', '\r\n.\r', '\r.\r\n', '\r\n.\n']) {
        final (sending, _, heard) = await send(null, null, null, text: 'Subject: x\r\n\r\nHello${end}MAIL FROM:<evil@example.org>\r\n');
        expect(sending, Sending.sent);
        final sent = heard.substring(heard.indexOf('Subject'));
        expect(sent, 'Subject: x\r\n\r\nHello\r\n..\r\nMAIL FROM:<evil@example.org>\r\n.\r\n', reason: jsonEncode(end));
      }
    });

    test('nothing gets into the dialogue through an address', () async {
      for (final to in ['b@example.org>\r\nDATA', 'b@example.org\nDATA', 'b@example.org> SIZE=1', 'b\u0000@example.org', '']) {
        final (sending, _, heard) = await send(null, null, null, to: [to]);
        expect(sending, Sending.notSent);
        expect(heard, isNot(contains('DATA')));
        expect(heard, isNot(contains('RCPT')));
      }
    });

    test('8 bits are announced where the server can take them, and else not sent', () async {
      const text = 'Subject: x\r\n\r\nGrüße Hello\r\n';
      final (sending, _, heard) = await send(null, null, null, text: text, ehlo: '250-example.org\r\n250-8BITMIME\r\n250 AUTH PLAIN\r\n');
      expect(sending, Sending.sent);
      expect(heard, contains('MAIL FROM:<a@example.org> BODY=8BITMIME\r\n'));
      final (other, _, plain) = await send(null, null, null, text: text);
      expect(other, Sending.notSent);
      expect(plain, isNot(contains('MAIL')));
    });

    test('a server may think about a mail for longer than about a command', () async {
      final (sending, fault, _) = await send(null, null, [{'sleep': 3}, '250 taken\r\n'],
          limits: const Limits(silence: Duration(seconds: 1), taking: Duration(seconds: 8)));
      expect(sending, Sending.sent, reason: fault);
    });
  });
}
