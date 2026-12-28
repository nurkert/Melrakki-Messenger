// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';
import 'package:test/test.dart';

NativeStructure structureOf(
  String mail, {
  int size = 1000000,
  int depth = 32,
  int parts = 500,
  int headers = 2000,
  bool headOnly = false,
}) => structureOfBytes(
  utf8.encode(mail),
  size: size,
  depth: depth,
  parts: parts,
  headers: headers,
  headOnly: headOnly,
);

NativeStructure structureOfBytes(
  Uint8List mail, {
  int size = 1000000,
  int depth = 32,
  int parts = 500,
  int headers = 2000,
  bool headOnly = false,
}) {
  final bytes = NativeMail(mail);
  try {
    return bytes.structure(
      size: size,
      depth: depth,
      parts: parts,
      headers: headers,
      headOnly: headOnly,
    );
  } finally {
    bytes.free();
  }
}

Matcher refuses(RefusalKind kind) =>
    throwsA(isA<NativeRefusal>().having((e) => e.kind, 'kind', kind));

void main() {
  const mixed =
      'From: a@example.org\r\n'
      'Content-Type: Multipart/Mixed; boundary=b\r\n\r\n'
      '--b\r\nContent-Type: text/plain; charset="utf-8"\r\n\r\nHello\r\n'
      '--b\r\nContent-Type: image/png; name=a.png\r\n'
      'Content-ID: <p@example.org>\r\nContent-Disposition: Inline\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\nAAEC\r\n'
      '--b--\r\n';

  test('the structure says where everything is', () {
    final mail = structureOf(mixed);
    expect(mail.headers.map((header) => header.name), ['From', 'Content-Type']);
    final from = mail.headers.first;
    expect(mixed.substring(from.start, from.end), 'From: a@example.org\r\n');
    expect(mixed.substring(from.valueStart, from.end), ' a@example.org\r\n');
    final [whole, text, picture] = mail.parts;
    expect(whole.kind, NativePartKind.multipart);
    expect((whole.type.type, whole.type.subtype), ('multipart', 'mixed'));
    expect(text.kind, NativePartKind.text);
    expect(text.parent, whole.id);
    expect(mixed.substring(text.start, text.end), 'Hello');
    expect(text.type.parameters, {'charset': 'utf-8'});
    expect(
      (text.isInText, text.isInHtml, text.isAttachment),
      (true, true, false),
    );
    expect(picture.contentId, 'p@example.org');
    expect(picture.disposition.type, 'inline');
    expect(picture.encoding, 2);
    expect(mail.hasNul || mail.hasMixedLineEnds, isFalse);
  });

  test('bodies are decoded, as bytes and as text', () {
    final bytes = NativeMail(latin1.encode('=?AAEC|Gr=FC=DFe|\xFC'));
    addTearDown(bytes.free);
    expect(bytes.decoded(2, 6, encoding: 2), [0, 1, 2]);
    final text = bytes.text(
      7,
      16,
      encoding: 1,
      charset: 'iso-8859-1',
      longest: 100,
    );
    expect(text.text, 'Grüße|\xFC'.substring(0, 5));
    expect(text.hasBadLetters || text.hasBadEncoding || text.isCut, isFalse);
  });

  test('without a character set that is known the text decides', () {
    NativeText read(List<int> body, String charset, [int longest = 1000]) {
      final bytes = NativeMail(Uint8List.fromList(body));
      addTearDown(bytes.free);
      return bytes.text(
        0,
        body.length,
        encoding: 0,
        charset: charset,
        longest: longest,
      );
    }

    for (final charset in ['', 'us-ascii', 'nobody-knows']) {
      expect(read(utf8.encode('Grüße'), charset).text, 'Grüße');
      expect(read(latin1.encode('Grüße'), charset).text, 'Grüße');
      expect(read([65], charset).hasUnknownCharset, charset == 'nobody-knows');
    }
    expect(read(latin1.encode('Grüße'), 'utf-8').hasBadLetters, isTrue);
    expect(
      read([0xFF, 0xFE, 65, 0], 'utf-8').text,
      'A',
      reason: 'its own mark',
    );
    final cut = read(utf8.encode('ü' * 100), 'utf-8', 21);
    expect((cut.text, cut.isCut), ('ü' * 10, true));
  });

  test('a header is read as what it is', () {
    MailField field(String text, [String charset = '']) =>
        MailField(utf8.encode(text), charset: charset);
    expect(
      field(' =?utf-8?q?Gr=C3=BC=C3=9Fe?= aus\r\n Köln\r\n').text(),
      'Grüße aus Köln',
    );
    expect(MailField(latin1.encode('Köln')).text(), 'Köln');
    expect(
      MailField(Uint8List.fromList([0xF0, 0xD2]), charset: 'koi8-r').text(),
      'Пр',
    );
    expect(
      field('Tue, 01 Dec 2026 10:00:00 +0100').date(),
      DateTime.utc(2026, 12, 1, 9),
    );
    expect(field('no date').date(), isNull);
    final ids = field('<a@b> <c@d>\r\n <e@f>').ids(most: 2);
    expect(ids.count, 3);
    expect(ids.ids, ['a@b', 'c@d']);
    final people = field('Us: Ann <ann@example.org>, b@example.org;')
        .addresses(most: 10);
    expect((people.count, people.hasGroups), (2, true));
    expect(people.people.first, (name: 'Ann', address: 'ann@example.org'));
    expect(people.people.last, (name: null, address: 'b@example.org'));
  });

  test('a domain has a form for networks, one for people, and an owner', () {
    MailDomain of(String name) => MailDomain.of(name);
    expect(
      of('Mail.BÜCHER.example.co.uk').ascii,
      'mail.xn--bcher-kva.example.co.uk',
    );
    expect(of('xn--bcher-kva.example').unicode, 'bücher.example');
    expect(of('mail.example.co.uk').registrable, 'example.co.uk');
    expect(of('co.uk').registrable, isNull);
    expect(of('github.io').registrable, isNull);
    expect(of('localhost').registrable, isNull);
    for (final bad in ['', 'a b', '-a.org', 'a..org', 'a' * 300, 'xn--a']) {
      expect(of(bad).ascii, isNull, reason: bad);
    }
  });

  test('texts that look alike have a common skeleton', () {
    bool alike(String a, String b) => Looks.of(a).isLike(Looks.of(b));
    for (final (a, b) in [
      ('example', 'examp1e'),
      ('example', 'exarnple'),
      ('example', 'ex\u0430mple'),
      ('PayPal', 'paypaI'),
      ('Paypal', 'PAYPAL'),
      ('b\u00FCcher', 'bu\u0308cher'),
      ('anna', 'an\u200Bna'),
      ('0rder', 'Order'),
    ]) {
      expect(alike(a, b), isTrue, reason: '$a $b');
    }
    for (final (a, b) in [
      ('example', 'examples'),
      ('bucher', 'b\u00FCcher'),
      ('anna', 'hanna'),
    ]) {
      expect(alike(a, b), isFalse, reason: '$a $b');
    }
    for (final odd in [
      'ex\u0430mple.org',
      '\u0441\u043E\u043E\u0440.example',
      'ex\u0251mple.org',
      'paypa\u0131.com',
      'l\u00E6g\u0251.org',
    ]) {
      expect(Looks.of(odd).isDisguised, isTrue, reason: odd);
    }
    for (final honest in [
      'example.org',
      'b\u00FCcher.example',
      '\u043F\u0440\u0438\u043C\u0435\u0440.org', //
      '\u4F8B\u3048.jp',
      'a-b.example.org',
      '1und1.example',
      '\u0645\u062B\u0627\u0644.example',
      // Danish and Icelandic words, a Turkish one at home, and Russian ones
      // below an ending in Russian.
      'l\u00E6ge.dk',
      '\u00FEing.is',
      'sar\u0131.com.tr',
      '\u0441\u043E\u0445.\u0440\u0444',
      '\u0440\u043E\u0441\u0441.\u0440\u0444',
    ]) {
      expect(Looks.of(honest).isDisguised, isFalse, reason: honest);
    }
    expect(Looks.of('').skeletons, ['']);
    expect(Looks.of('\uD800').skeletons, hasLength(1));
  });

  test('the word of a signature is read, and never made up', () {
    const mail =
        'DKIM-Signature: v=1; a=rsa-sha256; d=Example.org; s=k; h=from;\r\n'
        ' bh=47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=; b=AAAA\r\n'
        'DKIM-Signature: nonsense\r\n'
        'From: a@example.org\r\nSubject: a\r\n\r\n';
    final bytes = NativeMail(utf8.encode(mail));
    addTearDown(bytes.free);
    final said = bytes.signatures(size: 1000, headers: 10);
    expect((said.isReadAlike, said.isOdd, said.unreadable), (true, false, 1));
    final [one] = said.signatures;
    expect(one.domain, 'example.org');
    expect(one.covered, ['from']);
    expect(one.open, ['subject']);
    expect(
      () => bytes.signatures(size: 10, headers: 10),
      refuses(RefusalKind.tooMuch),
    );
    expect(
      () => bytes.signatures(size: 1000, headers: 3),
      refuses(RefusalKind.tooMuch),
    );
    expect(
      () => bytes.signatures(
        size: 1000,
        headers: 10,
        keys: {for (var i = 0; i < 17; i++) '$i': const []},
      ),
      refuses(RefusalKind.tooMuch),
    );
  });

  test('headers that the two libraries read differently are noticed', () {
    bool alike(String head) {
      final bytes = NativeMail(utf8.encode(head));
      addTearDown(bytes.free);
      return bytes.signatures(size: 1000, headers: 100).isReadAlike;
    }

    expect(alike('From: a@example.org\r\nX: y\r\n z\r\n\r\nText'), isTrue);
    expect(alike('From: a@example.org\nX: y\n\nText'), isTrue);
    for (final line in ['nonsense', ': x', 'X\r\n : y']) {
      expect(
        alike('From: a@example.org\r\n$line\r\nX: y\r\n\r\n'),
        isFalse,
        reason: line,
      );
    }
  });

  test('more than the limits is refused or left out', () {
    expect(() => structureOf(mixed, size: 10), refuses(RefusalKind.tooMuch));
    expect(
      () => structureOf('${'a:\n' * 500001}\n'),
      refuses(RefusalKind.tooMuch),
    );
    expect(
      () => structureOf('Content-Type: a/b${';a=b' * 20001}\n\n'),
      refuses(RefusalKind.tooMuch),
    );
    expect(() => structureOf(''), refuses(RefusalKind.unreadable));
    final few = structureOf(mixed, headers: 1, parts: 2);
    expect((few.headerCount, few.headers.length, few.parts.length), (2, 1, 2));
    expect(few.parts.any((part) => part.faults.isAtLimit), isTrue);
    expect(structureOf(mixed, headOnly: true).parts, hasLength(1));
    // A body that is too much is no reason to know nothing of the headers.
    final large = 'From: a@example.org\r\n\r\n${'a:\n' * 500001}';
    expect(() => structureOf(large), refuses(RefusalKind.tooMuch));
    expect(structureOf(large, size: 100, headOnly: true).headerCount, 1);
  });

  test('a refusal says nothing about the mail', () {
    try {
      structureOf('Subject: SECRET\r\n\r\n', size: 1);
      fail('was read');
    } on NativeRefusal catch (e) {
      expect('$e', 'NativeRefusal: tooMuch');
    }
  });

  test('bytes that were freed are not read again', () {
    final bytes = NativeMail(utf8.encode(mixed))
      ..free()
      ..free();
    expect(() => bytes.decoded(0, 1, encoding: 0), throwsStateError);
  });

  test(
    'places outside of the mail are refused before the library is asked',
    () {
      final bytes = NativeMail(utf8.encode('abc'));
      addTearDown(bytes.free);
      expect(() => bytes.decoded(0, 4, encoding: 0), throwsRangeError);
      expect(() => bytes.decoded(2, 1, encoding: 0), throwsRangeError);
    },
  );

  test('several isolates can ask at once', () async {
    final all = await Future.wait([
      for (var i = 0; i < 8; i++)
        Isolate.run(() {
          var count = 0;
          for (var j = 0; j < 200; j++) {
            count += structureOf(mixed).parts.length;
          }
          return count;
        }),
    ]);
    expect(all, everyElement(600));
  });

  test(
    'an isolate can be ended while it works in the room of another',
    () async {
      expect(NativeRoom.open, 0);
      final room = NativeRoom();
      expect(NativeRoom.open, 1);
      final said = ReceivePort();
      final messages = StreamIterator<Object?>(said);
      final isolate = await Isolate.spawn(_asksForEver, (
        room.address,
        said.sendPort,
      ), onExit: said.sendPort);
      // It has begun, and what it asks in the room is answered.
      expect(await messages.moveNext(), isTrue);
      expect(messages.current, 3);
      isolate.kill(priority: Isolate.immediate);
      expect(await messages.moveNext(), isTrue);
      expect(messages.current, isNull);
      said.close();
      room
        ..close()
        ..close();
      expect(NativeRoom.open, 0);
    },
  );
}

void _asksForEver((int, SendPort) start) {
  final (room, port) = start;
  NativeRoom.enter(room);
  const mail =
      'Content-Type: multipart/mixed; boundary=b\r\n\r\n'
      '--b\r\n\r\none\r\n--b\r\n\r\ntwo\r\n--b--\r\n';
  port.send(structureOf(mail).parts.length);
  while (true) {
    structureOf(mail);
  }
}
