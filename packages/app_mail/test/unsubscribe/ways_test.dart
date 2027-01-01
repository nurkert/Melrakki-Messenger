// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:app_mail/src/sending/mail_writer.dart';
import 'package:app_mail/src/unsubscribe/ways.dart';
import 'package:test/test.dart';

import '../support/reading.dart';

const _click = 'List-Unsubscribe=One-Click';

List<UnsubscribeWay> _ways(String written, {String? post}) => waysIn(
  readHeadOnly(
    mailOf(
      'From: a@example.org\nList-Unsubscribe: $written\n'
      '${post == null ? '' : 'List-Unsubscribe-Post: $post\n'}\n',
    ),
  )!.unsubscribe,
);

UnsubscribeByMail? _mail(String written) =>
    _ways('<$written>').whereType<UnsubscribeByMail>().firstOrNull;

void main() {
  test('one request comes first, then a mail, then the page', () {
    final address = Uri.parse('https://news.example.org/u?a=1');
    const mail = UnsubscribeByMail('l@example.org', subject: 'out');
    const both =
        '<mailto:l@example.org?subject=out>, '
        '<https://news.example.org/u?a=1#x>';
    expect(_ways(both, post: _click), [
      UnsubscribeByClick(address),
      mail,
      UnsubscribeOnPage(address),
    ]);
    expect(_ways(both), [mail, UnsubscribeOnPage(address)]);
    expect(_ways(both, post: 'yes'), [mail, UnsubscribeOnPage(address)]);
    expect(waysIn(null), isEmpty);
  });

  test('only https at a name of the open internet', () {
    for (final no in [
      'http://example.org/u', 'javascript:alert(1)', 'file:///etc/passwd', //
      'data:text/html,x', 'ftp://example.org/', 'HTTP://example.org',
      'https://192.168.1.1/u', 'https://8.8.8.8/u', 'https://[::1]/u',
      'https://[2606:4700::1111]/', 'https://2130706433/', 'https://127.1/',
      'https://0x7f.0.0.1/', 'https://0x7f000001/', 'https://localhost/u',
      'https://router.local/u', 'https://nas.home.arpa/', 'https://intranet/',
      'https://box.lan/', 'https://x.internal/', 'https://abc.onion/',
      'https://example.org:8443/u', 'https://a:b@example.org/u',
      'https://co.uk/u', 'https://exa mple.org%00/u', 'https:///u',
      'https://example.org/${'a' * 4000}',
    ]) {
      expect(_ways('<$no>', post: _click), isEmpty, reason: no);
    }
    // As networks write it, so that no letter can pass for another one.
    final ways = _ways('<https://b%C3%BCcher.example.org/u>');
    expect(
      (ways.single as UnsubscribeOnPage).page.host,
      'xn--bcher-kva.example.org',
    );
  });

  test('one request needs exactly one address that can be asked', () {
    expect(
      _ways('<https://example.org/u>, <https://example.net/u>', post: _click),
      [UnsubscribeOnPage(Uri.parse('https://example.org/u'))],
    );
    // What cannot be gone does not hide what can.
    expect(
      _ways('<https://192.168.1.1/u>, <https://example.net/u>', post: _click),
      [UnsubscribeOnPage(Uri.parse('https://example.net/u'))],
    );
    expect(
      _ways([for (var i = 0; i < 5000; i++) '<https://a$i.lan/>'].join(',\n ')),
      isEmpty,
    );
  });

  group('a mail', () {
    test('has the subject and the text of the header', () {
      expect(
        _mail('mailto:l%2Bx@example.org?body=a%0D%0Ab+c&Subject=un%20sub+1'),
        const UnsubscribeByMail(
          'l+x@example.org',
          subject: 'un sub+1',
          text: 'a\nb+c',
        ),
      );
      expect(_mail('mailto:l@example.org')!.subject, 'unsubscribe');
      expect(_mail('mailto:l@example.org?subject=%20')!.subject, 'unsubscribe');
    });

    test('goes to one address, and to nobody else', () {
      expect(
        _mail(
          'mailto:l@example.org?cc=c@example.net&bcc=b@example.net&'
          'to=t@example.net&attach=/etc/passwd&attachment=x&from=me&'
          'reply-to=r@example.net&subject=out',
        ),
        const UnsubscribeByMail('l@example.org', subject: 'out'),
      );
      for (final no in [
        'mailto:a@example.org,b@example.org',
        'mailto:a@example.org%2Cb@example.org',
        'mailto:a@example.org;b@example.org',
        'mailto:?to=a@example.org',
        'mailto:nobody',
        'mailto:%FF@example.org',
        'mailto:a%0D%0ABcc:b@example.org',
        'mailto:a@example.org%0D%0ABcc:%20b@example.net',
        'mailto:${'a' * 400}@example.org',
        'mailto:%C3%BC@example.org',
      ]) {
        expect(_mail(no), isNull, reason: no);
      }
    });

    test('is refused if its words are odd or too many', () {
      for (final no in [
        'subject=out%0D%0ABcc:%20b@example.net',
        'subject=out%0ABcc:%20b@example.net',
        'subject=out%00',
        'subject=%E2%80%AEtuo',
        'subject=%FF',
        'subject=a&subject=b',
        'body=a&body=b',
        'body=a%00b',
        'body=a%0Db',
        'body=%E2%80%8Bhidden',
        'subject=${'a' * 501}',
        'body=${'a' * 2001}',
        'body=${'%41' * 15000}',
      ]) {
        expect(_mail('mailto:l@example.org?$no'), isNull, reason: no);
      }
      expect(_mail('mailto:l@example.org?body=${'a' * 2000}'), isNotNull);
    });

    test('has no header that the sender has made up', () {
      final way = _mail(
        'mailto:l@example.org?subject=out%20Bcc:%20b@example.net&'
        'body=%0D%0ABcc:%20b@example.net%0D%0A.%0D%0AFrom:%20x',
      )!;
      final bytes = writeMail(
        MailDraft(
          from: const MailContact('anna@example.net'),
          to: [MailContact(way.address)],
          subject: way.subject,
          text: way.text,
          written: DateTime.utc(2026),
        ),
        messageId: 'x@example.net',
      );
      final names = [
        for (final line in LineSplitter.split(ascii.decode(headBlockOf(bytes))))
          if (line.isNotEmpty && !line.startsWith(' ')) line.split(':').first,
      ];
      expect(names, [
        'Date', 'From', 'To', 'Subject', 'Message-ID', 'MIME-Version', //
        'Content-Type', 'Content-Transfer-Encoding',
      ]);
    });
  });
}
