// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(seconds: 90))
library;

import 'dart:async';
import 'dart:convert';

import 'package:enough_mail/enough_mail.dart' hide MailException;
import 'package:mail_libraries_prototype/hostile.dart';
import 'package:mail_libraries_prototype/imap.dart';
import 'package:mail_libraries_prototype/servers.dart';
import 'package:mail_libraries_prototype/smtp.dart';
import 'package:mail_libraries_prototype/wire.dart';
import 'package:test/test.dart';

const marker = 'Marker7391';
const quick = Limits(connect: Duration(seconds: 3), silence: Duration(seconds: 2), whole: Duration(seconds: 6), taking: Duration(seconds: 2));

/// What it fails with. It has to fail within the set time plus two seconds.
Future<String> fault(FutureOr<void> Function() act, [Duration most = const Duration(seconds: 8)]) async {
  final clock = Stopwatch()..start();
  try {
    await act();
    return 'nothing failed';
  } on MailFault catch (fault) {
    expect(clock.elapsed, lessThan(most));
    return fault.problem.name;
  }
}

void main() {
  Future<Fault> server(Map<String, Object?> plan) async {
    final made = await Fault.open(plan);
    addTearDown(made.shut);
    return made;
  }

  group('encryption cannot be weakened', () {
    for (final kind in ['wrongName', 'expired', 'stranger', 'old']) {
      test('certificate or protocol: $kind', () async {
        for (final smtpToo in [false, true]) {
          final plan = smtpToo ? smtpPlan('MAIL', '250 fine\r\n') : imapPlan('{tag} OK done\r\n');
          final made = await server({...plan, 'tls': kind});
          final heard = await fault(() async => smtpToo
              ? (await smtp('$marker@example.org', at: made.port, word: marker)).close()
              : (await imap('$marker@example.org', at: made.port, word: marker)).close());
          expect(heard, 'untrusted');
          expect([for (final r in await made.records()) r['received']], everyElement(0));
        }
      });
      test('the same after STARTTLS: $kind', () async {
        final made = await server({
          'tls': null,
          'greeting': '* OK [CAPABILITY IMAP4rev1 STARTTLS] hello\r\n',
          'script': [
            ['STARTTLS', [{'tls': kind, 'start': '{tag} OK begin\r\n'}]],
            ['LOGIN', '{tag} OK done\r\n'],
          ],
        });
        expect(await fault(() => imap('$marker@example.org', at: made.port, word: marker, encryption: Encryption.startTls)), 'untrusted');
        expect((await made.records()).single['heard'], 's STARTTLS\r\n');
      });
    }

    final imapAnswers = <String, Object>{
      'a greeting without it': '{tag} BAD unknown\r\n',
      'a refusal': '{tag} NO not now\r\n',
      'silence': <Object>[],
      'words put in before the encryption': [{'tls': true, 'start': '{tag} OK begin\r\n', 'also': '* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n'}],
      'the end': [{'close': true}],
    };
    for (final MapEntry(key: name, value: answer) in imapAnswers.entries) {
      test('STARTTLS of IMAP answered with $name', () async {
        final made = await server({
          'tls': null,
          'greeting': '* OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] hello\r\n',
          'script': [['STARTTLS', answer], ['.', '{tag} OK done\r\n']],
        });
        expect(await fault(() => imap('$marker@example.org', at: made.port, word: marker, encryption: Encryption.startTls, limits: quick)),
            {'silence': 'silent', 'the end': 'lost'}[name] ?? 'noEncryption');
        expect((await made.records()).single['heard'], isNot(contains(marker)));
      });
    }

    test('PREAUTH does not go round it', () async {
      final made = await server({'tls': null, 'greeting': '* PREAUTH welcome\r\n', 'script': [['.', '{tag} OK done\r\n']]});
      expect(await fault(() => imap(marker, at: made.port, word: marker, encryption: Encryption.startTls)), 'noEncryption');
      expect((await made.records()).single['received'], 0);
    });

    for (final (name, answer) in [
      ('a refusal', '454 not now\r\n'),
      ('unknown', '502 what\r\n'),
      ('words put in', [{'tls': true, 'start': '220 begin\r\n', 'also': '250 AUTH PLAIN\r\n'}]),
    ]) {
      test('STARTTLS of SMTP answered with $name', () async {
        final made = await server({
          'tls': null,
          'greeting': '220 hello\r\n',
          'script': [['^EHLO', '250-example.org\r\n250 AUTH PLAIN\r\n'], ['STARTTLS', answer], ['.', '235 fine\r\n']],
        });
        expect(await fault(() => smtp('$marker@example.org', at: made.port, word: marker, encryption: Encryption.startTls)),
            anyOf('noEncryption', 'untrusted'));
        expect((await made.records()).single['heard'], 'EHLO [127.0.0.1]\r\nSTARTTLS\r\n');
      });
    }

    test('a port that expects encryption at once, and one that does not', () async {
      expect(await fault(() => imap('anna@example.org', at: port('IMAP'))), 'untrusted');
      expect(await fault(() => imap('anna@example.org', at: port('IMAPS'), encryption: Encryption.startTls, limits: quick)),
          anyOf('silent', 'lost', 'noEncryption'));
    });
  });

  group('every call ends', () {
    final silences = <String, Map<String, Object?>>{
      'no greeting': {'greeting': <Object>[], 'script': <Object>[]},
      'no encryption': {'tls': null, 'greeting': <Object>[], 'script': <Object>[]},
      'half a greeting': {'greeting': '* OK hel', 'script': <Object>[]},
      'no answer to the password': {'greeting': '* OK hello\r\n', 'script': <Object>[]},
      'no answer to a command': imapPlan(<Object>[]),
      'half an answer': imapPlan('* 1 FETCH (UID 1 FLAGS ('),
      'half a literal': imapPlan('* 1 FETCH (UID 1 BODY[] {100}\r\nabc'),
      'a byte now and then': imapPlan([for (var i = 0; i < 100; i++) ...['* OK still here\r\n', {'sleep': .5}]]),
      'the wrong name of the command': imapPlan('zz OK done\r\n'),
      'a farewell': imapPlan(['* BYE so long\r\n', {'sleep': 60}]),
    };
    for (final MapEntry(key: name, value: plan) in silences.entries) {
      test(name, () async {
        final made = await server(plan);
        expect(await fault(() async {
          final session = await imap('anna@example.org', at: made.port, limits: quick);
          await session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID FLAGS)'));
        }), name == 'the wrong name of the command' ? 'unreadable' : anyOf('silent', 'untrusted', 'lost'));
      });
    }
    for (final at in ['greeting', 'EHLO', 'AUTH', 'MAIL', 'RCPT', 'DATA', r'\.$']) {
      test('SMTP is silent at $at', () async {
        final made = await server(smtpPlan(at, <Object>[]));
        Sending? sending;
        final heard = await fault(() async {
          final session = await smtp('anna@example.org', at: made.port, limits: quick);
          final (result, problem) = await session.send(invented('x'), from: 'a@example.org', to: ['b@example.org']);
          sending = result;
          throw problem!;
        });
        expect(heard, 'silent');
        if (!['greeting', 'EHLO', 'AUTH'].contains(at)) expect(sending, at == r'\.$' ? Sending.unknown : Sending.notSent);
      });
    }

    test('SMTP, and the words before the encryption, are bounded too', () async {
      for (final at in ['greeting', 'EHLO', 'AUTH', 'MAIL', r'\.$']) {
        for (final endless in ['a', '250-more\r\n', '250 done\r\n']) {
          final made = await Fault.open(smtpPlan(at, [{'repeat': endless}]));
          final heard = await fault(() async {
            final session = await smtp('anna@example.org', at: made.port, limits: quick);
            final (sending, problem) = await session.send(invented('x'), from: 'a@example.org', to: ['b@example.org']);
            // One answer to the whole mail is fair, whatever comes after it.
            expect(sending == Sending.sent, at == r'\.$' && endless == '250 done\r\n');
            await Future<void>.delayed(const Duration(milliseconds: 100));
            throw problem ?? (await session.send(invented('y'), from: 'a@example.org', to: ['b@example.org'])).$2!;
          });
          expect(heard, anyOf('tooMuch', 'unreadable', 'refused'), reason: '$at, $endless');
          expect((await made.records()).single['sent'], lessThan(20000000));
          await made.shut();
        }
      }
      final before = await server({'tls': null, 'greeting': [{'repeat': 'a'}], 'script': <Object>[]});
      expect(await fault(() => imap('anna@example.org', at: before.port, encryption: Encryption.startTls)), 'tooMuch');
    });

    test('250 for DATA does not mean that the mail was sent', () async {
      final made = await server({
        'greeting': '220 hello\r\n',
        'script': [...smtpStart, ['.', '250 fine\r\n']],
      });
      final session = await smtp('anna@example.org', at: made.port);
      expect((await session.send(invented('x'), from: 'a@example.org', to: ['b@example.org'])).$1, Sending.notSent);
      expect((await made.records()).single['heard'], isNot(contains('Hello')));
      session.close();
    });

    test('giving up takes less than a second, and the next connection works', () async {
      final made = await server(imapPlan(<Object>[]));
      final session = await imap('anna@example.org', at: made.port);
      final running = fault(() => session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID)')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final clock = Stopwatch()..start();
      session.close();
      expect(await running, 'cancelled');
      expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
      expect(await fault(() => session.run((c) => c.noop())), 'cancelled');
      await (await imap('anna@example.org')).leave();
    });
  });

  group('an answer that cannot be read is not skipped', () {
    final wrong = <String, String>{
      'a UID that is no number': '* 1 FETCH (UID x FLAGS (\\Seen))\r\n{tag} OK done\r\n',
      'a bracket is missing': '* 1 FETCH (UID 1 FLAGS (\\Seen)\r\n{tag} OK done\r\n',
      'a bracket too many': '* 1 FETCH (UID 1 FLAGS (\\Seen)))\r\n{tag} OK done\r\n',
      'a MODSEQ that is no number': '* 1 FETCH (UID 1 MODSEQ (abc) FLAGS (\\Seen))\r\n{tag} OK done\r\n',
      'VANISHED with words': '* VANISHED (EARLIER) one\r\n{tag} OK done\r\n',
      'flags without brackets': '* 1 FETCH (UID 1 FLAGS \\Seen)\r\n{tag} OK done\r\n',
      'an open quote': '* 1 FETCH (UID 1 ENVELOPE ("a NIL))\r\n{tag} OK done\r\n',
    };
    for (final MapEntry(key: name, value: answer) in wrong.entries) {
      test(name, () async {
        final made = await server(imapPlan(answer));
        final session = await imap('anna@example.org', at: made.port, limits: quick);
        final heard = await fault(() async {
          final result = await session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID FLAGS)'));
          print('$name -> ${[for (final m in result.messages) (m.uid, m.flags, m.modSequence, m.envelope?.subject)]}');
        });
        expect(heard, 'unreadable');
      });
    }
  });

  test('short literals side by side, an unknown answer and a change without a UID do no harm', () async {
    final made = await server(imapPlan('* 1 FETCH (UID 1 ENVELOPE ({3}\r\nabc {5}\r\nhello {0}\r\n NIL NIL NIL NIL NIL NIL NIL NIL))\r\n'
        '* 1 FETCHED (UID 1)\r\n* 2 FETCH (FLAGS (\\Seen))\r\n{tag} OK done\r\n'));
    final session = await imap('anna@example.org', at: made.port);
    final result = await session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID ENVELOPE)'));
    expect([for (final m in result.messages) (m.uid, m.envelope?.subject)], [(1, 'hello'), (null, null)]);
    session.close();
  });

  test('nothing of a person is printed or told', () async {
    final printed = <String>[];
    final told = <String>[];
    Future<void> attempt(FutureOr<void> Function() act) async {
      try {
        await act();
      } on Object catch (error, stack) {
        told.add('$error\n$stack');
      }
    }

    await runZoned(() async {
      const who = '$marker@example.org';
      final mail = invented(marker, from: who, to: who).replaceFirst('text/plain', 'text/plain; name="$marker.txt"');
      for (final answer in [
        '* 1 FETCH (UID 1 ENVELOPE ("$marker" "$marker" ((NIL NIL "$marker" "x")))\r\n{tag} OK done\r\n',
        '* 1 FETCH (UID 1 $marker $marker)\r\n{tag} OK done\r\n',
        '* LIST () "/" "$marker\r\n{tag} NO $marker is bad\r\n',
        '* 1 FETCH (UID 1 INTERNALDATE "$marker" ENVELOPE ("$marker" "=?x?B?$marker?=" NIL NIL NIL NIL NIL NIL NIL NIL))\r\n{tag} NO [$marker] $marker\r\n',
        '{tag} BAD $marker\r\n',
      ]) {
        final made = await Fault.open(imapPlan(answer));
        await attempt(() async {
          final session = await imap(who, at: made.port, word: marker, limits: quick);
          await attempt(() => session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID)')));
          await attempt(() => session.createFolder(marker));
        });
        await made.shut();
      }
      await attempt(() => imap(who, word: marker));
      await attempt(() => smtp(who, word: marker));
      await attempt(() => ImapSession.open(host, port('IMAPS'), trusted: trusted, signIn: (c) => c.authenticateWithOAuth2(who, marker)));
      final session = await smtp(who);
      for (final to in ['nobody@example.org', '$marker<x>', '$marker@elsewhere.test']) {
        final (_, fault) = await session.send(mail, from: who, to: [to]);
        told.add('$fault');
      }
      session.close();
    }, zoneSpecification: ZoneSpecification(print: (_, _, _, line) => printed.add(line)));
    expect(told.length, greaterThan(10));
    expect(printed, isEmpty);
    expect(told.where((t) => t.contains(marker) || t.contains(base64.encode(utf8.encode(marker)).substring(0, 8))), isEmpty);
    expect(told.where((t) => t.contains(password)), isEmpty);
  });
}
