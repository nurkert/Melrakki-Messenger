// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Windows takes these for devices, with any ending.
final _device = RegExp(
  r'^(con|prn|aux|nul|com\d|lpt\d)(?=\.|$)',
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
  final name = cleanFileName(written);
  return _device.hasMatch(name) ? '_$name' : name;
}

/// Whether [written] was made to be read as another name.
bool isOddFileName(String written) {
  if (written.isEmpty) return false;
  // Long names are cut without being odd, up to what file systems take.
  final ending = _twoEndings.firstMatch(written)?[1]?.toLowerCase();
  if (ending != null && !_harmless.contains(ending)) return true;
  return written.length > 255 ||
      cleanFileName(written).isEmpty ||
      RegExp(r'[/\\\u0000-\u001F]| {4}').hasMatch(written) ||
      hidesSomething(written) ||
      _device.hasMatch(written);
}

final _hidden = RegExp(
  '[\\u0000-\\u0008\\u000B\\u000C\\u000E-\\u001F\\u007F-\\u009F\\u00AD\\u061C'
  '\\u115F\\u1160\\u180E\\u200B\\u200E\\u200F\\u2028-\\u202E\\u2060-\\u206F'
  '\\u3164\\uFEFF\\uFFA0\\uFFF9-\\uFFFB]',
);
final _tags = RegExp(r'[\u{E0000}-\u{E0FFF}]', unicode: true);

/// Whether [text] has characters that turn the direction or cannot be seen.
/// The joiners that emoji need are none of them, nor are flags of regions.
bool hidesSomething(String text) =>
    _hidden.hasMatch(text) ||
    _tags.hasMatch(
      text.replaceAll(
        RegExp('\u{1F3F4}[\u{E0020}-\u{E007F}]+', unicode: true),
        '',
      ),
    );
