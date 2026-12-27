// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The second half of tool/screenshots.sh: makes the drawn pictures small, puts
// them into docs/screenshots with a page that shows them, and says what changed.
//
//   dart tool/pack_screenshots.dart <drawn> [--check]
//
// With --check nothing is written: it only says which of the committed pictures
// look different. That is never an error.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart';

const _home = 'docs/screenshots';

/// How wide the small ones are, in pixels, and how wide the page shows them.
int _smallWidth(Map<String, Object?> about) => _isPhone(about) ? 540 : 1080;
int _shownWidth(Map<String, Object?> about) => _isPhone(about) ? 250 : 520;
bool _isPhone(Map<String, Object?> about) =>
    (about['place']! as String).startsWith('phone');

Future<void> main(List<String> args) async {
  final isCheck = args.contains('--check');
  final drawn = Directory(args.first);
  final all = [
    for (final file in drawn.listSync().whereType<File>())
      if (file.path.endsWith('.json'))
        {
          ...jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
          'file': file.uri.pathSegments.last.replaceAll('.json', ''),
        },
  ]..sort(_inOrder);
  if (all.isEmpty) {
    stderr.writeln('there are no pictures in ${drawn.path}');
    exit(1);
  }

  final waiting = [...all];
  final results = <String, _Result>{};
  Future<void> work() async {
    while (waiting.isNotEmpty) {
      final about = waiting.removeLast();
      final name = about['file']! as String;
      final path = '${drawn.path}/$name';
      final width = _smallWidth(about);
      results[name] = await Isolate.run(() => _pack(path, name, width));
    }
  }

  await Future.wait([
    for (var i = 0; i < math.max(1, Platform.numberOfProcessors ~/ 2); i++)
      work(),
  ]);

  final files = <String, List<int>>{};
  final news = <String>[], changed = <String>[], alike = <String>[];
  for (final about in all) {
    final name = about['file']! as String;
    final result = results[name]!;
    final isKept = result.look == _Look.same || result.look == _Look.alike;
    switch (result.look) {
      case _Look.none:
        news.add(name);
      case _Look.other:
        changed.add(name);
      case _Look.alike:
        alike.add(name);
      case _Look.same:
    }
    // The committed ones come from a Mac. Other systems draw the edges of the
    // letters differently, which is no reason to replace them all.
    final keeps = isKept && !Platform.isMacOS;
    files['$name.webp'] = keeps && result.committed != null
        ? result.committed!
        : result.large;
    final small = File('$_home/small/$name.webp');
    files['small/$name.webp'] = keeps && small.existsSync()
        ? small.readAsBytesSync()
        : result.small;
  }
  files['README.md'] = utf8.encode(_page(all));

  final gone = [
    for (final file in [
      if (Directory(_home).existsSync())
        ...Directory(_home).listSync(recursive: true).whereType<File>(),
    ])
      if (file.path.replaceAll(r'\', '/').substring(_home.length + 1)
          case final path when !files.containsKey(path))
        path,
  ];
  final lines = [
    '${all.length} pictures, '
        '${(files.values.fold(0, (n, f) => n + f.length) / 1e6).toStringAsFixed(1)}'
        ' MB together',
    for (final (what, names) in [
      ('new', news),
      ('look different', changed),
      if (alike.isNotEmpty) ('differ only in how edges are drawn', alike),
      ('no longer made', gone.where((f) => !f.startsWith('small/')).toList()),
    ])
      '$what: ${names.isEmpty ? 'none' : names.join(', ')}',
  ];
  lines.forEach(stdout.writeln);
  // The page of a run on GitHub.
  if (Platform.environment['GITHUB_STEP_SUMMARY'] case final summary?) {
    File(summary).writeAsStringSync(
      lines.map((line) => '- $line\n').join(),
      mode: FileMode.append,
    );
  }

  if (isCheck) {
    if (news.isNotEmpty || changed.isNotEmpty || gone.isNotEmpty) {
      stdout.writeln(
        '::warning title=Screenshots::The committed pictures are not up to '
        'date. Run sh tool/screenshots.sh and commit docs/screenshots.',
      );
    }
    return;
  }
  Directory('$_home/small').createSync(recursive: true);
  for (final MapEntry(:key, :value) in files.entries) {
    File('$_home/$key').writeAsBytesSync(value);
  }
  for (final path in gone) {
    File('$_home/$path').deleteSync();
  }
}

int _inOrder(Map<String, Object?> a, Map<String, Object?> b) {
  for (final key in ['topicOrder', 'order', 'placeOrder']) {
    final order = (a[key]! as int).compareTo(b[key]! as int);
    if (order != 0) return order;
  }
  return 0;
}

enum _Look { none, same, alike, other }

typedef _Result = ({
  Uint8List large,
  Uint8List small,
  Uint8List? committed,
  _Look look,
});

_Result _pack(String path, String name, int smallWidth) {
  final picture = decodePng(File('$path.png').readAsBytesSync())!
      .convert(numChannels: 3);
  Uint8List packed(Image image, int quality) =>
      encodeWebP(image, lossless: false, quality: quality, method: 6);
  final large = packed(picture, 86);
  final small = packed(
    copyResize(
      picture,
      width: smallWidth,
      interpolation: Interpolation.average,
    ),
    80,
  );
  final file = File('$_home/$name.webp');
  final committed = file.existsSync() ? file.readAsBytesSync() : null;
  return (
    large: large,
    small: small,
    committed: committed,
    look: committed == null
        ? _Look.none
        : _isEqual(committed, large)
        ? _Look.same
        : _looksAlike(decodeWebP(committed)!, decodeWebP(large)!)
        ? _Look.alike
        : _Look.other,
  );
}

bool _isEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Whether nobody would see a difference. Systems smooth the edges of letters
/// in their own ways, so small fields are compared by their mean colour.
bool _looksAlike(Image a, Image b) {
  if (a.width != b.width || a.height != b.height) return false;
  return _largestDifference(a, b, 12) < 28 && _largestDifference(a, b, 96) < 4;
}

/// Between the mean colours of fields with [side] pixels, from 0 to 255.
double _largestDifference(Image a, Image b, int side) {
  final (one, other) = (a.toUint8List(), b.toUint8List());
  var most = 0.0;
  for (var top = 0; top < a.height; top += side) {
    for (var left = 0; left < a.width; left += side) {
      final sums = [0, 0, 0];
      var count = 0;
      for (var y = top; y < math.min(top + side, a.height); y++) {
        for (var x = left; x < math.min(left + side, a.width); x++) {
          final at = (y * a.width + x) * 3;
          for (var c = 0; c < 3; c++) {
            sums[c] += one[at + c] - other[at + c];
          }
          count++;
        }
      }
      for (final sum in sums) {
        most = math.max(most, sum.abs() / count);
      }
    }
  }
  return most;
}

String _page(List<Map<String, Object?>> all) {
  final name = RegExp(
    r'^short_name: (.+)$',
    multiLine: true,
  ).firstMatch(File('brand.yaml').readAsStringSync())![1]!;
  final page = StringBuffer()
    ..writeln('<!-- Written by tool/screenshots.sh. Do not edit. -->')
    ..writeln('# $name in pictures')
    ..writeln()
    ..writeln(
      'The real app, drawn by `sh tool/screenshots.sh`. All people, chats and '
      'pictures in it are invented. Press a picture to see it in full size.',
    );
  String? topic, picture;
  for (final about in all) {
    if (about['topic'] != topic) {
      topic = about['topic']! as String;
      page.write('${picture == null ? '' : '</p>\n'}\n## $topic\n');
      picture = null;
    }
    if (about['name'] != picture) {
      page.write(
        '${picture == null ? '' : '</p>\n'}\n${about['says']}\n\n<p>\n',
      );
      picture = about['name']! as String;
    }
    final file = about['file'];
    final alt = const HtmlEscape().convert(
      '${about['says']} (${about['place']})',
    );
    page.writeln(
      '<a href="$file.webp"><img src="small/$file.webp" '
      'width="${_shownWidth(about)}" alt="$alt"></a>',
    );
  }
  page
    ..writeln('</p>')
    ..writeln()
    ..writeln('## About the pictures')
    ..writeln()
    ..writeln(
      'They are written in [Inter](../../tool/fonts/Inter-LICENSE.txt) and '
      'show [Noto Emoji](https://github.com/googlefonts/noto-emoji), because '
      'the fonts of phones and computers may not be used for this everywhere. '
      'On a device the app uses the font of the system. How to add a picture '
      'stands in [AGENTS.md](../../AGENTS.md#screenshots).',
    );
  return '$page';
}
