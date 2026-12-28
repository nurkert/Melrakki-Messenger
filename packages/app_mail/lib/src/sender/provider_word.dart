// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

/// One check that a server says it has done, such as `dkim=pass header.d=a.b`.
final class MethodResult {
  const MethodResult(this.method, this.result, this.properties, this.comments);

  /// In small letters, as [result].
  final String method;
  final String result;

  /// By their names in small letters, such as `header.d`. One that stands there
  /// twice is left out: nobody could say which one counts.
  final Map<String, String> properties;
  final List<String> comments;
}

/// `Authentication-Results` (RFC 8601): what a server says about a mail that it
/// took. Anybody can write one, so it counts only if the server is trusted.
final class ProviderWord {
  const ProviderWord(this.server, this.results);

  /// The name by which the server calls itself, in small letters.
  final String server;
  final List<MethodResult> results;

  Iterable<MethodResult> of(String method) =>
      results.where((one) => one.method == method);

  /// Reads the value behind the colon. Null if it is not written exactly as the
  /// standard has it: then nobody can say what the server meant.
  ///
  /// There is no established library for this in Dart or Rust. The value has at
  /// most [_longest] bytes, and is read once from its front.
  static ProviderWord? read(Uint8List value) {
    if (value.length > _longest) return null;
    for (final (i, byte) in value.indexed) {
      final isBlank = byte == 0x09 || byte == 0x20;
      if (byte == 0x0D || byte == 0x0A) {
        // Only the end of a line that goes on, or the end of the header.
        final next = i + 1 < value.length ? value[i + 1] : 0x20;
        final isEnd = byte == 0x0D ? next == 0x0A : next == 0x20 || next == 9;
        if (!isEnd) return null;
      } else if (!isBlank && (byte < 0x21 || byte > 0x7E)) {
        return null;
      }
    }
    try {
      return _Reader(String.fromCharCodes(value)).word();
    } on FormatException {
      return null;
    }
  }

  static const _longest = 16 * 1024;
}

final class _Reader {
  _Reader(this._text) {
    _skip();
  }

  final String _text;
  var _at = 0;

  /// Those that were passed since the last result.
  final _comments = <String>[];

  /// What may stand in a word, without quotes. Wider than the standard, because
  /// servers write addresses, paths and base64 without them.
  static final _word = RegExp(r'[^\s()<>,;"=\\]+');
  static final _inValue = RegExp(r'[^\s(),;"\\]+');

  ProviderWord word() {
    final server = _value();
    // Some servers leave out their name. Then the first result stands here, which
    // anybody can write.
    if (server.contains('=')) throw const FormatException();
    _version();
    final results = <MethodResult>[];
    while (_at < _text.length) {
      _sign(';');
      // Some servers end with one.
      if (_at == _text.length) break;
      _comments.clear();
      final first = _plain().toLowerCase();
      if (first == 'none' && _at == _text.length && results.isEmpty) break;
      results.add(_result(first));
      if (results.length > 100) throw const FormatException();
    }
    return ProviderWord(server.toLowerCase(), results);
  }

  MethodResult _result(String method) {
    _sign('=');
    final result = _plain().toLowerCase();
    final properties = <String, String>{};
    final repeated = <String>{};
    while (_at < _text.length && _text[_at] != ';') {
      final name = _plain().toLowerCase();
      if (_at == _text.length || _text[_at] != '=') {
        throw const FormatException();
      }
      _at++;
      // Without an address, as of a mail that came back, nothing follows.
      final value = _isAtBorder ? '' : _value();
      _skip();
      if (properties.containsKey(name)) repeated.add(name);
      properties[name] = value;
    }
    repeated.forEach(properties.remove);
    return MethodResult(method.split('/').first, result, properties, [
      ..._comments,
    ]);
  }

  /// `1` behind the name of the server. A method has it behind a slash, which is
  /// a part of its word already.
  void _version() {
    if (_at == _text.length || _text[_at] == ';') return;
    if (_plain() != '1') throw const FormatException();
  }

  bool get _isAtBorder =>
      _at == _text.length || _text[_at] == ';' || _text[_at].trim().isEmpty;

  String _plain() {
    final match = _word.matchAsPrefix(_text, _at);
    if (match == null) throw const FormatException();
    _at = match.end;
    _skip();
    return match[0]!;
  }

  void _sign(String sign) {
    if (_at == _text.length || _text[_at] != sign) {
      throw const FormatException();
    }
    _at++;
    _skip();
  }

  /// Words and quoted texts without a gap are one value, such as
  /// `"a b"@example.org`. The quotes go, so of an address only what stands behind
  /// its last @ can be used.
  String _value() {
    final value = StringBuffer();
    var isEmpty = true;
    while (_at < _text.length) {
      if (_text[_at] == '"') {
        value.write(_quoted());
      } else if (_inValue.matchAsPrefix(_text, _at) case final match?) {
        value.write(match[0]);
        _at = match.end;
      } else {
        break;
      }
      isEmpty = false;
    }
    if (isEmpty) throw const FormatException();
    _skip();
    return '$value';
  }

  String _quoted() {
    final text = StringBuffer();
    for (_at++; _at < _text.length; _at++) {
      final letter = _text[_at];
      if (letter == '"') {
        _at++;
        return '$text';
      }
      if (letter == r'\') {
        if (++_at == _text.length) break;
      }
      text.write(_text[_at]);
    }
    throw const FormatException();
  }

  /// Blanks and comments.
  void _skip() {
    while (_at < _text.length) {
      if (_text[_at] == '(') {
        _comments.add(_comment());
      } else if (_text[_at].trim().isEmpty) {
        _at++;
      } else {
        return;
      }
    }
  }

  String _comment() {
    final start = _at + 1;
    var depth = 0;
    for (; _at < _text.length; _at++) {
      switch (_text[_at]) {
        case r'\':
          _at++;
        case '(':
          depth++;
        case ')' when --depth == 0:
          return _text.substring(start, _at++);
      }
    }
    throw const FormatException();
  }
}
