// SPDX-License-Identifier: AGPL-3.0-or-later
/// The examples of the standards, as they are printed there. Code components of
/// RFCs may be used under the BSD licence of the IETF Trust.
library;

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/reading.dart';

void main() {
  List<(String, String)> people(List<MailPerson> all) => [
    for (final person in all) (person.name, person.address),
  ];

  group('RFC 5322, appendix A', () {
    test('A.1.2, different kinds of names', () {
      final head = contentOf(r'''
From: "Joe Q. Public" <john.q.public@example.com>
To: Mary Smith <mary@x.test>, jdoe@example.org, Who? <one@y.test>
Cc: <boss@nil.test>, "Giant; \"Big\" Box" <sysservices@example.net>
Date: Tue, 1 Jul 2003 10:52:37 +0200
Message-ID: <5678.21-Nov-1997@example.com>

Hi everyone.
''').head;
      expect(people(head.from), [
        ('Joe Q. Public', 'john.q.public@example.com'),
      ]);
      expect(people(head.to), [
        ('Mary Smith', 'mary@x.test'),
        ('', 'jdoe@example.org'),
        ('Who?', 'one@y.test'),
      ]);
      expect(people(head.cc), [
        ('', 'boss@nil.test'),
        ('Giant; "Big" Box', 'sysservices@example.net'),
      ]);
      expect(head.date, DateTime.utc(2003, 7, 1, 8, 52, 37));
      expect(head.messageId, '5678.21-Nov-1997@example.com');
      expect(head.warnings, isEmpty);
    });

    test('A.1.3, groups', () {
      final head = contentOf('''
From: Pete <pete@silly.example>
To: A Group:Ed Jones <c@a.test>,joe@where.test,John <jdoe@one.test>;
Cc: Undisclosed recipients:;
Date: Thu, 13 Feb 1969 23:32:54 -0330
Message-ID: <testabcd.1234@silly.example>

Testing.
''').head;
      expect(people(head.to), [
        ('Ed Jones', 'c@a.test'),
        ('', 'joe@where.test'),
        ('John', 'jdoe@one.test'),
      ]);
      expect(head.cc, isEmpty);
      expect(head.date, DateTime.utc(1969, 2, 14, 3, 2, 54));
    });

    test('A.2, an answer', () {
      final head = contentOf('''
From: Mary Smith <mary@example.net>
To: John Doe <jdoe@machine.example>
Reply-To: "Mary Smith: Personal Account" <smith@home.example>
Subject: Re: Saying Hello
Date: Fri, 21 Nov 1997 10:01:10 -0600
Message-ID: <3456@example.net>
In-Reply-To: <1234@local.machine.example>
References: <1234@local.machine.example>

This is a reply to your hello.
''').head;
      expect(people(head.replyTo), [
        ('Mary Smith: Personal Account', 'smith@home.example'),
      ]);
      expect(head.inReplyTo, ['1234@local.machine.example']);
      expect(head.references, ['1234@local.machine.example']);
    });

    test('A.5, comments and folding', () {
      final content = contentOf(r'''
From: Pete(A nice \) chap) <pete(his account)@silly.test(his host)>
To:A Group(Some people)
     :Chris Jones <c@(Chris's host.)public.example>,
         joe@example.org,
  John <jdoe@one.test> (my dear friend); (the end of the group)
Cc:(Empty list)(start)Hidden recipients  :(nobody(that I know))  ;
Date: Thu,
      13
        Feb
          1969
      23:32
               -0330 (Newfoundland Time)
Message-ID:              <testabcd.1234@silly.test>

Testing.
''');
      final head = content.head;
      expect(head.from.single.address, 'pete@silly.test');
      expect(
        head.sender,
        isNull,
        reason:
            'programs read comments differently, so nobody is taken for sure',
      );
      expect(head.to.where((one) => one.isValid).map((one) => one.address), [
        'c@public.example',
        'joe@example.org',
        'jdoe@one.test',
      ]);
      expect(head.cc.where((one) => one.isValid), isEmpty);
      expect(head.date, DateTime.utc(1969, 2, 14, 3, 2));
      expect(head.messageId, 'testabcd.1234@silly.test');
      expect(textOf(content), 'Testing.\n');
    });

    test('A.6.2, old dates', () {
      final head = contentOf('''
From: John Doe <jdoe@machine.example>
To: Mary Smith <mary@example.net>
Date: 21 Nov 97 09:55:06 GMT

Testing.
''').head;
      expect(head.date, DateTime.utc(1997, 11, 21, 9, 55, 6));
    });
  });

  test('RFC 2047, section 8', () {
    String subject(String written) =>
        contentOf('Subject: $written\n\nx').head.subject;
    for (final (written, read) in [
      ('(=?ISO-8859-1?Q?a?=)', '(a)'),
      ('(=?ISO-8859-1?Q?a?= b)', '(a b)'),
      ('(=?ISO-8859-1?Q?a?= =?ISO-8859-1?Q?b?=)', '(ab)'),
      ('(=?ISO-8859-1?Q?a?=\n  =?ISO-8859-1?Q?b?=)', '(ab)'),
      ('(=?ISO-8859-1?Q?a_b?=)', '(a b)'),
      ('(=?ISO-8859-1?Q?a?= =?ISO-8859-2?Q?_b?=)', '(a b)'),
      (
        '=?ISO-8859-1?B?SWYgeW91IGNhbiByZWFkIHRoaXMgeW8=?=\n'
            ' =?ISO-8859-2?B?dSB1bmRlcnN0YW5kIHRoZSBleGFtcGxlLg==?=',
        'If you can read this you understand the example.',
      ),
    ]) {
      expect(subject(written), read);
    }
    final from = contentOf(
      'From: =?ISO-8859-1?Q?Keld_J=F8rn_Simonsen?= <keld@dkuug.example>\n\nx',
    ).head.sender!;
    expect(from.name, 'Keld Jørn Simonsen');
  });

  test('RFC 2049, appendix A: a mail of many parts', () {
    final content = contentOf('''
MIME-Version: 1.0
From: Nathaniel Borenstein <nsb@nsb.fv.example>
To: Ned Freed <ned@innosoft.example>
Date: Fri, 07 Oct 1994 16:15:05 -0700 (PDT)
Subject: A multipart example
Content-Type: multipart/mixed;
              boundary=unique-boundary-1

This is the preamble area of a multipart message.
Mail readers that understand multipart format
should ignore this preamble.

If you are reading this text, you might want to
consider changing to a mail reader that understands
how to properly display multipart messages.

--unique-boundary-1

  ... Some text appears here ...

[Note that the blank between the boundary and the start
 of the text in this part means no header fields were
 given and this is text in the US-ASCII character set.
 It could have been done with explicit typing as in the
 next part.]

--unique-boundary-1
Content-type: text/plain; charset=US-ASCII

This could have been part of the previous part, but
illustrates explicit versus implicit typing of body
parts.

--unique-boundary-1
Content-Type: multipart/parallel; boundary=unique-boundary-2

--unique-boundary-2
Content-Type: audio/basic
Content-Transfer-Encoding: base64

AAECAwQF

--unique-boundary-2
Content-Type: image/jpeg
Content-Transfer-Encoding: base64

/9j/4AAQ

--unique-boundary-2--

--unique-boundary-1
Content-type: text/enriched

This is <bold><italic>enriched.</italic></bold>
<smaller>as defined in RFC 1896</smaller>

Isn't it
<bigger><bigger>cool?</bigger></bigger>

--unique-boundary-1
Content-Type: message/rfc822

From: (mailbox in US-ASCII)
To: (address in US-ASCII)
Subject: (subject in US-ASCII)
Content-Type: Text/plain; charset=ISO-8859-1
Content-Transfer-Encoding: Quoted-printable

  ... Additional text in ISO-8859-1 goes here ...

--unique-boundary-1--
''');
    final text = textOf(content);
    expect(text, contains('... Some text appears here ...'));
    expect(text, contains('illustrates explicit versus implicit typing'));
    expect(text, isNot(contains('preamble')));
    expect(content.files.map((file) => (file.path, file.type, file.kind)), [
      ('3.1', 'audio/basic', FileKind.file),
      ('3.2', 'image/jpeg', FileKind.picture),
      ('4', 'text/enriched', FileKind.file),
      ('5', 'message/rfc822', FileKind.mail),
    ]);
  });

  test('RFC 2231, sections 3 and 4: names in pieces and in letters', () {
    String name(String parameters) => contentOf('''
Content-Type: multipart/mixed; boundary=b

--b
Content-Type: application/x-stuff
Content-Disposition: attachment;
 $parameters

x
--b--
''').files.single.name;
    expect(
      name('filename*0="ftp-cs";\n filename*1=".utk.txt"'),
      'ftp-cs.utk.txt',
    );
    expect(
      name("filename*=us-ascii'en-us'This%20is%20%2A%2A%2Afun%2A%2A%2A"),
      'This is ___fun___',
    );
    expect(
      name(
        "filename*0*=us-ascii'en'This%20is%20even%20more%20;\n"
        ' filename*1*=%28%28%28fun%29%29%29%20;\n filename*2="isn\'t it!"',
      ),
      "This is even more (((fun))) isn't it!",
    );
    expect(name("filename=old.txt; filename*=utf-8''n%C3%BC.txt"), 'nü.txt');
    expect(name('filename="=?utf-8?q?n=C3=BC=2Etxt?="'), 'nü.txt');
    expect(name('filename="nü.txt"'), 'nü.txt');
  });

  test('RFC 2387, section 5.1: a document with its picture', () {
    final content = contentOf('''
Content-Type: Multipart/Related; boundary=example-2;
        start="<950118.AEBH@XIson.example>";
        type="Text/x-Okie"

--example-2
Content-Type: Text/x-Okie; charset=iso-8859-1;
        declaration="<950118.AEB0@XIson.example>"
Content-ID: <950118.AEBH@XIson.example>
Content-Description: Document

{doc}
This picture was taken by an automatic camera mounted ...
{image file=cid:950118.AECB@XIson.example}
{para}
Now this is an enlargement of the area ...
{/doc}
--example-2
Content-Type: image/jpeg
Content-ID: <950118.AFDH@XIson.example>
Content-Transfer-Encoding: BASE64
Content-Description: Picture A

AAEC
--example-2--
''');
    expect(
      content.files.first.type,
      'text/x-okie',
      reason: 'nobody knows this kind of text, so it is a file',
    );
    expect(content.pictureOf('950118.AFDH@XIson.example')!.size, 4);
  });

  test('RFC 8058, section 8.1: leaving with one click', () {
    final head = contentOf('''
List-Unsubscribe: <https://example.com/unsubscribe/opaquepart>
List-Unsubscribe-Post: List-Unsubscribe=One-Click

x
''').head;
    expect(head.unsubscribe!.isOneClick, isTrue);
    expect(head.unsubscribe!.web, [
      Uri.parse('https://example.com/unsubscribe/opaquepart'),
    ]);
  });
}
