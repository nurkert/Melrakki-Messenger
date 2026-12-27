// SPDX-License-Identifier: AGPL-3.0-or-later
// What the tests need of tool/with_mail_server.sh.
import 'dart:convert';
import 'dart:io';

import 'imap.dart';
import 'smtp.dart';
import 'wire.dart';

String _env(String name) => Platform.environment[name] ?? (throw StateError('start this with tool/with_mail_server.sh'));

final host = _env('MAIL_HOST');
final password = _env('MAIL_PASSWORD');
final trusted = SecurityContext()..setTrustedCertificates(_env('MAIL_CA'));
int port(String name) => int.parse(_env('MAIL_$name'));

final _http = HttpClient();

/// Asks server/mail/serve.py; its class Control lists the questions.
Future<dynamic> control(String what, [Map<String, Object?> asked = const {}]) async {
  final request = await _http.postUrl(Uri.parse('${_env('MAIL_CONTROL')}/$what'));
  final body = utf8.encode(jsonEncode(asked));
  request.contentLength = body.length;
  request.add(body);
  final response = await request.close();
  final answer = jsonDecode(await utf8.decodeStream(response));
  if (response.statusCode != 200) throw StateError('$what: $answer');
  return answer;
}

/// A port that behaves as server/mail/faults.py describes.
class Fault {
  Fault._(this.port);
  final int port;
  static Future<Fault> open(Map<String, Object?> plan) async =>
      Fault._(((await control('open', plan)) as Map<String, dynamic>)['port'] as int);
  Future<void> change(Map<String, Object?> plan) => control('change', {...plan, 'port': port});
  Future<List<Map<String, dynamic>>> records() async =>
      ((await control('records', {'port': port})) as List<dynamic>).cast<Map<String, dynamic>>();
  Future<void> shut() => control('shut', {'port': port});
}

Future<ImapSession> imap(String user,
        {int? at, Encryption encryption = Encryption.atOnce, Limits limits = const Limits(), String? word}) =>
    ImapSession.open(host, at ?? port('IMAPS'),
        signIn: (client) => client.login(user, word ?? password), encryption: encryption, trusted: trusted, limits: limits);

Future<SmtpSession> smtp(String user,
        {int? at, Encryption encryption = Encryption.atOnce, Limits limits = const Limits(), String? word}) =>
    SmtpSession.open(host, at ?? port('SMTPS'),
        signIn: (client) => client.authenticate(user, word ?? password),
        encryption: encryption,
        trusted: trusted,
        limits: limits);

/// A mail like most, with a dot at the start of a line.
String invented(String subject, {String from = 'anna@example.org', String to = 'bert@example.org', String body = 'Hello\r\n.\r\n..\r\nBye\r\n'}) =>
    'From: $from\r\nTo: $to\r\nSubject: $subject\r\nMessage-ID: <$subject@example.org>\r\n'
    'Date: Tue, 01 Dec 2026 12:00:00 +0000\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n$body';

/// A name nobody used yet in this run.
String someone(String what) => '$what${DateTime.now().microsecondsSinceEpoch}@example.org';

Future<void> append(ImapSession session, String mail, {String folder = 'INBOX', List<String>? flags}) =>
    session.run((client) => client.appendMessageBytes(utf8.encode(mail), targetMailboxPath: folder, flags: flags));
