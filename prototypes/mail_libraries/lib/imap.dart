// SPDX-License-Identifier: AGPL-3.0-or-later
// enough_mail's low-level IMAP client behind our own connection, limits and times.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';
// Not exported, but needed to hand over a connection of our own. The version is pinned.
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/client_base.dart' show ConnectionInfo;

import 'wire.dart';

/// UIDs from and to, both included. Never written out one by one, because a server may
/// say `1:4294967295`.
typedef UidRange = ({int from, int to});

/// What the server said without being asked, in its order.
sealed class Change {
  const Change();
}

/// The mail has these flags now. Without a UID nobody can tell which one it is.
class Flagged extends Change {
  const Flagged(this.uid, this.flags, this.modSequence);
  final int? uid;
  final Set<String> flags;
  final int? modSequence;
}

class Vanished extends Change {
  const Vanished(this.uids);
  final List<UidRange> uids;
}

/// Without QRESYNC only the place in the list is known.
class Expunged extends Change {
  const Expunged(this.place);
  final int place;
}

/// The folder holds this many mails now.
class Count extends Change {
  const Count(this.mails);
  final int mails;
}

class Folder {
  Folder(this.box, this.encoded);

  /// For the commands of enough_mail, which take its [encoded] name as it is.
  final Mailbox box;
  final String encoded;
  String get path => box.path;
}

/// enough_mail's client with its mouth shut and its mistakes heard.
class _Client extends ImapClient {
  _Client(this._session);
  final ImapSession _session;

  /// enough_mail skips what it cannot read and only mentions it here. A change that was
  /// skipped is lost for good once the next state is stored, so the connection ends.
  @override
  void log(dynamic logObject, {bool isClient = true, String? initial}) {
    if (logObject is String && (logObject.startsWith('Unable to parse') || logObject.startsWith('Protocol error'))) {
      _session._socket.break_(MailProblem.unreadable);
    }
  }

  @override
  void fireEvent(ImapEvent event) {
    if (event is ImapFetchEvent) {
      final mail = event.message;
      if (mail.flags case final flags?) _session._changes.add(Flagged(mail.uid, {...flags}, mail.modSequence));
    }
    if (!_session._news.isClosed) _session._news.add(null);
  }
}

class ImapSession {
  ImapSession._(this.limits);

  /// Connects and signs in with [signIn]. The name and the password go out only over an
  /// encrypted connection with a checked certificate.
  static Future<ImapSession> open(
    String host,
    int port, {
    required Future<Object?> Function(ImapClient) signIn,
    bool oauthBearer = false,
    Encryption encryption = Encryption.atOnce,
    SecurityContext? trusted,
    Limits limits = const Limits(),
  }) async {
    final session = ImapSession._(limits).._bearer = oauthBearer;
    final socket = session._socket = await openGuarded(host, port,
        protocol: MailProtocol.imap,
        encryption: encryption,
        trusted: trusted,
        limits: limits,
        onBroken: session._breakWith);
    final client = session._client = _Client(session);
    socket.onAnswer = session._see;
    final greeted = session._greeted.future;
    session._zone.run(() => client.connect(socket, connectionInformation: ConnectionInfo(host, port, isSecure: true)));
    try {
      await Future.any([greeted, session._broken.future]).timeout(limits.connect);
      if (session._problem case final problem?) throw problem;
      await session.run(signIn, signingIn: true);
      // Asked again: before signing in a server tells only half of it.
      await session.run((client) => client.capability());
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
  late final GuardedSocket _socket;
  late final _Client _client;
  final _greeted = Completer<void>();
  final _broken = Completer<void>();
  final _news = StreamController<void>.broadcast();
  MailFault? _problem;
  final _changes = <Change>[];
  RawAnswer? _lastFetch;
  Map<String, int> _status = const {};
  bool _busy = false, _signingIn = false, _bearer = false, _raw = false;

  // enough_mail prints lines of the server; here they go nowhere. An error nobody waits
  // for ends the connection instead of the app.
  late final Zone _zone = Zone.current.fork(
    specification: ZoneSpecification(
      print: (_, _, _, _) {},
      handleUncaughtError: (_, _, _, _, _) => _socket.break_(MailProblem.unreadable),
    ),
  );

  bool get isOpen => _problem == null;
  bool can(String ability) => _client.serverInfo.supports(ability);

  /// Something came without being asked, while [idle] runs.
  Stream<void> get news => _news.stream;

  /// The changes since the last call.
  List<Change> takeChanges() {
    final taken = List.of(_changes);
    _changes.clear();
    return taken;
  }

  void _breakWith(MailFault problem) {
    _problem ??= problem;
    if (!_broken.isCompleted) _broken.complete();
    if (!_news.isClosed) unawaited(_news.close());
  }

  /// Ends the connection at once; what is running fails as cancelled.
  void close() {
    _breakWith(const MailFault(MailProblem.cancelled));
    _socket.destroy();
    // Also ends what still waits inside of enough_mail.
    _zone.runGuarded(() => _client.disconnect());
  }

  static final _vanished = RegExp(r'^\* VANISHED (?:\(EARLIER\) )?([0-9:,]+)\r\n$', caseSensitive: false);
  static final _place = RegExp(r'^\* (\d{1,10}) (EXPUNGE|EXISTS)\r\n$', caseSensitive: false);
  static final _numbers = RegExp(r'\(((?:[A-Z-]+ \d{1,19} ?)*)\)\r\n$', caseSensitive: false);
  static final _fetch = RegExp(r'^\* \d+ FETCH ', caseSensitive: false);

  bool _see(RawAnswer answer) {
    final line = answer.lines.first;
    if (!_greeted.isCompleted) {
      if (!line.startsWith('* OK')) _socket.break_(MailProblem.refused);
      _greeted.complete();
      return false;
    }
    if (line.startsWith('* VANISHED')) {
      // enough_mail writes every UID out and drops what comes during a FETCH.
      final found = _vanished.firstMatch(line);
      if (found == null) {
        _socket.break_(MailProblem.unreadable);
        return true;
      }
      _changes.add(Vanished([
        for (final range in found[1]!.split(','))
          if (range.split(':') case final ends)
            (from: int.parse(ends.first), to: int.parse(ends.last))
      ]));
      if (!_news.isClosed) _news.add(null);
      return true;
    }
    // enough_mail hears these during some commands only.
    if (_place.firstMatch(line) case final found?) {
      final number = int.parse(found[1]!);
      _changes.add(found[2]!.toUpperCase() == 'EXISTS' ? Count(number) : Expunged(number));
      if (!_news.isClosed) _news.add(null);
    }
    // enough_mail stumbles over a quote in the name. The numbers are at the end in any case.
    if (line.startsWith('* STATUS ')) {
      final found = _numbers.firstMatch(answer.lines.last);
      if (found == null) {
        _socket.break_(MailProblem.unreadable);
      } else {
        final words = found[1]!.split(' ');
        _status = {for (var i = 0; i + 1 < words.length; i += 2) words[i].toUpperCase(): int.parse(words[i + 1])};
      }
      return true;
    }
    // A refused token comes as a question, and the refusal only after an answer (RFC 7628).
    // enough_mail 3.0.0 stays silent; 3.0.1 and later answer.
    if (_bearer && _signingIn && line.startsWith('+ ')) {
      _socket.write('AQ==\r\n');
      return true;
    }
    if (_fetch.hasMatch(line)) {
      if (!_sound(answer)) {
        _socket.break_(MailProblem.unreadable);
        return true;
      }
      _lastFetch = answer;
      // Else enough_mail reads the bytes as a mail and changes single line feeds.
      if (_raw && answer.literals.isNotEmpty) return true;
    }
    if (line.startsWith('* BYE') && !_leaving) {
      _socket.break_(MailProblem.lost);
      return true;
    }
    return false;
  }

  static final _item = RegExp(
      r'(?:UID ([1-9]\d{0,9})|MODSEQ \((\d{1,19})\)|FLAGS \([^()"]*\)|INTERNALDATE "[^"]*"|RFC822\.SIZE \d{1,19})(?= |\)\r\n$)',
      caseSensitive: false);
  static final _watched = RegExp(r'(?:UID|MODSEQ|FLAGS|INTERNALDATE|RFC822\.SIZE) ', caseSensitive: false);

  /// Whether the parts of a FETCH that the state of a folder rests on are what the standard
  /// says. enough_mail leaves out in silence what is not.
  static bool _sound(RawAnswer answer) {
    if (!answer.balanced || !answer.lines.last.endsWith(')\r\n')) return false;
    final line = answer.lines.first;
    var at = line.indexOf('(') + 1, depth = 0;
    if (at == 0) return false;
    var quoted = false, fresh = true;
    // Only the first line: literals come last in every answer to what is asked here, and a
    // word behind one would be found by enough_mail or be missing in the result.
    while (at < line.length) {
      final char = line[at];
      if (quoted) {
        if (char == r'\') at++;
        if (char == '"') quoted = false;
      } else if (depth == 0 && fresh && _watched.matchAsPrefix(line, at) != null) {
        final found = _item.matchAsPrefix(line, at);
        if (found == null) return false;
        at = found.end;
        continue;
      } else if (char == '"') {
        quoted = true;
      } else if (char == '(') {
        depth++;
      } else if (char == ')') {
        depth--;
      }
      fresh = char == ' ';
      at++;
    }
    return true;
  }

  bool _leaving = false;

  /// Runs one command. It ends in any case: with its result, with [MailProblem.refused] and
  /// the connection still good, or with the connection closed.
  Future<T> run<T>(Future<T> Function(ImapClient) command, {bool signingIn = false}) async {
    if (_problem case final problem?) throw problem;
    if (_busy) throw StateError('one command at a time');
    _busy = true;
    _signingIn = signingIn;
    _lastFetch = null;
    _socket.newCommand();
    final result = Completer<T>();
    // Completed from inside the zone, because its errors do not leave it by themselves.
    _zone.runGuarded(() => command(_client).then(
          (value) {
            if (!result.isCompleted) result.complete(value);
          },
          onError: (Object error) {
            if (!result.isCompleted) result.completeError(_told(error, signingIn));
          },
        ));
    unawaited(_broken.future.then((_) {
      if (!result.isCompleted) result.completeError(_problem!);
    }));
    final clock = Stopwatch()..start();
    final watch = Timer.periodic(_step, (_) {
      if (_socket.sinceLast.elapsed > limits.silence || clock.elapsed > limits.whole) _socket.break_(MailProblem.silent);
    });
    try {
      final value = await result.future;
      // Something of this answer could not be read.
      if (_problem case final problem?) throw problem;
      return value;
    } finally {
      watch.cancel();
      _busy = false;
    }
  }

  Duration get _step => limits.silence < const Duration(seconds: 4) ? limits.silence ~/ 4 : const Duration(seconds: 1);

  static final _code = RegExp(r'^\[?([A-Z][A-Z-]{2,30})[ \]]');
  static const _known = {
    'ALREADYEXISTS', 'AUTHENTICATIONFAILED', 'AUTHORIZATIONFAILED', 'CANNOT', 'CLIENTBUG', 'CONTACTADMIN', 'EXPIRED',
    'INUSE', 'LIMIT', 'NONEXISTENT', 'NOPERM', 'OVERQUOTA', 'PRIVACYREQUIRED', 'SERVERBUG', 'TRYCREATE', 'UNAVAILABLE', //
  };

  MailFault _told(Object error, bool signingIn) {
    if (_problem case final problem?) return problem;
    if (error is ImapException && error.details == null && error.message != null) {
      final code = _code.firstMatch(error.message!)?[1];
      return MailFault(
          signingIn ? MailProblem.signInRefused : MailProblem.refused, _known.contains(code) ? code : null);
    }
    _socket.break_(MailProblem.unreadable);
    return const MailFault(MailProblem.unreadable);
  }

  /// All folders. enough_mail leaves the escapes of a quoted name in it.
  Future<List<Folder>> folders() async => [
        for (final box in await run((client) => client.listMailboxes(recursive: true)))
          if (box.encodedPath.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!) case final name)
            Folder(
                Mailbox(
                    encodedName: name,
                    encodedPath: name,
                    flags: box.flags,
                    pathSeparator: box.pathSeparator),
                name),
      ];

  /// enough_mail encodes only what follows the last separator. With one that cannot be in a
  /// name it encodes all, and leaves the real ones as they are.
  Future<void> _naming(Future<Object?> Function(ImapClient) command) => run((client) {
        client.serverInfo.pathSeparator = '\u0000';
        return command(client);
      });

  Future<void> createFolder(String path) => _naming((client) async {
        try {
          return await client.createMailbox(path);
        } on ImapException catch (error) {
          // It was made, and only not recognised in the list.
          if (!(error.message ?? '').startsWith('Unable to find just created')) rethrow;
          return null;
        }
      });

  Future<void> renameFolder(Folder folder, String path) => _naming((client) => client.renameMailbox(folder.box, path));

  /// Such as `MESSAGES` and `UIDNEXT`, by their names in the standard.
  Future<Map<String, int>> status(Folder folder, List<StatusFlags> asked) async {
    _status = const {};
    await run((client) => client.statusMailbox(folder.box, asked));
    return _status;
  }

  /// Bytes of a mail exactly as the server has them, from [offset] on, at most [length].
  /// Null when the mail is gone.
  Future<Uint8List?> bytes(int uid, {int offset = 0, int length = 512 << 10, String part = ''}) async {
    _raw = true;
    try {
      await run((client) => client.uidFetchMessage(uid, '(UID BODY.PEEK[$part]<$offset.$length>)'));
    } finally {
      _raw = false;
    }
    final answer = _lastFetch;
    if (answer == null) return null;
    if (answer.literals.length == 1) return answer.literals.single;
    // A server may put a short text between quotes instead.
    final quoted = RegExp(r'BODY\[[^\]]*\](?:<\d+>)? (?:"((?:[^"\\]|\\.)*)"|NIL)').firstMatch(answer.lines.join());
    if (answer.literals.isEmpty && quoted != null) {
      return Uint8List.fromList((quoted[1] ?? '').replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!).codeUnits);
    }
    _socket.break_(MailProblem.unreadable);
    throw const MailFault(MailProblem.unreadable);
  }

  /// Waits until the server tells something, at most [longest].
  Future<void> idle(Duration longest) async {
    if (_problem case final problem?) throw problem;
    final heard = news.first.then((_) {}, onError: (_) {});
    await run((client) => client.idleStart(waitForContinuation: true));
    await Future.any([heard, _broken.future, Future<void>.delayed(longest)]);
    // The library itself gives up after 4 s without an answer.
    await run((client) => client.idleDone());
  }

  /// Says goodbye, but does not wait long for an answer.
  Future<void> leave() async {
    _leaving = true;
    try {
      await run((client) => client.logout()).timeout(const Duration(seconds: 2));
    } on Object {
      // Leaving is not worth an error.
    }
    close();
  }
}
