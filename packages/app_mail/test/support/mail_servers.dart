// SPDX-License-Identifier: AGPL-3.0-or-later
/// What the tests need of tool/with_mail_server.sh.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/server/imap.dart';
import 'package:app_mail/src/server/smtp.dart';
import 'package:app_mail/src/server/wire.dart';
import 'package:app_mail/src/setup/published_settings.dart';
import 'package:app_mail/src/setup/server_search.dart';
import 'package:app_mail/src/sync/account_line.dart';
import 'package:app_mail/src/sync/mail_lines.dart';
import 'package:app_mail/src/unsubscribe/one_click.dart';
import 'package:app_mail_native/app_mail_native.dart';

export 'package:app_mail/src/server/imap.dart';
export 'package:app_mail/src/server/smtp.dart';
export 'package:app_mail/src/server/wire.dart';

/// Why the tests against servers are left out, or null.
final String? noServers = Platform.environment['MAIL_HOST'] == null
    ? 'needs tool/with_mail_server.sh'
    : null;

String _env(String name) =>
    Platform.environment[name] ??
    (throw StateError('start this with tool/with_mail_server.sh'));

String get password => _env('MAIL_PASSWORD');
SecurityContext get trusted =>
    SecurityContext()..setTrustedCertificates(_env('MAIL_CA'));

MailServer serverAt(
  int port, {
  TransportSecurity security = TransportSecurity.tls,
}) => MailServer(host: _env('MAIL_HOST'), port: port, security: security);

/// Such as `IMAPS`, by the names in server/mail/README.md.
MailServer server(
  String name, {
  TransportSecurity security = TransportSecurity.tls,
}) => serverAt(int.parse(_env('MAIL_$name')), security: security);

final _http = HttpClient();

/// Asks server/mail/serve.py; its class Control lists the questions.
Future<dynamic> control(
  String what, [
  Map<String, Object?> asked = const {},
]) async {
  final request = await _http.postUrl(
    Uri.parse('${_env('MAIL_CONTROL')}/$what'),
  );
  final body = utf8.encode(jsonEncode(asked));
  request.contentLength = body.length;
  request.add(body);
  final response = await request.close();
  final answer = jsonDecode(await utf8.decodeStream(response));
  if (response.statusCode != 200) throw StateError('$what: $answer');
  return answer;
}

/// A port that behaves as server/mail/faults.py describes.
final class Fault {
  Fault._(this.port);
  final int port;

  static Future<Fault> open(Map<String, Object?> plan) async => Fault._(
    ((await control('open', plan)) as Map<String, dynamic>)['port'] as int,
  );

  Future<void> change(Map<String, Object?> plan) =>
      control('change', {...plan, 'port': port});

  /// Ends the connections that are open now.
  Future<void> cut() => control('cut', {'port': port});

  Future<List<Map<String, dynamic>>> records() async =>
      ((await control('records', {'port': port})) as List<dynamic>)
          .cast<Map<String, dynamic>>();

  Future<void> shut() => control('shut', {'port': port});
}

Future<ImapSession> imap(
  String user, {
  MailServer? at,
  String? word,
  ServerLimits limits = const ServerLimits(),
  Ending? ending,
}) => ImapSession.open(
  at ?? server('IMAPS'),
  userName: user,
  password: word ?? password,
  trusted: trusted,
  limits: limits,
  ending: ending,
);

Future<SmtpSession> smtp(
  String user, {
  MailServer? at,
  String? word,
  ServerLimits limits = const ServerLimits(),
  Ending? ending,
}) => SmtpSession.open(
  at ?? server('SMTPS'),
  userName: user,
  password: word ?? password,
  trusted: trusted,
  limits: limits,
  ending: ending,
);

/// A name nobody used yet in this run.
String someone(String what) =>
    '$what${DateTime.now().microsecondsSinceEpoch}@example.org';

var _count = 0;

Uint8List inventedMail({
  String from = 'Anna Berg <anna@example.net>',
  String to = 'bert@example.org',
  String subject = 'Plans',
  String body = 'Hello\r\n.\r\n..\r\nBye\r\n',
  String? id,
  String? answers,
}) => utf8.encode(
  'From: $from\r\nTo: $to\r\nSubject: $subject\r\n'
  'Message-ID: <${id ?? 'mail-${_count++}-${DateTime.now().microsecondsSinceEpoch}@example.net'}>\r\n'
  '${answers == null ? '' : 'In-Reply-To: <$answers>\r\n'}'
  'Date: Tue, 01 Dec 2026 12:00:00 +0000\r\nMIME-Version: 1.0\r\n'
  'Content-Type: text/plain; charset=utf-8\r\n\r\n$body',
);

/// Another program of [user]: puts mails into a folder.
Future<void> deliver(
  String user,
  List<Uint8List> mails, {
  String folder = 'INBOX',
  MailFlags flags = MailFlags.none,
  MailServer? at,
}) async {
  final session = await imap(user, at: at);
  for (final mail in mails) {
    await session.append(mail, folder, flags: flags);
  }
  session.close();
}

Future<void> makeFolders(
  String user,
  List<String> paths, {
  MailServer? at,
}) async {
  final session = await imap(user, at: at);
  final there = {for (final one in await session.folders()) one.path};
  for (final path in paths) {
    if (!there.contains(path)) await session.createFolder(path);
  }
  session.close();
}

/// The marks of the mails in a folder, by what the server itself knows of them
/// and not over IMAP.
Future<List<List<String>>> stateOf(
  String user,
  String folder, {
  String server = 'dovecot',
}) async {
  final told = await control('state', {
    'user': user,
    'folder': folder,
    'server': server,
  }) as Map<String, dynamic>;
  return [
    for (final mail in told.values)
      ((mail as List<dynamic>).first as List<dynamic>).cast<String>(),
  ];
}

/// Pauses that a test can wait for.
const quickTimes = SyncTimes(
  sent: Duration(seconds: 2),
  others: Duration(seconds: 2),
  inbox: Duration(seconds: 1),
  pauses: [Duration(milliseconds: 100), Duration(milliseconds: 500)],
);

/// No test asks a real name server.
KeyRecords silentKeys() => KeyRecords(
  ask: (name, {required limit}) =>
      (answer: Future.value(noTxtAnswer), done: Future.value()),
);

/// Nor for the servers of a domain.
Future<ServerAnswer> namesNone(
  String name,
  RecordKind kind, {
  required Duration limit,
}) async => (state: TxtState.none, servers: const <NamedServer>[]);

/// The servers here belong to no domain, as if the user had typed them in.
const typedHere = {'localhost'};

Future<VaultMailDesk> openDesk(
  MailDatabases storage, {
  SyncTimes times = quickTimes,
  Duration undo = Duration.zero,
  ServerLimits limits = const ServerLimits(),
  KeyRecords? keys,
  Future<OneClickEnd> Function(Uri address)? oneClick,
  LogoSource? logos,
  Dial dial = dialHost,
  FetchSettings? fetch,
  AskForServers records = namesNone,
  SearchTimes searchTimes = const SearchTimes(),
}) => VaultMailDesk.open(
  databases: storage,
  profile: const PersonalProfile(),
  keys: keys ?? silentKeys(),
  oneClick: oneClick,
  logos: logos,
  lines: MailLines(trusted: trusted, limits: limits, dial: dial),
  times: times,
  undo: undo,
  fetch: fetch ?? (_) async => null,
  records: records,
  searchTimes: searchTimes,
);

MailSettings settingsOf(
  String user, {
  MailServer? incoming,
  MailServer? outgoing,
}) => MailSettings(
  userName: user,
  incoming: incoming ?? server('IMAPS'),
  outgoing: outgoing ?? server('SMTPS'),
);
