// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'questions.dart';

/// Where a header is in the mail, from its name to its line end.
typedef NativeHeader = ({String name, int start, int valueStart, int end});

/// The value of `Content-Type` or `Content-Disposition`.
final class NativeType {
  const NativeType(this.type, this.subtype, this.parameters, this.repeated);

  factory NativeType._read(AnswerReader reader) {
    final (type, subtype) = (reader.text(), reader.text());
    final parameters = <String, String>{};
    final repeated = <(String, String)>[];
    for (var i = reader.number(); i > 0; i--) {
      final (name, value) = (reader.text(), reader.text());
      final small = name.toLowerCase();
      if (parameters.containsKey(small)) {
        repeated.add((small, value));
      } else {
        parameters[small] = value;
      }
    }
    return NativeType(
      type.toLowerCase(),
      subtype.toLowerCase(),
      parameters,
      repeated,
    );
  }

  /// In small letters. Empty without the header.
  final String type;
  final String subtype;

  /// Decoded and put together, by their names in small letters.
  final Map<String, String> parameters;

  /// Those whose name was there before, such as `filename*` behind `filename`.
  final List<(String, String)> repeated;
}

enum NativePartKind { text, html, other, multipart, message }

/// What was wrong with a part. The bits are those of mail-parser.
extension type const NativeFaults(int bits) {
  /// The border that should end it never came.
  bool get hasNoEnd => bits & 1 != 0;

  /// Its border stood in the middle of a line.
  bool get hasBorderInLine => bits & 2 != 0;

  /// No empty line after the headers.
  bool get hasNoEmptyLine => bits & 4 != 0;
  bool get isUnterminated => bits & 8 != 0;

  /// There is more in it than was read.
  bool get isAtLimit => bits & 48 != 0;
}

final class NativePart {
  NativePart._read(AnswerReader reader)
    : id = reader.number(),
      parent = switch (reader.number()) {
        0xFFFFFFFF => null,
        final id => id,
      },
      kind = NativePartKind.values[reader.number()],
      encoding = reader.number(),
      faults = NativeFaults(reader.number()),
      _roles = reader.number(),
      headerStart = reader.number(),
      start = reader.number(),
      end = reader.number(),
      typeCount = reader.number(),
      dispositionCount = reader.number(),
      encodingCount = reader.number(),
      contentId = reader.maybe(),
      type = NativeType._read(reader),
      disposition = NativeType._read(reader);

  final int id;
  final int? parent;
  final NativePartKind kind;

  /// 0 as it is, 1 quoted-printable, 2 base64.
  final int encoding;
  final NativeFaults faults;
  final int _roles;

  /// The place of the headers, and of the body from [start] to [end].
  final int headerStart;
  final int start;
  final int end;

  /// How often the header stands there. More than once is an old trick.
  final int typeCount;
  final int dispositionCount;
  final int encodingCount;

  final String? contentId;
  final NativeType type;

  /// `type` is `inline` or `attachment`.
  final NativeType disposition;

  /// What a program shows that prefers plain text, by RFC 8621.
  bool get isInText => _roles & 1 != 0;

  /// What a program shows that prefers HTML.
  bool get isInHtml => _roles & 2 != 0;
  bool get isAttachment => _roles & 4 != 0;
  bool get hasKnownEncoding => _roles & 8 != 0;
}

final class NativeStructure {
  NativeStructure._read(AnswerReader reader)
    : _marks = reader.number(),
      headerCount = reader.number(),
      headers = [
        for (var i = reader.number(); i > 0; i--)
          (
            name: reader.text(),
            start: reader.number(),
            valueStart: reader.number(),
            end: reader.number(),
          ),
      ],
      parts = [
        for (var i = reader.number(); i > 0; i--) NativePart._read(reader),
      ];

  final int _marks;
  bool get hasNul => _marks & 1 != 0;
  bool get hasMixedLineEnds => _marks & 2 != 0;

  /// Of the mail itself. [headers] holds at most as many as were asked for.
  final int headerCount;
  final List<NativeHeader> headers;

  /// In the order of the mail, the first one is the whole mail. Those of mails
  /// within it are left out.
  final List<NativePart> parts;
}

typedef NativeText = ({
  /// The one that was used, as the web standard names it.
  String charset,
  String text,
  bool hasBadEncoding,
  bool hasBadLetters,
  bool hasUnknownCharset,
  bool isCut,
});

/// What became of a DKIM signature. The order is that of native/src/signature.rs.
enum SignatureState {
  /// The holder of the key has signed this text and [NativeSignature.covered].
  good,

  /// All that can be seen without the key is right.
  needsKey,

  /// The mail is not as it was signed, or was never signed with this key.
  changed,
  expired,

  /// The record of the key is none, or this key must not be used.
  badKey,
  unreadable,
}

typedef NativeSignature = ({
  SignatureState state,

  /// Who has signed, in small letters.
  String domain,

  /// Under which name the key is, with a dot at its end.
  String keyName,

  /// Of the headers that a reader sees, or that say how to read the text: those
  /// that are signed, and those that anybody could have written or added.
  List<String> covered,
  List<String> open,
});

typedef NativeSignatures = ({
  /// Whether the library that checks sees the same headers at the same places as
  /// the one that reads the mail.
  bool isReadAlike,

  /// NUL or line ends of several kinds, which are signed less strictly.
  bool isOdd,

  /// Those that cannot be read at all.
  int unreadable,
  List<NativeSignature> signatures,
});

/// The bytes of a mail, copied once to where the library can read them. [free]
/// has to be called.
final class NativeMail {
  NativeMail(Uint8List bytes) : _copy = NativeCopy(bytes);

  final NativeCopy _copy;
  var _isFreed = false;

  int get length => _copy.length;

  void free() {
    if (_isFreed) return;
    _isFreed = true;
    _copy.free();
  }

  T _ask<T>(
    Question question,
    int start,
    int end,
    Uint8List extra,
    T Function(Uint8List) read,
  ) {
    if (_isFreed) throw StateError('these bytes are gone');
    RangeError.checkValidRange(start, end, length);
    final copy = _copy;
    return askNative(question, copy.data + start, end - start, extra, read);
  }

  /// Throws a [NativeRefusal] if it is no mail, or more than one of the limits.
  NativeStructure structure({
    required int size,
    required int depth,
    required int parts,
    required int headers,
    bool headOnly = false,
  }) => _ask(
    Question.structure,
    0,
    length,
    extraOf([size, depth, parts, headers, headOnly ? 1 : 0]),
    (answer) => NativeStructure._read(AnswerReader(answer)),
  );

  /// The body between two places as text, at most [longest] bytes of UTF-8.
  NativeText text(
    int start,
    int end, {
    required int encoding,
    required String charset,
    required int longest,
  }) => _ask(Question.text, start, end, extraOf([encoding, longest], charset), (
    answer,
  ) {
    final reader = AnswerReader(answer);
    final marks = reader.number();
    return (
      charset: reader.text(),
      text: reader.text(),
      hasBadEncoding: marks & 1 != 0,
      hasBadLetters: marks & 2 != 0,
      hasUnknownCharset: marks & 4 != 0,
      isCut: marks & 8 != 0,
    );
  });

  /// The body between two places without its base64 or quoted-printable.
  Uint8List decoded(int start, int end, {required int encoding}) =>
      _ask(Question.bytes, start, end, extraOf([encoding]), Uint8List.fromList);

  /// Checks the DKIM signatures. [keys] are the records by the names of the keys,
  /// each put together from its pieces. Nobody is asked for one that is missing.
  NativeSignatures signatures({
    required int size,
    required int headers,
    Map<String, List<Uint8List>> keys = const {},
  }) {
    final extra = BytesBuilder(copy: false)
      ..add(extraOf([size, headers, keys.length]));
    for (final MapEntry(key: name, value: records) in keys.entries) {
      final bytes = utf8.encode(name);
      extra
        ..add(extraOf([bytes.length]))
        ..add(bytes)
        ..add(extraOf([records.length]));
      for (final record in records) {
        extra
          ..add(extraOf([record.length]))
          ..add(record);
      }
    }
    return _ask(Question.signatures, 0, length, extra.takeBytes(), (answer) {
      final reader = AnswerReader(answer);
      final marks = reader.number();
      List<String> names() => [
        for (var i = reader.number(); i > 0; i--) reader.text(),
      ];
      return (
        isReadAlike: marks & 1 != 0,
        isOdd: marks & 2 != 0,
        unreadable: reader.number(),
        signatures: [
          for (var i = reader.number(); i > 0; i--)
            (
              state: SignatureState.values[reader.number()],
              domain: reader.text(),
              keyName: reader.text(),
              covered: names(),
              open: names(),
            ),
        ],
      );
    });
  }
}
