// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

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
  serverAnswer,
  serverData,
}

/// Memory for the work of an isolate that may be ended in the middle of it. The
/// isolate that starts it owns the room, and closes it once the other has ended:
/// so nothing is left behind, wherever that one was.
///
/// There are no finalizers here, and there must be none on an isolate that may be
/// ended: Dart 3.14 enters a finalizer into a list in two steps, and crashes if
/// the isolate is ended between them.
final class NativeRoom {
  NativeRoom() {
    _open++;
  }

  /// Rooms of this isolate that are not closed yet. For tests.
  static int get open => _open;
  static var _open = 0;

  final Pointer<Room> _room = openRoom();
  var _isClosed = false;

  /// For [enter] on the other isolate.
  int get address => _room.address;

  /// Everything this isolate asks from now on uses the room at [address]. It has
  /// no other isolate that does.
  static void enter(int address) => _entered = Pointer.fromAddress(address);

  static Pointer<Room>? _entered;

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _open--;
    closeRoom(_room);
  }
}

/// Bytes, copied once to where the library can read them. Without a room that was
/// entered they have one of their own. [free] has to be called.
final class NativeCopy {
  factory NativeCopy(Uint8List bytes) {
    final entered = NativeRoom._entered;
    final room = entered ?? openRoom();
    final data = newCopy(room, bytes.length);
    if (data == nullptr) {
      if (entered == null) closeRoom(room);
      throw const OutOfMemoryError();
    }
    data.asTypedList(bytes.length).setAll(0, bytes);
    return NativeCopy._(room, data, bytes.length, ownsRoom: entered == null);
  }

  NativeCopy._(this._room, this.data, this.length, {required this._ownsRoom});

  final Pointer<Room> _room;
  final bool _ownsRoom;
  final Pointer<Uint8> data;
  final int length;

  /// Once.
  void free() => _ownsRoom ? closeRoom(_room) : freeCopy(_room, data);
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
  final given = newGiven(more._room);
  try {
    final state = ask(
      question.index,
      input,
      size,
      more.data,
      more.length,
      given,
    );
    if (state != 0) throw NativeRefusal(RefusalKind.values[state - 1]);
    final Given(:data, size: length) = given.ref;
    return read(data.asTypedList(length));
  } finally {
    giveBack(more._room, given);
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
