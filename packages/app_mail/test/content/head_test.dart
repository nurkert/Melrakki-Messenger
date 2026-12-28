// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:test/test.dart';

import '../support/reading.dart';

MailHead headOf(String headers) => readHeadOnly(mailOf('$headers\n\n'))!;

void main() {
  group('texts', () {
    test('encoded, not encoded, and folded', () {
      for (final written in [
        'Grüße aus Köln',
        '=?UTF-8?B?R3LDvMOfZQ==?= =?utf-8?q?_aus_K=C3=B6ln?=',
        '=?iso-8859-1?q?Gr=FC=DFe?=\n =?utf-8?q?_aus?= Köln',
        'Grüße\n aus\n\tKöln',
      ]) {
        expect(headOf('Subject: $written').subject, 'Grüße aus Köln');
      }
    });

    test('letters that are no UTF-8 are read as the text of the mail', () {
      String subject(List<int> word, String charset) => (readContent(
        Uint8List.fromList([
          ...ascii.encode('Subject: '),
          ...word,
          ...ascii.encode(
            '\r\nContent-Type: text/plain; charset=$charset\r\n\r\nx',
          ),
        ]),
      ) as MailContent).head.subject;
      expect(subject([0xF0, 0xD2, 0xC9], 'koi8-r'), 'При');
      expect(subject(latin1.encode('Köln'), 'utf-8'), 'Köln');
      expect(subject([0xC4, 0xE3, 0xBA, 0xC3], 'gbk'), '你好');
    });

    test('a subject is one line without anything hidden', () {
      final head = headOf('Subject: =?utf-8?q?a=0D=0ABcc:_b=E2=80=AEc=00?=');
      expect(head.subject, 'a Bcc: bc');
      expect(head.warnings, contains(MailWarning.hiddenCharacters));
      expect(headOf('Subject: ${'x' * 5000}').subject.length, 1000);
    });

    test('dates', () {
      DateTime? date(String written) => headOf('Date: $written').date;
      final ten = DateTime.utc(2026, 12, 1, 9);
      expect(date('Tue, 01 Dec 2026 10:00:00 +0100'), ten);
      expect(date('1 Dec 2026 09:00 GMT (comment)'), ten);
      expect(date('Tue, 01 Dec 26 04:00:00 EST'), ten);
      expect(date('yesterday'), isNull);
      expect(date('Tue, 01 Dec 99999 10:00:00 +0100'), isNull);
    });
  });

  group('who wrote it', () {
    test('one address, as programs write it', () {
      for (final (written, name, address) in [
        ('ann@example.org', '', 'ann@example.org'),
        ('Ann <ann@example.org>', 'Ann', 'ann@example.org'),
        (
          '"Lee, Ann (Shop)" <ann@example.org>',
          'Lee, Ann (Shop)',
          'ann@example.org',
        ),
        ('=?utf-8?q?J=C3=B6rg?= <j@example.org>', 'Jörg', 'j@example.org'),
        ('Jörg <jörg@bücher.example>', 'Jörg', 'jörg@bücher.example'),
        ('"a b"@example.org', '', '"a b"@example.org'),
        ('<ann@example.org>', '', 'ann@example.org'),
        ('Ann\n <ann@example.org>', 'Ann', 'ann@example.org'),
        (
          r'"A \"quoted\" name" <a@example.org>',
          'A "quoted" name',
          'a@example.org',
        ),
      ]) {
        final head = headOf('From: $written');
        expect(head.sender?.address, address, reason: written);
        expect(head.sender?.name, name, reason: written);
        expect(head.warnings, isEmpty, reason: written);
      }
    });

    test('the domain is known in both forms, with its owner', () {
      final sender = headOf('From: A.b@Mail.BÜCHER.co.uk').sender!;
      expect(sender.address, 'A.b@Mail.BÜCHER.co.uk');
      expect(sender.domain.ascii, 'mail.xn--bcher-kva.co.uk');
      expect(sender.domain.unicode, 'mail.bücher.co.uk');
      expect(sender.domain.registrable, 'xn--bcher-kva.co.uk');
      expect(sender.identity, 'A.b@mail.xn--bcher-kva.co.uk');
      expect(
        headOf('From: a@xn--bcher-kva.example').sender!.identity,
        headOf('From: a@bücher.example').sender!.identity,
      );
    });

    test('nobody is the sender where programs differ', () {
      for (final (written, warning) in [
        ('From: a@example.org\nFrom: b@example.net', MailWarning.severalFrom),
        ('From: a@example.org, b@example.net', MailWarning.severalAuthors),
        ('From: evil@example.net (bank@example.com)', MailWarning.brokenFrom),
        ('From: <bank@example.com> <evil@example.net>', MailWarning.brokenFrom),
        ('From: bank@example.com <evil@example.net>', MailWarning.brokenFrom),
        ('From: "bank@example.com', MailWarning.brokenFrom),
        ('From: Bank <bank@example.com', MailWarning.brokenFrom),
        ('From: Bank', MailWarning.brokenFrom),
        ('From: a@b@example.com', MailWarning.brokenFrom),
        ('From: a@-example-.com', MailWarning.brokenFrom),
        ('From: a@exa mple.com', MailWarning.brokenFrom),
        (
          'From: =?utf-8?q?bank=40example.com?= <=?utf-8?q?a?=@example.net>',
          MailWarning.brokenFrom,
        ),
        (
          'From: <=?utf-8?q?bank=40example.com=3E?=@example.net>',
          MailWarning.brokenFrom,
        ),
        ('From: Us: a@example.org;', MailWarning.brokenFrom),
        ('From: a@example.org\u0000.example.net', MailWarning.brokenFrom),
        ('From: a@exam\u200Bple.org', MailWarning.brokenFrom),
        (' From: a@example.org', MailWarning.brokenFrom),
        ('From : a@example.org', MailWarning.brokenFrom),
        ('no colon\n From: a@example.org', MailWarning.brokenFrom),
        (
          'From: a@example.org\nFrom\u0000: b@example.net',
          MailWarning.brokenFrom,
        ),
        ('From: an\u200Cn@example.org', MailWarning.hiddenCharacters),
        ('From:', MailWarning.noFrom),
        ('To: a@example.org', MailWarning.noFrom),
      ]) {
        final head = headOf(written);
        expect(head.sender, isNull, reason: written);
        expect(head.warnings, contains(warning), reason: written);
      }
    });

    test('a name in a comment behind the address', () {
      final head = headOf('From: a@example.org (Anna Berg)');
      expect(head.sender!.address, 'a@example.org');
      expect(head.sender!.name, 'Anna Berg');
      expect(head.warnings, isEmpty);
      for (final odd in ['(b@example.net)', '(a) b@example.net', '(<b>)']) {
        expect(headOf('From: a@example.org $odd').sender, isNull, reason: odd);
      }
    });

    test('a name keeps nothing that hides, and says so', () {
      final head = headOf(
        'From: =?utf-8?q?Bank=E2=80=AE_moc?= <a@example.net>',
      );
      expect(head.sender!.name, 'Bank moc');
      expect(head.warnings, {MailWarning.hiddenCharacters});
      for (final hidden in [
        '\u200C', '\u200D', '\uFE0F', '\u034F', '\u2800', '\u180B', //
        '\uFFF3', '\u{1BCA0}', '\u{1D173}', '\u{E0001}',
      ]) {
        expect(headOf('From: Pay${hidden}pal <a@example.net>').warnings, {
          MailWarning.hiddenCharacters,
        }, reason: hidden.runes.single.toRadixString(16));
      }
      final persian = headOf('From: می\u200Cخواهم <a@example.net>');
      expect(persian.warnings, isEmpty);
      final emoji = headOf('From: \u{1F469}\u200D\u{1F4BB} <a@example.net>');
      expect(emoji.warnings, isEmpty);
    });

    test('an address in the name is told, unless it is the same', () {
      Set<MailWarning> warnings(String name) =>
          headOf('From: $name <a@example.net>').warnings;
      for (final name in [
        '"bank@example.com"',
        '"Bank <bank@example.com>"',
        '=?utf-8?q?Bank_=3Cbank=40example.com=3E?=',
        'bank\uFF20example.com',
      ]) {
        expect(warnings(name), {MailWarning.addressInName}, reason: name);
      }
      expect(warnings('"bank@ example.com"'), {MailWarning.addressInName});
      expect(warnings('"bank @ example.com"'), {MailWarning.addressInName});
      expect(headOf('From: "bank@example.com  "@example.net').warnings, {
        MailWarning.addressInName,
      });
      expect(warnings('"News @ Example.net"'), isEmpty);
      expect(warnings('"A@example.net"'), isEmpty);
      expect(warnings('"Ann @ Shop"'), isEmpty);
    });

    test('other people, also in groups', () {
      final head = headOf(
        'Sender: s@example.org\nReply-To: r@example.org\n'
        'To: Friends: Ann <a@example.org>, b@example.org;, c@example.org\n'
        'Cc: undisclosed-recipients:;\nBcc: d@example.org',
      );
      Iterable<String> addresses(List<MailPerson> people) =>
          people.map((person) => person.address);
      expect(addresses(head.sentBy), ['s@example.org']);
      expect(addresses(head.replyTo), ['r@example.org']);
      expect(addresses(head.to), [
        'a@example.org',
        'b@example.org',
        'c@example.org',
      ]);
      expect(head.cc, isEmpty);
      expect(addresses(head.bcc), ['d@example.org']);
      expect(head.peopleCount, 3);
    });
  });

  test('threads', () {
    final head = headOf(
      'Message-ID: <1@example.org>\nIn-Reply-To: <0@example.org>\n'
      'References: <a@example.org>\n <0@example.org> <a b@example.org>',
    );
    expect(head.messageId, '1@example.org');
    expect(head.inReplyTo, ['0@example.org']);
    expect(head.references, ['a@example.org', '0@example.org']);
    final many = headOf(
      'References:${[for (var i = 0; i < 1000; i++) ' <$i@example.org>'].join('\n')}',
    ).references;
    expect(many, hasLength(ContentLimits.references));
    expect(
      (many.first, many[1], many.last),
      ('0@example.org', '801@example.org', '999@example.org'),
    );
  });

  test('mailing lists', () {
    MailList? list(String written) => headOf('List-Id: $written').list;
    final named = list('"Lantern Talk" <Talk.Lantern.Example>')!;
    expect((named.id, named.name), ('talk.lantern.example', 'Lantern Talk'));
    expect(list('talk.lantern.example')!.id, 'talk.lantern.example');
    expect(list('<>'), isNull);
    expect(list('a b c'), isNull);
  });

  test('where one writes to a list', () {
    String? post(String written) =>
        headOf('List-Id: <talk.example>\nList-Post: $written')
            .list!
            .post
            ?.identity;
    expect(post('<mailto:talk@LISTS.example>'), 'talk@lists.example');
    expect(
      post('<mailto:talk%2Bx@lists.example?subject=x> (all)'),
      'talk+x@lists.example',
    );
    for (final none in [
      'NO',
      '<https://lists.example/post>',
      '<mailto:>',
      '<mailto:nobody>', // '<mailto:a@b.example,c@d.example>',
      '<mailto:a%0Ab@lists.example>', '<mailto:%FF@lists.example>', '',
      '<mailto:${'a' * 2000}@lists.example>',
    ]) {
      expect(post(none), isNull, reason: none);
    }
  });

  group('unsubscribe', () {
    Unsubscribe? leave(String written, [String? post]) => headOf(
      'List-Unsubscribe: $written'
      '${post == null ? '' : '\nList-Unsubscribe-Post: $post'}',
    ).unsubscribe;

    test('one click needs both headers, once each, and one address', () {
      const click = 'List-Unsubscribe=One-Click';
      final one = leave(
        '<mailto:l@example.org?subject=out>,\n <https://example.org/u?a=1>',
        click,
      )!;
      expect(one.web.single, Uri.parse('https://example.org/u?a=1'));
      expect(one.mail.single.path, 'l@example.org');
      expect(one.isOneClick, isTrue);
      for (final other in [
        leave('<https://example.org/u>'),
        leave('<https://example.org/u>', 'yes'),
        leave(
          '<https://example.org/u>',
          '$click\nList-Unsubscribe-Post: $click',
        ),
        leave('<https://example.org/u>, <https://example.net/u>', click),
        leave(
          '<https://example.org/u>\nList-Unsubscribe: <https://example.net>',
          click,
        ),
        leave('<mailto:l@example.org>', click),
      ]) {
        expect(other!.isOneClick, isFalse);
      }
    });

    test('nothing but https and mailto', () {
      expect(
        leave(
          '<http://example.org>, <javascript:alert(1)>, <file:///etc>, '
          '<https:///x>, <https://bank.example@example.net/>, <https://exa\u202Emple.org/>, <mailto:>',
        ),
        isNull,
      );
    });
  });

  test('headers keep their order and their bytes', () {
    final raw = mailOf(
      'Authentication-Results: mx.example.org; dkim=pass\n'
      'Received: a\n\tb\nauthentication-results: other\nSubject: x\n\n',
    );
    final head = readHeadOnly(raw)!;
    final results = head.headers.where(
      (header) => header.isNamed('Authentication-Results'),
    );
    expect(results.map((header) => utf8.decode(header.valueIn(raw))), [
      ' mx.example.org; dkim=pass\r\n',
      ' other\r\n',
    ]);
    expect(utf8.decode(head.headers[1].bytesIn(raw)), 'Received: a\r\n\tb\r\n');
  });

  test('a header twice is a hint, and the topmost counts', () {
    final head = headOf('From: a@example.org\nSubject: One\nsubject: Two');
    expect(head.subject, 'One');
    expect(head.warnings, {MailWarning.repeatedHeader});
  });

  test('more headers and people than are read', () {
    final many = headOf('${'X: y\n' * 3000}From: a@example.org');
    expect((many.headers.length, many.headerCount), (2000, 3001));
    expect(many.warnings, contains(MailWarning.moreInHead));
    final people = headOf(
      'From: a@example.org\nTo: ${[for (var i = 0; i < 6000; i++) 'p$i@example.org'].join(',\n ')}',
    );
    expect((people.to.length, people.peopleCount), (5000, 6000));
    expect(people.warnings, contains(MailWarning.moreInHead));
  });

  test('many heads at once', () async {
    final heads = await readHeads([
      mailOf('Subject: a\n\n'),
      Uint8List(0),
      mailOf('Subject: b\nContent-Type: multipart/mixed; boundary=x\n\n'),
    ]);
    expect(heads.map((head) => head?.subject), ['a', null, 'b']);
  });
}
