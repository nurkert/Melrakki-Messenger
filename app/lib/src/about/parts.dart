// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';

/// Something that is in the app, with the terms under which it is.
final class AppPart {
  AppPart(this.name, this.terms);

  final String name;
  final List<PartTerms> terms;

  /// Whether [words] are in its name, or with [inTerms] in its texts. They have
  /// to be in lower case.
  bool fits(Iterable<String> words, {bool inTerms = false}) => inTerms
      ? terms.any((one) => words.every(one._lower.contains))
      : words.every(name.toLowerCase().contains);
}

/// One text, which can count for many parts.
final class PartTerms {
  PartTerms(this.paragraphs);

  final List<LicenseParagraph> paragraphs;
  late final String _lower = [
    for (final paragraph in paragraphs) paragraph.text,
  ].join('\n').toLowerCase();
}

/// All that Flutter has packed: the licences of every Dart package, of Flutter
/// itself, and of the native libraries, whose texts are in the `LICENSE` of the
/// package that brings them. `packaging/linux` shows the same list.
Future<List<AppPart>> collectParts() async {
  final found = <String, List<PartTerms>>{};
  await for (final entry in LicenseRegistry.licenses) {
    final terms = PartTerms(entry.paragraphs.toList());
    for (final name in {for (final name in entry.packages) name.trim()}) {
      if (name.isNotEmpty) (found[name] ??= []).add(terms);
    }
  }
  return [
    for (final MapEntry(key: name, value: terms) in found.entries)
      AppPart(name, terms),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
