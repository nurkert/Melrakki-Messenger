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
        limits: limits,
        onBroken: session._breakWith);
    socket
      ..onAnswer = session._see
      ..onWrite = () => session._open++;
    session._zone.run(() => session._client.connect(socket, connectionInformation: ConnectionInfo(host, port, isSecure: true)));
    try {
      await Future.any([session._greeted.future, session._broken.future]).timeout(limits.connect);
      if (session._problem case final problem?) throw problem;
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
  final _greeted = Completer<void>(), _broken = Completer<void>();
  MailFault? _problem;
  bool _busy = false, _handedOver = false;

  /// Questions without an answer. Each write of enough_mail is one.
  int _open = 0;
  String? _code;

  late final Zone _zone = Zone.current.fork(
    specification: ZoneSpecification(
      print: (_, _, _, _) {},
      handleUncaughtError: (_, _, _, _, _) => _socket.break_(MailProblem.unreadable),
    ),
  );

  void _breakWith(MailFault problem) {
    _problem ??= problem;
    if (!_broken.isCompleted) _broken.complete();
  }

  void close() {
    _breakWith(const MailFault(MailProblem.cancelled));
    _socket.destroy();
    _zone.runGuarded(() => _client.disconnect());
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
    if (found[2] == '-') return false;
    if (!_greeted.isCompleted) {
      if (found[1] != '220') _socket.break_(MailProblem.refused);
      _greeted.complete();
      return false;
    }
    _open--;
    _code = found[1];
    // From here on the server may have the whole mail.
    if (found[1] == '354') _handedOver = true;
    return false;
  }

  Future<T> _run<T>(Future<T> Function(SmtpClient) command, MailProblem no) async {
    if (_problem case final problem?) throw problem;
    if (_busy) throw StateError('one command at a time');
    _busy = true;
    _code = null;
    _socket.newCommand();
    final result = Completer<T>();
    _zone.runGuarded(() => command(_client).then(
          (value) {
            if (!result.isCompleted) result.complete(value);
          },
          onError: (Object error) {
            if (!result.isCompleted) result.completeError(_problem ?? MailFault(no, error is SmtpException ? '${error.response.code ?? _code}' : _code));
          },
        ));
    unawaited(_broken.future.then((_) {
      if (!result.isCompleted) result.completeError(_problem!);
    }));
    final clock = Stopwatch()..start();
    final step = limits.silence < const Duration(seconds: 4) ? limits.silence ~/ 4 : const Duration(seconds: 1);
    final watch = Timer.periodic(step, (_) {
      if (_socket.sinceLast.elapsed > limits.silence || clock.elapsed > limits.whole) _socket.break_(MailProblem.silent);
    });
    try {
      return await result.future;
    } finally {
      watch.cancel();
      _busy = false;
    }
  }

  /// Sends a finished mail. It never throws, and says "not sent" only when that is certain.
  Future<(Sending, MailFault?)> send(String mail, {required String from, required List<String> to}) async {
    _handedOver = false;
    try {
      await _run(
          (client) => client.sendMessageText(mail, MailAddress('', from), [for (final one in to) MailAddress('', one)]),
          MailProblem.refused);
      // enough_mail calls it sent when DATA is answered with 250, and the mail never went out.
      if (!_handedOver) return (Sending.notSent, const MailFault(MailProblem.unreadable));
      return (Sending.sent, null);
    } on MailFault catch (fault) {
      final answered = fault.problem == MailProblem.refused;
      return (!_handedOver || answered ? Sending.notSent : Sending.unknown, fault);
    }
  }
}
