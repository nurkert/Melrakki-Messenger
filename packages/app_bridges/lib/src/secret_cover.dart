// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'bridge_text.dart';

/// Knows what the user has entered, and covers it wherever a bridge repeats it.
final class SecretCover {
  /// Without differences between capitals and small letters. The value says
  /// whether it only names the account.
  final _entries = <String, bool>{};

  /// The digits of numbers, which bots write in a form of their own.
  final _numbers = <String, bool>{};

  static const _cover = '•••';
  static final _notDigit = RegExp('[^0-9]');

  bool get isEmpty => _entries.isEmpty && _numbers.isEmpty;

  /// Remembers an entry. A very short one is part of too many honest words.
  /// [isName] says that the account is called by it, such as a phone number.
  void remember(Secret entry, {bool isName = false}) => entry.use((text) {
    final value = text.trim();
    void add(Map<String, bool> to, String what) =>
        // What was a password once stays one.
        to[what] = isName && (to[what] ?? true);
    if (value.length >= 4) add(_entries, _small(value));
    final digits = value.replaceAll(_notDigit, '');
    if (digits.length >= 7 && digits.length * 2 > value.length) {
      add(_numbers, digits);
    }
  });

  bool isIn(String text) => _places(text).isNotEmpty;

  /// The name of an account. It can be the phone number that was entered, and
  /// without it nobody could tell which account is meant.
  String cleanName(String text) => _clean(text, isName: true);

  /// [text] without any entry, for showing it. Has to see the whole text: of
  /// one that was cut, nobody can tell what its end was.
  String clean(String text) => _clean(text);

  String _clean(String text, {bool isName = false}) {
    if (isEmpty) return text;
    final places = _places(text, isName: isName)
      ..sort((a, b) => a.start.compareTo(b.start));
    final result = StringBuffer();
    var end = 0;
    for (final place in places) {
      if (place.start >= end) {
        result
          ..write(text.substring(end, place.start))
          ..write(_cover);
      }
      if (place.end > end) end = place.end;
    }
    result.write(text.substring(end));
    return result.toString();
  }

  void forget() {
    _entries.clear();
    _numbers.clear();
  }

  /// Where entries stand in [text], as they are or as they are written in an
  /// address, a form, JSON or HTML.
  List<_Place> _places(String text, {bool isName = false}) => [
    if (_entries.isNotEmpty)
      for (final view in [
        _View.of(text),
        _View.of(text, _percent, _fromPercent),
        _View.of(text, _formPart, _fromForm),
        _View.of(text, _jsonPart, _fromJson),
        _View.of(text, _htmlPart, _fromHtml),
      ])
        for (final MapEntry(key: entry, value: names) in _entries.entries)
          if (!(isName && names)) ...view.find(entry),
    if (_numbers.isNotEmpty)
      for (final MapEntry(key: digits, value: names) in _numbers.entries)
        if (!(isName && names))
          ..._View.of(text, _filler, (_) => '').find(digits),
  ];

  static final _percent = RegExp('(?:%[0-9A-Fa-f]{2})+');
  static final _formPart = RegExp(r'(?:%[0-9A-Fa-f]{2})+|\+');
  static final _jsonPart = RegExp(r'\\(?:u[0-9A-Fa-f]{4}|["\\/])');
  static final _htmlPart = RegExp(
    '&(?:#[0-9]{1,6}|#[xX][0-9A-Fa-f]{1,5}|quot|apos|amp|lt|gt);',
  );
  static final _filler = RegExp(r'[\s()./\u00A0-]+');
  static const _named = {
    '&quot;': '"',
    '&apos;': "'",
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
  };

  static String _fromPercent(String part) => utf8.decode([
    for (var i = 1; i < part.length; i += 3)
      int.parse(part.substring(i, i + 2), radix: 16),
  ], allowMalformed: true);

  static String _fromForm(String part) =>
      part == '+' ? ' ' : _fromPercent(part);

  static String _fromJson(String part) => part.length == 2
      ? part[1]
      : String.fromCharCode(int.parse(part.substring(2), radix: 16));

  static String _fromHtml(String part) {
    final named = _named[part];
    if (named != null) return named;
    final isHex = part[2] == 'x' || part[2] == 'X';
    final digits = part.substring(isHex ? 3 : 2, part.length - 1);
    return String.fromCharCode(int.parse(digits, radix: isHex ? 16 : 10));
  }
}

/// In small letters, with every character at its place.
String _small(String text) {
  final small = text.toLowerCase();
  if (small.length == text.length) return small;
  return String.fromCharCodes([
    for (final unit in text.codeUnits)
      switch (String.fromCharCode(unit).toLowerCase()) {
        final one when one.length == 1 => one.codeUnitAt(0),
        _ => unit,
      },
  ]);
}

typedef _Place = ({int start, int end});

/// A text in which certain parts are read as what they stand for, and which
/// knows where each character comes from.
final class _View {
  _View._(this._text, this._starts, this._ends);

  factory _View.of(
    String text, [
    RegExp? part,
    String Function(String part)? read,
  ]) {
    final result = StringBuffer();
    final starts = <int>[];
    final ends = <int>[];
    void keep(int from, int to) {
      result.write(text.substring(from, to));
      for (var i = from; i < to; i++) {
        starts.add(i);
        ends.add(i + 1);
      }
    }

    var end = 0;
    for (final match in part?.allMatches(text) ?? const <RegExpMatch>[]) {
      keep(end, match.start);
      final meaning = read!(match[0]!);
      result.write(meaning);
      for (var i = 0; i < meaning.length; i++) {
        starts.add(match.start);
        ends.add(match.end);
      }
      end = match.end;
    }
    keep(end, text.length);
    return _View._(_small(result.toString()), starts, ends);
  }

  final String _text;
  final List<int> _starts;
  final List<int> _ends;

  Iterable<_Place> find(String entry) sync* {
    var at = _text.indexOf(entry);
    while (at >= 0) {
      final last = at + entry.length - 1;
      yield (start: _starts[at], end: _ends[last]);
      at = _text.indexOf(entry, last + 1);
    }
  }
}
