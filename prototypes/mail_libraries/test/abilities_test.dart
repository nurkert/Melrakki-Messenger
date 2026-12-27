// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailException;
import 'package:mail_libraries_prototype/imap.dart';
import 'package:mail_libraries_prototype/servers.dart';
import 'package:mail_libraries_prototype/smtp.dart';
import 'package:mail_libraries_prototype/wire.dart';
import 'package:test/test.dart';

Matcher fails(MailProblem problem) => throwsA(isA<MailFault>().having((f) => f.problem, 'problem', problem));

void main() {
  group('signing in', () {
    test('with a password that holds quotes, a backslash and umlauts', () async {
      for (final (at, encryption) in [
        (port('IMAPS'), Encryption.atOnce),
        (port('IMAP'), Encryption.startTls),
        (port('OLD_IMAPS'), Encryption.atOnce),
        (port('OLD_IMAP'), Encryption.startTls),
      ]) {
        final session = await imap(someone('sign'), at: at, encryption: encryption);
        expect(session.can('NAMESPACE'), isTrue);
        await session.leave();
      }
      for (final (at, encryption) in [(port('SMTPS'), Encryption.atOnce), (port('SMTP'), Encryption.startTls)]) {
        (await smtp('anna@example.org', at: at, encryption: encryption)).close();
      }
    });

    test('a wrong password fails soon and says so', () async {
      final clock = Stopwatch()..start();
      await expectLater(imap('anna@example.org', word: 'wrong'),
          throwsA(isA<MailFault>().having((f) => '$f', 'text', 'MailFault(signInRefused, AUTHENTICATIONFAILED)')));
      await expectLater(smtp('anna@example.org', word: 'wrong'), fails(MailProblem.signInRefused));
      expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
    });

    for (final way in ['XOAUTH2', 'OAUTHBEARER']) {
      Future<ImapSession> open(String token) => ImapSession.open(host, port('IMAPS'),
          trusted: trusted,
          oauthBearer: way == 'OAUTHBEARER',
          limits: const Limits(silence: Duration(seconds: 8)),
          signIn: (client) => way == 'XOAUTH2'
              ? client.authenticateWithOAuth2('anna@example.org', token)
              : client.authenticateWithOAuthBearer('anna@example.org', token));
      test('IMAP with $way', () async {
        final good = (await control('token', {'user': 'anna@example.org'}) as Map)['token'] as String;
        if (way == 'XOAUTH2') {
          await (await open(good)).leave();
        } else {
          // enough_mail 3.0.0 writes "u=" for the "a=" of the standard. 3.0.2 is repaired by its
          // source; when this fails, the good token works.
          await expectLater(open(good), fails(MailProblem.signInRefused));
        }
        final old = (await control('token', {'user': 'anna@example.org', 'seconds': -3600}) as Map)['token'] as String;
        final clock = Stopwatch()..start();
        await expectLater(open(old), fails(MailProblem.signInRefused));
        expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
      });
    }

    test('SMTP with XOAUTH2', () async {
      Future<SmtpSession> open(String token) => SmtpSession.open(host, port('SMTPS'),
          trusted: trusted, signIn: (client) => client.authenticate('anna@example.org', token, AuthMechanism.xoauth2));
      (await open((await control('token', {'user': 'anna@example.org'}) as Map)['token'] as String)).close();
      await expectLater(open('nonsense'), fails(MailProblem.signInRefused));
    });
  });

  test('folders have a role, and a namespace has a separator', () async {
    final session = await imap(someone('roles'));
    final folders = await session.run((c) => c.listMailboxes(path: '""', recursive: true, selectionOptions: null));
    expect((await session.folders()).length, 6);
    expect({for (final f in folders) f.path: [f.isSent, f.isTrash, f.isJunk, f.isArchive, f.isDrafts].indexOf(true)},
        {'INBOX': -1, 'Sent': 0, 'Trash': 1, 'Junk': 2, 'Archive': 3, 'Drafts': 4});
    final spaces = await session.run((c) => c.namespace());
    expect(spaces!.personal.single.delimiter, '/');
    await session.leave();
  });

  test('folder names survive', () async {
    final session = await imap(someone('names'));
    const names = [
      'Größe', '文件夹', '😀 Party', 'A & B', r'say "hi"', r'back\slash', '100 %', 'a&-b', '&AOQ-', 'Tür/Schlüssel', //
      'x{5}', 'Audit(s)', '*', "it's",
    ];
    Future<Folder> named(String path) async => (await session.folders()).singleWhere((f) => f.path == path);
    for (final name in names) {
      await session.createFolder(name);
      final folder = await named(name);
      await session.run((c) => c.appendMessageBytes(utf8.encode(invented('one')), targetMailbox: folder.box));
      expect((await session.run((c) => c.selectMailbox(folder.box))).messagesExists, 1, reason: name);
      expect(await session.status(folder, [StatusFlags.messages, StatusFlags.uidNext]), {'MESSAGES': 1, 'UIDNEXT': 2}, reason: name);
      await session.run((c) => c.unselectMailbox());
      await session.renameFolder(folder, 'new $name');
      final renamed = await named('new $name');
      expect((await session.run((c) => c.selectMailbox(renamed.box))).messagesExists, 1);
      await session.run((c) => c.unselectMailbox());
    }
    await session.leave();
  });

  // What enough_mail does by itself. When one of these fails, its fault is gone.
  test('faults of enough_mail 3.0.0 with folder names', () async {
    final session = await imap(someone('faults'));
    final quoted = await session.run((c) => c.createMailbox(r'say "hi"'));
    expect(quoted.path, r'say \"hi\"');
    await expectLater(session.run((c) => c.createMailbox('Tür/Schlüssel')), fails(MailProblem.refused));
  });

  test('IDLE tells of a mail, a flag and a removal; MOVE and UIDPLUS name the new UID', () async {
    final user = someone('idle');
    final watching = await imap(user), acting = await imap(user);
    await watching.run((c) => c.enable(['QRESYNC']));
    await watching.run((c) => c.selectInbox());
    await acting.run((c) => c.selectInbox());
    watching.takeChanges();
    Future<List<Change>> during(Future<void> Function() act) async {
      final idle = watching.idle(const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await act();
      await idle;
      return watching.takeChanges();
    }

    final clock = Stopwatch()..start();
    expect(await during(() => append(acting, invented('one'))), contains(isA<Count>().having((c) => c.mails, 'mails', 1)));
    expect(await during(() => acting.run((c) => c.uidStore(MessageSequence.fromId(1, isUid: true), [r'\Seen']))),
        contains(isA<Flagged>().having((f) => (f.uid, f.flags.contains(r'\Seen')), 'flags', (1, true))));
    final moved = await acting.run((c) => c.uidMove(MessageSequence.fromId(1, isUid: true), targetMailboxPath: 'Archive'));
    expect(moved.responseCodeCopyUid?.targetSequence.toList(), [1]);
    expect(await during(() async {}), contains(isA<Vanished>().having((v) => v.uids, 'uids', [(from: 1, to: 1)])));
    expect(clock.elapsed, lessThan(const Duration(seconds: 15)));
    final added = await acting.run((c) => c.appendMessageBytes(utf8.encode(invented('two')), targetMailboxPath: 'Archive'));
    expect(added.responseCodeAppendUid?.targetSequence.toList(), [2]);
    // Only the named mail goes, not every one that is marked as deleted.
    await acting.run((c) => c.selectMailboxByPath('Archive'));
    await acting.run((c) => c.uidStore(MessageSequence.fromIds([1, 2], isUid: true), [r'\Deleted']));
    await acting.run((c) => c.uidExpunge(MessageSequence.fromId(1, isUid: true)));
    final left = await acting.run((c) => c.uidSearchMessages(searchCriteria: 'ALL'));
    expect(left.matchingSequence?.toList(), [2]);
    await watching.leave();
    await acting.leave();
  });

  test('bytes come exactly as they are, also in portions', () async {
    final user = someone('bytes');
    final session = await imap(user);
    // A bare line feed and bytes that are no UTF-8.
    final raw = [...utf8.encode(invented('raw', body: 'a\nb\r\n')), 0xe4, 0xff, 0x0a, for (var i = 0; i < 300000; i++) 65 + i % 26];
    await session.run((c) => c.appendMessageBytes(Uint8List.fromList(raw), targetMailboxPath: 'INBOX'));
    await session.run((c) => c.selectInbox());
    final got = <int>[];
    while (true) {
      final piece = await session.bytes(1, offset: got.length, length: 100000);
      if (piece == null || piece.isEmpty) break;
      got.addAll(piece);
    }
    // Dovecot keeps lines with CRLF.
    expect(latin1.decode(got).replaceAll('\r\n', '\n'), latin1.decode(raw).replaceAll('\r\n', '\n'));
    expect(await session.bytes(99), isNull);
    await session.leave();
  });

  test('a mail sent arrives byte for byte', () async {
    final to = someone('sent');
    final session = await smtp('anna@example.org');
    final mail = invented('dots', to: to, body: '.\r\n.\r\n..two\r\n\r\n.\r\nMAIL FROM:<x@example.org>\r\nGrüße 😀\r\n.');
    expect(await session.send(mail, from: 'anna@example.org', to: [to]), (Sending.sent, null));
    final refused = await session.send(mail, from: 'anna@example.org', to: ['nobody@example.org', to]);
    expect((refused.$1, '${refused.$2}'), (Sending.notSent, 'MailFault(refused, 554)'));
    // The connection is still good, and an address with an umlaut is known by what the server does.
    final umlaut = await session.send(invented('umlaut'), from: 'anna@example.org', to: ['jürgen@example.org']);
    print('to an address with an umlaut: $umlaut');
    expect(umlaut.$1, anyOf(Sending.sent, Sending.notSent));
    session.close();
    final reading = await imap(to);
    var count = 0;
    for (var i = 0; i < 40 && count == 0; i++) {
      count = (await reading.run((c) => c.selectInbox())).messagesExists;
      if (count == 0) await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(count, 1);
    final got = utf8.decode((await reading.bytes(1))!);
    expect(got.substring(got.indexOf('From: ')), '$mail\r\n');
    await reading.leave();
  });
}

