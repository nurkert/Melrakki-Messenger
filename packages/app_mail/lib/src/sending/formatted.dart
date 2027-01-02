// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart' show LinkDoubt, ShownLink;
import 'package:markdown/markdown.dart';

import '../view/links.dart';
import 'mail_writer.dart' show partPassedOn;

/// More than this is not looked at for signs. Nobody types that much.
const _mostLetters = 50000;

/// What a user can type into a mail, as HTML beside the plain text: `**bold**`,
/// `*italic*` or `_italic_`, `` `code` ``, `[words](https://…)`, lists with `-`
/// or `1.`, and quotes with `>`.
///
/// [text] are his own words. [below] stands below them as it is, whatever signs
/// are in it: a signature, and the mail that is answered with `>` before its
/// lines. Null without any such sign in [text]: then the plain text says all of
/// it. Null also where the HTML would read differently, because a sign was
/// meant as what it is, such as in `5*3*2`.
String? formattedMail(String text, {String below = ''}) {
  // What a mail passes on is not written by the user.
  final (words, passedOn) = partPassedOn(
    text.replaceAll(RegExp(r'\r\n?'), '\n'),
  );
  if (words.length > _mostLetters || _kept.values.any(words.contains)) {
    return null;
  }
  final List<Node> nodes;
  try {
    nodes = Document(
      blockSyntaxes: const [
        FencedCodeBlockSyntax(),
        BlockquoteSyntax(),
        UnorderedListSyntax(),
        OrderedListSyntax(),
        EmptyBlockSyntax(),
        ParagraphSyntax(),
      ],
      inlineSyntaxes: [
        CodeSyntax(),
        EmphasisSyntax.asterisk(),
        EmphasisSyntax.underscore(),
        LinkSyntax(),
      ],
      withDefaultBlockSyntaxes: false,
      withDefaultInlineSyntaxes: false,
      encodeHtml: false,
    ).parse(_keepSigns(words));
  } on Object {
    // A fault of the package must not keep a mail from going out.
    return null;
  }
  final writer = _Writer()..blocks(nodes);
  if (!writer.hasSigns || !_readsTheSame(words, '${writer.read}')) return null;
  final rest = [
    if (passedOn.isNotEmpty) passedOn,
    if (below.trim().isNotEmpty) below.trim(),
  ];
  return '<!DOCTYPE html>\n<html><head><meta charset="utf-8"></head>\n'
      '<body dir="auto">\n${writer.html}'
      '${rest.map(_asItIs).join()}</body></html>\n';
}

/// Stand for signs that are meant as what they are. Letters of the private area of
/// Unicode, which nobody types.
const _kept = {'*': '\uF8F0', '_': '\uF8F1', '+': '\uF8F2'};

/// Within a word nobody means a format: `5*3*2`, `a_file_name`, `__init__`. A
/// plus at the beginning of a line is that of a telephone number.
String _keepSigns(String text) => text
    .replaceAllMapped(
      RegExp(r'(?<=[\p{L}\p{N}])[*_]+(?=[\p{L}\p{N}])|__+', unicode: true),
      (found) => found[0]!.split('').map((sign) => _kept[sign]).join(),
    )
    .replaceAllMapped(
      RegExp(r'^( {0,3})\+(?=[ \t])', multiLine: true),
      (found) => '${found[1]}${_kept['+']}',
    );

final class _Writer {
  final html = StringBuffer();

  /// What somebody reads in it, with the numbers of lists.
  final read = StringBuffer();
  bool hasSigns = false;

  void blocks(List<Node> nodes) {
    for (final node in nodes) {
      switch (node) {
        case Element(tag: 'p'):
          _around('p', () => _inline(node.children));
        case Element(tag: 'blockquote'):
          hasSigns = true;
          // So that programs know it as a quote.
          _around(
            'blockquote',
            () => blocks(node.children ?? const []),
            ' type="cite"',
          );
        case Element(tag: 'ul'):
          hasSigns = true;
          _around('ul', () => _items(node, null));
        case Element(tag: 'ol'):
          hasSigns = true;
          final start = int.tryParse(node.attributes['start'] ?? '') ?? 1;
          _around(
            'ol',
            () => _items(node, start),
            start == 1 ? '' : ' start="$start"',
          );
        case Element(tag: 'pre'):
          hasSigns = true;
          _around('pre', () => _text(node.textContent, isCode: true));
        // The text of a list item without a blank line around it, and whatever
        // else comes.
        case _:
          _inline([node]);
      }
    }
  }

  void _around(String tag, void Function() inside, [String more = '']) {
    html.write('<$tag$more>');
    inside();
    html.write('</$tag>\n');
    read.write('\n');
  }

  void _items(Element list, int? start) {
    for (final (i, item) in (list.children ?? const <Node>[]).indexed) {
      if (start != null) read.write('${start + i}. ');
      _around(
        'li',
        () => blocks(item is Element ? item.children ?? const [] : [item]),
      );
    }
  }

  void _inline(List<Node>? nodes) {
    for (final node in nodes ?? const <Node>[]) {
      switch (node) {
        case Element(tag: final tag && ('strong' || 'em' || 'code')):
          hasSigns = true;
          html.write('<$tag>');
          tag == 'code'
              ? _text(node.textContent, isCode: true)
              : _inline(node.children);
          html.write('</$tag>');
        case Element(tag: 'a'):
          _link(node);
        case Element(tag: 'br'):
          html.write('<br>\n');
          read.write('\n');
        case Element(:final children):
          _inline(children);
        case _:
          _text(node.textContent);
      }
    }
  }

  void _link(Element link) {
    final target = Uri.tryParse(_asTyped(link.attributes['href'] ?? ''));
    final isLink =
        target != null &&
        (target.isScheme('https') || target.isScheme('http')) &&
        target.host.isNotEmpty;
    final isMail = target != null && target.isScheme('mailto');
    if (!isLink && !isMail || !_saysTheTruth(target, link.textContent)) {
      // Nothing that a mail may lead to, or words that name another place. It
      // stands there as it was typed.
      _text('[');
      _inline(link.children);
      return _text('](${link.attributes['href'] ?? ''})');
    }
    hasSigns = true;
    html.write('<a href="${_escape('$target')}">');
    _inLink = true;
    _inline(link.children);
    _inLink = false;
    html.write('</a>');
  }

  static final _unseen = RegExp(
    '[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]',
  );
  static final _dots = RegExp('[\u3002\uFF0E\uFF61]');
  static final _person = RegExp(r'[^\s<>@]+@[^\s<>@]+');

  /// Whether [words] may stand for a link to [target]. Whoever reads the mail
  /// believes an address that he sees, so words that look like one have to be
  /// that one, whoever has typed them.
  static bool _saysTheTruth(Uri target, String words) {
    final seen = _asTyped(words)
        .replaceAll(_unseen, '')
        .replaceAll(_dots, '.')
        .trim();
    // More is not compared.
    if (seen.isEmpty || seen.length > 500) return false;
    final links = LinkReader();
    final ShownLink? link;
    if (target.isScheme('mailto')) {
      link = links.read('$target', seen);
      // A name of a page in front of an address of a person.
      final page = links.read('https://none.invalid/', seen);
      if (page == null || page.doubts.contains(LinkDoubt.otherPlace)) {
        return false;
      }
    } else {
      link = links.read('$target', seen);
      if (_person.hasMatch(seen)) return false;
    }
    return link != null && link.doubts.isEmpty;
  }

  bool _inLink = false;

  void _text(String text, {bool isCode = false}) {
    final words = _asTyped(text);
    read.write(words);
    html.write(
      isCode
          ? _escape(words)
          : _inLink
          ? _lines(_escape(words))
          : _withLinks(words),
    );
  }

  /// With the signs again that were kept.
  static String _asTyped(String text) => _kept.entries.fold(
    text,
    (text, kept) => text.replaceAll(kept.value, kept.key),
  );
}

String _escape(String text) => _html.convert(text);

const _html = HtmlEscape(HtmlEscapeMode(escapeLtGt: true, escapeQuot: true));

String _lines(String html) => html.replaceAll('\n', '<br>\n');

final _address = RegExp(r'https?://[^\s<>"\[\]]*[^\s<>"\[\].,;:!?)]');

/// [text] with an address of the web as a link that says where it leads.
String _withLinks(String text) {
  final html = StringBuffer();
  var at = 0;
  for (final found in _address.allMatches(text)) {
    final address = _escape(found[0]!);
    html
      ..write(_escape(text.substring(at, found.start)))
      ..write('<a href="$address">$address</a>');
    at = found.end;
  }
  html.write(_escape(text.substring(at)));
  return _lines('$html');
}

/// [text] without a look at any sign but the `>` of a quote.
String _asItIs(String text) {
  final html = StringBuffer();
  final held = <String>[];
  var depth = 0;
  void close() {
    final words = held.join('\n').trim();
    if (words.isNotEmpty) html.write('<p>${_withLinks(words)}</p>\n');
    held.clear();
  }

  void go(int to) {
    if (to == depth) return;
    close();
    for (; depth < to; depth++) {
      html.write('<blockquote type="cite">\n');
    }
    for (; depth > to; depth--) {
      html.write('</blockquote>\n');
    }
  }

  for (final line in text.split('\n')) {
    final signs = _quoted.firstMatch(line)![0]!;
    // Deeper ones are of no use to anybody.
    go('>'.allMatches(signs).length.clamp(0, 10));
    final words = line.substring(signs.length);
    words.trim().isEmpty ? close() : held.add(words);
  }
  go(0);
  close();
  return '$html';
}

final _quoted = RegExp('^(?:> ?)*');

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// Whether somebody reads the same words in the same order in both. The address
/// behind the words of a link is not among them, nor the word behind a fence.
bool _readsTheSame(String typed, String read) {
  final plain = typed
      .replaceAll(RegExp(r'\]\([^)\n]*\)'), ']')
      .replaceAll(RegExp(r'^ {0,3}(?:```|~~~).*$', multiLine: true), '');
  final one = [for (final word in _word.allMatches(plain)) word[0]];
  final other = [
    for (final word in _word.allMatches(
      read.replaceAll(RegExp(r'\]\([^)\n]*\)'), ']'),
    ))
      word[0],
  ];
  if (one.length != other.length) return false;
  for (var i = 0; i < one.length; i++) {
    if (one[i] != other[i]) return false;
  }
  return true;
}
