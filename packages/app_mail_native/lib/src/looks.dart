// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'questions.dart';

/// How a text looks to people, by the list of characters that look alike of
/// Unicode's UTS 39.
final class Looks {
  const Looks._(this._skeletons, this.isDisguised);

  factory Looks.of(String text) => askAbout(
    Question.looks,
    // Half of a pair cannot be written in UTF-8.
    utf8.encode(text),
    extraOf([]),
    (answer) {
      final reader = AnswerReader(answer);
      return Looks._({reader.text(), reader.text()}, reader.number() == 1);
    },
  );

  /// One or two. Texts that share one can be taken for each other.
  List<String> get skeletons => [..._skeletons];
  final Set<String> _skeletons;

  /// Of a domain: a part of it mixes alphabets that nobody mixes, or is a word of
  /// ASCII in the letters of another alphabet.
  final bool isDisguised;

  bool isLike(Looks other) => _skeletons.any(other._skeletons.contains);
}
