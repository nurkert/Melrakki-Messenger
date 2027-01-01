// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Run by tool/web_hands/run.py on the Mac, not in the app:
//   find_left MARKS FOLDER...
// Prints where one of the marks in the file MARKS stands below the folders, in
// files that were written since that one, and in all names.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../../packages/app_matrix/test/support/disk_search.dart';

Future<void> main(List<String> args) async {
  final [file, ...folders] = args;
  final words = {
    for (final MapEntry(:key, :value) in (jsonDecode(
      File(file).readAsStringSync(),
    ) as Map<String, Object?>).entries)
      key: value! as String,
  };
  // Every mark begins with the same letters. Only where those are, it matters
  // which one it is; and a part of one counts too.
  final [first, ...others] = [...words.values];
  var same = first.length;
  for (final other in others) {
    while (!other.startsWith(first.substring(0, same))) {
      same--;
    }
  }
  if (same < 16) throw ArgumentError('the marks have no common beginning');
  final begin = first.substring(0, same);
  final since = File(file)
      .statSync()
      .changed
      .subtract(const Duration(seconds: 2));
  final files = <(String, int)>[];
  final names = <String>[];
  void list(Directory folder) {
    final List<FileSystemEntity> entries;
    try {
      entries = folder.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      names.add(entry.path);
      if (entry is Directory) {
        list(entry);
      } else if (entry is File) {
        final stat = entry.statSync();
        if (stat.type == FileSystemEntityType.file &&
            !stat.changed.isBefore(since)) {
          files.add((entry.path, stat.size));
        }
      }
    }
  }

  for (final folder in folders) {
    list(Directory(folder));
  }
  files.sort((a, b) => b.$2.compareTo(a.$2));
  final hands = Platform.numberOfProcessors;
  final found = <String, List<String>>{};
  for (final part in await [
    Isolate.run(() => _find(begin, words, const [], names.join('\n'))),
    for (var i = 0; i < hands; i++)
      Isolate.run(
        () => _find(begin, words, [
          for (var n = i; n < files.length; n += hands) files[n].$1,
        ], ''),
      ),
  ].wait) {
    for (final MapEntry(:key, :value) in part.entries) {
      (found[key] ??= []).addAll(value);
    }
  }
  final size = files.fold(0, (sum, one) => sum + one.$2);
  stderr.writeln('searched ${files.length} files, $size bytes');
  stdout.write(jsonEncode(found));
}

Map<String, List<String>> _find(
  String begin,
  Map<String, String> words,
  List<String> files,
  String names,
) {
  final any = Mark('a part', begin);
  final marks = [
    any,
    for (final MapEntry(:key, :value) in words.entries) Mark(key, value),
  ];
  final found = <String, List<String>>{};
  // A simulator writes some gigabytes, and nearly nothing of it is ours.
  final sieve = Sieve([any]);
  void look(String place, Uint8List bytes) {
    if (!sieve.mayHave(bytes)) return;
    final hay = Haystack(bytes);
    if (!hay.has(any)) return;
    for (final mark in marks) {
      for (final spelling in hay.spellingsOf(mark)) {
        (found[mark.name] ??= []).add('$place ${spelling.name}');
      }
    }
  }

  look('a name', utf8.encode(names));
  for (final file in files) {
    try {
      look(file, File(file).readAsBytesSync());
    } on FileSystemException {
      // Gone meanwhile.
    }
  }
  return found;
}
