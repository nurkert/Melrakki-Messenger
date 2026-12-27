// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'questions.dart';

typedef NativeMailbox = ({String? name, String? address});

/// How a value is read. The order is that of native/src/field.rs.
enum _Form { text, addresses, ids, date }

/// The value of one header, the bytes behind the colon.
///
/// Letters that are not encoded should be UTF-8. If they are not, they are read
/// in [charset], usually that of the text, and without it in Windows-1252.
extension type MailField._(({Uint8List value, String charset}) _field) {
  MailField(Uint8List value, {String charset = ''})
    : _field = (value: value, charset: charset);

  T _ask<T>(_Form form, int most, T Function(AnswerReader) read) => askAbout(
    Question.field,
    _field.value,
    extraOf([form.index, most], _field.charset),
    (answer) => read(AnswerReader(answer)),
  );

  /// On one line, with encoded words decoded.
  String text() => _ask(_Form.text, 0, (reader) => reader.text());

  DateTime? date() => _ask(_Form.date, 0, (reader) {
    final isDate = reader.number() == 1;
    final seconds = reader.longNumber();
    return isDate
        ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
        : null;
  });

  /// Message IDs without their brackets: at most [most] of [count].
  ({int count, List<String> ids}) ids({required int most}) =>
      _ask(_Form.ids, most, (reader) {
        final count = reader.number();
        return (
          count: count,
          ids: [for (var i = reader.number(); i > 0; i--) reader.text()],
        );
      });

  /// Everybody in it, also those in groups: at most [most] of [count].
  ({int count, bool hasGroups, List<NativeMailbox> people}) addresses({
    required int most,
  }) => _ask(_Form.addresses, most, (reader) {
    final count = reader.number();
    final hasGroups = reader.number() == 1;
    return (
      count: count,
      hasGroups: hasGroups,
      people: [
        for (var i = reader.number(); i > 0; i--)
          (name: reader.maybe(), address: reader.maybe()),
      ],
    );
  });
}
