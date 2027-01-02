// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/server/imap.dart';
import 'package:app_mail/src/sync/mail_lines.dart';
import 'package:app_vault/app_vault.dart';
import 'package:sqflite_common/sqlite_api.dart' show Database;

import '../../../packages/app_mail/test/support/mail_servers.dart'
    show namesNone, silentKeys;

/// The mail of the app at the servers of tool/with_mail_server.sh, whose
/// certificate only a test trusts. Everything else is as in the app.
final class RealMail {
  /// [told] is JSON in base64, see tool/test_real_app.sh.
  RealMail(String told)
    : _told = (jsonDecode(utf8.decode(base64.decode(told))) as Map)
          .cast<String, String>();

  final Map<String, String> _told;
  String get password => _told['password']!;
  String get incoming => 'localhost:${_told['imaps']}';
  String get outgoing => 'localhost:${_told['smtps']}';

  /// By its content, because the app may not read files of others on a Mac.
  SecurityContext get _trusted =>
      SecurityContext()
        ..setTrustedCertificatesBytes(ascii.encode(_told['ca']!));

  Future<MailDesk?> open(DeviceProfile profile, VaultSession session) async =>
      profile is PersonalProfile
      ? VaultMailDesk.open(
          databases: _Files(session),
          profile: profile,
          lines: MailLines(trusted: _trusted, dial: _dial),
          keys: silentKeys(),
          fetch: (_) async => null,
          records: namesNone,
          undo: const Duration(seconds: 1),
        )
      : null;

  /// Nobody else is ever looked for, such as the servers of a domain.
  static Future<ConnectionTask<Socket>> _dial(String host, int port) =>
      host == 'localhost'
      ? Socket.startConnect(host, port)
      : throw const SocketException('Failed host lookup');

  Future<ImapSession> _imap(String user) => ImapSession.open(
    MailServer(
      host: 'localhost',
      port: int.parse(_told['imaps']!),
      security: TransportSecurity.tls,
    ),
    userName: user,
    password: password,
    trusted: _trusted,
  );

  /// Another program writes from [other] to [user].
  Future<void> deliver(String user, String other, String word) async {
    final session = await _imap(user);
    await session.append(
      utf8.encode(
        'From: Ben <$other>\r\nTo: $user\r\nSubject: $word letter\r\n'
        'Message-ID: <1.$user>\r\n'
        'Date: Tue, 01 Dec 2026 12:00:00 +0000\r\nMIME-Version: 1.0\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n\r\n$word by mail\r\n',
      ),
      'INBOX',
      flags: MailFlags.none,
    );
    session.close();
  }

  /// Whether one mail has come to [user], and says [word].
  Future<bool> hasOne(String user, String word) async {
    final session = await _imap(user);
    try {
      if ((await session.select('INBOX')).count == 0) return false;
      final mail = await readMail((await session.bytes(1))!);
      return mail is MailContent && (mail.plain ?? '').contains(word);
    } finally {
      session.close();
    }
  }
}

final class _Files implements MailDatabases {
  _Files(this._session);

  final VaultSession _session;

  @override
  Future<Database> open(String name) => _session.openDatabase(name);

  @override
  int? freeSpace() => _session.freeSpace();

  @override
  Future<SearchIndex> openIndex(String name) => _session.openSearchIndex(name);

  @override
  Future<void> delete(String name) => _session.deleteDatabase(name);
}
