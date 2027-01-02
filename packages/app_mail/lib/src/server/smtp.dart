// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart'
    show AuthMechanism, MailAddress, SmtpClient;
// Not exported, but needed to hand over a connection of our own. The version
// is pinned.
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/client_base.dart'
    show ConnectionInfo;

import '../store/mail_values.dart' show MailServer;
import 'wire.dart';

/// What became of a mail. [unknown] is never tried again by itself.
enum Sending { sent, notSent, unknown }

class _Client extends SmtpClient {
  // What a server learns about this device is nothing.
  _Client() : super('[127.0.0.1]');

  @override
  void log(dynamic logObject, {bool isClient = true, String? initial}) {}
}

/// enough_mail's low-level SMTP client behind our own connection, limits and
/// times. No type of it is seen outside of this folder.
final class SmtpSession {
  SmtpSession._(this.limits);

  /// Connects and signs in, only over an encrypted connection with a checked
  /// certificate.
  static Future<SmtpSession> open(
    MailServer server, {
    required String userName,
    required String password,
    SecurityContext? trusted,
    ServerLimits limits = const ServerLimits(),
    Ending? ending,
    Dial dial = dialHost,
  }) async {
    final session = await _connect(server, trusted, limits, ending, dial);
    try {
      await session._run((client) {
        final can = client.serverInfo.authMechanisms;
        return client.authenticate(
          userName,
          password,
          can.contains(AuthMechanism.login) &&
                  !can.contains(AuthMechanism.plain)
              ? AuthMechanism.login
              : AuthMechanism.plain,
        );
      }, MailProblem.signInRefused);
      return session;
    } on Object {
      session.close();
      rethrow;
    }
  }

  /// Whether an SMTP server with a good certificate is there, and takes
  /// passwords. It hears no name.
  static Future<bool> takesPasswords(
    MailServer server, {
    SecurityContext? trusted,
    ServerLimits limits = const ServerLimits(),
    Ending? ending,
    Dial dial = dialHost,
    void Function(X509Certificate certificate)? refused,
  }) async {
    final session = await _connect(
      server,
      trusted,
      limits,
      ending,
      dial,
      refused,
    );
    final can = session._client.serverInfo.authMechanisms;
    session.close();
    return can.contains(AuthMechanism.plain) ||
        can.contains(AuthMechanism.login);
  }

  static Future<SmtpSession> _connect(
    MailServer server,
    SecurityContext? trusted,
    ServerLimits limits,
    Ending? ending,
    Dial dial, [
    void Function(X509Certificate certificate)? refused,
  ]) async {
    final session = SmtpSession._(limits);
    final socket = session._socket = await openGuarded(
      server.host,
      server.port,
      protocol: MailProtocol.smtp,
      security: server.security,
      trusted: trusted,
      limits: limits,
      ending: ending,
      dial: dial,
      refused: refused,
    );
    socket
      ..onAnswer = session._see
      ..onWrite = session._asks;
    unawaited(ending?.asked.then((_) => session.close()));
    socket.zone.run(
      () => session._client.connect(
        socket,
        connectionInformation: ConnectionInfo(
          server.host,
          server.port,
          isSecure: true,
        ),
      ),
    );
    try {
      await Future.any([session._greeted.future, socket.ended])
          .timeout(limits.connect);
      if (socket.problem case final problem?) throw problem;
      await session._run((client) => client.ehlo(), MailProblem.refused);
      return session;
    } on TimeoutException {
      session.close();
      throw const MailFault(MailProblem.silent);
    } on Object {
      session.close();
      rethrow;
    }
  }

  final ServerLimits limits;
  final _client = _Client();
  late final GuardedSocket _socket;
  final _greeted = Completer<void>();

  /// Questions without an answer. Each write of enough_mail is one.
  int _open = 0;

  /// The last question that was a command, and the code of the last reply.
  String _asked = '';
  String? _code;
  String? _refusal, _began;
  bool _wantsAppPassword = false, _isRecipientRefused = false;

  /// The reply that comes now speaks of the sender, and the first refusal did.
  bool _namesSender = false, _isSenderRefused = false;

  /// The server may have the whole mail. True before the first byte of it
  /// leaves.
  bool _handedOver = false;

  bool get isOpen => _socket.problem == null;

  void _asks(String? text) {
    if (_asked.startsWith('DATA') && _code == '354') {
      _handedOver = true;
    } else {
      _asked = text!;
      if (_control.hasMatch(text.substring(0, text.length - 2))) {
        throw const MailFault(MailProblem.refused);
      }
    }
    _open++;
  }

  static final _control = RegExp(r'[\r\n\x00]');

  void close() {
    _socket.break_(MailProblem.cancelled);
    _socket.zone.runGuarded(() => unawaited(_client.disconnect()));
  }

  static final _line = RegExp(r'^(\d{3})(?:([ -])[^\r\n]*)?\r\n$');

  bool _see(RawAnswer answer) {
    final line = answer.lines.single;
    final found = _line.firstMatch(line);
    if (found == null) {
      _socket.break_(MailProblem.unreadable);
      return true;
    }
    // A reply that nobody asked for would be taken for the answer to the next
    // question.
    if (_open == 0 && _greeted.isCompleted) {
      _socket.break_(
        found[1] == '421' ? MailProblem.lost : MailProblem.unreadable,
      );
      return true;
    }
    // One reply has one code; with two nobody can tell which counts.
    if (_began != null && _began != found[1]) {
      _socket.break_(MailProblem.unreadable);
      return true;
    }
    if (asksForAppPassword(line)) _wantsAppPassword = true;
    if (refusesSender(line)) _namesSender = true;
    _began = found[2] == '-' ? found[1] : null;
    if (_began != null) return false;
    if (!_greeted.isCompleted) {
      if (found[1] != '220') _socket.break_(MailProblem.refused);
      _greeted.complete();
      return false;
    }
    _open--;
    _code = found[1];
    if ('45'.contains(_code![0]) && _refusal == null) {
      _refusal = _code;
      _isSenderRefused =
          _code!.startsWith('5') &&
          (_namesSender ||
              // What is refused there is the address, or else the size.
              _asked.startsWith('MAIL') &&
                  const {'550', '553', '554'}.contains(_code));
      _isRecipientRefused = !_isSenderRefused && _asked.startsWith('RCPT');
    }
    _namesSender = false;
    return false;
  }

  Future<T> _run<T>(
    Future<T> Function(SmtpClient client) command,
    MailProblem no,
  ) {
    _code = _refusal = null;
    _wantsAppPassword = _isRecipientRefused = _isSenderRefused = false;
    return _socket.run(
      // Also what enough_mail throws at once, such as for an address with a
      // line end.
      () async => command(_client),
      // The first refusal, and not the answer to the RSET that follows it.
      (error) => _socket.problem ?? _refusedWith(no),
      silence: () =>
          _handedOver && !_socket.isSending ? limits.taking : limits.silence,
    );
  }

  MailFault _refusedWith(MailProblem no) {
    final code = _refusal ?? _code;
    if (no == MailProblem.signInRefused) {
      if (_wantsAppPassword) {
        return const MailFault(MailProblem.appPasswordNeeded);
      }
      // A 4xx says that the server cannot now, not that the password is wrong.
      if (code?.startsWith('4') ?? true) {
        return MailFault(MailProblem.refused, code);
      }
    }
    return MailFault(
      _isSenderRefused
          ? MailProblem.senderRefused
          : _isRecipientRefused
          ? MailProblem.recipientRefused
          : no,
      code,
    );
  }

  /// Sends a finished mail, which consists of ASCII only. It never throws a
  /// [MailFault], and says "not sent" only when that is certain. If one of [to]
  /// is refused, it goes to nobody.
  Future<(Sending, MailFault?)> send(
    String mail, {
    required String from,
    required List<String> to,
  }) async {
    if (_socket.isBusy) throw StateError('one command at a time');
    _handedOver = false;
    // Some servers take a dot between single line feeds for the end, and what
    // follows for commands: whoever is quoted in a mail could write another one
    // in our name.
    final text = mail.replaceAll(RegExp(r'\r\n|\r|\n'), '\r\n');
    if (text.codeUnits.any((unit) => unit > 126 || unit == 0)) {
      return (Sending.notSent, const MailFault(MailProblem.refused));
    }
    MailFault? fault;
    try {
      await _run(
        (client) => client.sendMessageText(text, MailAddress('', from), [
          for (final one in to) MailAddress('', one),
        ]),
        MailProblem.refused,
      );
    } on MailFault catch (told) {
      fault = told;
    }
    // Only what the server said to the whole mail counts, not what enough_mail
    // makes of it: it calls a mail sent after 250 for DATA, and refused after a
    // second 354.
    final last = _handedOver ? _code?.substring(0, 1) : '5';
    _handedOver = false;
    if (last == '2') return (Sending.sent, null);
    if (last == '4' || last == '5') {
      return (
        Sending.notSent,
        fault ?? const MailFault(MailProblem.unreadable),
      );
    }
    _socket.break_(MailProblem.unreadable);
    return (Sending.unknown, _socket.problem);
  }
}
