// SPDX-License-Identifier: AGPL-3.0-or-later
// Servers that misbehave, and what the layer around enough_mail makes of it.
// The proof in prototypes/mail_libraries has more of them, and random ones.
@Timeout(Duration(seconds: 90))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';

const marker = 'Marker7391';
const quick = ServerLimits(
  connect: Duration(seconds: 3),
  silence: Duration(seconds: 2),
  whole: Duration(seconds: 30),
  taking: Duration(seconds: 2),
);

const _signIn = [
  [r'^\S+ (LOGIN|AUTHENTICATE)', '{tag} OK signed in\r\n'],
  [
    r'^\S+ CAPABILITY',
    '* CAPABILITY IMAP4rev1 IDLE UIDPLUS MOVE\r\n{tag} OK done\r\n',
  ],
];
const _selected = [
  r'^\S+ SELECT',
  '* 3 EXISTS\r\n* OK [UIDVALIDITY 1] x\r\n* OK [UIDNEXT 9] x\r\n'
      '{tag} OK [READ-WRITE] done\r\n',
];

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  Future<Fault> open(Map<String, Object?> plan) async {
    final made = await Fault.open(plan);
    addTearDown(made.shut);
    return made;
  }

  Map<String, Object?> script(List<Object?> more) => {
    'greeting': '* OK hello\r\n',
    'script': [..._signIn, ...more],
  };

  Future<ImapSession> connect(Map<String, Object?> plan) async {
    final session = await imap(
      'anna@example.org',
      at: serverAt((await open(plan)).port),
      limits: quick,
    );
    addTearDown(session.close);
    return session;
  }

  /// What became of it, without any words of the server.
  Future<String> outcome(FutureOr<Object?> Function() act) async {
    final printed = <String>[];
    final clock = Stopwatch()..start();
    try {
      return await runZoned(
        () async => 'done: ${await act()}',
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => printed.add(line),
        ),
      );
    } on MailFault catch (fault) {
      expect('$fault', isNot(contains(marker)));
      return fault.problem.name;
    } finally {
      expect(printed, isEmpty);
      expect(clock.elapsed, lessThan(const Duration(seconds: 12)));
    }
  }

  group('encryption cannot be weakened:', () {
    for (final (kind, expected) in [
      ('wrongName', 'untrusted'),
      ('expired', 'untrusted'),
      ('stranger', 'untrusted'),
      // A server that knows only old versions hangs up, and says no more.
      ('old', 'lost'),
    ]) {
      test('certificate or protocol $kind', () async {
        final made = await open({
          'greeting': '',
          'script': <Object>[],
          'tls': kind,
        });
        final at = serverAt(made.port);
        expect(
          await outcome(() => imap(marker, at: at, word: marker)),
          expected,
        );
        expect(
          await outcome(() => smtp(marker, at: at, word: marker)),
          expected,
        );
        expect([
          for (final one in await made.records()) one['received'],
        ], everyElement(0));
      });

      test('the same after STARTTLS, $kind', () async {
        final made = await open({
          'tls': null,
          'greeting': '* OK hello\r\n',
          'script': [
            [
              'STARTTLS',
              [
                {'tls': kind, 'start': '{tag} OK begin\r\n'},
              ],
            ],
            ['LOGIN', '{tag} OK done\r\n'],
          ],
        });
        final at = serverAt(made.port, security: TransportSecurity.startTls);
        expect(
          await outcome(() => imap(marker, at: at, word: marker)),
          expected,
        );
        expect((await made.records()).single['heard'], 's STARTTLS\r\n');
      });
    }

    final answers = <String, (Object, String)>{
      'is unknown': ('{tag} BAD unknown\r\n', 'noEncryption'),
      'is refused': ('{tag} NO not now\r\n', 'noEncryption'),
      'has no answer': (<Object>[], 'silent'),
      'comes with other words': (
        [
          {
            'tls': true,
            'start': '{tag} OK begin\r\n',
            'also': '* CAPABILITY X\r\n',
          },
        ],
        'noEncryption',
      ),
      'ends the connection': (
        [
          {'close': true},
        ],
        'lost',
      ),
    };
    for (final MapEntry(key: name, value: (answer, expected))
        in answers.entries) {
      test('STARTTLS $name', () async {
        final made = await open({
          'tls': null,
          'greeting': '* OK hello\r\n',
          'script': [
            ['STARTTLS', answer],
            ['.', '{tag} OK done\r\n'],
          ],
        });
        final at = serverAt(made.port, security: TransportSecurity.startTls);
        expect(
          await outcome(
            () => imap(marker, at: at, word: marker, limits: quick),
          ),
          expected,
        );
        expect((await made.records()).single['heard'], isNot(contains(marker)));
      });
    }

    test('STARTTLS of SMTP is refused', () async {
      final made = await open({
        'tls': null,
        'greeting': '220 hello\r\n',
        'script': [
          ['^EHLO', '250-example.org\r\n250 AUTH PLAIN\r\n'],
          ['STARTTLS', '454 not now\r\n'],
          ['.', '235 fine\r\n'],
        ],
      });
      final at = serverAt(made.port, security: TransportSecurity.startTls);
      expect(
        await outcome(() => smtp(marker, at: at, word: marker)),
        'noEncryption',
      );
      expect(
        (await made.records()).single['heard'],
        'EHLO [127.0.0.1]\r\nSTARTTLS\r\n',
      );
    });

    test('PREAUTH does not go round it', () async {
      final made = await open({
        'tls': null,
        'greeting': '* PREAUTH welcome\r\n',
        'script': [
          ['.', '{tag} OK done\r\n'],
        ],
      });
      final at = serverAt(made.port, security: TransportSecurity.startTls);
      expect(
        await outcome(() => imap(marker, at: at, word: marker)),
        'noEncryption',
      );
      expect((await made.records()).single['received'], 0);
    });

    test('a port without any is not taken for a bad certificate', () async {
      expect(
        await outcome(() => imap(marker, at: server('IMAP'), word: marker)),
        'noEncryption',
      );
    });

    for (final security in TransportSecurity.values) {
      test(
        'a server that hangs up in the middle of it, ${security.name}',
        () async {
          // Errors that reach nobody end a test, but only on the way out of it.
          final unheard = <Object>[];
          final ends = <String>{};
          await runZonedGuarded(() async {
            final listener = await ServerSocket.bind('127.0.0.1', 0);
            var rounds = 0;
            listener.listen((socket) {
              final how = rounds++ % 4;
              unawaited(socket.done.then((_) {}, onError: (_) {}));
              if (security == TransportSecurity.startTls) {
                socket.write('* OK hello\r\n');
              }
              socket.listen((bytes) async {
                if (latin1.decode(bytes).contains('STARTTLS')) {
                  return socket.write('s OK begin\r\n');
                }
                // The beginning of an answer that never ends.
                if (how == 1) socket.add([22, 3, 3, 0, 100, 2, 0]);
                if (how == 2) await socket.close();
                if (how == 3) {
                  await Future<void>.delayed(const Duration(milliseconds: 3));
                }
                socket.destroy();
              }, onError: (_) {});
            });
            for (var i = 0; i < 60; i++) {
              final ending = Ending();
              // Some give up themselves at the same time.
              if (i % 5 == 0) Timer(Duration(milliseconds: i % 7), ending.ask);
              ends.add(
                await outcome(
                  () => imap(
                    marker,
                    at: serverAt(listener.port, security: security),
                    ending: ending,
                  ),
                ),
              );
            }
            await listener.close();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }, (error, _) => unheard.add(error.runtimeType));
          expect(unheard, isEmpty);
          // It is no bad certificate. Nobody has seen one.
          expect(
            ends.difference({'lost', 'unreachable', 'cancelled'}),
            isEmpty,
          );
          expect(ends, contains('lost'));
        },
      );
    }

    test('both servers work with STARTTLS', () async {
      (await imap(
        someone('anna'),
        at: server('IMAP', security: TransportSecurity.startTls),
      )).close();
      (await smtp(
        someone('anna'),
        at: server('SMTP', security: TransportSecurity.startTls),
      )).close();
    });
  });

  group('signing in:', () {
    test('a wrong password, and a name that nobody knows', () async {
      final user = someone('anna');
      expect(await outcome(() => imap(user, word: marker)), 'signInRefused');
      expect(await outcome(() => smtp(user, word: marker)), 'signInRefused');
      final nowhere = MailServer(
        host: 'nobody.invalid',
        port: 993,
        security: TransportSecurity.tls,
      );
      expect(await outcome(() => imap(user, at: nowhere)), 'notFound');
      expect(await outcome(() => imap(user, at: serverAt(1))), 'unreachable');
    });

    for (final (words, expected) in [
      (
        'NO [ALERT] Application-specific password required',
        'appPasswordNeeded',
      ),
      ('NO [AUTHENTICATIONFAILED] $marker', 'signInRefused'),
      ('NO [UNAVAILABLE] $marker', 'refused'),
      ('NO [LIMIT] too many', 'refused'),
    ]) {
      test(words, () async {
        final made = await open({
          'greeting': '* OK hello\r\n',
          'script': [
            ['LOGIN', '{tag} $words\r\n'],
          ],
        });
        expect(
          await outcome(() => imap(marker, at: serverAt(made.port), word: 'x')),
          expected,
        );
      });
    }

    for (final (answer, expected) in [
      (
        '534-5.7.9 Application-specific password required.\r\n534 5.7.9 x\r\n',
        'appPasswordNeeded',
      ),
      ('535 $marker\r\n', 'signInRefused'),
      ('454 later\r\n', 'refused'),
    ]) {
      test('SMTP: ${answer.substring(0, 5)}', () async {
        final made = await open({
          'greeting': '220 hello\r\n',
          'script': [
            ['^EHLO', '250-example.org\r\n250 AUTH PLAIN LOGIN\r\n'],
            ['.', answer],
          ],
        });
        expect(
          await outcome(() => smtp(marker, at: serverAt(made.port), word: 'x')),
          expected,
        );
      });
    }

    test('can be given up at once, at every step', () async {
      for (final plan in <Map<String, Object?>>[
        {'tls': null, 'greeting': <Object>[], 'script': <Object>[]},
        {'greeting': <Object>[], 'script': <Object>[]},
        {'greeting': '* OK hello\r\n', 'script': <Object>[]},
      ]) {
        final ending = Ending();
        final at = serverAt((await open(plan)).port);
        final heard = outcome(() => imap(marker, at: at, ending: ending));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final clock = Stopwatch()..start();
        ending.ask();
        expect(await heard, 'cancelled');
        expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
      }
    });
  });

  group('a FETCH', () {
    Future<String> told(Object? answer) async {
      final session = await connect(
        script([
          [r'^\S+ UID', answer],
        ]),
      );
      return outcome(
        () async => [
          for (final mail in await session.mailsBetween(1, 9))
            '${mail.uid} ${mail.flags?.bits} ${mail.size} '
                '${mail.received?.toIso8601String()}',
        ],
      );
    }

    test('is read whatever its order', () async {
      expect(
        await told([
          r'* 1 FETCH (FLAGS (\Seen $Forwarded other) UID 4 RFC822.SIZE 12 '
              'INTERNALDATE " 1-Dec-2026 12:00:00 +0130")\r\n{tag} OK done\r\n',
        ]),
        'done: [4 33 12 2026-12-01T10:30:00.000Z]',
      );
    });

    for (final (name, answer) in [
      ('with a UID that is none', '* 1 FETCH (UID x FLAGS ())'),
      ('with a UID of 0', '* 1 FETCH (UID 0 FLAGS ())'),
      ('with a UID that is too large', '* 1 FETCH (UID 4294967296 FLAGS ())'),
      ('with flags that do not end', r'* 1 FETCH (UID 1 FLAGS (\Seen)'),
      ('with a size that is none', '* 1 FETCH (UID 1 RFC822.SIZE -1)'),
      ('in small letters', '* 1 fetch (UID 1 FLAGS ())'),
    ]) {
      test('$name is not taken for a right one', () async {
        expect(await told('$answer\r\n{tag} OK done\r\n'), 'unreadable');
      });
    }

    final much = <String, Object>{
      'a literal of 3 MB': '* 1 FETCH (UID 1 BODY[] {3000000}\r\n',
      '20,001 answers': [
        {'repeat': '* 1 EXISTS\r\n', 'times': 20001},
      ],
      '101 brackets': [
        '* 1 FETCH ',
        {'repeat': '(', 'times': 101},
      ],
      '300,001 words': [
        '* 1 FETCH (FLAGS (',
        {'repeat': 'a ', 'times': 300001},
      ],
      'answers without end': [
        {'numbers': '* {n} FETCH (UID {n} FLAGS ())\r\n'},
      ],
    };
    much.forEach((name, answer) {
      test('with $name is left at once', () async {
        expect(await told(answer), 'tooMuch');
      });
    });

    for (final (name, answer, expected) in [
      ('no answer', <Object>[], 'silent'),
      ('half an answer', '* 1 FETCH (UID 1 FLAGS (', 'silent'),
      ('a farewell', ['* BYE $marker\r\n'], 'lost'),
      ('the name of another command', 'zz OK done\r\n', 'unreadable'),
      ('a refusal', '{tag} NO $marker\r\n', 'refused'),
    ]) {
      test('with $name ends', () async => expect(await told(answer), expected));
    }
  });

  group('the bytes of a mail', () {
    Future<String> bytes(String answer) async {
      final session = await connect(
        script([
          [r'^\S+ UID', '$answer{tag} OK done\r\n'],
        ]),
      );
      return outcome(() async {
        final found = await session.bytes(7, length: 5);
        return found == null ? null : latin1.decode(found);
      });
    }

    test('are only those that were asked for', () async {
      const other = '* 5 FETCH (FLAGS (\\Seen))\r\n';
      const mail = '* 1 FETCH (UID 7 BODY[]<0> {5}\r\nhello)\r\n';
      expect(await bytes('$mail$other'), 'done: hello');
      expect(await bytes('$other$mail'), 'done: hello');
      expect(await bytes(other), 'done: null');
      expect(
        await bytes('* 1 FETCH (UID 7 BODY[]<0> "he\\"l")\r\n'),
        'done: he"l',
      );
      expect(await bytes('* 1 FETCH (UID 7 BODY[]<0> NIL)\r\n'), 'done: ');
      expect(
        await bytes('* 1 FETCH (UID 8 BODY[]<0> {5}\r\nhello)\r\n'),
        'done: null',
      );
      for (final wrong in [
        '* 1 FETCH (UID 7 BODY[]<3> {5}\r\nhello)\r\n',
        '* 1 FETCH (UID 7 BODY[]<0> {6}\r\nhello!)\r\n',
        '$mail$mail',
      ]) {
        expect(await bytes(wrong), 'unreadable');
      }
    });

    test('of a mail that nobody asked for are not handed on', () async {
      const other = '* 2 FETCH (UID 8 BODY[HEADER]<0> {5}\r\nother)\r\n';
      const mail = '* 1 FETCH (UID 7 BODY[HEADER]<0> {5}\r\nhello)\r\n';
      final session = await connect(
        script([
          [r'^\S+ UID', '$other$mail{tag} OK done\r\n'],
        ]),
      );
      expect((await session.heads([7], longest: 5)).keys, [7]);
    });

    test('that look like answers are none', () async {
      const text = ')\r\n* BYE';
      expect(
        await bytes(
          '* 1 FETCH (UID 7 BODY[]<0> {5}\r\n${text.substring(0, 5)})\r\n',
        ),
        'done: ${text.substring(0, 5)}',
      );
    });
  });

  test('a search without an answer does not make mails look gone', () async {
    for (final answer in ['', '* SEARCH 1 x 3\r\n', ' * SEARCH 1\r\n']) {
      final session = await connect(
        script([
          [r'^\S+ UID', '$answer{tag} OK done\r\n'],
        ]),
      );
      expect(await outcome(() => session.uidsBetween(1, 9)), 'unreadable');
    }
  });

  test('a folder without UIDNEXT is not taken for empty', () async {
    for (final (uid, expected) in [('7', 'done: 8'), ('x', 'unreadable')]) {
      final session = await connect(
        script([
          [
            r'^\S+ SELECT',
            '* 3 EXISTS\r\n* OK [UIDVALIDITY 1] x\r\n{tag} OK done\r\n',
          ],
          [
            r'^\S+ FETCH 3',
            '* 3 FETCH (UID $uid FLAGS ())\r\n{tag} OK done\r\n',
          ],
        ]),
      );
      expect(
        await outcome(() async => (await session.select('INBOX')).uidNext),
        expected,
      );
    }
  });

  test('a server that refuses what it says it can is still of use', () async {
    final made = await open({
      'greeting': '* OK hello\r\n',
      'script': [
        ['LOGIN', '{tag} OK done\r\n'],
        ['CAPABILITY', '* CAPABILITY IMAP4rev1 QRESYNC\r\n{tag} OK done\r\n'],
        ['ENABLE', '{tag} BAD what\r\n'],
      ],
    });
    final session = await imap('a', at: serverAt(made.port), limits: quick);
    addTearDown(session.close);
    expect(session.canResync, isFalse);
  });

  test('a folder without UIDVALIDITY cannot be read', () async {
    final session = await connect(
      script([
        [
          r'^\S+ SELECT',
          '* 3 EXISTS\r\n* OK [UIDNEXT 4] x\r\n{tag} OK done\r\n',
        ],
      ]),
    );
    expect(await outcome(() => session.select('INBOX')), 'unreadable');
  });

  test('folders keep their names and get their roles', () async {
    final session = await connect(
      script([
        [
          r'^\S+ LIST',
          '* LIST () "/" INBOX\r\n'
              '* LIST (\\Sent) "/" {10}\r\nback\\slash\r\n'
              '* LIST (\\Noselect) "/" "a\\\\b"\r\n'
              '* LIST () "/" {7}\r\nx\r\nNOOP\r\n{tag} OK done\r\n',
        ],
      ]),
    );
    expect(
      [
        for (final one in await session.folders())
          (one.path, one.role, one.canOpen),
      ],
      [
        ('INBOX', FolderRole.inbox, true),
        (r'back\slash', FolderRole.sent, true),
        (r'a\b', null, false),
      ],
    );
  });

  test('nothing gets into a command through a name', () async {
    final made = await open(
      script([
        _selected,
        ['.', '{tag} OK done\r\n'],
      ]),
    );
    for (final act in <Future<Object?> Function(ImapSession)>[
      (s) => s.createFolder('x\r\na9 DELETE Archive'),
      (s) => s.move(1, 'x\r\na9 DELETE Archive'),
      (s) => s.uidsWithId('x"\r\na9 DELETE Archive'),
      (s) => s.select('x\r\na9 DELETE Archive'),
    ]) {
      final session = await imap('a', at: serverAt(made.port), limits: quick);
      await session.select('INBOX');
      await expectLater(act(session), throwsA(isA<MailFault>()));
      session.close();
    }
    for (final one in await made.records()) {
      expect(one['heard'], isNot(contains('DELETE')));
    }
  });

  group('IDLE', () {
    test('refused, and without an answer to its end', () async {
      final refused = await connect(
        script([
          _selected,
          [r'^\S+ IDLE', '{tag} NO no\r\n'],
        ]),
      );
      await refused.select('INBOX');
      expect(
        await outcome(() => refused.idle(const Duration(seconds: 1))),
        'refused',
      );
      expect(refused.isOpen, isFalse);
      final mute = await connect(
        script([
          _selected,
          [r'^\S+ IDLE', '+ idling\r\n'],
        ]),
      );
      await mute.select('INBOX');
      expect(
        await outcome(() => mute.idle(const Duration(milliseconds: 100))),
        'silent',
      );
    });

    test('ends at once when the connection is closed', () async {
      final session = await connect(
        script([
          _selected,
          [r'^\S+ IDLE', '+ idling\r\n'],
        ]),
      );
      await session.select('INBOX');
      final idle = outcome(() => session.idle(const Duration(minutes: 1)));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(() => session.ask(), throwsStateError);
      session.close();
      expect(await idle, 'cancelled');
    });
  });

  group('what became of a mail:', () {
    Future<(Sending, String?, String)> send(
      Object? end, {
      Object? data,
      String text = 'Subject: x\r\n\r\nHello\r\n',
      List<String> to = const ['b@example.org'],
    }) async {
      final made = await open({
        'greeting': '220 hello\r\n',
        'script': [
          ['^EHLO', '250-example.org\r\n250 AUTH PLAIN LOGIN\r\n'],
          ['^AUTH', '235 fine\r\n'],
          ['^MAIL', '250 fine\r\n'],
          ['^RCPT TO:<no', '550 no\r\n'],
          ['^RCPT TO:<later', '451 later\r\n'],
          ['^RCPT', '250 fine\r\n'],
          ['^DATA', data ?? '354 go on\r\n'],
          ['^RSET', '250 fine\r\n'],
          [r'^\.$', end ?? '250 taken\r\n'],
        ],
      });
      final session = await smtp(
        'anna',
        at: serverAt(made.port),
        limits: quick,
      );
      final (sending, fault) = await session.send(
        text,
        from: 'a@example.org',
        to: to,
      );
      session.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return (
        sending,
        fault?.toString(),
        (await made.records()).single['heard'] as String,
      );
    }

    for (final (name, end, expected) in <(String, Object, Sending)>[
      ('250', '250 taken\r\n', Sending.sent),
      ('250 in two lines', '250-taken\r\n250 as 1\r\n', Sending.sent),
      ('451', '451 later\r\n', Sending.notSent),
      ('554', '554 no\r\n', Sending.notSent),
      ('a second 354', '354 go on\r\n', Sending.unknown),
      ('150', '150 wait\r\n', Sending.unknown),
      ('two codes', '250-taken\r\n554 no\r\n', Sending.unknown),
      (
        'half a reply',
        [
          '250 tak',
          {'close': true},
        ],
        Sending.unknown,
      ),
      (
        'the end',
        [
          {'close': true},
        ],
        Sending.unknown,
      ),
      (
        'nothing in time',
        [
          {'sleep': 4},
          '250 taken\r\n',
        ],
        Sending.unknown,
      ),
    ]) {
      test('answered with $name', () async {
        final (sending, fault, heard) = await send(end);
        expect(heard, contains('Hello'));
        expect(sending, expected, reason: fault);
      });
    }

    test('a connection that is torn down is noticed at once', () async {
      final made = await open({
        'greeting': '220 hello\r\n',
        'script': [
          ['^EHLO', '250-example.org\r\n250 AUTH PLAIN\r\n'],
          ['^AUTH', '235 fine\r\n'],
          ['^(MAIL|RCPT)', '250 fine\r\n'],
          ['^DATA', '354 go on\r\n'],
          [
            r'^\.$',
            [
              {'reset': true},
            ],
          ],
        ],
      });
      for (var i = 0; i < 30; i++) {
        // With the time that a server has to think about a mail.
        final session = await smtp('anna', at: serverAt(made.port));
        final (sending, _) = await session
            .send(
              'Subject: x\r\n\r\nx',
              from: 'a@example.org',
              to: ['b@example.org'],
            )
            .timeout(const Duration(seconds: 10));
        expect(sending, Sending.unknown);
      }
    });

    test('250 for DATA is no yes to the mail', () async {
      final (sending, _, heard) = await send(null, data: '250 fine\r\n');
      expect(sending, Sending.notSent);
      expect(heard, isNot(contains('Hello')));
    });

    test('one of several is refused, and nothing goes out', () async {
      for (final (who, code) in [('no', '550'), ('later', '451')]) {
        final (sending, fault, heard) = await send(
          null,
          to: ['a@example.org', '$who@example.org', 'c@example.org'],
        );
        expect(sending, Sending.notSent);
        expect(fault, 'MailFault(recipientRefused, $code)');
        expect(heard, isNot(contains('DATA')));
      }
    });

    test('no line of a mail can be its end', () async {
      for (final end in ['\r\n.\r\n', '\n.\n', '\r.\r', '\n.\r\n', '\r\n.\n']) {
        final (sending, _, heard) = await send(
          null,
          text: 'Subject: x\r\n\r\nHello${end}MAIL FROM:<evil@example.org>\r\n',
        );
        expect(sending, Sending.sent);
        expect(
          heard,
          contains('Hello\r\n..\r\nMAIL FROM:<evil@example.org>\r\n.\r\n'),
        );
      }
    });

    test('nothing gets into the dialogue through an address', () async {
      for (final to in ['b@example.org>\r\nDATA', 'b@example.org\nDATA', '']) {
        final (sending, _, heard) = await send(null, to: [to]);
        expect(sending, Sending.notSent);
        expect(heard, isNot(contains('RCPT')));
      }
    });

    test('other letters than ASCII are not sent', () async {
      expect(
        (await send(null, text: 'Subject: ü\r\n\r\n')).$1,
        Sending.notSent,
      );
    });
  });
}
