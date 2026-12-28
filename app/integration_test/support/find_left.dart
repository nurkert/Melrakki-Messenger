// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Run by tool/web_hands/run.py on the Mac, not in the app:
//   find_left MARKS FOLDER...
// Prints where one of the marks in the file MARKS stands below the folders.
import 'dart:convert';
import 'dart:io';

import '../../../packages/app_matrix/test/support/disk_search.dart';

void main(List<String> args) {
  final [file, ...folders] = args;
  final marks = [
    for (final MapEntry(:key, :value) in (jsonDecode(
      File(file).readAsStringSync(),
    ) as Map<String, Object?>).entries)
      Mark(key, value! as String),
  ];
  final since = File(file)
      .statSync()
      .changed
      .subtract(const Duration(seconds: 2));
  final found = <String, Set<String>>{};
  var count = 0, size = 0;
  void look(String place, List<int> bytes) {
    final hay = Haystack(bytes);
    for (final mark in marks) {
      for (final spelling in hay.spellingsOf(mark)) {
        (found[mark.name] ??= {}).add('$place ${spelling.name}');
      }
    }
  }

  void search(Directory folder) {
    final List<FileSystemEntity> entries;
    try {
      entries = folder.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      if (entry is Directory) {
        look('name', utf8.encode(entry.path));
        search(entry);
        continue;
      }
      if (entry is! File) continue;
      try {
        final stat = entry.statSync();
        if (stat.type != FileSystemEntityType.file ||
            stat.changed.isBefore(since)) {
          continue;
        }
        look('name', utf8.encode(entry.path));
        look(entry.path, entry.readAsBytesSync());
        count++;
        size += stat.size;
      } on FileSystemException {
        // Gone meanwhile.
      }
    }
  }

  for (final folder in folders) {
    search(Directory(folder));
  }
  stderr.writeln('searched $count files, $size bytes');
  stdout.write(
    jsonEncode({
      for (final MapEntry(:key, :value) in found.entries) key: [...value],
    }),
  );
}
