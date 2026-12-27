// SPDX-License-Identifier: AGPL-3.0-or-later
// Between the network and enough_mail: opens the connection, and lets only whole
// answers of a bounded size through.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// What one connection may cost. None of them can be reached by an honest server
/// that is asked in the portions of `imap.dart`.
class Limits {
  const Limits({
    this.line = 1 << 20,
    this.literal = 1 << 20,
    this.answer = 2 << 20,
    this.command = 8 << 20,
    this.answers = 20000,
    this.depth = 100,
    this.words = 300000,
    this.reply = 64 << 10,
    this.connect = const Duration(seconds: 20),
    this.silence = const Duration(seconds: 30),
    this.whole = const Duration(minutes: 5),
  });

  /// Bytes: a line, a literal, an answer with all its literals, all answers to one command.
  final int line, literal, answer, command;

  /// How many answers one command may have; how deep the brackets of one may be, and how many
  /// words and brackets all of them may hold together, because each becomes an object.
  final int answers, depth, words;

  /// Bytes in one reply of an SMTP server.
  final int reply;

  /// Name, connection, encryption and greeting together; no byte at all; one command.
  final Duration connect, silence, whole;
}

/// Why something with a mail server failed. It holds no word of the server or of a person,
/// so it can be logged.
enum MailProblem {
  unreachable,
  untrusted,
  noEncryption,
  signInRefused,
  refused,
  silent,
  tooMuch,
  unreadable,
  lost,
  cancelled,
}

class MailFault implements Exception {
  const MailFault(this.problem, [this.code]);
  final MailProblem problem;

  /// A code from a fixed list of the standards, such as `OVERQUOTA` or `550`.
  final String? code;

  @override
  String toString() => 'MailFault(${problem.name}${code == null ? '' : ', $code'})';
}

enum MailProtocol { imap, smtp }

/// How the encryption begins. There is no way without it.
enum Encryption { atOnce, startTls }

/// Opens an encrypted connection whose certificate was checked, or fails.
Future<GuardedSocket> openGuarded(
  String host,
  int port, {
  required MailProtocol protocol,
  required Encryption encryption,
  required void Function(MailFault) onBroken,
  SecurityContext? trusted,
  Limits limits = const Limits(),
}) async {
  final clock = Stopwatch()..start();
  Duration left() => limits.connect - clock.elapsed;
  Socket? socket;
  try {
    final task = await Socket.startConnect(host, port);
    try {
      socket = await task.socket.timeout(left());
    } on TimeoutException {
      task.cancel();
      // A connection that comes after all is closed again.
      unawaited(task.socket.then((late) => late.destroy(), onError: (_) {}));
      throw const MailFault(MailProblem.silent);
    }
    Uint8List? greeting;
    if (encryption == Encryption.startTls) {
      greeting = await _startTls(socket, protocol, limits, left);
    }
    final secure = await SecureSocket.secure(socket, host: host, context: trusted).timeout(left());
    socket = secure;
    return GuardedSocket(secure, protocol, limits, onBroken, greeting: greeting);
  } on MailFault {
    socket?.destroy();
    rethrow;
  } on TimeoutException {
    socket?.destroy();
    throw const MailFault(MailProblem.silent);
  } on TlsException {
    socket?.destroy();
    throw const MailFault(MailProblem.untrusted);
  } on Object {
    socket?.destroy();
    throw const MailFault(MailProblem.unreachable);
  }
}

/// Asks for encryption before anything else is said. What the server claims to be able to
/// does not matter: it is not trusted yet. Answers with a greeting for enough_mail, which
/// waits for one and gets none after the encryption began.
Future<Uint8List> _startTls(Socket socket, MailProtocol protocol, Limits limits, Duration Function() left) async {
  final held = BytesBuilder();
  Completer<void>? more;
  Object? ended;
  void wake() {
    if (more case final waiting? when !waiting.isCompleted) waiting.complete();
  }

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
      if (held.length > limits.reply) throw const MailFault(MailProblem.tooMuch);
      final text = latin1.decode(held.toBytes());
      if (whole.firstMatch(text) case final found?) {
        // Words after the end of an answer were put there by somebody in between.
        if (found.end != text.length) throw const MailFault(MailProblem.noEncryption);
        held.clear();
        return text;
      }
      if (ended != null) throw const MailFault(MailProblem.lost);
      more = Completer();
      await more!.future.timeout(left());
    }
  }

  switch (protocol) {
    case MailProtocol.imap:
      // PREAUTH would forbid the encryption, so it is refused like everything else.
      if (!(await reply(RegExp(r'^[^\r\n]*\r\n'))).startsWith('* OK')) {
        throw const MailFault(MailProblem.noEncryption);
      }
      socket.write('s STARTTLS\r\n');
      if (!(await reply(RegExp(r'^(?:\*[^\r\n]*\r\n)*s [^\r\n]*\r\n'))).contains(RegExp('(?:^|\n)s OK'))) {
        throw const MailFault(MailProblem.noEncryption);
      }
    case MailProtocol.smtp:
      final whole = RegExp(r'^(?:\d{3}-[^\r\n]*\r\n)*\d{3}(?: [^\r\n]*)?\r\n');
      if (!(await reply(whole)).startsWith('220')) throw const MailFault(MailProblem.refused);
      socket.write('EHLO [127.0.0.1]\r\n');
      await reply(whole);
      socket.write('STARTTLS\r\n');
      if (!(await reply(whole)).startsWith('220')) throw const MailFault(MailProblem.noEncryption);
  }
  // As dart:io asks: the listener pauses, and the encrypted connection takes over.
  listening.pause();
  return ascii.encode(protocol == MailProtocol.imap ? '* OK encrypted\r\n' : '220 encrypted\r\n');
}

/// One answer of an IMAP server: its lines, and the literals between them.
class RawAnswer {
  RawAnswer(this.lines, this.literals, {required this.balanced});
  final List<String> lines;
  final List<Uint8List> literals;

  /// Every bracket and quote that was opened was closed again.
  final bool balanced;
}

/// A socket that hands on whole answers only, and breaks when a limit is passed.
class GuardedSocket extends Stream<Uint8List> implements Socket {
  GuardedSocket(this._inner, this._protocol, this._limits, this._onBroken, {Uint8List? greeting}) {
    _out = StreamController<Uint8List>(
      sync: true,
      onListen: () {
        if (greeting != null) scheduleMicrotask(() => _take(greeting));
        _listening = _inner.listen(_take, onError: (Object _) => _end(), onDone: _end);
      },
      onPause: () => _listening?.pause(),
      onResume: () => _listening?.resume(),
      onCancel: () => _listening?.cancel(),
    );
  }

  final Socket _inner;
  final MailProtocol _protocol;
  final Limits _limits;
  final void Function(MailFault) _onBroken;
  late final StreamController<Uint8List> _out;
  StreamSubscription<Uint8List>? _listening;

  /// Called with every answer before enough_mail gets it. With true it does not get it.
  bool Function(RawAnswer answer)? onAnswer;

  /// Called before anything is sent.
  void Function()? onWrite;

  /// When the last byte came.
  final Stopwatch sinceLast = Stopwatch()..start();
  bool _broken = false;

  // What one command has cost so far.
  int _bytes = 0, _answers = 0, _words = 0;

  // The answer that is coming in.
  final _held = <Uint8List>[];
  int _size = 0, _lineSize = 0, _literalLeft = 0, _depth = 0;
  int _last = 0;
  bool _quoted = false, _escaped = false, _balanced = true;
  // How much of "{123}" or "{123+}" the last bytes of the line were, and its number.
  int _brace = 0, _number = 0;
  final _cuts = <int>[];

  void newCommand() {
    _bytes = _answers = _words = 0;
    sinceLast.reset();
  }

  void break_(MailProblem problem) {
    if (_broken) return;
    _broken = true;
    _held.clear();
    _inner.destroy();
    _onBroken(MailFault(problem));
  }

  void _end() {
    if (_broken) return;
    // Half an answer is none.
    _held.clear();
    break_(MailProblem.lost);
    unawaited(_out.close());
  }

  void _take(Uint8List data) {
    if (_broken) return;
    sinceLast.reset();
    _bytes += data.length;
    if (_bytes > _limits.command) return break_(MailProblem.tooMuch);
    var start = 0;
    for (var i = 0; i < data.length; i++) {
      if (_literalLeft > 0) {
        final skipped = _literalLeft < data.length - i ? _literalLeft : data.length - i;
        _literalLeft -= skipped;
        _size += skipped;
        i += skipped - 1;
        if (_literalLeft == 0) _cuts.add(_size);
        continue;
      }
      final byte = data[i];
      _size++;
      _lineSize++;
      if (_lineSize > (_protocol == MailProtocol.imap ? _limits.line : _limits.reply)) return break_(MailProblem.tooMuch);
      if (byte == 10 && _last == 13) {
        _last = 0;
        final literal = _brace == 5 ? _number : null;
        _brace = 0;
        if (_quoted) _balanced = false;
        _quoted = _escaped = false;
        if (literal != null) {
          if (literal > _limits.literal || _size + literal > _limits.answer) return break_(MailProblem.tooMuch);
          _cuts.add(_size);
          _words += 5;
          _literalLeft = literal;
          if (literal == 0) _cuts.add(_size);
          _lineSize = 0;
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
        if (_depth > _limits.depth || _words > _limits.words) return break_(MailProblem.tooMuch);
      }
    }
    if (start < data.length) {
      // A copy: the rest of a large block would stay in memory otherwise.
      _held.add(Uint8List.fromList(Uint8List.sublistView(data, start)));
      if (_size > _limits.answer) return break_(MailProblem.tooMuch);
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
    } else if (byte == 0x20) {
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
    var all = Uint8List(_size);
    var at = 0;
    for (final piece in _held) {
      all.setRange(at, at + piece.length, piece);
      at += piece.length;
    }
    final cuts = List.of(_cuts);
    final balanced = _balanced && _depth == 0;
    _held.clear();
    _cuts.clear();
    _size = _lineSize = _depth = 0;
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
        i.isEven ? lines.add(utf8.decode(piece, allowMalformed: true)) : literals.add(piece);
        from = to;
      }
      if (seen(RawAnswer(lines, literals, balanced: balanced))) return !_broken;
    }
    if (_broken) return false;
    // enough_mail does not see a literal in a line that is only "{5}" after the one before,
    // and takes the text for more of the answer. It does see "{05}".
    for (var i = cuts.length - 2; i > 0; i -= 2) {
      final to = cuts[i];
      if (to - cuts[i - 1] == 6 && all[to - 5] == 0x7b && all[to - 3] == 0x7d) {
        all = Uint8List.fromList([...all.take(to - 4), 0x30, ...all.skip(to - 4)]);
      }
    }
    _hand(all);
    return !_broken;
  }

  void _hand(Uint8List data) {
    if (!_out.isClosed) _out.add(data);
  }

  @override
  StreamSubscription<Uint8List> listen(void Function(Uint8List)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _out.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Encoding get encoding => utf8;
  @override
  set encoding(Encoding value) => throw UnsupportedError('always UTF-8');
  @override
  void write(Object? object) => add(utf8.encode('$object'));
  @override
  void add(List<int> data) {
    if (_broken) return;
    onWrite?.call();
    _inner.add(data);
  }

  @override
  Future<void> flush() async {
    if (_broken) throw const MailFault(MailProblem.lost);
    await _inner.flush();
  }

  @override
  Future<void> close() async => destroy();
  @override
  void destroy() {
    _broken = true;
    _held.clear();
    _inner.destroy();
  }

  @override
  Future<void> get done => _inner.done;

  // enough_mail uses nothing else of a socket.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
