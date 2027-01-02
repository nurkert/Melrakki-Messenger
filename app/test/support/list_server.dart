// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/unsubscribe/one_click.dart';
import 'package:app_mail/src/web/open_web.dart';

import '../../../packages/app_mail/test/support/signed.dart'
    show foundTxt, noTxt;
import 'mail_hands.dart';

/// The server of a newsletter on this computer, with a certificate for a name
/// that no name server knows.
final class ListServer {
  ListServer._(this._folder, this._server, this.click);

  static Future<ListServer> open(String host) async {
    final folder = Directory.systemTemp.createTempSync('list-server-');
    final (key, certificate) = (
      '${folder.path}/key.pem',
      '${folder.path}/c.pem',
    );
    final made = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'ec', '-pkeyopt', //
      'ec_paramgen_curve:prime256v1', '-nodes', '-days', '2',
      '-keyout', key, '-out', certificate,
      '-subj', '/CN=$host', '-addext', 'subjectAltName=DNS:$host', //
      // The check of macOS wants it.
      '-addext', 'extendedKeyUsage=serverAuth',
    ]);
    if (made.exitCode != 0) throw StateError('${made.stderr}');
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain(certificate)
        ..usePrivateKey(key),
    );
    final click = OneClick(
      web: OpenWeb(
        trust: SecurityContext()..setTrustedCertificates(certificate),
        lookup: (name) async => [
          if (name == host) InternetAddress.loopbackIPv4,
        ],
        mayAsk: (_) => true,
        port: server.port,
      ),
    );
    final lists = ListServer._(
      folder,
      server,
      // Widget tests answer every request themselves, but not this one, and no
      // mail can name another port than that of every website.
      (address) => HttpOverrides.runWithHttpOverrides(
        () => click.send(address.replace(port: server.port)),
        _RealWeb(),
      ),
    );
    server.listen(lists._answer);
    return lists;
  }

  final Directory _folder;
  final HttpServer _server;

  /// Leaves a list as the app does, and finds only this server.
  final Future<OneClickEnd> Function(Uri address) click;

  /// What was asked, each with its body.
  final asked = <String>[];
  var status = 200;

  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    asked.add('${request.method} ${request.uri} $body');
    request.response.statusCode = status;
    await request.response.close();
  }

  Future<void> close() async {
    await _server.close(force: true);
    _folder.deleteSync(recursive: true);
  }
}

final class _RealWeb extends HttpOverrides {}

/// Mails that their providers have signed, and the name server that knows the
/// key.
final class SignedMails {
  SignedMails._(this.mails, this._key);

  /// Each of them from the domain in its `From`. Those with a page in [pages],
  /// by their subjects, have that in place of a few words.
  static Future<SignedMails> make(
    List<({String from, String subject, Map<String, String> head})> wanted, {
    Map<String, String> pages = const {},
  }) async {
    final python = await Process.start('python3', [
      'test/support/sign_mails.py',
    ]);
    python.stdin.write(
      jsonEncode([
        for (final (:from, :subject, :head) in wanted)
          {
            'domain': from.split('@').last.replaceAll('>', ''),
            'head': [
              ['From', from],
              ['To', 'anna@example.org'],
              ['Subject', subject],
              ['Date', 'Tue, 01 Dec 2026 12:00:00 +0000'],
              ['Message-ID', '<${newId()}>'],
              ['MIME-Version', '1.0'],
              [
                'Content-Type',
                'text/${pages[subject] == null ? 'plain' : 'html'}; charset=utf-8',
              ],
              for (final MapEntry(:key, :value) in head.entries) [key, value],
            ],
            'body':
                '${pages[subject] ?? 'Hello Anna,\r\n\r\nall about $subject.'}\r\n',
          },
      ]),
    );
    await python.stdin.close();
    final (said, problem) = await (
      utf8.decodeStream(python.stdout),
      utf8.decodeStream(python.stderr),
    ).wait;
    if (await python.exitCode != 0) throw StateError(problem);
    final made = jsonDecode(said) as Map<String, Object?>;
    return SignedMails._([
      for (final mail in made['mails']! as List<Object?>)
        latin1.encode(mail! as String),
    ], made['key']! as String);
  }

  final List<Uint8List> mails;
  final String _key;

  KeyRecords keys() => KeyRecords(
    ask: (name, {required limit}) => (
      answer: Future.value(
        name.startsWith('s2048.') ? foundTxt([_key]) : noTxt,
      ),
      done: Future<void>.value(),
    ),
  );
}
