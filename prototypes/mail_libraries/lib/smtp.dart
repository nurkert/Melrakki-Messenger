// SPDX-License-Identifier: AGPL-3.0-or-later
// enough_mail's low-level SMTP client behind our own connection, limits and times.
import 'dart:async';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart';
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/client_base.dart' show ConnectionInfo;

import 'wire.dart';

/// What became of a mail. [unknown] is never tried again by itself.
enum Sending { sent, notSent, unknown }

class _Client extends SmtpClient {
  _Client() : super('[127.0.0.1]');
  @override
  void log(dynamic logObject, {bool isClient = true, String? initial}) {}
}

class SmtpSession {
  SmtpSession._(this.limits);

  static Future<SmtpSession> open(
    String host,
    int port, {
    required Future<Object?> Function(SmtpClient) signIn,
    Encryption encryption = Encryption.atOnce,
    SecurityContext? trusted,
    Limits limits = const Limits(),
  }) async {
    final session = SmtpSession._(limits);
    final socket = session._socket = await openGuarded(host, port,
        protocol: MailProtocol.smtp,
        encryption: encryption,
        trusted: trusted,
        limits: limits);
    socket
      ..onAnswer = session._see
      ..onWrite = session._asks;
    socket.zone.run(() => session._client.connect(socket, connectionInformation: ConnectionInfo(host, port, isSecure: true)));
    try {
      await Future.any([session._greeted.future, socket.ended]).timeout(limits.connect);
      if (socket.problem case final problem?) throw problem;
      await session._run((client) => client.ehlo(), MailProblem.refused);
      await session._run(signIn, MailProblem.signInRefused);
      return session;
    } on TimeoutException {
      session.close();
      throw const MailFault(MailProblem.silent);
    } on Object {
      session.close();
      rethrow;
    }
  }

  final Limits limits;
  final _client = _Client();
  late final GuardedSocket _socket;
  final _greeted = Completer<void>();

  /// Questions without an answer. Each write of enough_mail is one.
  int _open = 0;

  /// The last question that was a command, and the code of the last reply.
  String _asked = '';
  String? _code;
  String? _refusal, _began;

  /// The server may have the whole mail. True before the first byte of it leaves.
  bool _handedOver = false;

  void _asks(String? text) {
    if (_asked.startsWith('DATA') && _code == '354') {
      _handedOver = true;
    } else {
      _asked = text!;
      if (_control.hasMatch(text.substring(0, text.length - 2))) throw const MailFault(MailProblem.refused);
    }
    _open++;
  }

  static final _control = RegExp(r'[\r\n\x00]');

  void close() {
    _socket.break_(MailProblem.cancelled);
    _socket.zone.runGuarded(() => _client.disconnect());
  }

  static final _line = RegExp(r'^(\d{3})(?:([ -])[^\r\n]*)?\r\n$');

  bool _see(RawAnswer answer) {
    final found = _line.firstMatch(answer.lines.single);
    if (found == null) {
      _socket.break_(MailProblem.unreadable);
      return true;
    }
    // A reply that nobody asked for would be taken for the answer to the next question.
    if (_open == 0 && _greeted.isCompleted) {
      _socket.break_(found[1] == '421' ? MailProblem.lost : MailProblem.unreadable);
      return true;
    }
    // One reply has one code; with two nobody can tell which counts.
    if (_began != null && _began != found[1]) {
      _socket.break_(MailProblem.unreadable);
      return true;
    }
    _began = found[2] == '-' ? found[1] : null;
    if (_began != null) return false;
    if (!_greeted.isCompleted) {
      if (found[1] != '220') _socket.break_(MailProblem.refused);
      _greeted.complete();
      return false;
    }
    _open--;
    _code = found[1];
    if ('45'.contains(_code![0])) _refusal ??= _code;
    return false;
  }

  Future<T> _run<T>(Future<T> Function(SmtpClient) command, MailProblem no) {
    _code = _refusal = null;
    return _socket.run(
      // Also what enough_mail throws at once, such as for an address with a line end.
      () async => command(_client),
      // The first refusal, and not the answer to the RSET that follows it.
      (error) => _socket.problem ?? MailFault(no, _refusal ?? _code),
      silence: () => _handedOver && !_socket.isSending ? limits.taking : limits.silence,
    );
  }

  /// Sends a finished mail. It never throws a [MailFault], and says "not sent" only when that is
  /// certain. If one of [to] is refused, it goes to nobody.
  Future<(Sending, MailFault?)> send(String mail, {required String from, required List<String> to}) async {
    if (_socket.isBusy) throw StateError('one command at a time');
    _handedOver = false;
    // Some servers take a dot between single line feeds for the end, and what follows for
    // commands: whoever is quoted in a mail could write another one in our name.
    final text = mail.replaceAll(RegExp(r'\r\n|\r|\n'), '\r\n');
    final eight = text.codeUnits.any((unit) => unit > 127);
    if (text.contains('\u0000')) return (Sending.notSent, const MailFault(MailProblem.refused));
    if (eight && !_client.serverInfo.supports8BitMime) {
      return (Sending.notSent, const MailFault(MailProblem.refused, '8BITMIME'));
    }
    MailFault? fault;
    try {
      await _run(
          (client) => client.sendMessageText(text, MailAddress('', from), [for (final one in to) MailAddress('', one)],
              use8BitEncoding: eight),
          MailProblem.refused);
    } on MailFault catch (told) {
      fault = told;
    }
    // Only what the server said to the whole mail counts, not what enough_mail makes of it: it
    // calls a mail sent after 250 for DATA, and refused after a second 354.
    final last = _handedOver ? _code?.substring(0, 1) : '5';
    _handedOver = false;
    if (last == '2') return (Sending.sent, null);
    if (last == '4' || last == '5') return (Sending.notSent, fault ?? const MailFault(MailProblem.unreadable));
    _socket.break_(MailProblem.unreadable);
    return (Sending.unknown, _socket.problem);
  }
}
