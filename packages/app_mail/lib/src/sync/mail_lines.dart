// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import '../server/imap.dart';
import '../server/smtp.dart';
import '../server/wire.dart';
import '../store/mail_values.dart';

/// Opens the connections to the servers of an account.
final class MailLines {
  const MailLines({
    this.trusted,
    this.limits = const ServerLimits(),
    this.dial = dialHost,
  });

  /// For tests, whose servers no authority knows. Otherwise the certificates of
  /// the system count.
  final SecurityContext? trusted;
  final ServerLimits limits;

  /// For tests.
  final Dial dial;

  /// Whether [server] is there and takes passwords. It learns nothing. [refused]
  /// gets a certificate that does not hold.
  Future<bool> takesPasswords(
    MailServer server,
    MailProtocol protocol, {
    required Duration limit,
    Ending? ending,
    void Function(X509Certificate certificate)? refused,
  }) {
    final limits = ServerLimits(connect: limit, silence: limit, whole: limit);
    return switch (protocol) {
      MailProtocol.imap => ImapSession.takesPasswords(
        server,
        trusted: trusted,
        limits: limits,
        ending: ending,
        dial: dial,
        refused: refused,
      ),
      MailProtocol.smtp => SmtpSession.takesPasswords(
        server,
        trusted: trusted,
        limits: limits,
        ending: ending,
        dial: dial,
        refused: refused,
      ),
    };
  }

  Future<ImapSession> imap(
    MailServer server, {
    required String userName,
    required String password,
    Ending? ending,
  }) => ImapSession.open(
    server,
    userName: userName,
    password: password,
    trusted: trusted,
    limits: limits,
    ending: ending,
    dial: dial,
  );

  Future<SmtpSession> smtp(
    MailServer server, {
    required String userName,
    required String password,
    Ending? ending,
  }) => SmtpSession.open(
    server,
    userName: userName,
    password: password,
    trusted: trusted,
    limits: limits,
    ending: ending,
    dial: dial,
  );
}
