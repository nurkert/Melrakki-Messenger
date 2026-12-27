// SPDX-License-Identifier: AGPL-3.0-or-later
// enough_mail's low-level IMAP client behind our own connection, limits and times.
import 'dart:async';
import 'dart:convert';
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
        limits: limits);
    final client = session._client = _Client(session);
    socket
      ..onAnswer = session._see
      ..onWrite = session._asks;
    unawaited(socket.ended.then((_) => session._news.close()));
    final greeted = session._greeted.future;
    socket.zone.run(() => client.connect(socket, connectionInformation: ConnectionInfo(host, port, isSecure: true)));
    try {
      await Future.any([greeted, socket.ended]).timeout(limits.connect);
      if (socket.problem case final problem?) throw problem;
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
  final _news = StreamController<void>.broadcast();
  final _changes = <Change>[];
  Map<String, int> _status = const {};
  bool _signingIn = false, _bearer = false, _idling = false, _searched = false;

  /// The answers with the bytes of the mail that [bytes] asks for.
  ({int uid, List<RawAnswer> found})? _wanted;

  /// The name of the command that waits for its last answer, and whether that was a no.
  String? _tag;
  bool _refused = false;

  bool get isOpen => _socket.problem == null;
  bool can(String ability) => _client.serverInfo.supports(ability);

  /// Something came without being asked, while [idle] runs.
  Stream<void> get news => _news.stream;

  /// The changes since the last call.
  List<Change> takeChanges() {
    final taken = List.of(_changes);
    _changes.clear();
    return taken;
  }

  /// Ends the connection at once; what is running fails as cancelled.
  void close() {
    _socket.break_(MailProblem.cancelled);
    // Also ends what still waits inside of enough_mail.
    _socket.zone.runGuarded(() => _client.disconnect());
  }

  static final _vanished = RegExp(r'^\* VANISHED (?:\(EARLIER\) )?([0-9:,]+)\r\n$', caseSensitive: false);
  static final _place = RegExp(r'^\* (\d{1,10}) (EXPUNGE|EXISTS)\r\n$', caseSensitive: false);
  static final _numbers = RegExp(r'\(((?:[A-Z-]+ \d{1,19} ?)*)\)\r\n$', caseSensitive: false);
  static final _fetch = RegExp(r'^\* \d+ FETCH ');
  static final _command = RegExp(r'^(a\d+) ');
  static final _last = RegExp(r'^(\S+) (OK|NO|BAD) ');
  static final _word = RegExp(r'^\* (?:\d+ )?([A-Za-z]+)');
  static final _search = RegExp(r'^\* SEARCH(?: \d{1,10})*(?: \(MODSEQ \d{1,19}\))? ?\r\n$');
  static final _range = RegExp(r'(\d{1,18}):(\d{1,18})');
  static final _control = RegExp(r'[\r\n\x00]');

  void _asks(String? text) {
    // The rest of a command, or a mail, may have lines; a command may not. enough_mail checks
    // the names of folders, but not flags, searches and what a FETCH asks for.
    final found = text == null ? null : _command.firstMatch(text);
    if (found == null) return;
    if (_control.hasMatch(text!.substring(0, text.length - 2))) throw const MailFault(MailProblem.refused);
    _tag = found[1];
    _refused = false;
  }

  /// Looks at every answer before enough_mail does. True keeps it from enough_mail.
  bool _see(RawAnswer answer) {
    final line = answer.lines.first;
    bool wrong([MailProblem problem = MailProblem.unreadable]) {
      _socket.break_(problem);
      return true;
    }

    // enough_mail cuts off spaces of every kind, and would see another answer than we do.
    if (line.trimLeft().length != line.length) return wrong();
    if (!_greeted.isCompleted) {
      if (!line.startsWith('* OK')) _socket.break_(MailProblem.refused);
      _greeted.complete();
      return false;
    }
    if (line == '+\r\n') {
      answer.instead = '+ \r\n';
      return false;
    }
    if (!line.startsWith('* ') && !line.startsWith('+ ')) {
      // The last answer. enough_mail takes everything but "OK " for a refusal.
      final found = _last.firstMatch(line);
      if (found == null || found[1] != _tag) return wrong();
      _tag = null;
      _refused = found[2] != 'OK';
      // enough_mail would wait for the beginning of IDLE without end.
      if (_refused && _idling) return wrong(MailProblem.refused);
    }
    // The standard allows small letters, but enough_mail does not hear them.
    final word = _word.firstMatch(line)?[1] ?? '';
    if (word != word.toUpperCase()) return wrong();
    // Some answers name many numbers with few letters, and enough_mail writes them all out.
    if (!line.startsWith('* ') || const {'OK', 'NO', 'BAD', 'SEARCH', 'ESEARCH', 'SORT'}.contains(word)) {
      var many = 0;
      for (final range in _range.allMatches(answer.flat)) {
        many += (int.parse(range[2]!) - int.parse(range[1]!)).abs();
        if (many > limits.words) return wrong(MailProblem.tooMuch);
      }
    }
    if (word == 'SEARCH') {
      if (!_search.hasMatch(line)) return wrong();
      _searched = true;
    }
    if (word == 'LIST' && answer.literals.length == 1 && answer.lines.last == '\r\n') {
      // [folders] takes away the escapes of a quoted name, and a literal has none.
      final name = utf8.decode(answer.literals.single, allowMalformed: true);
      if (_control.hasMatch(name)) return true; // No command can name it.
      answer.instead = '${line.substring(0, line.lastIndexOf('{'))}"${name.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}')}"\r\n';
      return false;
    }
    if (word == 'VANISHED') {
      // enough_mail writes every UID out and drops what comes during a FETCH.
      final found = _vanished.firstMatch(line);
      if (found == null) return wrong();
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
    if (word == 'STATUS') {
      final found = _numbers.firstMatch(answer.lines.last);
      if (found == null) return wrong();
      final words = found[1]!.split(' ');
      _status = {for (var i = 0; i + 1 < words.length; i += 2) words[i].toUpperCase(): int.parse(words[i + 1])};
      return true;
    }
    // A refused token comes as a question, and the refusal only after an answer (RFC 7628).
    // enough_mail 3.0.0 stays silent; 3.0.2 and later answer.
    if (_bearer && _signingIn && line.startsWith('+ ')) {
      _socket.write('AQ==\r\n');
      unawaited(_socket.flush());
      return true;
    }
    if (_fetch.hasMatch(line)) {
      final uid = _soundUid(answer);
      if (uid == null) return wrong();
      // Else enough_mail reads the bytes as a mail and changes single line feeds. Changes of
      // other mails can come at any time, also between the question and its answer.
      if (_wanted case final wanted? when _body.hasMatch(answer.flat)) {
        if (uid == wanted.uid) wanted.found.add(answer);
        return true;
      }
    }
    if (word == 'BYE' && !_leaving) return wrong(MailProblem.lost);
    return false;
  }

  static final _body = RegExp(r'[( ]BODY\[[^\]]*\](?:<(\d{1,18})>)? (?:"((?:[^"\\]|\\.)*)"|NIL)');
  static final _item = RegExp(
      r'(?:UID ([1-9]\d{0,9})|MODSEQ \((\d{1,19})\)|FLAGS \([^()"]*\)|INTERNALDATE "[^"]*"|RFC822\.SIZE \d{1,19})(?= |\)\r\n$)',
      caseSensitive: false);
  static final _watched = RegExp(r'(?:UID|MODSEQ|FLAGS|INTERNALDATE|RFC822\.SIZE) ', caseSensitive: false);

  /// The UID in a FETCH, or 0 without one. Null when a part on which the state of a folder rests
  /// is not what the standard says. enough_mail leaves out in silence what is not.
  static int? _soundUid(RawAnswer answer) {
    if (!answer.balanced || !answer.lines.last.endsWith(')\r\n')) return null;
    final line = answer.flat;
    var at = line.indexOf('(') + 1, depth = 0, uid = 0;
    if (at == 0) return null;
    var quoted = false, fresh = true;
    while (at < line.length) {
      final char = line[at];
      if (quoted) {
        if (char == r'\') at++;
        if (char == '"') quoted = false;
      } else if (depth == 0 && fresh && _watched.matchAsPrefix(line, at) != null) {
        final found = _item.matchAsPrefix(line, at);
        // A number that does not fit is none for enough_mail either.
        if (found == null || int.tryParse(found[1] ?? found[2] ?? '0') == null) return null;
        if (found[1] case final told?) uid = int.parse(told);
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
    return uid;
  }

  bool _leaving = false;

  /// Runs one command. It ends in any case: with its result, with [MailProblem.refused] and
  /// the connection still good, or with the connection closed.
  Future<T> run<T>(Future<T> Function(ImapClient) command, {bool signingIn = false}) {
    if (_idling) throw StateError('IDLE is running');
    return _run(command, signingIn);
  }

  Future<T> _run<T>(Future<T> Function(ImapClient) command, [bool signingIn = false]) async {
    _signingIn = signingIn;
    final value = await _socket.run(() => command(_client), (error) => _told(error, signingIn));
    // Something of this answer could not be read.
    if (_socket.problem case final problem?) throw problem;
    return value;
  }

  static final _code = RegExp(r'^\[?([A-Z][A-Z-]{2,30})[ \]]');
  static const _known = {
    'ALREADYEXISTS', 'AUTHENTICATIONFAILED', 'AUTHORIZATIONFAILED', 'CANNOT', 'CLIENTBUG', 'CONTACTADMIN', 'EXPIRED',
    'INUSE', 'LIMIT', 'NONEXISTENT', 'NOPERM', 'OVERQUOTA', 'PRIVACYREQUIRED', 'SERVERBUG', 'TRYCREATE', 'UNAVAILABLE', //
  };

  MailFault _told(Object error, bool signingIn) {
    if (_socket.problem case final problem?) return problem;
    // Thrown by [_asks]: nothing was sent.
    if (error is MailFault) return error;
    // Only a refusal of the server is one. enough_mail uses the same error when it gives up
    // waiting, and then the answer is still to come.
    if (_refused && error is ImapException && error.message != null) {
      final code = _code.firstMatch(error.message!)?[1];
      return MailFault(
          signingIn ? MailProblem.signInRefused : MailProblem.refused, _known.contains(code) ? code : null);
    }
    _socket.break_(error is ImapException && error.message == 'timeout' ? MailProblem.silent : MailProblem.unreadable);
    return _socket.problem!;
  }

  /// The UIDs that fit. An empty answer is one; none at all would look as if every mail were gone.
  Future<List<int>> search(String criteria) async {
    _searched = false;
    final found = await run((client) => client.uidSearchMessages(searchCriteria: criteria));
    if (!_searched) {
      _socket.break_(MailProblem.unreadable);
      throw _socket.problem!;
    }
    return found.matchingSequence?.toList() ?? const [];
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
    final found = <RawAnswer>[];
    _wanted = (uid: uid, found: found);
    try {
      await run((client) => client.uidFetchMessage(uid, '(UID BODY.PEEK[$part]<$offset.$length>)'));
    } finally {
      _wanted = null;
    }
    if (found.isEmpty) return null;
    if (found.length == 1 && found.single.literals.length < 2) {
      final body = _body.firstMatch(found.single.flat)!;
      // A server may put a short text between quotes instead of sending a literal.
      final got = found.single.literals.firstOrNull ??
          utf8.encode((body[2] ?? '').replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!));
      if (int.parse(body[1] ?? '0') == offset && got.length <= length) return got;
    }
    _socket.break_(MailProblem.unreadable);
    throw _socket.problem!;
  }

  /// Waits until the server tells something, at most [longest]. Nothing else can run meanwhile.
  /// A server that refuses it ends the connection as [MailProblem.refused].
  Future<void> idle(Duration longest) async {
    if (_idling || _socket.isBusy) throw StateError('one command at a time');
    _idling = true;
    final enough = Completer<void>();
    void end() {
      if (!enough.isCompleted) enough.complete();
    }

    final listening = news.listen((_) => end(), onDone: end);
    final timer = Timer(longest, end);
    try {
      await _run((client) => client.idleStart(waitForContinuation: true));
      await enough.future;
      // The library itself gives up after 4 s without an answer.
      await _run((client) => client.idleDone());
    } finally {
      _idling = false;
      timer.cancel();
      unawaited(listening.cancel());
    }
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
