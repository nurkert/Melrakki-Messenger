// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import '../server/imap.dart';
import '../server/smtp.dart';
import '../server/wire.dart';
import '../store/mail_values.dart';

/// Opens the connections to the servers of an account.
final class MailLines {
  const MailLines({this.trusted, this.limits = const ServerLimits()});

  /// For tests, whose servers no authority knows. Otherwise the certificates of
  /// the system count.
  final SecurityContext? trusted;
  final ServerLimits limits;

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
  );
}
