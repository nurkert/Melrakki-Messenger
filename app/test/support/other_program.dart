// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../packages/app_mail/test/support/mail_servers.dart';

/// Another mail program of the same user, such as the one on his phone. It knows
/// nothing of the app and asks the server in the plainest words of IMAP.
final class OtherProgram {
  OtherProgram._(this._socket) {
    _socket.listen(
      (bytes) {
        _heard.addAll(bytes);
        _look();
      },
      onDone: _end,
      onError: (Object _) => _end(),
    );
  }

  static Future<OtherProgram> open(String user, {String at = 'IMAPS'}) async {
    final program = OtherProgram._(
      await SecureSocket.connect(
        'localhost',
        server(at).port,
        context: trusted,
      ),
    );
    await program._until('*');
    final words = base64.encode(utf8.encode('\x00$user\x00$password'));
    await program.ask('AUTHENTICATE PLAIN', [ascii.encode('$words\r\n')]);
    return program;
  }

  final Socket _socket;
  final _heard = <int>[];
  var _count = 0;
  (String, Completer<String>)? _waiting;

  void _end() {
    if (_waiting case (_, final waiting) when !waiting.isCompleted) {
      waiting.completeError(StateError('the mail server has hung up'));
    }
  }

  /// Everything up to the line that begins with what is waited for.
  void _look() {
    final (word, waiting) = _waiting ?? (null, null);
    if (word == null || waiting!.isCompleted) return;
    final text = latin1.decode(_heard);
    final at = text.startsWith(word) ? 0 : text.indexOf('\r\n$word');
    if (at < 0) return;
    final end = text.indexOf('\r\n', at + 2);
    if (end < 0) return;
    _heard.removeRange(0, end + 2);
    waiting.complete(text.substring(0, end));
  }

  Future<String> _until(String word) {
    final waiting = Completer<String>();
    _waiting = (word, waiting);
    _look();
    return waiting.future.timeout(const Duration(seconds: 30));
  }

  /// Sends [command], and each of [more] once the server asks for it.
  Future<String> ask(String command, [List<List<int>> more = const []]) async {
    final tag = 'a${_count++}';
    _socket.write('$tag $command\r\n');
    for (final bytes in more) {
      await _until('+');
      _socket.add(bytes);
    }
    final answer = await _until('$tag ');
    if (!answer.split('\r\n').last.startsWith('$tag OK')) {
      throw StateError('$command: $answer');
    }
    return answer;
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// Puts [mail] into [folder] as one that has come [ago].
  Future<void> put(
    Uint8List mail, {
    Duration ago = Duration.zero,
    String folder = 'INBOX',
    bool isSeen = false,
  }) async {
    final at = DateTime.now().toUtc().subtract(ago);
    String two(int number) => '$number'.padLeft(2, '0');
    final time =
        '${two(at.day)}-${_months[at.month - 1]}-${at.year} '
        '${two(at.hour)}:${two(at.minute)}:${two(at.second)} +0000';
    await ask(
      'APPEND "$folder" (${isSeen ? r'\Seen' : ''}) "$time" {${mail.length}}',
      [
        [...mail, 13, 10],
      ],
    );
  }

  static final _told = RegExp(
    r'\* (\d+) FETCH \(UID (\d+) FLAGS \(([^)]*)\)'
    r' BODY\[HEADER\.FIELDS \(SUBJECT\)\] \{\d+\}\r\n'
    r'(?:Subject: ([^\r]*))?',
    caseSensitive: false,
  );

  /// The mails in [folder], the first one first, each with its subject.
  Future<List<({int uid, bool isSeen, String subject})>> mails([
    String folder = 'INBOX',
  ]) async {
    final selected = await ask('SELECT "$folder"');
    if (selected.contains(RegExp(r'\* 0 EXISTS'))) return const [];
    final told = await ask(
      'FETCH 1:* (UID FLAGS BODY.PEEK[HEADER.FIELDS (SUBJECT)])',
    );
    return [
      for (final one in _told.allMatches(told))
        (
          uid: int.parse(one[2]!),
          isSeen: one[3]!.contains(r'\Seen'),
          subject: one[4] ?? '',
        ),
    ];
  }

  /// The whole of one mail, as the server has it.
  Future<String> whole(int uid, [String folder = 'INBOX']) async {
    await ask('SELECT "$folder"');
    return ask('UID FETCH $uid (BODY.PEEK[])');
  }

  Future<void> mark(
    Iterable<int> uids, {
    required bool isSeen,
    String folder = 'INBOX',
  }) async {
    await ask('SELECT "$folder"');
    await ask(
      'UID STORE ${uids.join(',')} ${isSeen ? '+' : '-'}FLAGS (\\Seen)',
    );
  }

  Future<void> move(Iterable<int> uids, String to, {String from = 'INBOX'}) =>
      ask('SELECT "$from"')
          .then((_) => ask('UID MOVE ${uids.join(',')} "$to"'));

  void close() => _socket.destroy();
}

/// The way from the app to one of the servers, which a test can cut.
final class Line {
  Line._(this._to, this._fault);

  static Future<Line> open(String to) async =>
      Line._(to, await Fault.open({'to': to}));

  final String _to;
  final Fault _fault;
  int get port => _fault.port;

  /// Ends what is open and lets nothing through any more.
  Future<void> cut() => _change({'to': _to, 'cutDown': 1, 'how': 'reset'});

  Future<void> mend() => _change({'to': _to});

  /// Another server stands there, which takes no password.
  Future<void> refuse() => _change({
    'greeting': '* OK hello\r\n',
    'script': [
      ['CAPABILITY', '* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n{tag} OK\r\n'],
      ['LOGIN|AUTHENTICATE', '{tag} NO [AUTHENTICATIONFAILED] no\r\n'],
      ['', '{tag} OK\r\n'],
    ],
  });

  Future<void> _change(Map<String, Object?> plan) async {
    await _fault.change(plan);
    await _fault.cut();
  }

  Future<void> close() => _fault.shut();
}
