// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whose mail it is when `From` is not written as it should be. Honest programs
// and relays write all of these.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:app_mail/src/sending/mail_writer.dart';
import 'package:test/test.dart';

MailHead _headOf(List<int> lines) =>
    readHeadOnly(Uint8List.fromList([...lines, ...utf8.encode('\r\n\r\nx')]))!;

MailHead _read(String lines) =>
    _headOf(utf8.encode(lines.replaceAll('\n', '\r\n')));

void main() {
  const relay = 'news_at_example_org_24abcdefgh1998_1dc45c31@icloud.com';

  group('belongs to its only address, but nothing confirms it:', () {
    for (final (from, name, address) in [
      // Signs that belong into quotes.
      ('Hut: News <news@example.org>', 'Hut: News', 'news@example.org'),
      ('Hut (North) <news@example.org>', 'Hut (North)', 'news@example.org'),
      ('Hut, Inc. <news@example.org>', 'Hut, Inc.', 'news@example.org'),
      ('Anna @ Hut <anna@example.org>', 'Anna @ Hut', 'anna@example.org'),
      ('The "Hut <news@example.org>', 'The "Hut', 'news@example.org'),
      ('Hut; News <news@example.org>', 'Hut; News', 'news@example.org'),
      ('"Hut" (North) <news@example.org>', null, 'news@example.org'),
      // The address once more, and what a relay makes of it.
      (
        'news@example.org <news@example.org>',
        'news@example.org',
        'news@example.org',
      ),
      ('news@example.org <$relay>', 'news@example.org', relay),
      ('Hut: News <$relay>', 'Hut: News', relay),
      // Letters that stand for others.
      (
        '=?utf-8?q?Hut_(North)?= <news@example.org>',
        'Hut (North)',
        'news@example.org',
      ),
      ('Hütte: Neues <news@example.org>', 'Hütte: Neues', 'news@example.org'),
      // Broken into lines.
      ('Hut:\n News\n <news@example.org>', 'Hut: News', 'news@example.org'),
      // A group of one, and a list that ends too late.
      ('Hut: news@example.org;', '', 'news@example.org'),
      ('Hut <news@example.org>,', 'Hut', 'news@example.org'),
      ('<news@example.org> (Hut: News)', null, 'news@example.org'),
    ]) {
      test(from.replaceAll('\n', r'\n'), () {
        final head = _read('From: $from\nSubject: x');
        expect(head.author?.address, address);
        if (name != null) expect(head.author!.name, name);
        expect(head.sender, isNull, reason: 'programs may read it differently');
      });
    }

    test('two From with the same address', () {
      final head = _read('From: Hut <a@example.org>\nFrom: a@Example.org');
      expect(head.author!.address, 'a@example.org');
      expect(head.sender, isNull);
    });

    test('a blank before the colon', () {
      final head = _read('From : Hut <a@example.org>');
      expect(head.author?.address, 'a@example.org');
      expect(head.sender, isNull);
    });

    test('letters of an old character set', () {
      final head = _headOf([
        ...utf8.encode('From: H'), 0xFC, ...utf8.encode('tte: x '), //
        ...utf8.encode('<a@example.org>'),
      ]);
      expect(head.author!.address, 'a@example.org');
      expect(head.sender, isNull);
    });
  });

  test('a plain From has the same sender and author', () {
    for (final from in [
      'Hut <a@example.org>',
      '"Hut: News, Inc. (North)" <a@example.org>',
      '=?utf-8?q?H=C3=BCtte?= <a@example.org>',
      'a@example.org (Hut)',
      'Hut\n <a@example.org>',
    ]) {
      final head = _read('From: $from\nSubject: x');
      expect(head.sender?.address, 'a@example.org', reason: from);
      expect(head.author, same(head.sender));
    }
  });

  group('has no single address:', () {
    for (final lines in [
      'From: a@example.org\nFrom: b@example.net',
      'From: a@example.org\nFrom\u0000: b@example.net',
      'From: a@example.org\nFrom : b@example.net',
      'From: a@example.org, b@example.net',
      'From: a@example.org, Ben <b@example.net>',
      'From: Anna <a@example.org>, Ben <b@example.net>',
      'From: a@example.org; Ben <b@example.net>',
      'From: <a@example.org> <b@example.net>',
      'From: <a@example.org> b@example.net',
      'From: Anna <a@example.org> b@example.net',
      'From: Anna <<a@example.org>>',
      'From: a@example.org (b@example.net)',
      'From: a@example.org b@example.net',
      'From: Us: a@example.org, b@example.net;',
      'From: a@b@example.com',
      'From: Anna <a@-example-.com>',
      'From: Anna <a@exam\u200Bple.org>',
      'From: Anna <a@example.org',
      'From: Anna <>',
      'From: Anna',
      'From:',
      'To: a@example.org',
    ]) {
      test(lines.replaceAll('\n', r'\n'), () {
        expect(_read('$lines\nSubject: x').author, isNull);
      });
    }
  });

  test('a long address is one, as Hide My Email makes them', () {
    const long =
        'no-reply-abcdefghijklmnopqrst_at_mail_example_org_24abcdefgh1998'
        '_1dc45c31@icloud.com';
    expect(long.indexOf('@'), greaterThan(64));
    for (final from in [
      long,
      '<$long>',
      '"Example" <$long>',
      'no-reply-abcdefghijklmnopqrst@mail.example.org <$long>',
    ]) {
      expect(_read('From: $from').author?.address, long, reason: from);
    }
    final plain = _read('From: "Example" <$long>');
    expect(plain.sender!.identity, long);
    expect(addressOnWire(long), long);
    // Still one that the store can keep whole.
    final longest = '${'a' * 308}@example.org';
    expect(_read('From: $longest').author!.address, longest);
    expect(_read('From: a$longest').author, isNull);
  });

  test('a list is one where people write to each other', () {
    MailList? listOf(String lines) =>
        _read('From: a@example.org\n$lines\nSubject: x').list;
    for (final (lines, isForMany) in [
      ('List-Id: <talk.example.org>', false),
      ('List-Id: <talk.example.org>\nList-Post: NO', false),
      ('List-Id: <talk.example.org>\nTo: me@example.net', false),
      (
        'List-Id: <talk.example.org>\nList-Post: <mailto:talk@example.org>',
        true,
      ),
      ('List-Id: <talk.example.org>\nTo: Talk@example.org', true),
      ('List-Id: <talk.example.org>\nTo: b@c.de\nCc: talk@example.org', true),
    ]) {
      expect(listOf(lines)!.isForMany, isForMany, reason: lines);
    }
  });

  test('what a program has sent', () {
    for (final (lines, isMade) in [
      ('To: b@example.org', false),
      ('List-Id: <x.example.org>', true),
      ('List-Unsubscribe: <https://example.org/u>', true),
      ('Auto-Submitted: auto-generated', true),
      ('Auto-Submitted: auto-generated; type=x', true),
      ('Auto-Submitted: no', false),
      ('Precedence: bulk', true),
      ('Precedence: first-class', false),
      // Somebody is away.
      ('Auto-Submitted: auto-replied', false),
      ('Auto-Submitted: auto-replied\nPrecedence: bulk', false),
    ]) {
      expect(
        _read('From: a@example.org\n$lines\nSubject: x').isMachineMade,
        isMade,
        reason: lines,
      );
    }
  });
}
