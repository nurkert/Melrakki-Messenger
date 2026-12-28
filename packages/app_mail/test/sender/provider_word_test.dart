// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_mail/src/sender/provider_word.dart';
import 'package:test/test.dart';

ProviderWord? read(String value) => ProviderWord.read(latin1.encode(value));

/// The server, and each result with its properties.
String? shown(String value) => switch (read(value)) {
  null => null,
  final word => [
    word.server,
    for (final one in word.results)
      '${one.method}=${one.result} ${one.properties} ${one.comments}',
  ].join(' | '),
};

void main() {
  test('the examples of RFC 8601 are read', () {
    const examples = {
      ' example.org 1; none\r\n': 'example.org',
      ' example.com;\r\n spf=pass smtp.mailfrom=example.net\r\n':
          'example.com | spf=pass {smtp.mailfrom: example.net} []',
      ' example.com;\r\n auth=pass (cram-md5) smtp.auth=sender@example.net;\r\n'
              ' spf=pass smtp.mailfrom=example.net\r\n':
          'example.com | auth=pass {smtp.auth: sender@example.net} [cram-md5]'
          ' | spf=pass {smtp.mailfrom: example.net} []',
      ' example.com; iprev=pass\r\n policy.iprev=192.0.2.200\r\n':
          'example.com | iprev=pass {policy.iprev: 192.0.2.200} []',
      ' example.com;\r\n dkim=pass (good signature) header.d=example.com\r\n':
          'example.com | dkim=pass {header.d: example.com} [good signature]',
      ' example.com;\r\n dkim=pass reason="good signature"\r\n'
              ' header.i=@mail-router.example.net;\r\n'
              ' dkim=fail reason="bad signature"\r\n header.i=@newyork.example.com\r\n':
          'example.com | dkim=pass {reason: good signature, header.i: '
          '@mail-router.example.net} [] | dkim=fail {reason: bad signature, '
          'header.i: @newyork.example.com} []',
      ' foo.example.net (foobar) 1 (baz);\r\n'
              ' dkim (Because I like it) / 1 (One yay) = (wait for it) fail\r\n'
              ' policy (A dot can go here) . (like that) expired\r\n'
              ' (this surprised me) = (as I wasn\'t expecting it) 1362471462\r\n':
          null,
    };
    // The last one is allowed, and no server writes it: it counts as none.
    examples.forEach((value, wanted) => expect(shown(value), wanted));
  });

  test('what servers write in their own ways is read', () {
    expect(
      shown(
        ' mx.example.com;\r\n       dkim=pass header.i=@example.org '
        'header.s=a header.b="ab/c+d==";\r\n       '
        'spf=pass (example.com: domain of x@example.org designates 192.0.2.1 '
        'as permitted sender) smtp.mailfrom=x@example.org;\r\n       '
        'dmarc=pass (p=REJECT sp=REJECT dis=NONE) header.from=example.org\r\n',
      ),
      'mx.example.com | dkim=pass {header.i: @example.org, header.s: a, '
      'header.b: ab/c+d==} [] | spf=pass {smtp.mailfrom: x@example.org} '
      '[example.com: domain of x@example.org designates 192.0.2.1 as permitted '
      'sender] | dmarc=pass {header.from: example.org} [p=REJECT sp=REJECT '
      'dis=NONE]',
    );
    expect(
      shown('mx; spf=none smtp.mailfrom=<>; dmarc=none action=none;'),
      'mx | spf=none {smtp.mailfrom: <>} [] | dmarc=none {action: none} []',
    );
    expect(
      shown('mx; spf=none smtp.mailfrom= smtp.helo=a'),
      'mx | spf=none {smtp.mailfrom: , smtp.helo: a} []',
    );
    expect(
      shown(r'mx; spf=pass smtp.mailfrom="a\"; b"@example.org'),
      'mx | spf=pass {smtp.mailfrom: a"; b@example.org} []',
    );
    expect(
      shown('MX.Example.COM; DKIM/1=Pass'),
      'mx.example.com | dkim=pass {} []',
    );
  });

  test('what is written wrongly says nothing at all', () {
    for (final wrong in [
      '', ' ', ';', '; dkim=pass', '(', ')', 'mx; dkim', 'mx; dkim=', //
      'mx; =pass', 'mx; dkim=pass header.d', 'mx; dkim=pass, spf=pass',
      'mx; dkim=pass (', 'mx; dkim=pass (a', r'mx; dkim=pass (a\)',
      'mx; dkim=pass reason="a', r'mx; dkim=pass reason="a\', 'mx 2; dkim=pass',
      'mx 1 1; dkim=pass', 'mx dkim=pass', 'mx; dkim=pass\r\nX: y',
      'mx; dkim=pass\rX', 'mx; dkim=pass\u0000', 'mx; dkim=p\u00E4ss',
      // Without the name of the server the first result stands in its place.
      'spf=pass; dkim=pass', 'dmarc=pass',
      'mx; dkim=pass)', 'mx;; dkim=pass', r'mx; dkim=pa\ss',
      'mx; ${'a=b;' * 101}', 'mx; dkim=pass ${'x' * 17000}',
    ]) {
      expect(read(wrong), isNull, reason: wrong);
    }
  });

  test('nothing at random breaks it or takes long', () {
    final random = Random(4);
    const signs = '();"=\\ \t\r\n.@/<>,1aZ\u0000\u00FF';
    final clock = Stopwatch()..start();
    for (var i = 0; i < 50000; i++) {
      read(
        String.fromCharCodes([
          for (var j = random.nextInt(40); j > 0; j--)
            signs.codeUnitAt(random.nextInt(signs.length)),
        ]),
      );
    }
    for (final sign in [
      '(',
      '"',
      '\\',
      ';',
      ' ',
      'a=b ',
      'a=b;',
      '=',
      '(a) ',
    ]) {
      read('mx; a=b ${sign * (16000 ~/ sign.length)}');
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
