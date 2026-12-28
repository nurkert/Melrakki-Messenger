// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';

/// Windows takes these for devices, with any ending.
final _device = RegExp(
  r'^(con|prn|aux|nul|conin\$|conout\$|(com|lpt)[\d¹²³]) *(?=\.|$)',
  caseSensitive: false,
);

/// An ending people trust, and one more behind it.
final _twoEndings = RegExp(
  r'\.(?:pdf|docx?|xlsx?|pptx?|od[tsp]|rtf|txt|csv|html?|jpe?g|png|gif|webp'
  r'|heic|mp[34]|m4a|mov|wav|ics|vcf|eml)[ _.]*\.([a-z0-9]{1,10})$',
  caseSensitive: false,
);

/// What honest programs put behind another ending.
const _harmless = {
  'gz',
  'bz2',
  'xz',
  'zst',
  'zip',
  '7z',
  'p7m',
  'p7s',
  'txt',
  'pdf',
};

/// The name under which a file from a mail is shown and saved.
String safeFileName(String written) {
  final clean = cleanFileName(written);
  final name = _device.hasMatch(clean) ? '_$clean' : clean;
  if (utf8.encode(name).length <= _longest) return name;
  final runes = name.runes.toList();
  final end = '…${String.fromCharCodes(runes.skip(runes.length - 20))}';
  var room = _longest - utf8.encode(end).length;
  final start = runes.takeWhile(
    (rune) => (room -= utf8.encode(String.fromCharCode(rune)).length) >= 0,
  );
  return '${String.fromCharCodes(start)}$end';
}

/// In bytes. Most file systems take 255, and a number may have to follow.
const _longest = 200;

/// Whether [written] was made to be read as another name.
bool isOddFileName(String written) {
  if (written.isEmpty) return false;
  // Longer than any file system takes.
  if (written.length > 255) return true;
  final clean = cleanFileName(written);
  // Also as it is shown: other blanks and unseen letters are gone there.
  for (final name in [written, clean]) {
    final ending = _twoEndings.firstMatch(name)?[1]?.toLowerCase();
    if (ending != null && !_harmless.contains(ending)) return true;
  }
  return clean.isEmpty ||
      _odd.hasMatch(written) ||
      hidesSomething(written) ||
      _device.hasMatch(written);
}

/// Signs of paths, control characters, a dot that is none, and gaps.
final _odd = RegExp(
  r'[/\\\u0000-\u001F\u2024]|[\s\u115F\u1160\u2800\u3164\uFFA0]{4}',
);

final _hidden = RegExp(
  '[\\u0000-\\u0008\\u000B\\u000C\\u000E-\\u001F\\u007F-\\u009F\\u00AD\\u061C'
  '\\u034F\\u115F\\u1160\\u17B4\\u17B5\\u180B-\\u180F\\u2800\\u200B\\u200E\\u200F\\u2028-\\u202E\\u2060-\\u206F'
  '\\u3164\\uFEFF\\uFFA0\\uFFF0-\\uFFFB]',
);

/// Also the signs that only programs for shorthand and music need.
final _tags = RegExp(
  r'[\u{1BCA0}-\u{1BCA3}\u{1D173}-\u{1D17A}\u{E0000}-\u{E0FFF}]',
  unicode: true,
);

/// Joiners and choices between two forms of a letter, where no letter has them.
final _joined = RegExp(
  r'(?<=[\p{Script=Latin}\p{Script=Greek}\p{Script=Cyrillic}])'
  r'[\u200C\u200D\uFE00-\uFE0F]'
  r'|[\u200C\u200D](?=[\p{Script=Latin}\p{Script=Greek}\p{Script=Cyrillic}])',
  unicode: true,
);

/// Whether [text] has characters that turn the direction or cannot be seen.
/// The joiners that emoji and some scripts need are none of them, nor are flags
/// of regions.
bool hidesSomething(String text) =>
    _hidden.hasMatch(text) ||
    _joined.hasMatch(text) ||
    _tags.hasMatch(
      text.replaceAll(
        RegExp('\u{1F3F4}[\u{E0020}-\u{E007F}]+', unicode: true),
        '',
      ),
    );
