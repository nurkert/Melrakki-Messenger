// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app/src/mail/mail_reading.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// An invented mail from the people of the hut, as their program would write it.
/// A line at its end is white on white, one link leads elsewhere, and a picture lies in the
/// web.
String hutMail(String Function(String en, String de) t) =>
    '''
<!doctype html><html><head><style>.pre{display:none;max-height:0;overflow:hidden} h1{font-size:24px;color:#1d3557} td{padding:6px}</style></head>
<body style="background:#f4f4f4"><div class="pre">${t('Your stay', 'Dein Aufenthalt')}</div>
<div style="max-width:600px;margin:0 auto;background:#ffffff;padding:24px">
<h1>${t('Your hut is ready', 'Deine Hütte ist bereit')}</h1>
<p>${t('Hello Anna, the stove is on from three o’clock. The last stretch is snowed in, so please bring <b>snow chains</b>.', 'Hallo Anna, ab drei Uhr brennt der Ofen. Das letzte Stück ist verschneit, bringt also bitte <b>Schneeketten</b> mit.')}</p>
<img src="https://img.huts.example.org/hut.jpg" width="520" height="220" alt="${t('The hut in the snow', 'Die Hütte im Schnee')}">
<table><tr><th>${t('Booked', 'Gebucht')}</th><th>${t('Price', 'Preis')}</th></tr>
<tr><td>${t('Hut for four, two nights', 'Hütte für vier, zwei Nächte')}</td><td>240 €</td></tr>
<tr><td>${t('Firewood', 'Brennholz')}</td><td>18 €</td></tr></table>
<ul><li>${t('The key is in the box beside the door', 'Der Schlüssel liegt im Kasten neben der Tür')}</li><li>${t('Take your rubbish with you', 'Nehmt euren Müll wieder mit')}</li></ul>
<p>${t('The way', 'Der Weg')}: <a href="https://huts.example.org/way">huts.example.org/way</a><br>
${t('Pay here', 'Hier bezahlen')}: <a href="https://pay.example.net/x">www.huts.example.org/pay</a></p>
<p style="color:#ffffff">huts-4711-winter</p>
<blockquote><p>${t('Can we come at three?', 'Können wir um drei kommen?')}</p></blockquote></div></body></html>''';

Uint8List mailWith(String html, {String? plain}) {
  String part(String type, String text) =>
      'Content-Type: $type; charset=utf-8\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\n'
      '${base64.encode(utf8.encode(text))}\r\n';
  const head =
      'From: Harz Huts <post@huts.example.org>\r\nTo: Anna <anna@example.org>\r\n'
      'Subject: Hut\r\nMIME-Version: 1.0\r\n';
  return utf8.encode(
    plain == null
        ? '$head${part('text/html', html)}'
        : '${head}Content-Type: multipart/alternative; boundary="b"\r\n\r\n'
              '--b\r\n${part('text/plain', plain)}--b\r\n'
              '${part('text/html', html)}--b--\r\n',
  );
}

/// Shows [raw] in a window of its own above the app.
Future<void> showMail(
  WidgetTester tester,
  Uint8List raw, {
  ViewedMail? viewed,
  Future<Uint8List> Function(Uri address)? loadPicture,
  VoidCallback? onAgain,
}) async {
  final shown = viewed ?? (await tester.runAsync(() => viewMail(raw)))!;
  final context = tester.element(find.byType(AppSplit));
  final safe = MediaQuery.paddingOf(context);
  unawaited(
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => ColoredBox(
          color: AppTheme.of(context).colors.window,
          child: MailReading(
            viewed: shown,
            raw: raw,
            loadPicture:
                loadPicture ??
                (address) async => throw StateError('nobody pressed'),
            onAgain: onAgain,
            padding: EdgeInsets.fromLTRB(
              16,
              safe.top + 12,
              16,
              safe.bottom + 24,
            ),
          ),
        ),
      ),
    ),
  );
}
