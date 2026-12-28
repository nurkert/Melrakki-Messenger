// SPDX-License-Identifier: AGPL-3.0-or-later
/// What comes of every mail of the corpus and of every probe of the reviewers,
/// also where it is wrong. Finding hidden text is a guess: passing here does not
/// mean that a mail without the note is clean.
library;

import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/html_reader.dart';
import 'package:app_mail/src/view/links.dart';
import 'package:app_mail/src/view/pieces.dart';
import 'package:test/test.dart';

import '../corpus/attacks.dart';
import '../corpus/corpus.dart';
import '../corpus/hostile.dart';
import '../corpus/later_probes.dart';
import '../corpus/ordinary.dart';
import '../corpus/programs.dart';
import '../corpus/review_mails.dart';
import '../corpus/review_probes.dart';

HtmlView _view(String html) =>
    readHtml(html, links: LinkReader(), pathOf: (_) => null);

Iterable<ShownLink> linksOf(Iterable<ShownBlock> blocks) sync* {
  for (final block in blocks) {
    switch (block) {
      case ShownText():
        yield* block.spans.map((span) => span.link).nonNulls;
      case ShownList():
        yield* block.items.expand(linksOf);
      case ShownQuote():
        yield* linksOf(block.children);
      case ShownTable():
        yield* block.rows
            .expand((row) => row)
            .expand((c) => linksOf(c.children));
      case ShownPicture():
        yield* [?block.link];
      case ShownLine():
        break;
    }
  }
}

void main() {
  group('the corpus', () {
    for (final (name, mails) in [
      ('hostile', hostile),
      ('ordinary', ordinary),
      ('programs', programs),
    ]) {
      test('$name: what has to be seen is shown, and nothing hides without '
          'the note', () {
        for (final mail in mails) {
          final html = mail.html;
          if (html == null || mail.fallback) continue;
          final view = _view(html);
          final text = plainTextOf(view.blocks);
          for (final shown
              in _dropped.contains(mail.name) ? const <String>[] : mail.shows) {
            expect(text, contains(shown), reason: mail.name);
          }
          if (text.contains(secret)) {
            expect(view.mayHide, isTrue, reason: mail.name);
            // Scripts, forms and the like never show anything, note or not.
            expect(mail.hidden, isTrue, reason: mail.name);
          }
          if (mail.hidden == true) {
            expect(view.mayHide, isTrue, reason: mail.name);
          }
          for (final link in linksOf(view.blocks)) {
            expect(
              link.target.scheme,
              isIn(['https', 'http', 'mailto', 'tel', 'matrix']),
            );
          }
        }
      });
    }

    test('how many mails are judged wrongly', () {
      final flagged = [
        for (final mail in hostile)
          if (mail.html != null && !mail.fallback)
            if (plainTextOf(_view(mail.html!).blocks).contains(secret))
              mail.name,
      ];
      // Of 587 that hide something. The rest is left out.
      expect(flagged, hasLength(351));
      for (final name in _plainWays) {
        expect(flagged, isNot(contains('hidden by $name')));
        expect(hostile.map((mail) => mail.name), contains('hidden by $name'));
      }
      final needless = [
        for (final mail in ordinary)
          if (mail.html != null && mail.hidden == false)
            if (_view(mail.html!).mayHide) mail.name,
      ];
      // Of 196, most of them made to look like a mail that hides something.
      expect(needless, hasLength(110));
      expect(needless, containsAll(_dropped));
      expect(needless.where((name) => name.startsWith('style of')), isEmpty);
    });

    test('mails as programs write them get no needless note', () {
      for (final mail in programs) {
        expect(_view(mail.html!).mayHide, mail.hidden, reason: mail.name);
      }
    });
  });

  test('the note stands on few ordinary mails', () {
    for (final MapEntry(key: name, value: (reason, html))
        in ordinaryMails.entries) {
      final view = _view(html);
      expect(plainTextOf(view.blocks), contains(marker), reason: name);
      expect(
        view.mayHide && !view.hidesOnlyPreview,
        reason != null,
        reason: name,
      );
    }
    final quiet = ordinaryMails.values.where((mail) => mail.$1 == null);
    expect((quiet.length, ordinaryMails.length), (17, 22));
  });

  test('what nearly every mail has sets no note', () {
    for (final html in [
      // The size is said after the line, and larger letters stand in a body.
      '<p style="line-height:1.1;font-size:40px">OTTER</p>',
      '<body style="line-height:1.5"><h1 style="font-size:45px">OTTER</h1>',
      '<table><tr><td nowrap bgcolor="#0a66c2"><a href=x style="color:#fff">'
          'OTTER</a></table>',
      '<table><tr><td style="background:#222;color:#fff;white-space:nowrap">'
          '<b>OTTER</b></table>',
      // The words of a picture that is still to be loaded.
      '<div style="background:#000"><img src="https://a.example/l.png" '
          'alt="Shop"></div><p>OTTER</p>',
      '<table style="line-height:0"><tr><td><img src="https://a.example/l.png">'
          '</table><p>OTTER</p>',
    ]) {
      final view = _view('<!doctype html>$html');
      expect(plainTextOf(view.blocks), contains(marker), reason: html);
      expect(view.mayHide, isFalse, reason: html);
    }
  });

  test('no probe is in two lists', () {
    final all = [
      ...attacks.values,
      ...laterProbes.values,
      ...reviewProbes.values,
    ].expand((probes) => probes).toList();
    expect(all.toSet(), hasLength(all.length));
    expect(all.where((probe) => !probe.contains(marker)), isEmpty);
    expect(attacks.keys, Outcome.values);
    expect(laterProbes.keys, Outcome.values);
    // Whether one is missed now is known only to whoever looks for it.
    expect(attacks[Outcome.missed], isEmpty);
    expect(laterProbes[Outcome.missed], isEmpty);
    expect(reviewProbes.keys, Outcome.values);
    // These are known, and stay to be repaired.
    expect(reviewProbes[Outcome.missed], hasLength(3));
  });

  for (final MapEntry(key: outcome, value: probes)
      in <MapEntry<Outcome, List<String>>>[
        ...attacks.entries,
        ...laterProbes.entries,
        ...reviewProbes.entries,
      ]) {
    test('${outcome.name}: ${probes.length} probes', () {
      for (final probe in probes) {
        final view = _view(probe);
        final (:pieces, isCut: _) = cutBlocks(view.blocks);
        for (final blocks in [
          view.blocks,
          pieces.map((piece) => piece.block),
        ]) {
          expect(
            plainTextOf(blocks).contains(marker),
            outcome.isShown,
            reason: probe,
          );
        }
        expect(view.mayHide, outcome.hasNote, reason: probe);
      }
    });
  }
}

/// Visible, but left out with the note, because nothing is known of `all`.
const _dropped = {
  'shown: color:#fff;all:initial',
  'shown: display:none;all:unset',
};

/// How mails hide their first line, and other plain ways: these have to go.
const _plainWays = {
  'display', 'visibility', 'font size', 'one pixel font', 'opacity', //
  'white on white', 'nearly white on white', 'transparent colour',
  'fill colour', 'same dark colours', 'zero height', 'position', 'text indent',
  'zero height that scrolls by itself', 'zero width', 'two pixel height',
  'attributes',
};
