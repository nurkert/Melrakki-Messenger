// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/address_book.dart';
import '../chats/session_providers.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import 'mail_avatar.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// So much of a long subject stands before the words that were found. Otherwise
/// nobody would see these.
const _subject = 60;

/// The line of a mail that was found: its subject, and then the place where the
/// words are. What is to be marked in it lies in [found].
({String text, List<TextRange> found}) mailHitLine(
  AppLocalizations texts,
  MailItem mail,
  MailFound found,
) {
  var subject = mail.subject.replaceAll(RegExp(r'\s'), ' ');
  final inSubject = [
    for (final mark in found.subjectMarks)
      TextRange(start: mark.start, end: mark.end),
  ];
  final isInSubject = inSubject.isNotEmpty;
  if (!isInSubject && subject.characters.length > _subject) {
    subject = '${subject.characters.take(_subject)}…';
  }
  final String words;
  final int start;
  if (found.text.isEmpty) {
    words = '';
    start = 0;
  } else {
    words = switch (found.place) {
      MailFoundPlace.words => found.text,
      MailFoundPlace.file => texts.mailHitFile(found.text),
      MailFoundPlace.sender => texts.mailHitSender(found.text),
    };
    start = words.indexOf(found.text);
  }
  if (subject.trim().isEmpty) {
    subject = texts.mailNoSubject;
    inSubject.clear();
  }
  final line = words.isEmpty ? subject : texts.mailListLine(subject, words);
  final subjectAt = line.indexOf(subject);
  final wordsAt = words.isEmpty ? 0 : line.lastIndexOf(words) + start;
  return (
    text: line,
    found: [
      for (final mark in inSubject)
        TextRange(start: mark.start + subjectAt, end: mark.end + subjectAt),
      for (final mark in found.marks)
        TextRange(start: mark.start + wordsAt, end: mark.end + wordsAt),
    ],
  );
}

/// A mail among what was found in the list.
class MailHitTile extends ConsumerWidget {
  const MailHitTile({
    super.key,
    required this.hit,
    required this.isNarrow,
    required this.isOpen,
    required this.now,
    required this.onPressed,
  });

  final MailHit hit;
  final bool isNarrow;
  final bool isOpen;
  final DateTime now;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final mail = hit.mail;
    final talk = hit.talk.inBook(
      ref.watch(bookedPeopleProvider.select((people) => people.book)),
    );
    // Somebody with chats as well is one line there, and is called so here.
    final line = ref.watch(
      linesOfMailProvider.select((lines) => lines[talk.id]),
    );
    final name = line == null ? texts.mailTalkName(talk) : texts.chatName(line);
    final telling = ref.watch(
      mailNamesakesProvider.select((names) => names[talk.id]),
    );
    final address = line == null ? telling : readableAddress(talk.address);
    final (:text, :found) = mailHitLine(texts, mail, hit.found);
    final from = mail.from;
    final sender = [
      if (mail.isOwn)
        texts.you
      // Where several write, and where the name of the line says nothing.
      else if (from != null &&
          (talk.kind != ConversationKind.person || talk.addresses.length > 1))
        texts.mailPerson(from),
    ].join();
    // As in the line of somebody who is known from chats.
    final mark = line == null && mail.mark != SenderMark.isFalse
        ? null
        : texts.mailMark(mail.mark);
    final before = [
      ?mark,
      if (sender.isNotEmpty) sender,
    ].map((part) => texts.previewFrom(part, '')).join();
    final size = isNarrow ? 52.0 : 40.0;
    return AppSearchHit(
      avatar: line == null
          ? MailAvatar(talk, size: size)
          : ChatAvatar(chat: line, id: line.id, size: size),
      name: name,
      address: address == name ? null : address,
      time: texts.listTime(context, mail.time, now),
      sender: before,
      text: text,
      found: found,
      selected: isOpen,
      label: texts.searchHitSpoken(
        [name, ?address, texts.mailService].join(', '),
        [?mark, if (sender.isEmpty) name else sender].join(', '),
        texts.listTimeSpoken(mail.time, now) ??
            texts.moment(context, mail.time, now),
        text,
      ),
      onPressed: onPressed,
    );
  }
}
