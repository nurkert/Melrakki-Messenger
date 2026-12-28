// SPDX-License-Identifier: AGPL-3.0-or-later
/// HTML at random: pieces of the corpus and of CSS, changed and put together.
/// Each can be made again:
///
/// ```sh
/// SEED=17 ROUNDS=1 dart test test/view/random_view_test.dart
/// ROUNDS=200000 dart test test/view/random_view_test.dart
/// ```
library;

import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/html_reader.dart';
import 'package:app_mail/src/view/links.dart';
import 'package:app_mail/src/view/pieces.dart';
import 'package:app_mail/src/view/view_limits.dart';
import 'package:test/test.dart';

import '../corpus/attacks.dart';
import '../corpus/hostile.dart';
import '../corpus/ordinary.dart';
import '../corpus/programs.dart';

int _number(String name, int otherwise) =>
    int.tryParse(Platform.environment[name] ?? '') ?? otherwise;

final _sources = [
  ...attacks.values.expand((probes) => probes),
  for (final mail in [...hostile, ...ordinary, ...programs])
    if (!mail.fallback) ?mail.html,
];

const _snippets = [
  '<',
  '>',
  '"',
  "'",
  '{',
  '}',
  '(',
  ')',
  ';',
  ':',
  '/*',
  '*/',
  '<!--',
  '-->', //
  r'\', '\u0000', '\n', '!important', '@media', '</style>', '<style>', '</',
  '<table>', '<td>', '</table>', '<b>', '<a href="', '<svg>', '<math>', '<p>',
  '<select>',
  '<template>',
  '<script>',
  '&#0;',
  '&lt;',
  '\u202E',
  '😀',
  '\uD83D',
  '%', '-', '1e9', '99999999999999999999', 'px', 'url(', 'rgb(', '#', '.', ',',
  'colspan=99999', 'start=-99999999999', 'width=99999999999999', '</p>', '=',
  'data:image/png;base64,', 'cid:%', 'http://[', 'mailto:%FF?a=%', 'xn--',
];

String _html(Random random) {
  final source = _sources[random.nextInt(_sources.length)];
  if (source.length > 5000 && random.nextInt(20) != 0) {
    return _html(random);
  }
  var text = source;
  for (var i = random.nextInt(6); i >= 0; i--) {
    final at = random.nextInt(text.length + 1);
    switch (random.nextInt(4)) {
      case 0:
        text = text.replaceRange(
          at,
          at,
          _snippets[random.nextInt(_snippets.length)],
        );
      case 1:
        final end = min(text.length, at + random.nextInt(20));
        text = text.replaceRange(at, end, '');
      case 2:
        final end = min(text.length, at + random.nextInt(60));
        text = text + text.substring(at, end);
      default:
        final other = _sources[random.nextInt(_sources.length)];
        final start = random.nextInt(other.length);
        text = text.replaceRange(
          at,
          at,
          other.substring(start, min(other.length, start + 80)),
        );
    }
    if (text.isEmpty) text = 'x';
  }
  return text;
}

void _check(Iterable<ShownBlock> blocks, String reason) {
  for (final block in blocks) {
    switch (block) {
      case ShownText():
        expect(block.heading, inInclusiveRange(0, 6), reason: reason);
        for (final span in block.spans) {
          expect(
            span.text,
            isNot(matches('[\u0000-\u0008\u202A-\u202E\u2066-\u2069]')),
            reason: reason,
          );
          _checkLink(span.link, reason);
        }
      case ShownList():
        for (final item in block.items) {
          _check(item, reason);
        }
      case ShownQuote():
        _check(block.children, reason);
      case ShownTable():
        for (final cell in block.rows.expand((row) => row)) {
          expect(cell.columns, inInclusiveRange(1, 50), reason: reason);
          _check(cell.children, reason);
        }
      case ShownPicture():
        final remote = block.remote;
        if (remote != null) {
          expect(remote.scheme, 'https', reason: reason);
          expect(remote.host, isNotEmpty, reason: reason);
        }
        expect(block.width ?? 3, inInclusiveRange(3, 4000), reason: reason);
        expect(block.height ?? 3, inInclusiveRange(3, 4000), reason: reason);
        _checkLink(block.link, reason);
      case ShownLine():
        break;
    }
  }
}

void _checkLink(ShownLink? link, String reason) {
  if (link == null) return;
  expect(
    link.target.scheme,
    isIn(['https', 'http', 'mailto', 'tel', 'matrix']),
    reason: reason,
  );
}

void main() {
  test('whatever comes, it ends in blocks that hold together', () {
    final first = _number('SEED', 0);
    final rounds = _number('ROUNDS', 5000);
    var slowest = Duration.zero;
    final watch = Stopwatch();
    final links = LinkReader();
    for (var seed = first; seed < first + rounds; seed++) {
      final html = _html(Random(seed));
      watch
        ..reset()
        ..start();
      final HtmlView view;
      try {
        view = readHtml(html, links: links, pathOf: (_) => '2');
      } on TooMuchHtml {
        continue;
      } on Object catch (e, trace) {
        fail('seed $seed: $e\n$trace\n$html');
      }
      if (watch.elapsed > slowest) slowest = watch.elapsed;
      _check(view.blocks, 'seed $seed');
      final (:pieces, isCut: _) = cutBlocks(view.blocks);
      for (final piece in pieces) {
        expect(piece.block, isNot(isA<ShownList>()));
        expect(piece.block, isNot(isA<ShownQuote>()));
        if (piece.block case final ShownText text) {
          final length = plainTextOf([text]).length;
          expect(length, lessThanOrEqualTo(ViewLimits.piece));
        }
      }
      // Cutting loses nothing but spaces and line ends.
      final gaps = RegExp(r'\s');
      expect(
        plainTextOf(pieces.map((p) => p.block)).replaceAll(gaps, ''),
        plainTextOf(view.blocks).replaceAll(gaps, ''),
        reason: 'seed $seed',
      );
    }
    // ignore: avoid_print
    print('$rounds pages read, slowest ${slowest.inMilliseconds} ms');
  }, timeout: const Timeout(Duration(hours: 2)));
}
