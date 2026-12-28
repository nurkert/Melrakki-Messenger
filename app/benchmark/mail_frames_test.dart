// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mails of a megabyte: how long the interface stands still while one is read,
// and how long it takes to build, lay out and paint each frame while somebody
// scrolls fast. Run it alone:
//
//     cd app && flutter test --no-pub benchmark/mail_frames_test.dart
//
// It has no window, so nothing is drawn by the graphics card: what it says about
// a frame is only the part of the interface isolate, in debug mode, which is
// slower than what people get.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _size = 1000 * 1000;

String _fill(String Function(int i) part) {
  final text = StringBuffer();
  for (var i = 0; text.length < _size; i++) {
    text.write(part(i));
  }
  return '$text';
}

final _mails = {
  'newsletter': _fill(
    (i) =>
        '<table width="100%"><tr><td class="a" style="padding:20px"><h2 style="font-size:22px;color:#222">Article $i</h2>'
        '<p style="margin:0 0 12px">A paragraph with <strong>bold</strong>, <em>italic</em> and a <a href="https://lantern.example/$i">link $i</a>, some more words.</p>'
        '<ul><li>First point</li><li>Second point</li></ul><img src="https://img.lantern.example/$i.jpg" width=560 alt="Picture $i"></td></tr></table>',
  ),
  'table':
      '<table><tr><th>What</th><th>How much</th><th>When</th></tr>${_fill((i) => '<tr><td>Lamp $i</td><td>$i €</td><td>Monday</td></tr>')}</table>',
  'paragraph': '<p>${_fill((i) => 'word$i and ')}</p>',
  'word': '<p>${_fill((i) => 'abcdefgh')}</p>',
};

Uint8List _raw(String html) => utf8.encode(
  'From: a@example.org\r\nMIME-Version: 1.0\r\n'
  'Content-Type: text/html; charset=utf-8\r\n'
  'Content-Transfer-Encoding: base64\r\n\r\n'
  '${base64.encode(utf8.encode(html)).replaceAllMapped(RegExp('.{76}'), (m) => '${m[0]}\r\n')}\r\n',
);

final _texts = AppMailTexts(
  content: 'content',
  hidden: 'may hide',
  mayHide: 'may hide',
  source: 'source',
  formatted: 'formatted',
  plain: 'plain',
  twoVersions: 'versions',
  versions: 'versions',
  waiting: (count) => '$count',
  pictures: 'pictures',
  loadPictures: (count) => 'load $count',
  picture: 'picture',
  pictureFailed: 'failed',
  retry: 'retry',
  showQuote: 'show',
  hideQuote: 'hide',
  isCut: 'cut',
  leadsTo: (place) => place,
  imitates: (place) => place,
  close: 'close',
);

String _says(List<int> micros) {
  final sorted = [...micros]..sort();
  String at(double part) =>
      (sorted[((sorted.length - 1) * part).round()] / 1000).toStringAsFixed(1);
  final within = micros.where((time) => time <= 16000).length;
  return '${micros.length} values, ${(within * 100 / micros.length).toStringAsFixed(2)} % within 16 ms, '
      'half ${at(.5)}, 99 % ${at(.99)}, longest ${at(1)} ms';
}

void main() {
  final passes = int.tryParse(Platform.environment['PASSES'] ?? '') ?? 5;

  for (final MapEntry(key: name, value: html) in _mails.entries) {
    testWidgets(name, (tester) async {
      final raw = _raw(html);
      final pauses = <int>[];
      final ready = <int>[];
      final frames = <int>[];
      late ViewedMail viewed;
      for (var pass = 0; pass < passes; pass++) {
        await tester.runAsync(() async {
          // The isolate sends messages to itself without end: the time between
          // two of them is how long it stood still.
          final port = ReceivePort();
          final watch = Stopwatch()..start();
          var last = 0;
          var longest = 0;
          port.listen((_) {
            final now = watch.elapsedMicroseconds;
            if (now - last > longest) longest = now - last;
            last = now;
            port.sendPort.send(null);
          });
          port.sendPort.send(null);
          viewed = await viewMail(raw);
          ready.add(watch.elapsedMicroseconds);
          // The answer is taken over a little later.
          await Future<void>.delayed(const Duration(milliseconds: 20));
          port.close();
          pauses.add(longest);
        });
        final view = viewed.view!;
        final pictures = AppMailPictures((_, _) => throw StateError('no'));
        final controller = ScrollController();
        final watch = Stopwatch()..start();
        await tester.pumpWidget(
          WidgetsApp(
            key: UniqueKey(),
            color: AppColors.light.accent,
            builder: (_, child) => AppTheme(child: child!),
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => AppMailView(
                pieces: view.pieces,
                texts: _texts,
                pictures: pictures,
                controller: controller,
                onLink: (_) {},
                onSource: () {},
              ),
            ),
          ),
        );
        frames.add(watch.elapsedMicroseconds);
        for (var frame = 0; frame < 120; frame++) {
          controller.jumpTo(
            (controller.offset + 160).clamp(
              0,
              controller.position.maxScrollExtent,
            ),
          );
          watch
            ..reset()
            ..start();
          await tester.pump(const Duration(milliseconds: 16));
          frames.add(watch.elapsedMicroseconds);
        }
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        pictures.dispose();
      }
      final sorted = [...ready]..sort();
      debugPrint(
        '$name: ${viewed.view!.pieces.length} pieces of ${html.length} letters, '
        'ready after ${sorted.first ~/ 1000} to ${sorted.last ~/ 1000} ms\n'
        '  pauses: ${_says(pauses)}\n  frames: ${_says(frames)}\n'
        // The first pass is that of a program that is still being compiled.
        '  pauses of each pass: ${pauses.map((time) => time ~/ 1000).join(' ')} ms',
      );
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
