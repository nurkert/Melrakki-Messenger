// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:isolate';
import 'dart:math';

import 'package:app_core/app_core.dart';

import '../store/mail_words.dart';

/// All mails of an account are in one place of its index. In which conversation
/// one stands is noted where messages have their sender: it can change, and the
/// address of whoever wrote it would outlive the mail as the name of a place.
const _place = 'mails';

SearchItem itemOf(int mailId) => (place: _place, item: '$mailId');

/// What stands before the words: everything that is short.
List<String> _headOf(SaidMail said) => [
  said.mail.subject,
  if (said.mail.from case final from?) ...[from.name, from.address],
  ...said.files,
];

SearchDocument documentOf(SaidMail said, {required String words}) =>
    SearchDocument(
      place: _place,
      item: '${said.mail.id}',
      senderId: MailWords.placeOf(said.conversationId),
      time: said.mail.received,
      text: _headOf(said).join('\n'),
      rest: words,
    );

/// What is shown of each of [all] that [query] finds, by the numbers of the
/// mails. On another isolate: the words of a page of mails are a long text.
Future<Map<int, MailFound>> foundIn(
  SearchQuery query,
  Iterable<SaidMail> all,
) => _foundIn(query, [
  for (final said in all)
    (
      said.mail.id,
      _headOf(said),
      said.files.length,
      said.words ?? said.mail.preview ?? '',
    ),
]);

/// The number of a mail, its subject with the sender and the names of its files,
/// how many files these are, and its words.
typedef WordsOfMail = (int id, List<String> head, int files, String words);

/// On its own, because the closure takes everything around it along.
Future<Map<int, MailFound>> _foundIn(
  SearchQuery query,
  List<WordsOfMail> all,
) => Isolate.run(
  () => {for (final said in all) said.$1: ?foundWords(query, said)},
);

/// Letters before the first match, so that it says something.
const _before = 40;
const _longest = 300;

/// Where [query] stands in a mail. Null if it does not. Each of its words can
/// stand somewhere else: one in the subject, one in the name of a file.
MailFound? foundWords(SearchQuery query, WordsOfMail said) {
  final (_, head, files, words) = said;
  final all = query.marksIn([...head, words].join('\n'));
  if (all.isEmpty) return null;
  var start = 0;
  List<TextMark> marksOf(String part) {
    final end = start + part.length;
    final marks = [
      for (final mark in all)
        if (mark.start >= start && mark.start < end)
          (start: mark.start - start, end: min(mark.end, end) - start),
    ];
    start = end + 1;
    return marks;
  }

  final inHead = [for (final part in head) marksOf(part)];
  final inWords = marksOf(words);
  MailFound at(MailFoundPlace place, String text, List<TextMark> marks) {
    final (cut, moved) = _excerpt(text, marks);
    return MailFound(
      place: place,
      text: cut,
      marks: moved,
      subjectMarks: inHead.first,
    );
  }

  if (inWords.isNotEmpty) return at(MailFoundPlace.words, words, inWords);
  for (var i = head.length - files; i < head.length; i++) {
    if (inHead[i].isNotEmpty) {
      return at(MailFoundPlace.file, head[i], inHead[i]);
    }
  }
  for (var i = 1; i < head.length - files; i++) {
    if (inHead[i].isNotEmpty) {
      return at(MailFoundPlace.sender, head[i], inHead[i]);
    }
  }
  return at(MailFoundPlace.words, words, const []);
}

/// The part of [text] for a line in a list. Cut at blanks, so that no letter is
/// cut in two.
(String, List<TextMark>) _excerpt(String text, List<TextMark> marks) {
  final first = marks.isEmpty ? 0 : marks.first.start;
  var start = 0;
  if (first > _before) {
    final blank = text.indexOf(' ', first - _before);
    start = blank >= 0 && blank < first ? blank + 1 : first;
  }
  var end = text.length;
  if (end - start > _longest) {
    final blank = text.lastIndexOf(' ', start + _longest);
    end = blank > first ? blank : start + _longest;
    // Not in the middle of a pair.
    if (text.codeUnitAt(end - 1) & 0xFC00 == 0xD800) end--;
  }
  final lead = start > 0 ? '…' : '';
  return (
    '$lead${text.substring(start, end)}',
    [
      for (final mark in marks)
        if (mark.start < end)
          (
            start: mark.start - start + lead.length,
            end: min(mark.end, end) - start + lead.length,
          ),
    ],
  );
}
