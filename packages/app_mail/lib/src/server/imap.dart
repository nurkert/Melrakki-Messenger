// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart'
    show
        ImapClient,
        ImapEvent,
        ImapException,
        Mailbox,
        MailboxFlag,
        MessageSequence,
        QResyncParameters,
        StatusFlags,
        StoreAction;
// Not exported, but needed to hand over a connection of our own. The version
// is pinned.
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/client_base.dart'
    show ConnectionInfo;

import '../store/mail_limits.dart';
import '../store/mail_news.dart' show UidRange;
import '../store/mail_values.dart';
import 'wire.dart';

/// What the server said of one mail.
final class ToldMail {
  const ToldMail({
    required this.place,
    required this.uid,
    this.flags,
    this.modSeq,
    this.received,
    this.size,
  });

  /// In the folder, counted from 1. It changes whenever an earlier one goes.
  final int place;

  /// Null if it told none: then nobody knows which mail is meant.
  final int? uid;
  final MailFlags? flags;
  final int? modSeq;
  final DateTime? received;
  final int? size;
}

/// A folder as it was when it was opened.
typedef OpenedFolder = ({
  int uidValidity,
  int uidNext,
  int? modSeq,
  int count,

  /// What is new since the state that was asked with. Only with QRESYNC.
  List<ToldMail> changed,
  List<UidRange> gone,
});

extension on int {
  int get succ => this + 1;
}

/// Where a mail has got to.
typedef CopiedMail = ({int uidValidity, int uid});

/// enough_mail's client with its mouth shut and its mistakes heard.
class _Client extends ImapClient {
  _Client(this._session);
  final ImapSession _session;

  /// enough_mail skips what it cannot read and only mentions it here. A change
  /// that was skipped is lost for good once the next state is stored, so the
  /// connection ends.
  @override
  void log(dynamic logObject, {bool isClient = true, String? initial}) {
    if (logObject is String &&
        (logObject.startsWith('Unable to parse') ||
            logObject.startsWith('Protocol error'))) {
      _session._socket.break_(MailProblem.unreadable);
    }
  }

  @override
  void fireEvent(ImapEvent event) {}
}

/// enough_mail's low-level IMAP client behind our own connection, limits and
/// times. No type of it is seen outside of this folder. All methods throw only
/// [MailFault]; one command runs at a time.
final class ImapSession {
  ImapSession._(this.limits);

  /// Connects and signs in. The name and the password go out only over an
  /// encrypted connection with a checked certificate.
  static Future<ImapSession> open(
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
      session._signingIn = true;
      await session._run((client) => client.login(userName, password));
      session._signingIn = false;
      // Asked again: before signing in a server tells only half of it.
      await session._run((client) => client.capability());
      // Nobody may use it without having said so (RFC 7162).
      if (session.canResync) {
        try {
          await session._run((client) => client.enable(['QRESYNC']));
        } on MailFault {
          if (!session.isOpen) rethrow;
          // It only says that it can.
          session._isResyncRefused = true;
        }
      }
      return session;
    } on Object {
      session.close();
      rethrow;
    }
  }

  /// Whether an IMAP server with a good certificate is there, and takes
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
    try {
      await session._run((client) => client.capability());
      return !session._can('LOGINDISABLED');
    } finally {
      session.close();
    }
  }

  static Future<ImapSession> _connect(
    MailServer server,
    SecurityContext? trusted,
    ServerLimits limits,
    Ending? ending,
    Dial dial, [
    void Function(X509Certificate certificate)? refused,
  ]) async {
    final session = ImapSession._(limits);
    final socket = session._socket = await openGuarded(
      server.host,
      server.port,
      protocol: MailProtocol.imap,
      security: server.security,
      trusted: trusted,
      limits: limits,
      ending: ending,
      dial: dial,
      refused: refused,
    );
    final client = session._client = _Client(session);
    socket
      ..onAnswer = session._see
      ..onWrite = session._asks;
    unawaited(socket.ended.then((_) => session._news.close()));
    unawaited(ending?.asked.then((_) => session.close()));
    socket.zone.run(
      () => client.connect(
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
  late final GuardedSocket _socket;
  late final _Client _client;

  /// The folder that is open, as it was then. Null as long as none is.
  ({String path, int uidValidity})? get selected => _selected;
  ({String path, int uidValidity})? _selected;
  final _greeted = Completer<void>();
  final _news = StreamController<void>.broadcast();

  /// A mail came to the open folder, or went, after it was opened. The server
  /// says that once, with any answer, and not again when somebody waits for it.
  var _isStale = false;
  final _told = <ToldMail>[];
  final _gone = <UidRange>[];
  bool _signingIn = false, _idling = false, _searched = false;
  int? _unseen;

  /// The marks that the open folder keeps for good, in small letters. Empty if
  /// the server has not said it.
  Set<String> _keeps = const {};

  /// What [_wanted] names is asked for with its bytes.
  Map<int, Uint8List>? _bodies;
  int _offset = 0;
  CopiedMail? _copied;

  /// The name of the command that waits for its last answer, and whether that
  /// was a no.
  String? _tag;
  bool _refused = false;

  bool get isOpen => _socket.problem == null;
  bool _can(String ability) => _client.serverInfo.supports(ability);

  bool get canIdle => _can('IDLE');
  bool get canResync => _can('QRESYNC') && !_isResyncRefused;
  bool _isResyncRefused = false;
  bool get canTellChanges => _can('CONDSTORE') || canResync;
  bool get canMove => _can('MOVE');
  bool get canExpungeOne => _can('UIDPLUS');

  /// Ends the connection at once; what is running fails as cancelled.
  void close() {
    _socket.break_(MailProblem.cancelled);
    // Also ends what still waits inside of enough_mail.
    _socket.zone.runGuarded(() => unawaited(_client.disconnect()));
  }

  static final _vanished = RegExp(
    r'^\* VANISHED (?:\(EARLIER\) )?([0-9:,]+)\r\n$',
    caseSensitive: false,
  );
  static final _place = RegExp(
    r'^\* (\d{1,10}) (EXPUNGE|EXISTS)\r\n$',
    caseSensitive: false,
  );
  static final _fetch = RegExp(r'^\* (\d{1,10}) FETCH ');
  static final _command = RegExp(r'^(a\d+) ');
  static final _last = RegExp(r'^(\S+) (OK|NO|BAD) ');
  static final _word = RegExp(r'^\* (?:\d+ )?([A-Za-z]+)');
  static final _search = RegExp(
    r'^\* SEARCH(?: \d{1,10})*(?: \(MODSEQ \d{1,19}\))? ?\r\n$',
  );
  static final _status = RegExp(
    r'[( ]UNSEEN (\d{1,10})(?: [^()]*)?\) ?\r\n$',
    caseSensitive: false,
  );
  static final _range = RegExp(r'(\d{1,18}):(\d{1,18})');
  static final _newPlace = RegExp(
    r'\[(?:COPYUID (\d{1,10}) \d{1,10} (\d{1,10})|APPENDUID (\d{1,10}) (\d{1,10}))\]',
  );
  static final _control = RegExp(r'[\r\n\x00]');

  void _asks(String? text) {
    // The rest of a command, or a mail, may have lines; a command may not.
    // enough_mail checks the names of folders, but not flags, searches and what
    // a FETCH asks for.
    final found = text == null ? null : _command.firstMatch(text);
    if (found == null) return;
    if (_control.hasMatch(text!.substring(0, text.length - 2))) {
      throw const MailFault(MailProblem.refused);
    }
    _tag = found[1];
    _refused = false;
  }

  void _isNews() {
    if (!_news.isClosed) _news.add(null);
  }

  /// Looks at every answer before enough_mail does. True keeps it from
  /// enough_mail.
  bool _see(RawAnswer answer) {
    final line = answer.lines.first;
    bool wrong([MailProblem problem = MailProblem.unreadable]) {
      _socket.break_(problem);
      return true;
    }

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
      // The last answer. enough_mail takes everything but "OK " for a refusal,
      // and does not see a space at the beginning, so nothing else may pass.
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
    // Some answers name many numbers with few letters, and enough_mail writes
    // them all out.
    if (!line.startsWith('* ') ||
        const {
          'OK', 'NO', 'BAD', 'SEARCH', 'ESEARCH', 'SORT', //
        }.contains(word)) {
      var many = 0;
      for (final range in _range.allMatches(answer.flat)) {
        many += (int.parse(range[2]!) - int.parse(range[1]!)).abs();
        if (many > limits.words) return wrong(MailProblem.tooMuch);
      }
      // One mail is copied at a time, so there is one number on each side.
      if (_newPlace.firstMatch(line) case final found?) {
        final validity = int.parse(found[1] ?? found[3]!);
        final uid = int.parse(found[2] ?? found[4]!);
        if (_isUid(validity) && _isUid(uid)) {
          _copied = (uidValidity: validity, uid: uid);
        }
      }
    }
    if (word == 'SEARCH') {
      if (!_search.hasMatch(line)) return wrong();
      _searched = true;
    }
    if (word == 'STATUS') {
      // enough_mail prints what it does not know, and that has the name of the
      // folder in it.
      _unseen = int.tryParse(_status.firstMatch(answer.flat)?[1] ?? '');
      return true;
    }
    if (word == 'LIST' &&
        answer.literals.length == 1 &&
        answer.lines.last == '\r\n') {
      // [folders] takes away the escapes of a quoted name, and a literal has
      // none.
      final name = utf8.decode(answer.literals.single, allowMalformed: true);
      if (_control.hasMatch(name)) return true; // No command can name it.
      final quoted = name.replaceAllMapped(
        RegExp(r'["\\]'),
        (m) => '\\${m[0]}',
      );
      answer.instead =
          '${line.substring(0, line.lastIndexOf('{'))}"$quoted"\r\n';
      return false;
    }
    if (word == 'VANISHED') {
      // enough_mail writes every UID out and drops what comes during a FETCH.
      final found = _vanished.firstMatch(line);
      if (found == null) return wrong();
      for (final range in found[1]!.split(',')) {
        final ends = [for (final end in range.split(':')) int.tryParse(end)];
        if (ends.length > 2 || ends.any((end) => end == null || !_isUid(end))) {
          return wrong();
        }
        _gone.add((ends.first!, ends.last!));
      }
      _isStale = true;
      _isNews();
      return true;
    }
    if (_place.hasMatch(line)) {
      _isStale = true;
      _isNews();
    }
    if (_fetch.firstMatch(line) case final found?) {
      // enough_mail leaves out in silence what it cannot read, and changes
      // single line feeds in the bytes of a mail. So it does not get these.
      final told = _readMail(int.parse(found[1]!), answer);
      if (told == null) return wrong();
      _isNews();
      // Changes of other mails can come at any time, also between a question
      // and its answer.
      if (_bodies case final bodies?) {
        final body = _body.firstMatch(answer.flat);
        final uid = told.uid;
        if (body == null || uid == null) return true;
        // A server may put a short text between quotes, or say that it is empty.
        final bytes = answer.literals.length > 1
            ? null
            : answer.literals.firstOrNull ??
                  utf8.encode(
                    (body[2] ?? '').replaceAllMapped(
                      RegExp(r'\\(.)'),
                      (m) => m[1]!,
                    ),
                  );
        if (bytes == null || int.parse(body[1] ?? '0') != _offset) {
          return wrong();
        }
        if (_wanted.contains(uid)) {
          // One that does not know how to send a part says so, and sends all.
          final isAll = body[1] == null && _offset == 0;
          if (bodies.containsKey(uid) || bytes.length > _longest && !isAll) {
            return wrong();
          }
          bodies[uid] = bytes;
        }
        return true;
      }
      _told.add(told);
      return true;
    }
    if (word == 'BYE') return wrong(MailProblem.lost);
    return false;
  }

  static bool _isUid(int number) => number >= 1 && number <= MailLimits.uid;

  Set<int> _wanted = const {};
  int _longest = 0;

  static final _body = RegExp(
    r'[( ]BODY\[[^\]]*\](?:<(\d{1,18})>)? (?:"((?:[^"\\]|\\.)*)"|NIL)',
  );
  static final _item = RegExp(
    r'(?:UID ([1-9]\d{0,9})|MODSEQ \((\d{1,19})\)|FLAGS \(([^()"]*)\)'
    r'|INTERNALDATE "([^"]*)"|RFC822\.SIZE (\d{1,19}))(?= |\)\r\n$)',
    caseSensitive: false,
  );
  static final _watched = RegExp(
    r'(?:UID|MODSEQ|FLAGS|INTERNALDATE|RFC822\.SIZE) ',
    caseSensitive: false,
  );

  /// What a FETCH says. Null when a part on which the state of a folder rests is
  /// not what the standard says.
  static ToldMail? _readMail(int place, RawAnswer answer) {
    if (!answer.balanced || !answer.lines.last.endsWith(')\r\n')) return null;
    final line = answer.flat;
    var at = line.indexOf('(') + 1, depth = 0;
    if (at == 0) return null;
    int? uid, modSeq, size;
    MailFlags? flags;
    DateTime? received;
    var quoted = false, fresh = true;
    while (at < line.length) {
      final char = line[at];
      if (quoted) {
        if (char == r'\') at++;
        if (char == '"') quoted = false;
      } else if (depth == 0 &&
          fresh &&
          _watched.matchAsPrefix(line, at) != null) {
        final found = _item.matchAsPrefix(line, at);
        if (found == null) return null;
        if (found[1] case final told?) {
          uid = int.parse(told);
          if (!_isUid(uid)) return null;
        } else if (found[2] case final told?) {
          modSeq = int.tryParse(told);
          if (modSeq == null) return null;
        } else if (found[3] case final told?) {
          flags = flagsOf(told.split(' '));
        } else if (found[4] case final told?) {
          // A date that cannot be read is no reason to lose the mail.
          received = receivedOf(told);
        } else if (found[5] case final told?) {
          size = int.tryParse(told);
          if (size == null) return null;
        }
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
    return ToldMail(
      place: place,
      uid: uid,
      flags: flags,
      modSeq: modSeq,
      received: received,
      size: size,
    );
  }

  static const _flagNames = {
    MailFlag.seen: r'\Seen',
    MailFlag.answered: r'\Answered',
    MailFlag.flagged: r'\Flagged',
    MailFlag.draft: r'\Draft',
    MailFlag.deleted: r'\Deleted',
    MailFlag.forwarded: r'$Forwarded',
    MailFlag.junk: r'$Junk',
    MailFlag.notJunk: r'$NotJunk',
  };
  static final _flagsByName = {
    for (final MapEntry(:key, :value) in _flagNames.entries)
      value.toLowerCase(): key,
  };

  /// Those that nobody here knows are left out.
  static MailFlags flagsOf(Iterable<String> names) =>
      MailFlags([for (final name in names) ?_flagsByName[name.toLowerCase()]]);

  static List<String> _namesOf(MailFlags flags) => [
    for (final MapEntry(:key, :value) in _flagNames.entries)
      if (flags.has(key)) value,
  ];

  static final _date = RegExp(
    r'^ ?(\d{1,2})-(\w{3})-(\d{4}) (\d\d):(\d\d):(\d\d) ([+-])(\d\d)(\d\d)$',
  );
  static const _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];

  /// The form of INTERNALDATE, which is not that of a mail.
  static DateTime? receivedOf(String text) {
    final found = _date.firstMatch(text);
    if (found == null) return null;
    final month = _months.indexOf(found[2]!.toLowerCase()) + 1;
    if (month == 0) return null;
    int number(int group) => int.parse(found[group]!);
    final ahead = Duration(hours: number(8), minutes: number(9));
    final time = DateTime.utc(
      number(3),
      month,
      number(1),
      number(4),
      number(5),
      number(6), //
    );
    return found[7] == '+' ? time.subtract(ahead) : time.add(ahead);
  }

  /// Runs one command. It ends in any case: with its result, with
  /// [MailProblem.refused] and the connection still good, or with the connection
  /// closed.
  Future<T> _run<T>(
    Future<T> Function(ImapClient client) command, {
    bool whileIdling = false,
  }) async {
    if (_idling && !whileIdling) throw StateError('IDLE is running');
    final value = await _socket.run(() => command(_client), _faultOf);
    // Something of this answer could not be read.
    if (_socket.problem case final problem?) throw problem;
    return value;
  }

  static final _code = RegExp(r'^\[?([A-Z][A-Z-]{2,30})[ \]]');
  static const _known = {
    'ALREADYEXISTS', 'AUTHENTICATIONFAILED', 'AUTHORIZATIONFAILED', //
    'CANNOT', 'CLIENTBUG', 'CONTACTADMIN', 'EXPIRED', 'INUSE', 'LIMIT',
    'NONEXISTENT', 'NOPERM', 'OVERQUOTA', 'PRIVACYREQUIRED', 'SERVERBUG',
    'TRYCREATE', 'UNAVAILABLE',
  };

  MailFault _faultOf(Object error) {
    if (_socket.problem case final problem?) return problem;
    // Thrown by [_asks]: nothing was sent.
    if (error is MailFault) return error;
    // Only a refusal of the server is one. enough_mail uses the same error when
    // it gives up waiting, and then the answer is still to come.
    if (_refused && error is ImapException && error.message != null) {
      final code = _code.firstMatch(error.message!)?[1];
      if (!_signingIn) {
        return MailFault(
          MailProblem.refused,
          _known.contains(code) ? code : null,
        );
      }
      if (asksForAppPassword(error.message!)) {
        return const MailFault(MailProblem.appPasswordNeeded);
      }
      if (saysThatImapIsOff(error.message!)) {
        return const MailFault(MailProblem.imapOff);
      }
      // These say that the server cannot, not that the password is wrong.
      if (const {
        'UNAVAILABLE', 'INUSE', 'SERVERBUG', 'LIMIT', //
      }.contains(code)) {
        return MailFault(MailProblem.refused, code);
      }
      return MailFault(
        MailProblem.signInRefused,
        _known.contains(code) ? code : null,
      );
    }
    _socket.break_(
      error is ImapException && error.message == 'timeout'
          ? MailProblem.silent
          : MailProblem.unreadable,
    );
    return _socket.problem!;
  }

  void _forgetTold() {
    _told.clear();
    _gone.clear();
    _copied = null;
  }

  static Mailbox _boxOf(String path) => Mailbox(
    encodedName: path,
    encodedPath: path,
    flags: [],
    pathSeparator: '/',
  );

  static const _roles = {
    MailboxFlag.drafts: FolderRole.drafts,
    MailboxFlag.sent: FolderRole.sent,
    MailboxFlag.archive: FolderRole.archive,
    MailboxFlag.junk: FolderRole.junk,
    MailboxFlag.trash: FolderRole.trash,
    MailboxFlag.all: FolderRole.all,
    MailboxFlag.flagged: FolderRole.flagged,
  };

  /// All folders. Their paths are as the server writes them, in modified UTF-7.
  Future<List<ListedFolder>> folders() async {
    final boxes = await _run((client) => client.listMailboxes(recursive: true));
    final listed = <ListedFolder>[];
    for (final box in boxes) {
      // enough_mail leaves the escapes of a quoted name in it.
      final path = box.encodedPath.replaceAllMapped(
        RegExp(r'\\(.)'),
        (m) => m[1]!,
      );
      // What no command can name cannot be used either.
      if (nameOrNull(path, MailLimits.folderPath) == null) continue;
      final isInbox = path.toUpperCase() == 'INBOX';
      listed.add(
        ListedFolder(
          path: path,
          delimiter: box.pathSeparator,
          role: isInbox
              ? FolderRole.inbox
              : box.flags.map((flag) => _roles[flag]).nonNulls.firstOrNull,
          canOpen: !box.flags.contains(MailboxFlag.noSelect),
        ),
      );
    }
    return listed;
  }

  Future<void> createFolder(String path) => _run((client) async {
    // enough_mail encodes only what follows the last separator. With one that
    // cannot be in a name it encodes all, and leaves the real ones.
    client.serverInfo.pathSeparator = '\u0000';
    try {
      await client.createMailbox(path);
    } on ImapException catch (error) {
      // It was made, and only not recognised in the list.
      if (!(error.message ?? '').startsWith('Unable to find just created')) {
        rethrow;
      }
    }
  });

  /// Opens a folder, also once more if it is open. With [since] a server that
  /// can says what is new since then.
  Future<OpenedFolder> select(
    String path, {
    ({int uidValidity, int modSeq})? since,
  }) async {
    _forgetTold();
    _selected = null;
    final box = await _run(
      (client) => client.selectMailbox(
        _boxOf(path),
        enableCondStore: since == null && canTellChanges,
        qresync: since == null
            ? null
            : QResyncParameters(since.uidValidity, since.modSeq),
      ),
    );
    final validity = box.uidValidity, count = box.messagesExists;
    if (validity == null || !_isUid(validity) || count < 0) {
      throw _unreadable();
    }
    final changed = List.of(_told), gone = List.of(_gone);
    // Without UIDNEXT, which is a fault of the server, the last mail has to say
    // how far the folder goes. Else it would look empty.
    final next =
        box.uidNext ??
        (count == 0 ? 1 : (await mailsAt(count, count)).firstOrNull?.uid?.succ);
    if (next == null || !_isUid(next)) throw _unreadable();
    final opened = (
      uidValidity: validity,
      uidNext: next,
      modSeq: switch (box.highestModSequence) {
        final modSeq? when modSeq > 0 => modSeq,
        _ => null,
      },
      count: count,
      changed: changed,
      gone: gone,
    );
    _forgetTold();
    _selected = (path: path, uidValidity: validity);
    _isStale = false;
    _keeps = {for (final name in box.permanentMessageFlags) name.toLowerCase()};
    _reaches = next;
    return opened;
  }

  /// Whether the open folder keeps marks of [flags]. One that has not said so
  /// has to be tried.
  bool keeps(MailFlags flags) =>
      _keeps.isEmpty ||
      _keeps.contains(r'\*') ||
      _namesOf(flags).every((name) => _keeps.contains(name.toLowerCase()));

  /// How many mails in the folder [path] nobody has read, by the count of the
  /// server. Null if it does not say so. The open folder stays open.
  Future<int?> unseenIn(String path) async {
    _unseen = null;
    await _run(
      (client) => client.statusMailbox(_boxOf(path), [StatusFlags.unseen]),
    );
    return _unseen;
  }

  /// The name of a folder in the letters that people read.
  static String readablePath(String path) => _boxOf(path).path;

  /// The open folder is known up to here, without this one.
  var _reaches = 0;

  /// Lets the server look again if the open folder was smaller when it was
  /// opened. Of a mail that has come since then it says nothing until it is
  /// asked what is new: it reads none, marks none and moves none, and calls each
  /// of these done.
  Future<void> reach(int uid) async {
    if (uid < _reaches) return;
    await ask();
    _forgetTold();
    _reaches = uid + 1;
  }

  MailFault _unreadable() {
    _socket.break_(MailProblem.unreadable);
    return _socket.problem!;
  }

  /// Which of the UIDs from [first] to [last] are there, or those of all mails
  /// with this Message-ID. An empty answer is one; none at all would look as if
  /// every mail were gone.
  Future<List<int>> uidsBetween(int first, int last) =>
      _uids('UID $first:$last');

  Future<List<int>> uidsWithId(String messageId) => _uids(
    'HEADER Message-ID "${messageId.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}')}"',
  );

  /// The mails with all of [words] somewhere in them, by the rules of the server:
  /// most look for parts of words, and in the headers too. Only those below the
  /// UID [before], if there is one.
  Future<List<int>> uidsWithWords(List<String> words, {int? before}) {
    final isPlain = words.every((word) => _ascii.hasMatch(word));
    String written(String word) => isPlain
        ? '"${word.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}')}"'
        // enough_mail makes a literal of it. One holds one word, so none of them
        // looks like the beginning of a command.
        : '{${utf8.encode(word).length}}\n$word';
    return _uids(
      [
        if (!isPlain) 'CHARSET UTF-8',
        if (before != null) 'UID 1:${before - 1}',
        for (final word in words) 'TEXT ${written(word)}',
      ].join(' '),
    );
  }

  static final _ascii = RegExp(r'^[\x20-\x7E]+$');

  Future<List<int>> _uids(String criteria) async {
    _searched = false;
    final found = await _run(
      (client) => client.uidSearchMessages(searchCriteria: criteria),
    );
    if (!_searched) throw _unreadable();
    return found.matchingSequence?.toList() ?? const [];
  }

  static const _numbers = '(UID FLAGS INTERNALDATE RFC822.SIZE)';

  /// The mails at these places of the folder, without their contents.
  Future<List<ToldMail>> mailsAt(int first, int last) => _fetched(
    (client) =>
        client.fetchMessages(MessageSequence.fromRange(first, last), _numbers),
  );

  /// The mails from UID [first] to [last], both included; to the end without
  /// one. With [changedSince] only those whose marks are new since then.
  Future<List<ToldMail>> mailsBetween(
    int first,
    int? last, {
    int? changedSince,
  }) => _fetched(
    (client) => client.uidFetchMessages(
      last == null
          ? MessageSequence.fromRangeToLast(first, isUidSequence: true)
          : MessageSequence.fromRange(first, last, isUidSequence: true),
      _numbers,
      changedSinceModSequence: changedSince,
    ),
  );

  /// The mails with these [uids]. Those that are gone are missing.
  Future<List<ToldMail>> mailsWith(List<int> uids) => _fetched(
    (client) => client.uidFetchMessages(
      MessageSequence.fromIds(uids, isUid: true),
      _numbers,
    ),
  );

  Future<List<ToldMail>> _fetched(
    Future<Object?> Function(ImapClient client) ask,
  ) async {
    _forgetTold();
    await _run(ask);
    final told = List.of(_told);
    _forgetTold();
    return told;
  }

  /// The header blocks of some mails, each up to [longest] bytes. Those that are
  /// gone are missing. [longest] times the number of them has to stay below
  /// [ServerLimits.command].
  Future<Map<int, Uint8List>> heads(List<int> uids, {required int longest}) =>
      _bytes(uids, 'HEADER', 0, longest);

  /// Bytes of a mail exactly as the server has them, from [offset] on, at most
  /// [length]. Null when the mail is gone. More than [length] are the whole
  /// mail, from a server that cannot send parts.
  Future<Uint8List?> bytes(
    int uid, {
    int offset = 0,
    int length = 512 << 10,
  }) async => (await _bytes([uid], '', offset, length))[uid];

  /// The whole mail in one answer, for a server that is wrong about parts. Only
  /// for one that is clearly smaller than [ServerLimits.answer].
  Future<Uint8List?> wholeMail(int uid) async =>
      (await _bytes([uid], '', 0, null))[uid];

  Future<Map<int, Uint8List>> _bytes(
    List<int> uids,
    String part,
    int offset,
    int? length,
  ) async {
    final bodies = _bodies = {};
    _wanted = uids.toSet();
    _offset = offset;
    _longest = length ?? limits.answer;
    try {
      await _run(
        (client) => client.uidFetchMessages(
          MessageSequence.fromIds(uids, isUid: true),
          length == null
              ? '(UID BODY.PEEK[$part])'
              : '(UID BODY.PEEK[$part]<$offset.$length>)',
        ),
      );
      return bodies;
    } finally {
      _bodies = null;
      _wanted = const {};
      _forgetTold();
    }
  }

  /// Changes marks of mails in the open folder, and returns what they are now,
  /// as far as the server says so.
  Future<List<ToldMail>> mark(
    List<int> uids, {
    MailFlags add = MailFlags.none,
    MailFlags remove = MailFlags.none,
  }) async {
    final told = <ToldMail>[];
    for (final (flags, action) in [
      (add, StoreAction.add),
      (remove, StoreAction.remove),
    ]) {
      if (flags.bits == 0) continue;
      told.addAll(
        await _fetched(
          (client) => client.uidStore(
            MessageSequence.fromIds(uids, isUid: true),
            _namesOf(flags),
            action: action,
          ),
        ),
      );
    }
    return told;
  }

  /// Moves one mail of the open folder in one step. Returns where it is now, if
  /// the server says so. Only with [canMove].
  Future<CopiedMail?> move(int uid, String to) => _copying(
    (client) => client.uidMove(_one(uid), targetMailbox: _boxOf(to)),
  );

  Future<CopiedMail?> copy(int uid, String to) => _copying(
    (client) => client.uidCopy(_one(uid), targetMailbox: _boxOf(to)),
  );

  /// Deletes one mail that is marked as deleted, and no other. Only with
  /// [canExpungeOne].
  Future<void> expunge(int uid) =>
      _run((client) => client.uidExpunge(_one(uid)));

  /// Puts a mail into a folder.
  Future<CopiedMail?> append(
    Uint8List mail,
    String to, {
    MailFlags flags = MailFlags.seen,
  }) => _copying(
    (client) => client.appendMessageBytes(
      mail,
      targetMailbox: _boxOf(to),
      flags: _namesOf(flags),
    ),
  );

  static MessageSequence _one(int uid) =>
      MessageSequence.fromId(uid, isUid: true);

  Future<CopiedMail?> _copying(
    Future<Object?> Function(ImapClient client) command,
  ) async {
    _forgetTold();
    await _run(command);
    final copied = _copied;
    _forgetTold();
    return copied;
  }

  /// Waits until the server tells something, until [stop], or at most
  /// [longest]. Not at all if it has told since the folder was opened that a mail
  /// came or went. Nothing else can run meanwhile. A server that refuses it ends
  /// the connection as [MailProblem.refused].
  Future<void> idle(Duration longest, {Future<void>? stop}) async {
    if (_idling || _socket.isBusy) throw StateError('one command at a time');
    if (_isStale) return;
    _idling = true;
    final enough = Completer<void>();
    void end() {
      if (!enough.isCompleted) enough.complete();
    }

    final listening = _news.stream.listen((_) => end(), onDone: end);
    unawaited(stop?.then((_) => end()));
    final timer = Timer(longest, end);
    try {
      await _run(
        (client) => client.idleStart(waitForContinuation: true),
        whileIdling: true,
      );
      await enough.future;
      // The library itself gives up after 4 s without an answer.
      await _run((client) => client.idleDone(), whileIdling: true);
    } finally {
      _idling = false;
      timer.cancel();
      unawaited(listening.cancel());
      _forgetTold();
    }
  }

  /// Something the server answers at once, to learn whether it is still there.
  Future<void> ask() => _run((client) => client.noop());
}
