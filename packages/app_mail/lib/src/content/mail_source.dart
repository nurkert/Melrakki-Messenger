// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'file_names.dart';

/// A mail as it came. [bytes] are exactly those of the server, to be saved or
/// passed on. The text of a page is for the eyes: whatever cannot be seen is
/// written out, so that nothing hides here.
final class MailSource {
  const MailSource(this.bytes);

  static const pageSize = 64 * 1024;

  final Uint8List bytes;

  int get pageCount => max(1, (bytes.length / pageSize).ceil());

  /// The bytes of one page. No letter of UTF-8 is cut into two.
  Uint8List pageBytes(int page) {
    RangeError.checkValidIndex(page, this, 'page', pageCount);
    return Uint8List.sublistView(
      bytes,
      _border(page * pageSize),
      _border((page + 1) * pageSize),
    );
  }

  int _border(int at) {
    if (at >= bytes.length) return bytes.length;
    var border = at;
    while (border > 0 && at - border < 3 && bytes[border] & 0xC0 == 0x80) {
      border--;
    }
    // Four in a row are no letter.
    return bytes[border] & 0xC0 == 0x80 ? at : border;
  }

  String pageText(int page) => readableSource(pageBytes(page));
}

/// Honest in some places, but here everything has to be seen.
final _joiner = RegExp('[\u180B-\u180F\u200C\u200D\uFE00-\uFE0F]');

/// Line ends stay, other control characters have their pictures (␀), and bytes
/// that are no UTF-8 and characters that hide something stand in brackets, such
/// as ‹FF› and ‹U+202E›.
String readableSource(Uint8List bytes) {
  final text = StringBuffer();
  for (var at = 0; at < bytes.length;) {
    final byte = bytes[at];
    if (byte == 0x0D && at + 1 < bytes.length && bytes[at + 1] == 0x0A) {
      at++;
    } else if (byte == 0x0A || byte == 0x09) {
      text.writeCharCode(byte);
      at++;
    } else if (byte < 0x20) {
      text.writeCharCode(0x2400 + byte);
      at++;
    } else if (byte < 0x7F) {
      text.writeCharCode(byte);
      at++;
    } else if (byte == 0x7F) {
      text.writeCharCode(0x2421);
      at++;
    } else {
      final (letter, length) = _letter(bytes, at);
      if (letter == null) {
        text.write('‹${byte.toRadixString(16).toUpperCase()}›');
      } else {
        final shown = String.fromCharCode(letter);
        text.write(
          hidesSomething(shown) || _joiner.hasMatch(shown)
              ? '‹U+${letter.toRadixString(16).toUpperCase().padLeft(4, '0')}›'
              : shown,
        );
      }
      at += length;
    }
  }
  return text.toString();
}

/// The letter of UTF-8 at [at], and how many bytes it has.
(int?, int) _letter(Uint8List bytes, int at) {
  final first = bytes[at];
  final (length, smallest) = switch (first) {
    >= 0xC2 && < 0xE0 => (2, 0x80),
    >= 0xE0 && < 0xF0 => (3, 0x800),
    >= 0xF0 && < 0xF5 => (4, 0x10000),
    _ => (1, 0),
  };
  if (length == 1 || at + length > bytes.length) return (null, 1);
  var letter = first & (0x7F >> length);
  for (var i = 1; i < length; i++) {
    final next = bytes[at + i];
    if (next & 0xC0 != 0x80) return (null, 1);
    letter = letter << 6 | next & 0x3F;
  }
  final isLetter =
      letter >= smallest &&
      letter <= 0x10FFFF &&
      (letter < 0xD800 || letter > 0xDFFF);
  return isLetter ? (letter, length) : (null, 1);
}
