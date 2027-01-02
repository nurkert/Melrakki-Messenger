// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';

import '../content/body_reader.dart';
import '../content/content_limits.dart';
import '../content/mail_content.dart';
import '../content/plain_text.dart';
import '../content/run_apart.dart';
import '../orders/data_reader.dart' show namesData;
import '../store/mail_limits.dart';
import 'html_reader.dart';
import 'links.dart';
import 'pieces.dart';
import 'quoted_end.dart';
import 'text_reader.dart';
import 'view_limits.dart';

/// A mail and what is shown of it. Its source can be shown beside it always.
final class ViewedMail {
  const ViewedMail(
    this.mail,
    this.view, {
    this.mayHideText = false,
    this.hidesOnlyPreview = false,
    this.mayHaveData = false,
  });

  final ReadMail mail;

  /// Null if there is nothing to show but the source, or a file that nobody here
  /// can open: `MailContent.seal` says so.
  final MailView? view;

  /// Something in the mail hides text, or was not understood and could. That it
  /// is false proves nothing, and nobody may be told so.
  final bool mayHideText;

  /// All of it is the short text for the list of mails, see [HtmlView]. If the
  /// note stood on each of these, nobody would read it any more.
  final bool hidesOnlyPreview;

  /// Its HTML names schema.org, so it can say things to programs too, see
  /// `readOrders`.
  final bool mayHaveData;
}

/// What the reading view shows, cut into pieces that are laid out one by one.
final class MailView {
  const MailView({
    required this.pieces,
    required this.own,
    required this.quoted,
    required this.plain,
    required this.isCut,
    required this.text,
    required this.words,
  });

  final List<ShownPiece> pieces;

  /// What the sender wrote, and the older mail that is quoted below it, if any.
  final List<ShownPiece> own, quoted;

  /// The plain text that came with the HTML, if its words are others.
  final List<ShownPiece>? plain;

  /// The mail goes on in its source.
  final bool isCut;

  /// All that is shown, for the search and for an answer.
  final String text;

  /// What the sender wrote, without what is quoted, on one line: for the search.
  /// At most [MailLimits.words] letters.
  final String words;

  /// The first words of the sender, without what is quoted.
  String get preview {
    final words = StringBuffer();
    for (final piece in own) {
      if (piece.quotes > 0) continue;
      words.write('${plainTextOf([piece.block])} ');
      if (words.length > 3 * MailLimits.preview) break;
    }
    final all = '$words'.replaceAll(_gaps, ' ').trim();
    final most = 3 * MailLimits.preview;
    return all.length > most ? all.substring(0, most) : all;
  }

  static final _gaps = RegExp(r'\s+');
}

/// Reads a mail and works out what is shown of it, on an isolate of its own and
/// with a limit in time. It loads nothing. The answer always comes.
///
/// [raw] are the bytes as the server has them. [knownDomains] are those that the
/// user deals with: a link that only looks like one of them is an imitation.
Future<ViewedMail> viewMail(
  Uint8List raw, {
  Iterable<String> knownDomains = const [],
  Duration limit = ViewLimits.time,
  @visibleForTesting
  ViewedMail Function(Uint8List, List<String>) view = viewContent,
}) async {
  if (raw.length > ContentLimits.mail) {
    return const ViewedMail(SourceOnly(SourceReason.tooMuch), null);
  }
  final known = [...knownDomains.take(ViewLimits.domains)];
  final first = await runApart(raw, _with(view, known), limit);
  if (first.answer case final viewed?) return viewed;
  // Its HTML was too much. The plain text may still be there.
  final second = await runApart(raw, _with(viewWithoutHtml, known), limit);
  return second.answer ??
      ViewedMail(
        SourceOnly(
          second.isInTime ? SourceReason.failed : SourceReason.tookTooLong,
        ),
        null,
        mayHideText: true,
      );
}

/// Made here, so that nothing else goes to the other isolate with it.
ViewedMail Function(Uint8List) _with(
  ViewedMail Function(Uint8List, List<String>) view,
  List<String> known,
) =>
    (raw) => view(raw, known);

/// The same without another isolate.
ViewedMail viewContent(Uint8List raw, List<String> knownDomains) =>
    _view(readContent(raw), knownDomains, readsHtml: true);

/// Only what does not need the HTML.
@visibleForTesting
ViewedMail viewWithoutHtml(Uint8List raw, List<String> knownDomains) =>
    _view(readContent(raw), knownDomains, readsHtml: false);

ViewedMail _view(
  ReadMail mail,
  List<String> knownDomains, {
  required bool readsHtml,
}) {
  if (mail is! MailContent) return ViewedMail(mail, null);
  final links = LinkReader(known: knownDomains);
  final paths = {
    for (final file in mail.files.reversed)
      if (file.kind == FileKind.picture) ?file.contentId: file.path,
  };
  var mayHide = false;
  var hidesMore = false;
  var isMissing = false;
  // Each part becomes blocks of its own, so no markup reaches from one into
  // another.
  final blocks = <ShownBlock>[];
  var hasHtml = false;
  var mayHaveData = false;
  for (final part in mail.body) {
    switch (part) {
      case HtmlPart(:final html):
        hasHtml = true;
        mayHaveData |= namesData(html);
        try {
          if (!readsHtml || html.length > ViewLimits.html) {
            throw const TooMuchHtml();
          }
          final view = readHtml(html, links: links, pathOf: (id) => paths[id]);
          mayHide |= view.mayHide;
          hidesMore |= view.mayHide && !view.hidesOnlyPreview;
          blocks.addAll(view.blocks);
        } on TooMuchHtml {
          isMissing = true;
        }
      case TextPart(:final text, :final marks):
        blocks.addAll(readText(text, marks, links: links));
      case PicturePart(:final file):
        blocks.add(ShownPicture(path: file.path, alt: file.name));
    }
  }

  List<ShownBlock>? plain;
  if (hasHtml) {
    if (mail.plain case final text? when text.trim().isNotEmpty) {
      plain = readText(text, marksOf(text), links: links);
    }
  }
  final hasWords = plainTextOf(blocks).trim().isNotEmpty;
  if (isMissing || !hasWords && mayHide) {
    // Nobody knows what a program that shows the HTML would show.
    mayHide = true;
    if (plain == null) {
      return ViewedMail(
        mail,
        null,
        mayHideText: true,
        mayHaveData: mayHaveData,
      );
    }
    blocks
      ..clear()
      ..addAll(plain);
    plain = null;
  }
  if (blocks.isEmpty) {
    return ViewedMail(
      mail,
      null,
      mayHideText: mayHide,
      mayHaveData: mayHaveData,
    );
  }
  final text = plainTextOf(blocks);
  final (:pieces, :isCut) = cutBlocks(blocks);
  final (:own, :quoted) = partQuotedEnd(
    pieces,
    subject: mail.head.subject,
    isAnswer: mail.head.inReplyTo.isNotEmpty,
  );
  return ViewedMail(
    mail,
    MailView(
      pieces: pieces,
      own: own,
      quoted: quoted,
      plain: plain == null || saysTheSame(text, plainTextOf(plain))
          ? null
          : cutBlocks(plain).pieces,
      isCut: isCut || mail.body.any(_isCut),
      text: text,
      words: _wordsOf(own),
    ),
    mayHideText: mayHide,
    hidesOnlyPreview: mayHide && !hidesMore && !isMissing && hasWords,
    mayHaveData: mayHaveData,
  );
}

String _wordsOf(List<ShownPiece> own) {
  final words = StringBuffer();
  for (final piece in own) {
    if (piece.quotes > 0) continue;
    words.write('${plainTextOf([piece.block])} ');
    // Gaps go, and still it is enough.
    if (words.length > 2 * MailLimits.words) break;
  }
  return searchWords('$words');
}

bool _isCut(BodyPart part) => switch (part) {
  HtmlPart(:final isCut) || TextPart(:final isCut) => isCut,
  PicturePart() => false,
};

final _address = RegExp(r'(?:https?://|www\.|mailto:)\S+|\S+@\S+');
final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// Whether two versions of a mail use the same words. Addresses do not count:
/// in HTML they are behind the text. Every other word does, because one other
/// number of an account is enough to cheat somebody.
@visibleForTesting
bool saysTheSame(String one, String other) {
  Set<String> words(String text) => {
    for (final match in _word.allMatches(text.replaceAll(_address, ' ')))
      match[0]!.toLowerCase(),
  };
  final (a, b) = (words(one), words(other));
  return a.length == b.length && a.containsAll(b);
}
