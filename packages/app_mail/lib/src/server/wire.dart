// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import '../store/mail_values.dart' show TransportSecurity;

/// What one connection may cost. None of them can be reached by an honest server
/// that is asked in the portions of `imap.dart`.
final class ServerLimits {
  const ServerLimits({
    this.answer = 2 << 20,
    this.command = 8 << 20,
    this.answers = 20000,
    this.depth = 100,
    this.words = 300000,
    this.literals = 2000,
    this.reply = 64 << 10,
    this.connect = const Duration(seconds: 20),
    this.silence = const Duration(seconds: 30),
    this.whole = const Duration(minutes: 5),
    this.taking = const Duration(minutes: 10),
  });

  /// Bytes: an answer with all its literals, all answers to one command.
  final int answer, command;

  /// How many answers one command may have; how deep the brackets of one may be, and how many
  /// words and brackets all of them may hold together, because each becomes an object. It is
  /// also how many numbers the ranges of one answer may stand for.
  final int answers, depth, words;

  /// Literals in one answer: enough_mail copies the rest of the answer for each of them.
  final int literals;

  /// Bytes in one line of an SMTP server.
  final int reply;

  /// Name, connection, encryption and greeting together; no byte in either direction; one
  /// command, and a second more for every 8 KB we send.
  final Duration connect, silence, whole;

  /// How long an SMTP server may think about a whole mail. RFC 5321 asks for 10 minutes: who
  /// gives up earlier does not know what became of the mail.
  final Duration taking;
}

/// Why something with a mail server failed. It holds no word of the server or of a person,
/// so it can be logged.
enum MailProblem {
  unreachable,

  /// Nobody knows a server with this name.
  notFound,
  untrusted,
  noEncryption,
  signInRefused,

  /// The provider takes only a password that was made for one program.
  appPasswordNeeded,

  /// The server says that IMAP is not switched on for this account.
  imapOff,

  /// The server does not take somebody to whom a mail goes.
  recipientRefused,

  /// The server does not let this account write from that address.
  senderRefused,
  refused,
  silent,
  tooMuch,
  unreadable,
  lost,
  cancelled,
}

final _appPassword = RegExp(
  r'app(?:lication)?[- ]?(?:specific )?password|app[- ]specific',
  caseSensitive: false,
);

/// Whether a server refuses a password because it is not one for programs. Its
/// words go no further.
bool asksForAppPassword(String words) => _appPassword.hasMatch(words);

final _sender = RegExp(
  r'sender (?:address |address was )?(?:rejected|refused|denied|not allowed|'
  r'not permitted|not owned|unauthori[sz]ed)|not owned by (?:the )?user|'
  r'not (?:allowed|permitted|authori[sz]ed) to (?:send|use)[^.]{0,40}'
  r'(?:\bas\b|\bfrom\b|sender|address|alias)|send ?as ?denied|'
  r'^5\d\d[ -]5\.1\.[78]\b|^5\d\d[ -]5\.7\.60\b|sender_not_allowed|'
  r'from[ -]address[^.]{0,40}(?:not|does ?n.t)',
  caseSensitive: false,
);

/// Whether a server for sending refuses because of who writes, not because of
/// who gets it. Many say so only after the recipients, or after the whole mail.
bool refusesSender(String words) => _sender.hasMatch(words);

final _imapOff = RegExp(
  r'(?:not (?:been )?enabled|disabled|turned off|switched off|deactivated)'
  r'[^.]{0,40}\bimap\b|\bimap\b[^.]{0,40}'
  r'(?:not (?:been )?enabled|disabled|turned off|switched off|deactivated)',
  caseSensitive: false,
);

/// Whether a server refuses because IMAP has to be switched on first.
bool saysThatImapIsOff(String words) => _imapOff.hasMatch(words);

final class MailFault implements Exception {
  const MailFault(this.problem, [this.code]);
  final MailProblem problem;

  /// A code from a fixed list of the standards, such as `OVERQUOTA` or `550`.
  final String? code;

  @override
  String toString() =>
      'MailFault(${problem.name}${code == null ? '' : ', $code'})';
}

enum MailProtocol { imap, smtp }

/// Gives up whatever was begun with it, at once. Used for one connection, from
/// the first step of opening it on.
final class Ending {
  final _asked = Completer<void>();

  bool get isAsked => _asked.isCompleted;
  Future<void> get asked => _asked.future;

  void ask() {
    if (!isAsked) _asked.complete();
  }
}

extension on Future<void> {
  /// Ends with the first of the two; what comes of the other is of no interest.
  Future<Never> get _asCancelled =>
      then((_) => throw const MailFault(MailProblem.cancelled));
}

/// Begins a connection to a port. Tests replace it, to have several hosts on this
/// computer.
typedef Dial = Future<ConnectionTask<Socket>> Function(String host, int port);

Future<ConnectionTask<Socket>> dialHost(String host, int port) =>
    Socket.startConnect(host, port);

/// Opens an encrypted connection whose certificate was checked, or fails.
/// [refused] gets a certificate that does not hold, which changes nothing about
/// that.
Future<GuardedSocket> openGuarded(
  String host,
  int port, {
  required MailProtocol protocol,
  required TransportSecurity security,
  SecurityContext? trusted,
  ServerLimits limits = const ServerLimits(),
  Ending? ending,
  Dial dial = dialHost,
  void Function(X509Certificate certificate)? refused,
}) async {
  final clock = Stopwatch()..start();
  Duration left() => limits.connect - clock.elapsed;
  // Each step ends with the time, or with the one who waits.
  Future<T> inTime<T>(Future<T> step) =>
      Future.any([step, if (ending != null) ending.asked._asCancelled])
          .timeout(left());
  Socket? socket;
  try {
    if (ending?.isAsked ?? false) throw const MailFault(MailProblem.cancelled);
    final task = await dial(host, port);
    final Socket connected;
    try {
      socket = connected = await inTime(task.socket);
    } on Object catch (error) {
      if (error is! TimeoutException && error is! MailFault) rethrow;
      task.cancel();
      // A connection that comes after all is closed again.
      unawaited(task.socket.then((late) => late.destroy(), onError: (_) {}));
      if (error is MailFault) rethrow;
      throw const MailFault(MailProblem.silent);
    }
    Uint8List? greeting;
    if (security == TransportSecurity.startTls) {
      greeting = await _startTls(connected, protocol, limits, inTime);
    }
    final handshake = SecureSocket.secure(
      socket,
      host: host,
      context: trusted,
      onBadCertificate: (certificate) {
        refused?.call(certificate);
        return false;
      },
    );
    // Closed by the one it is handed to.
    // ignore: close_sinks
    final SecureSocket secure;
    try {
      secure = await inTime(handshake);
    } on Object catch (error) {
      if (error is! TimeoutException && error is! MailFault) rethrow;
      // dart:io has no way to end a handshake, so the connection stays until the server or the
      // system ends it. One that is finished after all is closed.
      unawaited(handshake.then((late) => late.destroy(), onError: (_) {}));
      rethrow;
    }
    return GuardedSocket(secure, protocol, limits, greeting: greeting);
  } on MailFault {
    socket?.destroy();
    rethrow;
  } on TimeoutException {
    socket?.destroy();
    throw const MailFault(MailProblem.silent);
  } on TlsException catch (error) {
    socket?.destroy();
    final reason = error.osError?.message ?? '';
    throw MailFault(switch (error) {
      // What answers there does not speak TLS at all.
      _ when reason.contains('WRONG_VERSION_NUMBER') =>
        MailProblem.noEncryption,
      // Somebody has hung up, which says nothing about the certificate.
      _ when error.osError == null && error.message.contains('terminated') =>
        MailProblem.lost,
      _ => MailProblem.untrusted,
    });
  } on SocketException catch (error) {
    socket?.destroy();
    throw MailFault(
      error.message.startsWith('Failed host lookup')
          ? MailProblem.notFound
          : MailProblem.unreachable,
    );
  } on Object {
    socket?.destroy();
    throw const MailFault(MailProblem.unreachable);
  }
}

/// Asks for encryption before anything else is said. What the server claims to be able to
/// does not matter: it is not trusted yet. Answers with a greeting for enough_mail, which
/// waits for one and gets none after the encryption began.
Future<Uint8List> _startTls(
  Socket socket,
  MailProtocol protocol,
  ServerLimits limits,
  Future<T> Function<T>(Future<T> step) inTime,
) async {
  final held = BytesBuilder();
  Completer<void>? more;
  Object? ended;
  void wake() {
    if (more case final waiting? when !waiting.isCompleted) waiting.complete();
  }

  // Goes on into the encrypted connection.
  // ignore: cancel_subscriptions
  final listening = socket.listen(
    (data) {
      held.add(data);
      wake();
    },
    onError: (Object error) {
      ended = error;
      wake();
    },
    onDone: () {
      ended ??= const MailFault(MailProblem.lost);
      wake();
    },
  );
  Future<String> reply(RegExp whole) async {
    while (true) {
      // Read again for every piece, so it is kept short.
      if (held.length > limits.reply ~/ 8) {
        throw const MailFault(MailProblem.tooMuch);
      }
      final text = latin1.decode(held.toBytes());
      if (whole.firstMatch(text) case final found?) {
        // Words after the end of an answer were put there by somebody in between.
        if (found.end != text.length) {
          throw const MailFault(MailProblem.noEncryption);
        }
        held.clear();
        return text;
      }
      if (ended != null) throw const MailFault(MailProblem.lost);
      more = Completer();
      await inTime(more!.future);
    }
  }

  switch (protocol) {
    case MailProtocol.imap:
      // PREAUTH would forbid the encryption, so it is refused like everything else.
      if (!(await reply(RegExp(r'^[^\r\n]*\r\n'))).startsWith('* OK')) {
        throw const MailFault(MailProblem.noEncryption);
      }
      socket.write('s STARTTLS\r\n');
      if (!(await reply(RegExp(r'^(?:\*[^\r\n]*\r\n)*s [^\r\n]*\r\n')))
          .contains(RegExp('(?:^|\n)s OK'))) {
        throw const MailFault(MailProblem.noEncryption);
      }
    case MailProtocol.smtp:
      final whole = RegExp(r'^(?:\d{3}-[^\r\n]*\r\n)*\d{3}(?: [^\r\n]*)?\r\n');
      if (!(await reply(whole)).startsWith('220')) {
        throw const MailFault(MailProblem.refused);
      }
      socket.write('EHLO [127.0.0.1]\r\n');
      await reply(whole);
      socket.write('STARTTLS\r\n');
      if (!(await reply(whole)).startsWith('220')) {
        throw const MailFault(MailProblem.noEncryption);
      }
  }
  // As dart:io asks: the listener pauses, and the encrypted connection takes over.
  listening.pause();
  return ascii.encode(
    protocol == MailProtocol.imap ? '* OK encrypted\r\n' : '220 encrypted\r\n',
  );
}

/// One answer of an IMAP server: its lines, and the literals between them.
final class RawAnswer {
  RawAnswer(this.lines, this.literals, {required this.balanced});
  final List<String> lines;
  final List<Uint8List> literals;

  /// Every bracket and quote that was opened was closed again.
  final bool balanced;

  /// The whole answer in one line, with "" in place of each literal.
  late final String flat = [
    for (final (i, line) in lines.indexed)
      i < literals.length
          ? '${line.substring(0, line.lastIndexOf('{'))}""'
          : line,
  ].join();

  /// What enough_mail gets in place of this answer.
  String? instead;
}

/// A socket that hands on whole answers only, and breaks when a limit is passed.
final class GuardedSocket extends Stream<Uint8List> implements Socket {
  GuardedSocket(
    this._inner,
    this._protocol,
    this._limits, {
    Uint8List? greeting,
  }) {
    _out = StreamController<Uint8List>(
      sync: true,
      onListen: () {
        if (greeting != null) scheduleMicrotask(() => _take(greeting));
        _listening = _inner.listen(
          _take,
          onError: (Object _) => _end(),
          onDone: _end,
        );
      },
      onPause: () => _listening?.pause(),
      onResume: () => _listening?.resume(),
      onCancel: () => _listening?.cancel(),
    );
  }

  final Socket _inner;
  final MailProtocol _protocol;
  final ServerLimits _limits;
  late final StreamController<Uint8List> _out;
  StreamSubscription<Uint8List>? _listening;

  /// Called with every answer before enough_mail gets it. With true it does not get it.
  bool Function(RawAnswer answer)? onAnswer;

  /// Called before anything is sent, with its text unless it is bytes. What it throws keeps
  /// that from being sent.
  void Function(String? text)? onWrite;

  /// Why the connection ended, or null while it is good.
  MailFault? get problem => _problem;
  MailFault? _problem;
  final _ended = Completer<void>();
  Future<void> get ended => _ended.future;

  /// enough_mail prints lines of the server; here they go nowhere. An error nobody waits for
  /// ends the connection instead of the app.
  late final Zone zone = Zone.current.fork(
    specification: ZoneSpecification(
      print: (_, _, _, _) {},
      handleUncaughtError: (_, _, _, _, _) => break_(MailProblem.unreadable),
    ),
  );

  /// Fails the command that runs.
  void Function(MailFault)? _running;
  bool get isBusy => _running != null;

  /// When the last byte came or went.
  final Stopwatch _sinceLast = Stopwatch()..start();

  // What one command has cost so far.
  int _bytes = 0, _answers = 0, _words = 0, _sent = 0;

  // The answer that is coming in.
  final _held = BytesBuilder();
  int _size = 0, _literalLeft = 0, _depth = 0;
  int _last = 0;
  bool _quoted = false, _escaped = false, _balanced = true;
  // How much of "{123}" or "{123+}" the last bytes of the line were, and its number.
  int _brace = 0, _number = 0;
  final _cuts = <int>[];

  /// Runs one command. It ends in any case: with its result, with what [told] makes of its
  /// error, or with the connection closed. [silence] says how long nothing may happen.
  Future<T> run<T>(
    Future<T> Function() command,
    MailFault Function(Object error) told, {
    Duration Function()? silence,
  }) async {
    if (_problem case final known?) throw known;
    if (_running != null) throw StateError('one command at a time');
    _bytes = _answers = _words = _sent = 0;
    _sinceLast.reset();
    final result = Completer<T>();
    void fail(MailFault fault) {
      if (!result.isCompleted) result.completeError(fault);
    }

    _running = fail;
    // Completed from inside the zone, because its errors do not leave it by themselves.
    zone.runGuarded(
      () => command().then((value) {
        if (!result.isCompleted) result.complete(value);
      }, onError: (Object error) => fail(told(error))),
    );
    final clock = Stopwatch()..start();
    final step = _limits.silence < const Duration(seconds: 4)
        ? _limits.silence ~/ 4
        : const Duration(seconds: 1);
    final watch = Timer.periodic(step, (_) {
      final quiet = silence?.call() ?? _limits.silence;
      final whole =
          _limits.whole +
          Duration(seconds: _sent >> 13) +
          (quiet > _limits.silence ? quiet : Duration.zero);
      if (_sinceLast.elapsed > quiet || clock.elapsed > whole) {
        break_(MailProblem.silent);
      }
    });
    try {
      return await result.future;
    } finally {
      watch.cancel();
      _running = null;
    }
  }

  void break_(MailProblem why) {
    if (_problem != null) return;
    final fault = _problem = MailFault(why);
    _held.clear();
    _waiting.clear();
    _inner.destroy();
    _ended.complete();
    _running?.call(fault);
  }

  void _end() {
    if (_problem != null) return;
    // Half an answer is none.
    break_(MailProblem.lost);
    unawaited(_out.close());
  }

  void _take(Uint8List data) {
    if (_problem != null) return;
    _sinceLast.reset();
    _bytes += data.length;
    if (_bytes > _limits.command) return break_(MailProblem.tooMuch);
    var start = 0;
    for (var i = 0; i < data.length; i++) {
      if (_literalLeft > 0) {
        final skipped = _literalLeft < data.length - i
            ? _literalLeft
            : data.length - i;
        _literalLeft -= skipped;
        _size += skipped;
        i += skipped - 1;
        if (_literalLeft == 0) _cuts.add(_size);
        continue;
      }
      final byte = data[i];
      if (++_size >
          (_protocol == MailProtocol.imap ? _limits.answer : _limits.reply)) {
        return break_(MailProblem.tooMuch);
      }
      if (byte == 10 && _last == 13) {
        _last = 0;
        final literal = _brace == 5 ? _number : null;
        _brace = 0;
        if (_quoted) _balanced = false;
        _quoted = _escaped = false;
        if (literal != null) {
          if (_size + literal > _limits.answer) {
            return break_(MailProblem.tooMuch);
          }
          _cuts.add(_size);
          if (_cuts.length > 2 * _limits.literals) {
            return break_(MailProblem.tooMuch);
          }
          _literalLeft = literal;
          if (literal == 0) _cuts.add(_size);
          continue;
        }
        _held.add(Uint8List.sublistView(data, start, i + 1));
        start = i + 1;
        if (!_whole()) return;
        continue;
      }
      _last = byte;
      if (_protocol == MailProtocol.imap) {
        _count(byte);
        if (_depth > _limits.depth || _words > _limits.words) {
          return break_(MailProblem.tooMuch);
        }
      }
    }
    if (start < data.length) {
      _held.add(Uint8List.sublistView(data, start));
    }
  }

  void _count(int byte) {
    if (_escaped) {
      _escaped = false;
    } else if (_quoted) {
      if (byte == 0x5c) _escaped = true;
      if (byte == 0x22) _quoted = false;
    } else if (byte == 0x22) {
      _quoted = true;
      _words++;
    } else if (byte == 0x28) {
      _depth++;
      _words++;
    } else if (byte == 0x29) {
      if (--_depth < 0) _balanced = false;
    } else if (byte == 0x20 || byte == 0x2c) {
      _words++;
    }
    // The same rule as enough_mail has: it does not matter whether a quote is open.
    if (byte == 0x7b) {
      _brace = 1;
      _number = 0;
    } else if (byte >= 0x30 && byte <= 0x39 && (_brace == 1 || _brace == 2)) {
      _brace = 2;
      if (_number < 1 << 40) _number = _number * 10 + byte - 0x30;
    } else if (byte == 0x2b && _brace == 2) {
      _brace = 3;
    } else if (byte == 0x7d && (_brace == 2 || _brace == 3)) {
      _brace = 4;
    } else {
      _brace = byte == 13 && _brace == 4 ? 5 : 0;
    }
  }

  bool _whole() {
    var all = _held.takeBytes();
    final cuts = List.of(_cuts);
    final balanced = _balanced && _depth == 0;
    _cuts.clear();
    _size = _depth = 0;
    _balanced = true;
    if (++_answers > _limits.answers) {
      break_(MailProblem.tooMuch);
      return false;
    }
    final seen = onAnswer;
    if (seen != null) {
      final lines = <String>[], literals = <Uint8List>[];
      var from = 0;
      for (var i = 0; i <= cuts.length; i++) {
        final to = i < cuts.length ? cuts[i] : all.length;
        final piece = Uint8List.sublistView(all, from, to);
        i.isEven
            ? lines.add(utf8.decode(piece, allowMalformed: true))
            : literals.add(piece);
        from = to;
      }
      final answer = RawAnswer(lines, literals, balanced: balanced);
      if (seen(answer)) return _problem == null;
      if (answer.instead case final other?) {
        _hand(utf8.encode(other));
        return _problem == null;
      }
    }
    if (_problem != null) return false;
    // enough_mail does not see a literal in a line that is only "{5}" after the one before,
    // and takes the text for more of the answer. It does see "{05}". Such a line has 5 bytes
    // at its end, and before them nothing but what enough_mail takes for a space.
    final short = [
      for (var i = 2; i < cuts.length; i += 2)
        if (all[cuts[i] - 5] == 0x7b &&
            utf8
                .decode(
                  all.sublist(cuts[i - 1], cuts[i] - 5),
                  allowMalformed: true,
                )
                .trimLeft()
                .isEmpty)
          cuts[i] - 4,
    ];
    if (short.isNotEmpty) {
      final longer = BytesBuilder();
      var from = 0;
      for (final to in short) {
        longer
          ..add(Uint8List.sublistView(all, from, to))
          ..addByte(0x30);
        from = to;
      }
      longer.add(Uint8List.sublistView(all, from));
      all = longer.takeBytes();
    }
    _hand(all);
    return _problem == null;
  }

  void _hand(Uint8List data) {
    if (!_out.isClosed) _out.add(data);
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _out.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Encoding get encoding => utf8;
  @override
  set encoding(Encoding value) => throw UnsupportedError('always UTF-8');
  @override
  void write(Object? object) {
    if (_problem != null) return;
    onWrite?.call('$object');
    _waiting.add(utf8.encode('$object'));
  }

  @override
  void add(List<int> data) {
    if (_problem != null) return;
    onWrite?.call(null);
    _waiting.add(data);
  }

  final _waiting = Queue<List<int>>();
  Future<void>? _sending;
  bool get isSending => _sending != null;

  /// Sends in portions, so that a large mail on a slow line is not taken for silence.
  /// enough_mail calls it after everything it writes.
  @override
  Future<void> flush() => _sending ??= _send();
  Future<void> _send() async {
    // Later than the line above, which would otherwise keep what is already done.
    await null;
    try {
      while (_waiting.isNotEmpty) {
        final data = _waiting.removeFirst();
        for (var at = 0; at < data.length; at += 32768) {
          final portion = data.sublist(at, min(at + 32768, data.length));
          _inner.add(portion);
          await _inner.flush();
          _sinceLast.reset();
          _sent += portion.length;
          if (_problem case final known?) throw known;
        }
      }
    } on MailFault {
      rethrow;
    } on Object {
      break_(MailProblem.lost);
      throw const MailFault(MailProblem.lost);
    } finally {
      _sending = null;
    }
    if (_problem case final known?) throw known;
  }

  @override
  Future<void> close() async => destroy();
  @override
  void destroy() => break_(MailProblem.cancelled);

  @override
  Future<void> get done => _inner.done;

  // enough_mail uses nothing else of a socket.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
