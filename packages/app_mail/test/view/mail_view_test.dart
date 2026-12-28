// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/view/html_reader.dart';
import 'package:app_mail/src/view/links.dart';
import 'package:app_mail/src/view/mail_view.dart';
import 'package:app_mail/src/view/view_limits.dart';
import 'package:test/test.dart';

import '../corpus/attacks.dart';
import '../corpus/corpus.dart';
import '../corpus/hostile.dart';
import '../corpus/ordinary.dart';
import '../corpus/programs.dart';

String _textOf(List<ShownPiece> pieces) =>
    plainTextOf(pieces.map((piece) => piece.block));

/// Notes every try to reach another computer. Runs on the isolate that reads.
final class _Watch extends IOOverrides {
  static final tries = <String>[];

  Never _note(String what) {
    tries.add(what);
    throw const SocketException('nothing may connect');
  }

  @override
  Future<Socket> socketConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => _note('$host');

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) => _note('$host');
}

final class _WatchHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _Watch.tries.add('a client');
    return super.createHttpClient(context);
  }
}

/// Hands the tries over in the text of the view.
ViewedMail _watched(Uint8List raw, List<String> known) {
  HttpOverrides.global = _WatchHttp();
  IOOverrides.global = _Watch();
  final viewed = viewContent(raw, known);
  return _Watch.tries.isEmpty ? viewed : throw StateError('connected');
}

ViewedMail _connecting(Uint8List raw, List<String> known) {
  HttpOverrides.global = _WatchHttp();
  HttpClient().close();
  return _watched(raw, known);
}

ViewedMail _slow(Uint8List raw, List<String> known) {
  final end = DateTime.now().add(const Duration(minutes: 1));
  while (DateTime.now().isBefore(end)) {}
  return viewContent(raw, known);
}

ViewedMail _broken(Uint8List raw, List<String> known) =>
    throw StateError('broken');

void main() {
  ViewedMail view(Uint8List raw) => viewContent(raw, const []);
  Mail named(String name) =>
      [...hostile, ...ordinary].singleWhere((mail) => mail.name == name);

  test('every mail of the corpus has something to show, or says why not', () {
    for (final mail in [...hostile, ...ordinary, ...programs]) {
      final viewed = view(mail.raw);
      if (viewed.view == null) {
        expect(
          viewed.mayHideText || viewed.mail is SourceOnly,
          isTrue,
          reason: mail.name,
        );
        continue;
      }
      if (viewed.view!.text.contains(secret)) {
        expect(viewed.mayHideText, isTrue, reason: mail.name);
      }
      expect(viewed.view!.preview.length, lessThanOrEqualTo(900));
    }
  });

  test('a mail of which nothing can be read is left to its source', () {
    final viewed = view(mime('<p style="display:none">Hi</p>'));
    expect(viewed.view, isNull);
    expect(viewed.mayHideText, isTrue);
  });

  test('HTML and plain text, and whether they say the same', () {
    ViewedMail both(String plain, String html) => view(
      multipart('alternative', [
        part('text/plain; charset=utf-8', plain),
        part('text/html; charset=utf-8', html),
      ]),
    );
    final same = both(
      'Hello Ada,\nsee https://lantern.example/x now',
      '<p>Hello Ada, see <a href="https://lantern.example/x">'
          'https://lantern.example/x</a> now</p>',
    );
    expect(same.view!.plain, isNull);
    final other = both('Pay to 4711', '<p>Pay to <b>4712</b></p>');
    expect(_textOf(other.view!.plain!), 'Pay to 4711');
    expect(_textOf(other.view!.pieces), 'Pay to 4712');

    // The HTML hides everything: the plain text, with the note.
    final hidden = both('Hello', '<p hidden>Hello</p>');
    expect(_textOf(hidden.view!.pieces), 'Hello');
    expect(hidden.view!.plain, isNull);
    expect(hidden.mayHideText, isTrue);
  });

  test('parts stay apart, and pictures find their part', () {
    final split = view(named('markup split over two parts').raw);
    expect(split.view!.text, isNot(contains(secret)));

    final picture = view(named('inline picture').raw).view!.pieces.last;
    expect((picture.block as ShownPicture).path, '2');
    expect((picture.block as ShownPicture).alt, 'Cat');

    final within = view(named('picture inside the HTML').raw).view!.pieces;
    expect((within.single.block as ShownPicture).bytes, png);

    final remote =
        view(
              mime(
                '<img src="http://img.lantern.example/a.jpg" width=300 height="200px">',
              ),
            ).view!.pieces.single.block
            as ShownPicture;
    expect('${remote.remote}', 'https://img.lantern.example/a.jpg');
    expect((remote.width, remote.height), (300, 200));
  });

  test('a preview has the words of the sender only', () {
    final viewed = view(
      mime(
        '<div style="display:none">Peek</div><p>First  words</p>'
        '<blockquote>Old</blockquote>',
      ),
    );
    expect(viewed.view!.preview, 'First words');
  });

  test('the text for the list of mails gets no note of its own', () {
    ViewedMail of(String html) => view(mime(html));
    const peek = '<div style="display:none;max-height:0">Peek at it</div>';
    for (final (html, isQuiet) in [
      ('$peek<p>First words</p>', true),
      ('<img src="https://a.example/x.png"><p>Hi</p>', false),
      // Behind a word that is seen it could change what that says.
      ('<p>First words</p>$peek<p>more</p>', false),
      ('<img src="https://a.example/x.png">$peek<p>Hi</p>', false),
      ('$peek<p>First words</p>$peek', false),
      // Longer than anybody would show.
      ('<p hidden>${'word ' * 80}</p><p>First words</p>', false),
      // Something else is not understood.
      ('$peek<p style="opacity:var(--x)">First words</p>', false),
    ]) {
      final viewed = of(html);
      expect(viewed.hidesOnlyPreview, isQuiet, reason: html);
      expect(
        viewed.mayHideText,
        isQuiet || html.contains(RegExp('hidden|Peek')),
      );
      expect(viewed.view!.text, isNot(contains('Peek')));
    }
    // Nothing is left to see: that is no preview.
    expect(of(peek).hidesOnlyPreview, isFalse);
    // Two parts, of which one hides more.
    final two = view(
      multipart('mixed', [
        part('text/html', '$peek<p>a</p>'),
        part('text/html', '<p>b</p>$peek'),
      ]),
    );
    expect((two.mayHideText, two.hidesOnlyPreview), (true, false));
  });

  test('a sealed mail is no view and no error', () {
    final sealed = view(
      bytes(
        '${headers('x')}Content-Type: multipart/encrypted; boundary="b0"; '
        'protocol="application/pgp-encrypted"\n\n--b0\n'
        'Content-Type: application/pgp-encrypted\n\nVersion: 1\n--b0\n'
        'Content-Type: application/octet-stream\n\nabc\n--b0--\n',
      ),
    );
    expect((sealed.mail as MailContent).seal, MailSeal.encrypted);
    expect(sealed.view, isNull);
    expect(sealed.mayHideText, isFalse);
  });

  test('links that imitate a domain of the user', () async {
    final viewed = await viewMail(
      mime('<a href="https://xn--bnk-6cd.com/">Sign in</a>'),
      knownDomains: ['bank.com'],
    );
    final text = viewed.view!.pieces.single.block as ShownText;
    expect(text.spans.single.link!.doubts, {LinkDoubt.imitation});
  });

  group('no connection', () {
    test('the whole corpus is read without one', () async {
      final all = [
        for (final mail in [...hostile, ...ordinary, ...programs]) mail.raw,
        // One mail for all probes of a kind: each of them alone takes long.
        for (final probes in attacks.values)
          multipart('mixed', [
            for (final probe in probes) part('text/html', probe),
          ]),
      ];
      for (final raw in all) {
        final viewed = await viewMail(raw, view: _watched);
        final mail = viewed.mail;
        expect(mail is SourceOnly && mail.reason == SourceReason.failed, false);
        // A try would have ended the first isolate, and only the note is left
        // without a view of the HTML.
        final direct = viewContent(raw, const []);
        expect(viewed.view?.text, direct.view?.text);
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('one that is made on that isolate is noticed', () async {
      final raw = mime('<p>Hi</p>');
      expect((await viewMail(raw, view: _watched)).view!.text, 'Hi');
      expect((await viewMail(raw, view: _connecting)).view, isNull);
    });

    test('no source file names a way to another computer', () {
      final way = RegExp('dart:io|dart:html|package:http|HttpClient|Socket');
      for (final file in Directory('lib/src/view').listSync()) {
        final text = (file as File).readAsStringSync();
        expect(way.hasMatch(text), isFalse, reason: file.path);
      }
    });
  });

  group('limits', () {
    test('time, and a fault', () async {
      final raw = multipart('alternative', [
        part('text/plain', 'PLAIN'),
        part('text/html', '<p>Rich</p>'),
      ]);
      for (final bad in [_slow, _broken]) {
        final viewed = await viewMail(
          raw,
          view: bad,
          limit: const Duration(seconds: 3),
        );
        // What is left is the plain text, and that nobody looked at the HTML.
        expect(_textOf(viewed.view!.pieces), 'PLAIN');
        expect(viewed.mayHideText, isTrue);
      }
      // Work for a while, or its answer could be there before the limit is over.
      final long = multipart('alternative', [
        part('text/plain', 'PLAIN and more of it\r\n' * 400000),
        part('text/html', '<p>Rich</p>'),
      ]);
      final late = await viewMail(long, limit: Duration.zero);
      expect((late.mail as SourceOnly).reason, SourceReason.tookTooLong);
    });

    test('HTML that is made to grow ends soon', () async {
      final many = StringBuffer();
      for (var i = 0; i < 3000; i++) {
        many.write('<b a=$i>');
      }
      for (var i = 0; i < 20000; i++) {
        many.write('<p>x');
      }
      for (final (name, html) in [
        ('letters that are never closed', '$many'),
        ('nested', '<div>' * 100000),
        ('nested tables', '<table><tr><td>' * 30000),
        ('too many elements', '<p>' * 600000),
        ('too long', 'a ' * 1500000),
        ('unclosed in cells', '<table>${'<tr><td><b><i><u>x' * 60000}'),
      ]) {
        final watch = Stopwatch()..start();
        final viewed = await viewMail(mime(html));
        expect(watch.elapsed, lessThan(ViewLimits.time * 2), reason: name);
        if (viewed.view == null) {
          expect(viewed.mayHideText, isTrue, reason: name);
        }
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('the parser itself stops, long before the time is over', () {
      final many = StringBuffer();
      for (var i = 0; i < 3000; i++) {
        many.write('<b a=$i>');
      }
      many.write('</p><p>x' * 2000);
      // Without a limit within it, the one becomes millions of elements, and
      // the other takes the square of its depth.
      for (final html in ['$many', '<div>' * 60000]) {
        final watch = Stopwatch()..start();
        expect(
          () => readHtml(html, links: LinkReader()),
          throwsA(isA<TooMuchHtml>()),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
      }
      // Few levels, and still far more elements than letters.
      final wide = StringBuffer();
      for (var i = 0; i < 200; i++) {
        wide.write('<b a=$i>');
      }
      wide.write('</p><p>x' * 20000);
      final watch = Stopwatch()..start();
      expect(
        () => readHtml('$wide', links: LinkReader()),
        throwsA(isA<TooMuchHtml>()),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('names without an end, and numbers of no letter', () {
      // The parser needs minutes for a megabyte of these.
      for (final html in [
        '<font' * 200000,
        '</p${'x' * 1000000}>',
        '<!DOCTYPE ${'x' * 1000000}>',
        '<!doctype html PUBLIC "${'x' * 1000000}">',
      ]) {
        expect(
          () => readHtml(html, links: LinkReader()),
          throwsA(isA<TooMuchHtml>()),
        );
      }
      // It fails at these, and the rest of the mail would be lost.
      for (final number in ['99999999999999999999', 'x${'f' * 40}']) {
        final view = readHtml('<p>a&#$number;b</p>', links: LinkReader());
        expect(plainTextOf(view.blocks), 'a\uFFFDb');
      }
    });

    test('styles that are made to keep the rules busy end soon', () {
      String many(int count, String Function(int) of) =>
          Iterable.generate(count, of).join();
      final words = '<p title="${'a' * 100}">x</p>' * 50000;
      for (final (name, html) in [
        (
          'rules for all',
          '<style>${many(5000, (i) => '*{color:#${100 + i % 800}}')}</style>$words',
        ),
        (
          'rules with steps',
          '<style>${many(3000, (_) => 'b * * * * p{color:red}')}</style>${'<div>' * 200}$words',
        ),
        (
          'rules for what is beside',
          '<style>u ~ p ~ p ~ p{color:red}</style>$words',
        ),
        (
          'rules for parts of a text',
          '<style>${many(2000, (_) => '[title*="${'a' * 50}b"]{color:red}')}</style>$words',
        ),
      ]) {
        // Counted and not measured, so it is the same on a slow computer.
        expect(
          () => readHtml(html, links: LinkReader()),
          throwsA(isA<TooMuchHtml>()),
          reason: name,
        );
      }
      // Far from it: as many rules and elements as the largest newsletters have.
      final view = readHtml(
        '<style>${many(600, (i) => '.c$i,.c$i td{color:#333}')}</style>'
        '${many(20000, (i) => '<div class="c${i % 600}"><b>x</b></div>')}',
        links: LinkReader(),
      );
      expect(view.blocks, hasLength(20000));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('pictures within the HTML have a limit together', () {
      final data = base64.encode(Uint8List(ViewLimits.pictures ~/ 5 * 2));
      final one = '<img alt=a src="data:image/png;base64,$data">';
      final view = readHtml('$one$one$one', links: LinkReader());
      expect(
        [
          for (final block in view.blocks)
            (block as ShownPicture).bytes != null,
        ],
        [true, true, false],
      );
      expect(view.mayHide, isTrue);
    });
  });
}
