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
enum Question {
  structure,
  text,
  bytes,
  field,
  domain,
  signatures,
  txtAnswer,
  txtPieces,
  looks,
}

/// Bytes, copied once to where the library can read them.
final class NativeCopy implements Finalizable {
  NativeCopy(Uint8List bytes)
    // One byte more, so that there is something to point at.
    : length = bytes.length,
      data = malloc<Uint8>(bytes.length + 1) {
    // Also when the isolate is ended in the middle of its work.
    _finalizer.attach(this, data.cast(), detach: this, externalSize: length);
    data.asTypedList(length).setAll(0, bytes);
  }

  static final _finalizer = NativeFinalizer(malloc.nativeFree);

  final int length;
  final Pointer<Uint8> data;

  /// Once.
  void free() {
    _finalizer.detach(this);
    malloc.free(data);
  }
}

/// The place for one answer. An isolate that is ended runs no `finally`, but
/// this gives back what the library had written by then.
final class _Place implements Finalizable {
  _Place() : given = newGiven() {
    _finalizer.attach(this, given.cast(), detach: this);
  }

  static final _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<Given>)>>(giveBack)
        .cast(),
  );

  final Pointer<Given> given;

  void free() {
    _finalizer.detach(this);
    giveBack(given);
  }
}

/// Asks about [size] bytes at [input] and reads the answer with [read], which
/// has to copy what it keeps.
T askNative<T>(
  Question question,
  Pointer<Uint8> input,
  int size,
  Uint8List extra,
  T Function(Uint8List answer) read,
) {
  final more = NativeCopy(extra);
  final place = _Place();
  try {
    final state = ask(
      question.index,
      input,
      size,
      more.data,
      more.length,
      place.given,
    );
    if (state != 0) throw NativeRefusal(RefusalKind.values[state - 1]);
    final Given(:data, size: length) = place.given.ref;
    return read(data.asTypedList(length));
  } finally {
    place.free();
    more.free();
  }
}

/// The same with bytes that are copied for this one call.
T askAbout<T>(
  Question question,
  Uint8List input,
  Uint8List extra,
  T Function(Uint8List answer) read,
) {
  final copy = NativeCopy(input);
  try {
    return askNative(question, copy.data, copy.length, extra, read);
  } finally {
    copy.free();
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

  /// Not copied.
  Uint8List bytes() {
    final size = number();
    return Uint8List.sublistView(_bytes, _at, _at += size);
  }

  String text() => utf8.decode(bytes());

  String? maybe() => number() == 0 ? null : text();
}
