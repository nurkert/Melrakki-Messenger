// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

Future<String> _forwarded(String html, {int most = 50000}) async {
  final viewed = await viewMail(
    utf8.encode(
      'From: a@example.net\r\nMIME-Version: 1.0\r\n'
      'Content-Type: text/html; charset=utf-8\r\n\r\n$html',
    ),
  );
  return forwardedText(viewed.view!.pieces, most: most).text;
}

void main() {
  test('words, lists, quotes and tables stay what they are', () async {
    expect(
      await _forwarded(
        '<h1>Hut</h1><p>One <b>bold</b><br>line</p>'
        '<ul><li>Cheese</li><li>Bread<ol><li>dark</li></ol></li></ul>'
        '<p>After</p><blockquote><p>Older</p><p>words</p>'
        '<blockquote>Oldest</blockquote></blockquote>'
        '<table border=1><tr><th>Day</th><th>Beds</th></tr>'
        '<tr><td>Friday</td><td>4</td></tr></table>',
      ),
      'Hut\n\nOne bold\nline\n\n- Cheese\n- Bread\n  1. dark\n\nAfter\n\n'
      '> Older\n>\n> words\n>\n> > Oldest\n\nDay | Beds\nFriday | 4',
    );
  });

  test('a link keeps its address, and says it once', () async {
    expect(
      await _forwarded(
        '<p>See <a href="https://huts.example.org/a">the <b>hut</b></a>, '
        '<a href="https://huts.example.org/b">https://huts.example.org/b</a> '
        'or <a href="mailto:lea@example.net">lea@example.net</a></p>',
      ),
      'See the hut <https://huts.example.org/a>, https://huts.example.org/b '
      'or lea@example.net',
    );
  });

  test('nothing leads to a picture in the web', () async {
    final text = await _forwarded(
      '<p>Hello</p><img src="https://track.example.net/p?who=anna" width=1>'
      '<img src="https://img.example.net/hut.jpg" alt="The hut">'
      '<img src="https://img.example.net/wide.jpg" width=300 height=200>'
      '<div style="background:url(https://track.example.net/b)">Bye</div>',
    );
    expect(text, contains('[The hut]'));
    expect(text, contains('Bye'));
    expect(text, isNot(contains('http')));
  });

  test('a long paragraph is no other one', () async {
    final words = [for (var i = 0; i < 900; i++) 'word$i'].join(' ');
    expect(await _forwarded('<p>$words</p>'), words);
  });

  test('ends at the end of a line, and says so', () async {
    final viewed = await viewMail(
      utf8.encode(
        'Content-Type: text/html\r\n\r\n'
        '${[for (var i = 0; i < 50; i++) '<p>Line $i</p>'].join()}',
      ),
    );
    final (:text, :isCut) = forwardedText(viewed.view!.pieces, most: 100);
    expect(isCut, isTrue);
    expect(text, endsWith('Line 11'));
    expect(text.length, lessThanOrEqualTo(100));
  });

  test('the subject says it once, as programs do', () {
    for (final (subject, expected) in [
      ('Hut', 'Fwd: Hut'),
      ('Re: Hut', 'Fwd: Re: Hut'),
      ('WG: Hut', 'WG: Hut'),
      ('fw: Hut', 'fw: Hut'),
      ('Forwarding company', 'Fwd: Forwarding company'),
      ('', 'Fwd:'),
    ]) {
      expect(forwardSubject(subject), expected);
    }
  });
}
