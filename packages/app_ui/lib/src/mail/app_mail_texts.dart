// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';

/// The words of the reading view for mails.
@immutable
final class AppMailTexts {
  const AppMailTexts({
    required this.content,
    required this.hidden,
    required this.mayHide,
    required this.source,
    required this.formatted,
    required this.plain,
    required this.twoVersions,
    required this.versions,
    required this.waiting,
    required this.pictures,
    required this.loadPictures,
    required this.picture,
    required this.pictureFailed,
    required this.retry,
    required this.showQuote,
    required this.hideQuote,
    required this.isCut,
    required this.leadsTo,
    required this.imitates,
    required this.close,
  });

  /// Names the part that the sender wrote, for a screen reader.
  final String content;

  /// The quiet note in a few words, and what it means. Neither ever says that a
  /// mail without it is clean.
  final String hidden;
  final String mayHide;

  /// On the button that shows the mail as it came.
  final String source;

  /// The two versions of a mail, and what tells them apart.
  final String twoVersions;
  final String formatted;
  final String plain;
  final String versions;

  /// How many pictures from the web wait for a press, and why.
  final String Function(int count) waiting;
  final String pictures;
  final String Function(int count) loadPictures;

  /// In place of a picture without words.
  final String picture;
  final String pictureFailed;
  final String retry;
  final String showQuote;
  final String hideQuote;
  final String isCut;

  /// Behind a link whose text names another place, or that looks like another
  /// one.
  final String Function(String place) leadsTo;
  final String Function(String place) imitates;
  final String close;
}
