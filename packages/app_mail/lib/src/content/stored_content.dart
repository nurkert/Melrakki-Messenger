// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import '../store/mail_limits.dart';
import '../store/mail_values.dart';
import 'mail_content.dart';
import 'mail_head.dart';
import 'plain_text.dart';

/// What the store keeps of the headers of a mail.
extension StoredHead on MailHead {
  /// [head] is the header block that this was read from. The other values are
  /// those of the server.
  NewMail toNewMail({
    required Uint8List head,
    required int size,
    required DateTime received,
    String? providerId,
  }) => NewMail(
    head: head,
    size: size,
    received: received,
    written: date,
    messageId: messageId,
    providerId: providerId,
    from: switch (author) {
      null => null,
      final person => MailAddress.of(person.address, person.name),
    },
    to: _stored(to),
    cc: _stored(cc),
    subject: subject,
    links: links,
  );

  /// What decides about the conversation and the lane of the mail.
  MailLinks get links => MailLinks(
    references: [...references, ...inReplyTo],
    listId: list?.isForMany ?? false ? list!.id : null,
    listName: list?.name ?? '',
    isMachineMade: isMachineMade,
    answersTo: [
      for (final person in [...replyTo, ?list?.post])
        if (person.identity != author?.identity) ?person.identity,
    ],
  );

  static List<MailAddress> _stored(List<MailPerson> people) => [
    for (final person in people)
      if (person.isValid) ?MailAddress.of(person.address, person.name),
  ];
}

/// What the store keeps of the content of a mail, see `MailBox.saveContent`.
extension StoredContent on MailContent {
  /// The first words the sender wrote, without quotes and signature. Null if
  /// there is only HTML: what of that can be seen, only the reading view knows.
  String? get preview {
    if (plain == null) return null;
    final words = StringBuffer();
    for (final part in body) {
      if (part is TextPart) words.write('${_ownWords(part)} ');
      if (words.length > MailLimits.preview) return '$words';
    }
    final own = '$words'.trim();
    if (own.isNotEmpty) return own;
    // Beside HTML the plain text is not in the body.
    final beside = _ownWords(TextPart(plain!, marks: marksOf(plain!))).trim();
    return beside.isEmpty ? _start(plain!) : beside;
  }

  static String _ownWords(TextPart part) {
    final own = StringBuffer();
    var start = 0;
    for (final mark in part.marks) {
      own.write(_start(part.text.substring(start, mark.start)));
      start = mark.end;
      if (own.length > MailLimits.preview) break;
    }
    if (start < part.text.length) own.write(_start(part.text.substring(start)));
    return '$own';
  }

  /// Three times as much as is kept: spaces are taken out later.
  static String _start(String text) {
    const enough = 3 * MailLimits.preview;
    return text.length > enough ? text.substring(0, enough) : text;
  }

  List<MailPart> get parts => [
    for (final file in files)
      MailPart(
        path: file.path,
        type: file.type,
        name: file.name,
        size: file.size,
        contentId: file.contentId,
        isInline: file.place != FilePlace.attached,
      ),
  ];
}

extension StoredHeadInTime on HeadInTime {
  /// Every mail is stored, also one that nobody could read. If only the time was
  /// too short, that is noted with it, and it is read again.
  NewMail toNewMail({
    required Uint8List head,
    required int size,
    required DateTime received,
  }) =>
      this.head?.toNewMail(head: head, size: size, received: received) ??
      NewMail(head: head, size: size, received: received, links: links);

  MailLinks get links =>
      head?.links ?? (isLate ? const MailLinks.late() : const MailLinks.none());
}
