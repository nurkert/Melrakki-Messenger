// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Notes of a version as `tool/generate_brand.py` writes them.
const inventedNotes = '''
{
 "en": [
  ["text", "An invented version, to look at."],
  ["title", "What works"],
  ["item", "Knots that hold"],
  ["item", "Ropes of every length, which can be found again by their colour, and a harbour for all of them"],
  ["title", "What does not work"],
  ["item", "No sails yet."]
 ],
 "de": [
  ["text", "Eine erfundene Version, zum Ansehen."],
  ["title", "Was geht"],
  ["item", "Knoten, die halten"],
  ["item", "Seile in jeder Länge, die man an ihrer Farbe wiederfindet, und ein Hafen für alle"],
  ["title", "Was nicht geht"],
  ["item", "Noch keine Segel."]
 ]
}
''';

/// Everything that was built, but with [notes] as those of this version.
final class NotedAssets extends AssetBundle {
  NotedAssets(this.notes);

  final String notes;

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      key == 'assets/about/notes.json'
      ? notes
      // One that another test has begun to read would never end in this one.
      : await rootBundle.loadString(key, cache: false);

  @override
  Future<T> loadStructuredData<T>(
    String key,
    Future<T> Function(String value) parser,
  ) => rootBundle.loadStructuredData(key, parser);

  @override
  Future<T> loadStructuredBinaryData<T>(
    String key,
    FutureOr<T> Function(ByteData data) parser,
  ) => rootBundle.loadStructuredBinaryData(key, parser);
}

/// A test has no licences of its own. These are invented.
void addParts() {
  LicenseRegistry.reset();
  addTearDown(LicenseRegistry.reset);
  LicenseRegistry.addLicense(
    () => Stream.fromIterable(const [
      LicenseEntryWithLineBreaks([
        'invented-ropes',
        'invented-knots',
      ], 'Take what the harbour gives.'),
      LicenseEntryWithLineBreaks([
        '',
        'invented-ropes',
      ], 'And give the rope back.'),
      LicenseEntryWithLineBreaks(['Aurora'], 'Light for everybody.'),
    ]),
  );
}
