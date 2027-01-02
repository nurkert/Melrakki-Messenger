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

/// Letters before the first that was found, so that a narrow line has it.
const _before = 16;

/// [text] from a little before the first of [marks] on.
({String text, List<TextRange> found}) _near(
  String text,
  List<TextRange> marks,
) {
  final first = marks.firstOrNull?.start ?? 0;
  if (first <= _before + 8) return (text: text, found: marks);
  final blank = text.indexOf(' ', first - _before);
  final start = blank >= 0 && blank < first ? blank + 1 : first;
  return (
    text: '…${text.substring(start)}',
    found: [
      for (final mark in marks)
        TextRange(start: mark.start - start + 1, end: mark.end - start + 1),
    ],
  );
}

/// What a line shows of a mail that was found: its subject, and then the place
/// where the words are.
({
  String subject,
  List<TextRange> inSubject,
  String text,
  List<TextRange> found,
})
mailHitLine(AppLocalizations texts, MailItem mail, MailFound found) {
  List<TextRange> ranges(List<TextMark> marks, [int start = 0]) => [
    for (final mark in marks)
      TextRange(start: mark.start + start, end: mark.end + start),
  ];
  final said = mail.subject.replaceAll(RegExp(r'\s'), ' ');
  final subject = said.trim().isEmpty
      ? (text: texts.mailNoSubject, found: const <TextRange>[])
      : _near(said, ranges(found.subjectMarks));
  final words = switch (found.place) {
    _ when found.text.isEmpty => '',
    MailFoundPlace.words => found.text,
    MailFoundPlace.file => texts.mailHitFile(found.text),
    MailFoundPlace.sender => texts.mailHitSender(found.text),
  };
  final start = found.text.isEmpty ? 0 : words.indexOf(found.text);
  final line = found.place == MailFoundPlace.words
      ? _near(words, ranges(found.marks))
      : (text: words, found: ranges(found.marks, start));
  return (
    subject: subject.text,
    inSubject: subject.found,
    text: line.text,
    found: line.found,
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
    final (:subject, :inSubject, :text, :found) = mailHitLine(
      texts,
      mail,
      hit.found,
    );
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
      title: subject,
      titleFound: inSubject,
      text: text,
      found: found,
      selected: isOpen,
      label: texts.searchHitSpoken(
        [name, ?address, texts.mailService].join(', '),
        [?mark, if (sender.isEmpty) name else sender].join(', '),
        texts.listTimeSpoken(mail.time, now) ??
            texts.moment(context, mail.time, now),
        [subject, text].join('. '),
      ),
      onPressed: onPressed,
    );
  }
}
