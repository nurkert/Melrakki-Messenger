// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'library.dart';

/// Why the library gave no answer. The order is that of native/src/answer.rs.
enum RefusalKind { tooMuch, unreadable, crashed }

/// Never says anything about the mail.
final class NativeRefusal implements Exception {
  const NativeRefusal(this.kind);

  final RefusalKind kind;

  @override
  String toString() => 'NativeRefusal: ${kind.name}';
}

/// The numbers are those of native/src/ask.rs.
enum Question { structure, text, bytes, field, domain }

/// Asks about [size] bytes at [input] and reads the answer with [read], which
/// has to copy what it keeps.
T askNative<T>(
  Question question,
  Pointer<Uint8> input,
  int size,
  Uint8List extra,
  T Function(Uint8List answer) read,
) {
  // One byte more, so that there is something to point at.
  final more = malloc<Uint8>(extra.length + 1);
  final given = malloc<Given>();
  try {
    more.asTypedList(extra.length).setAll(0, extra);
    final state = ask(question.index, input, size, more, extra.length, given);
    if (state != 0) throw NativeRefusal(RefusalKind.values[state - 1]);
    final Given(:data, size: length) = given.ref;
    try {
      return read(data.asTypedList(length));
    } finally {
      giveBack(data, length);
    }
  } finally {
    malloc
      ..free(given)
      ..free(more);
  }
}

/// The same with bytes that are copied for this one call.
T askAbout<T>(
  Question question,
  Uint8List input,
  Uint8List extra,
  T Function(Uint8List answer) read,
) {
  final copy = malloc<Uint8>(input.length + 1);
  try {
    copy.asTypedList(input.length).setAll(0, input);
    return askNative(question, copy, input.length, extra, read);
  } finally {
    malloc.free(copy);
  }
}

/// Numbers of 32 bits, and behind them a text.
Uint8List extraOf(List<int> numbers, [String text = '']) {
  final bytes = BytesBuilder(copy: false);
  final data = ByteData(4 * numbers.length);
  for (final (index, number) in numbers.indexed) {
    data.setUint32(4 * index, number, Endian.little);
  }
  bytes
    ..add(data.buffer.asUint8List())
    ..add(utf8.encode(text));
  return bytes.takeBytes();
}

/// Reads an answer from its front.
final class AnswerReader {
  AnswerReader(this._bytes) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  var _at = 0;

  int number() => _data.getUint32((_at += 4) - 4, Endian.little);
  int longNumber() => _data.getInt64((_at += 8) - 8, Endian.little);

  String text() {
    final size = number();
    return utf8.decode(Uint8List.sublistView(_bytes, _at, _at += size));
  }

  String? maybe() => number() == 0 ? null : text();
}
