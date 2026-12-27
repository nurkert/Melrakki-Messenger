// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';

import 'content_limits.dart';
import 'file_names.dart';
import 'head_reader.dart';
import 'mail_content.dart';
import 'mail_head.dart';
import 'plain_text.dart';

/// Reads a whole mail. Runs on an isolate of its own, see `readMail`.
ReadMail readContent(Uint8List raw) {
  final bytes = NativeMail(raw);
  try {
    final NativeStructure structure;
    try {
      structure = _structureOf(bytes);
    } on NativeRefusal catch (e) {
      return SourceOnly(switch (e.kind) {
        RefusalKind.tooMuch => SourceReason.tooMuch,
        RefusalKind.unreadable => SourceReason.broken,
        RefusalKind.crashed => SourceReason.failed,
      }, head: _headOnly(bytes, raw));
    }
    return _BodyReader(raw, bytes, structure).read();
  } finally {
    bytes.free();
  }
}

/// Only the headers, for a mail of which nothing else is there yet.
MailHead? readHeadOnly(Uint8List raw) {
  final bytes = NativeMail(raw);
  try {
    return _headOnly(bytes, raw);
  } finally {
    bytes.free();
  }
}

MailHead? _headOnly(NativeMail bytes, Uint8List raw) {
  try {
    return readHead(raw, _structureOf(bytes, headOnly: true), '');
  } on NativeRefusal {
    return null;
  }
}

NativeStructure _structureOf(NativeMail bytes, {bool headOnly = false}) =>
    bytes.structure(
      size: ContentLimits.mail,
      depth: ContentLimits.depth,
      parts: ContentLimits.parts,
      headers: ContentLimits.headers,
      headOnly: headOnly,
    );

final class _BodyReader {
  _BodyReader(this._raw, this._bytes, this._structure) {
    for (final part in _parts) {
      if (part.parent case final parent?) {
        (_children[parent] ??= []).add(part);
      }
    }
    _number(_parts.first, '');
  }

  final Uint8List _raw;
  final NativeMail _bytes;
  final NativeStructure _structure;
  final _children = <int, List<NativePart>>{};
  final _paths = <int, String>{};
  final _warnings = <MailWarning>{};

  /// Of the texts that were decoded, in the order of the parts.
  final _texts = <int, _Text>{};
  final _pictures = <String>{};
  var _room = ContentLimits.texts;

  /// Whether the mail has words that nothing here shows.
  var _hasLostText = false;

  List<NativePart> get _parts => _structure.parts;

  /// As IMAP counts: the parts of a multipart from 1 on, and a mail without
  /// parts is its own first one.
  void _number(NativePart part, String path) {
    final children = _childrenOf(part);
    if (part.kind != NativePartKind.multipart) {
      _paths[part.id] = path.isEmpty ? '1' : path;
      return;
    }
    // No deeper than ContentLimits.depth.
    for (final (index, child) in children.indexed) {
      _number(child, path.isEmpty ? '${index + 1}' : '$path.${index + 1}');
    }
  }

  List<NativePart> _childrenOf(NativePart part) =>
      _children[part.id] ?? const [];

  ReadMail read() {
    final root = _parts.first;
    final leaves = [
      for (final part in _parts)
        if (part.kind != NativePartKind.multipart) part,
    ];
    _lookAtStructure();
    final seal = _sealOf(root);
    for (final part in leaves) {
      if (_isShownText(part) || part.isInText && _isText(part)) {
        _texts[part.id] = _readText(part);
      }
    }
    final head = readHead(_raw, _structure, _charset);
    SourceOnly sourceOnly(SourceReason reason) => SourceOnly(
      reason,
      head: head,
      warnings: {...head.warnings, ..._warnings},
    );
    if (_parts.any((part) => part.faults.isAtLimit)) {
      return sourceOnly(SourceReason.tooMuch);
    }
    if (root.type.type == 'multipart' &&
        root.kind != NativePartKind.multipart) {
      return sourceOnly(SourceReason.broken);
    }

    // An empty HTML beside a plain text that says something: then that one.
    bool isEmpty(NativePart part) => _texts[part.id]!.text.trim().isEmpty;
    final showsPlain =
        leaves.where(_isShownText).every(isEmpty) &&
        leaves.any((part) => _texts.containsKey(part.id) && !isEmpty(part));
    final named = _namedPictures(leaves);
    final files = <MailFile>[];
    final body = <BodyPart>[];
    final invitations = <MailInvitation>[];
    for (final part in leaves) {
      final text = _texts[part.id];
      if (text != null && (showsPlain ? part.isInText : _isShownText(part))) {
        body.add(text.toPart());
        continue;
      }
      if (text != null) continue;
      final file = _fileOf(part, seal, named);
      files.add(file);
      if (file.place == FilePlace.betweenTexts) body.add(PicturePart(file));
      if (file.kind == FileKind.invitation) {
        invitations.add(_invitationOf(part, file));
      }
    }

    final hasNothing =
        files.isEmpty &&
        _texts.values.every((text) => text.text.trim().isEmpty);
    if (hasNothing && _hasLostText) return sourceOnly(SourceReason.broken);
    return MailContent(
      head: head,
      body: hasNothing ? const [] : body,
      plain: _plain(leaves),
      files: files,
      invitations: invitations,
      seal: seal,
      warnings: {...head.warnings, ..._warnings},
    );
  }

  static bool _isText(NativePart part) =>
      part.kind == NativePartKind.text || part.kind == NativePartKind.html;

  bool _isShownText(NativePart part) => part.isInHtml && _isText(part);

  void _lookAtStructure() {
    if (_structure.hasNul) _warnings.add(MailWarning.nul);
    if (_structure.hasMixedLineEnds) {
      _warnings.add(MailWarning.mixedLineEnds);
      // With nothing but CR the whole mail is one header.
      if (!_raw.contains(0x0A)) _hasLostText = true;
    }
    if (_hasLooseLines()) {
      _warnings.add(MailWarning.brokenBorders);
      _hasLostText = true;
    }
    for (final part in _parts) {
      if (part.typeCount > 1 ||
          part.dispositionCount > 1 ||
          part.encodingCount > 1) {
        _warnings.add(MailWarning.repeatedType);
      }
      if (!part.hasKnownEncoding) _warnings.add(MailWarning.badEncoding);
      final faults = part.faults;
      if (faults.hasNoEnd ||
          faults.hasBorderInLine ||
          faults.isUnterminated ||
          faults.hasNoEmptyLine && part.parent != null ||
          part.type.type == 'multipart' &&
              part.kind != NativePartKind.multipart) {
        _warnings.add(MailWarning.brokenBorders);
      }
      if (part.type.type == 'message' &&
          const {'partial', 'external-body'}.contains(part.type.subtype)) {
        _warnings.add(MailWarning.textElsewhere);
      }
      if (part.kind == NativePartKind.multipart) _lookAround(part);
      if (part.kind == NativePartKind.multipart &&
          part.type.subtype == 'alternative') {
        _lookAtAlternative(part);
      }
    }
  }

  /// Whether words stand between the headers that belong to none, such as a
  /// text without an empty line in front of it.
  bool _hasLooseLines() {
    if (_structure.headerCount > _structure.headers.length) return false;
    var at = 0;
    for (final header in _structure.headers) {
      if (!_isBlank(at, header.start)) return true;
      at = header.end;
    }
    return !_isBlank(at, _parts.first.start);
  }

  /// One version in plain text, then one in HTML, is what programs agree on. The
  /// HTML may have several parts: Apple Mail puts files between them.
  void _lookAtAlternative(NativePart part) {
    final versions = [
      for (final child in _childrenOf(part))
        if (_readableIn(child).firstOrNull != null)
          _readableIn(child).any((text) => text.kind == NativePartKind.html),
    ];
    if (versions.length > 2 ||
        versions.length == 2 && (versions.first || !versions.last)) {
      _warnings.add(MailWarning.differentTexts);
    }
  }

  Iterable<NativePart> _readableIn(NativePart part) sync* {
    if (_isText(part) &&
        part.disposition.type != 'attachment' &&
        const {'', 'plain', 'html'}.contains(part.type.subtype)) {
      yield part;
    }
    for (final child in _childrenOf(part)) {
      yield* _readableIn(child);
    }
  }

  /// Text before the first border and after the last one. The first is usually
  /// a sentence for programs of the last century.
  void _lookAround(NativePart part) {
    final children = _childrenOf(part);
    if (children.isEmpty) {
      if (!_isBlank(part.start, part.end)) _hasLostText = true;
      return;
    }
    // The border itself is a part of it.
    final before = _raw
        .getRange(part.start, max(part.start, children.first.headerStart))
        .where((byte) => byte > 0x20)
        .take(301)
        .length;
    // Behind the last part comes its line end, and the border on a line.
    var after = children.last.end;
    while (after < part.end && _raw[after] <= 0x20) {
      after++;
    }
    while (after < part.end && _raw[after] != 0x0A) {
      after++;
    }
    final hasAfter = !_isBlank(after, part.end);
    if (before > 300 || hasAfter) _warnings.add(MailWarning.textOutsideParts);
    final border = part.type.parameters['boundary']?.length ?? 0;
    if (before > border + 2 || hasAfter) _hasLostText = true;
  }

  _Text _readText(NativePart part) {
    final isHtml = part.kind == NativePartKind.html;
    final label = part.type.parameters['charset'] ?? '';
    final longest = max(16, min(ContentLimits.text, _room));
    NativeText decode(String charset) => _bytes.text(
      part.start,
      part.end,
      encoding: part.encoding,
      charset: charset,
      longest: longest,
    );
    var read = decode(label);
    if (isHtml && label.isEmpty) {
      // Then the HTML may say it, unless its letters are UTF-8 anyway.
      final start = read.text.substring(0, min(read.text.length, 2048));
      final said = _meta.firstMatch(start)?[1] ?? '';
      if (said.isNotEmpty &&
          (read.charset != 'UTF-8' || !_notAscii.hasMatch(read.text))) {
        final again = decode(said);
        if (!again.hasUnknownCharset) read = again;
      }
    }
    _room -= read.text.length;
    if (read.isCut) _warnings.add(MailWarning.textCut);
    if (read.hasBadEncoding) _warnings.add(MailWarning.badEncoding);
    if (read.hasBadLetters || read.hasUnknownCharset) {
      _warnings.add(MailWarning.badLetters);
    }
    var text = read.text;
    if (!isHtml) {
      text = cleanText(text);
      if (part.type.parameters['format']?.toLowerCase() == 'flowed') {
        text = unflow(
          text,
          deletesSpace: part.type.parameters['delsp']?.toLowerCase() == 'yes',
        );
      }
    }
    if (text.trim().isEmpty && !_isBlank(part.start, part.end)) {
      _hasLostText = true;
    }
    return _Text(text, isHtml: isHtml, isCut: read.isCut);
  }

  /// Whether there is nothing but spaces and line ends between two places.
  bool _isBlank(int start, int end) {
    for (var at = start; at < end; at++) {
      if (!const {0x09, 0x0A, 0x0D, 0x20}.contains(_raw[at])) return false;
    }
    return true;
  }

  /// Of the first text, for headers that do not say theirs.
  String get _charset =>
      _parts
          .where(_isText)
          .map((part) => part.type.parameters['charset'])
          .nonNulls
          .firstOrNull ??
      '';

  /// The Content-IDs of [leaves] that any HTML of the mail names.
  Set<String> _namedPictures(List<NativePart> leaves) {
    final ids = {for (final part in leaves) ?part.contentId};
    if (ids.isEmpty) return const {};
    return {
      for (final text in _texts.values)
        if (text.isHtml)
          for (final match in _cid.allMatches(text.text))
            for (final id in [match[1]!, _decoded(match[1]!)])
              if (ids.contains(id)) id,
    };
  }

  static final _percent = RegExp('%([0-9A-Fa-f]{2})');

  /// Whatever is no letter that way stays, and matches nothing.
  static String _decoded(String id) => id.contains('%')
      ? id.replaceAllMapped(
          _percent,
          (match) => String.fromCharCode(int.parse(match[1]!, radix: 16)),
        )
      : id;

  MailFile _fileOf(NativePart part, MailSeal? seal, Set<String> named) {
    final claimed = _typeOf(part);
    final type = part.type.type.isEmpty
        // In a digest every part is a mail unless it says otherwise.
        ? (_isText(part) ? 'text/plain' : 'message/rfc822')
        : claimed.length <= 127 && _type.hasMatch(claimed)
        ? claimed
        : 'application/octet-stream';
    final names = _namesOf(part);
    final written = names.firstOrNull ?? '';
    final kind = _kindOf(part, type, written.toLowerCase(), seal);
    final id = part.contentId;
    final isNamed =
        kind == FileKind.picture &&
        id != null &&
        named.contains(id) &&
        _pictures.add(id);
    return MailFile(
      path: _paths[part.id]!,
      kind: kind,
      place: kind == FileKind.signature || kind == FileKind.sealed
          ? FilePlace.ofSeal
          : isNamed
          ? FilePlace.inText
          : kind == FileKind.picture &&
                part.isInHtml &&
                part.disposition.type != 'attachment'
          ? FilePlace.betweenTexts
          : FilePlace.attached,
      type: type,
      name: safeFileName(written),
      hasOddName:
          isOddFileName(written) || names.map(_endingOf).toSet().length > 1,
      contentId: id,
      start: part.start,
      end: part.end,
      encoding: part.encoding,
    );
  }

  /// The one that counts first. Behind a plain `filename` one with other letters
  /// can follow, which is the better one (RFC 6266 says so for the web).
  static List<String> _namesOf(NativePart part) => [
    for (final (type, wanted) in [
      (part.disposition, 'filename'),
      (part.type, 'name'),
    ]) ...[
      for (final (name, value) in type.repeated.reversed)
        if (name == wanted && value.isNotEmpty) value,
      if (type.parameters[wanted] case final name? when name.isNotEmpty) name,
    ],
  ];

  static String _endingOf(String name) =>
      name.substring(name.lastIndexOf('.') + 1).trim().toLowerCase();

  FileKind _kindOf(NativePart part, String type, String name, MailSeal? seal) {
    if (seal == MailSeal.signed &&
        _isSignature(type) &&
        part.parent == _parts.first.id) {
      return FileKind.signature;
    }
    if (seal != null && part.id == _parts.first.id ||
        seal == MailSeal.encrypted && part.parent == _parts.first.id) {
      return FileKind.sealed;
    }
    return switch (type) {
      'message/rfc822' || 'message/global' => FileKind.mail,
      'text/calendar' => FileKind.invitation,
      'application/ms-tnef' || 'application/vnd.ms-tnef' => FileKind.outlook,
      'image/svg+xml' => FileKind.file,
      _ when part.type.type == 'image' => FileKind.picture,
      _ when name == 'winmail.dat' => FileKind.outlook,
      _ => FileKind.file,
    };
  }

  static String _typeOf(NativePart part) =>
      '${part.type.type}/${part.type.subtype}';

  static bool _isSignature(String? type) =>
      type == 'application/pkcs7-signature' ||
      type == 'application/x-pkcs7-signature';

  /// By the mail itself, not by something within it.
  MailSeal? _sealOf(NativePart root) {
    final type = _typeOf(root);
    if (_childrenOf(root) case [final first, final second]) {
      // More parts than these two would be neither signed nor encrypted.
      if (type == 'multipart/signed' &&
          _isSignature(root.type.parameters['protocol']?.toLowerCase()) &&
          _isSignature(_typeOf(second))) {
        return MailSeal.signed;
      }
      // RFC 3156: a part that says which version, and one with everything else.
      if (type == 'multipart/encrypted' &&
          _typeOf(first) == 'application/pgp-encrypted' &&
          _typeOf(second) == 'application/octet-stream') {
        return MailSeal.encrypted;
      }
    }
    if (type != 'application/pkcs7-mime' &&
        type != 'application/x-pkcs7-mime') {
      return null;
    }
    // What the content says it is counts for more than the header.
    final start = _bytes.decoded(
      root.start,
      min(root.end, root.start + 400),
      encoding: root.encoding,
    );
    return switch ((_contentKind(start), root.type.parameters['smime-type'])) {
      (2, _) || (null, 'signed-data') => MailSeal.signedInside,
      (null, 'certs-only') => null,
      _ => MailSeal.encrypted,
    };
  }

  /// The last number of the first name `1.2.840.113549.1.7.x` in it.
  static int? _contentKind(Uint8List bytes) {
    const name = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07];
    for (var at = 0; at + name.length < min(bytes.length, 40); at++) {
      var same = 0;
      while (same < name.length && bytes[at + same] == name[same]) {
        same++;
      }
      if (same == name.length) return bytes[at + same];
    }
    return null;
  }

  MailInvitation _invitationOf(NativePart part, MailFile file) {
    final method = part.type.parameters['method']?.toUpperCase();
    final data = _bytes.text(
      part.start,
      part.end,
      encoding: part.encoding,
      charset: part.type.parameters['charset'] ?? '',
      longest: max(16, min(ContentLimits.invitation, _room)),
    );
    // All of them together count like texts.
    _room -= data.text.length;
    if (data.isCut) _warnings.add(MailWarning.textCut);
    return MailInvitation(
      method: method != null && RegExp(r'^[A-Z-]{1,30}$').hasMatch(method)
          ? method
          : null,
      data: data.text,
      file: file,
    );
  }

  String? _plain(List<NativePart> leaves) {
    final texts = [
      for (final part in leaves)
        if (part.isInText)
          if (_texts[part.id] case final text? when !text.isHtml) text.text,
    ];
    return texts.isEmpty ? null : texts.join('\n');
  }
}

final _cid = RegExp(r'''cid:([^"'\s<>)]{1,998})''', caseSensitive: false);
final _type = RegExp(r"^[a-z0-9!#$&^_.+'*-]+/[a-z0-9!#$&^_.+'*-]+$");
final _notAscii = RegExp('[^\u0000-\u007F]');
final _meta = RegExp(
  '<meta[^>]{0,200}charset\\s{0,5}=\\s{0,5}["\']?([a-zA-Z0-9_:.-]{1,40})',
  caseSensitive: false,
);

final class _Text {
  const _Text(this.text, {required this.isHtml, required this.isCut});

  final String text;
  final bool isHtml;
  final bool isCut;

  BodyPart toPart() => isHtml
      ? HtmlPart(text, isCut: isCut)
      : TextPart(text, marks: marksOf(text), isCut: isCut);
}
