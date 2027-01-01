// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/mail_view.dart';
import 'package:app_mail/src/view/quoted_end.dart';
import 'package:test/test.dart';

MailView _view(
  String body, {
  bool isHtml = true,
  String subject = 'Re: Hut',
  bool isAnswer = true,
}) => viewContent(
  utf8.encode(
    [
      'From: Ben <ben@example.org>',
      'To: anna@example.org',
      'Subject: $subject',
      'Message-ID: <b@example.org>',
      if (isAnswer) 'In-Reply-To: <a@example.org>',
      'Content-Type: text/${isHtml ? 'html' : 'plain'}; charset=utf-8',
      '',
      body,
    ].join('\r\n'),
  ),
  const [],
).view!;

String _words(List<ShownPiece> pieces) =>
    plainTextOf(pieces.map((piece) => piece.block)).trim();

void main() {
  const quote = '<blockquote><p>Is the hut free?</p></blockquote>';

  for (final line in [
    'On 12/18/26 11:03 AM, Ann Lee wrote:',
    'On Fri, Dec 18, 2026 at 11:03 AM Ann &lt;ann@example.org&gt; wrote:',
    'Am 18.12.2026 um 11:03 schrieb Ann Lee:',
    'Am Fr., 18. Dez. 2026 um 11:03 Uhr schrieb Ann &lt;ann@example.org&gt;:',
    'Le 18/12/2026 à 11:03, Ann Lee a écrit :',
    'El vie, 18 dic 2026 a las 11:03, Ann escribió:',
    'pt., 18 gru 2026 o 11:03 Ann napisał(a):',
    '18 Ara 2026 Cum 11:03 tarihinde Ann şunu yazdı:',
    'Ann &lt;ann@example.org&gt; 于2026年12月18日周五 11:03写道：',
    '2026年12月18日(金) 11:03 Ann &lt;ann@example.org&gt;:',
    'Ann, 2026-12-18 11:03 UTC:',
  ]) {
    test('a quote takes its line along: $line', () {
      final view = _view('<div>Yes, it is.</div><div>$line<br></div>$quote');
      expect(_words(view.own), 'Yes, it is.');
      expect(wordsOfQuote(view.quoted), 'Is the hut free?');
      expect(view.preview, 'Yes, it is.');
    });

    test('also in the same paragraph, or in plain text: $line', () {
      final one = _view('Yes.<br>Ben<br><br>$line$quote');
      expect(_words(one.own), 'Yes.\nBen');
      final plain = line.replaceAll('&lt;', '<').replaceAll('&gt;', '>');
      final two = _view(
        'Yes.\r\n\r\n$plain\r\n> Is the hut free?\r\n',
        isHtml: false,
      );
      expect(_words(two.own), 'Yes.');
      expect(wordsOfQuote(two.quoted), 'Is the hut free?');
    });
  }

  test('a line that a program has broken in two', () {
    final view = _view(
      'Yes.<br><br>On Fri, Dec 18, 2026 at 11:03 AM Ann Lee<br>'
      '&lt;ann@example.org&gt; wrote:<br>$quote',
    );
    expect(_words(view.own), isNot(contains('wrote')));
    expect(_words(view.own), startsWith('Yes.'));
  });

  test('words of the sender stay, though a colon ends them', () {
    final view = _view('<p>This is what I mean:</p>$quote');
    expect(_words(view.own), 'This is what I mean:');
  });

  test('an answer between or below the lines of a quote stays whole', () {
    final view = _view(
      '<p>On 12/18/26 11:03 AM, Ann wrote:</p>$quote<p>Yes!</p>',
    );
    expect(view.quoted, isEmpty);
    expect(_words(view.own), contains('wrote'));
    expect(_words(view.own), endsWith('Yes!'));
  });

  test('nothing but a quote is shown', () {
    final view = _view('<p>On 12/18/26 11:03 AM, Ann wrote:</p>$quote');
    expect(view.quoted, isEmpty);
    expect(_words(view.own), contains('Is the hut free?'));
  });

  group('headers above an old mail', () {
    const headers =
        '<div style="border-top:solid #E1E1E1 1.0pt"><p><b>Von:</b> Ann Lee '
        '&lt;ann@example.org&gt;<br><b>Gesendet:</b> Freitag, 18. Dezember '
        '2026 11:03<br><b>An:</b> Ben<br><b>Betreff:</b> Hut</p></div>'
        '<p>Is the hut free?</p>';

    test('are the beginning of a quote', () {
      final view = _view('<p>Yes, it is.</p>$headers', subject: 'AW: Hut');
      expect(_words(view.own), 'Yes, it is.');
      expect(_words(view.quoted), startsWith('Von:'));
      expect(_words(view.quoted), endsWith('Is the hut free?'));
    });

    test('but not in a mail that passes one on', () {
      final view = _view(
        '<p>See below.</p>$headers',
        subject: 'WG: Hut',
        isAnswer: false,
      );
      expect(view.quoted, isEmpty);
    });

    test('and not if they are only a list', () {
      final view = _view(
        '<p>Come along!</p><p>When: 5.1.2027 14:00<br>Where: Hut 3<br>'
        'Whom to ask: ann@example.org</p><p>See you</p>',
      );
      expect(view.quoted, isEmpty);
    });
  });
}
