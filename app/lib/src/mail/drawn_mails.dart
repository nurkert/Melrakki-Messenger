// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';

import 'mail_part.dart';

/// Whether two states of a mail look the same in a conversation. The desk makes
/// a new [MailItem] whenever it looks. Whether it is unread is not drawn there.
bool looksAlike(MailItem a, MailItem b) =>
    identical(a, b) ||
    a.id == b.id &&
        a.laneId == b.laneId &&
        a.subject == b.subject &&
        a.preview == b.preview &&
        a.time == b.time &&
        a.size == b.size &&
        a.from == b.from &&
        listEquals(a.to, b.to) &&
        listEquals(a.cc, b.cc) &&
        listEquals(a.bcc, b.bcc) &&
        a.peopleCount == b.peopleCount &&
        a.isOwn == b.isOwn &&
        a.mark == b.mark &&
        listEquals(a.reasons, b.reasons) &&
        a.domain == b.domain &&
        a.passedBy == b.passedBy &&
        a.mayCheck == b.mayCheck &&
        a.answersTo == b.answersTo &&
        // Not drawn, but an answer begins with it.
        a.answersFrom == b.answersFrom &&
        listEquals(a.others, b.others) &&
        a.fileCount == b.fileCount &&
        a.sending == b.sending &&
        a.sendingProblem == b.sendingProblem &&
        a.sendsAt == b.sendsAt &&
        a.subscription == b.subscription &&
        a.isSpam == b.isSpam &&
        a.isForwarded == b.isForwarded &&
        a.messageId == b.messageId &&
        a.answeredId == b.answeredId;

/// What a conversation with somebody shows of a [MailPartView]. Equal for as
/// long as nobody would see a difference, so that nothing is built for it.
@immutable
final class DrawnMails {
  const DrawnMails(this.part);

  final MailPartView part;

  bool hasSameMails(DrawnMails other) {
    final (mine, theirs) = (part.mails, other.part.mails);
    if (identical(mine, theirs)) return true;
    if (mine.length != theirs.length) return false;
    for (var i = 0; i < mine.length; i++) {
      if (!looksAlike(mine[i], theirs[i])) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is DrawnMails &&
      identical(other.part.open, part.open) &&
      other.part.hasOlder == part.hasOlder &&
      other.part.failure == part.failure &&
      other.part.isLate == part.isLate &&
      other.part.isLoadingOlder == part.isLoadingOlder &&
      other.part.loadFailure == part.loadFailure &&
      hasSameMails(other);

  @override
  int get hashCode => Object.hash(part.open, part.mails.length, part.failure);
}

/// The same of a conversation by mail as one of the ways to somebody.
@immutable
final class DrawnTalk {
  const DrawnTalk(this.talk, {required this.isSeen});

  final MailTalk talk;

  /// What comes is read at once, so nobody is told how much is new.
  final bool isSeen;

  int get unread => isSeen ? 0 : talk.unread;

  @override
  bool operator ==(Object other) =>
      other is DrawnTalk &&
      other.unread == unread &&
      other.talk.id == talk.id &&
      other.talk.accountId == talk.accountId &&
      other.talk.kind == talk.kind &&
      other.talk.address == talk.address &&
      listEquals(other.talk.addresses, talk.addresses) &&
      other.talk.name == talk.name &&
      other.talk.ownName == talk.ownName &&
      other.talk.claimedName == talk.claimedName &&
      other.talk.entry == talk.entry &&
      other.talk.isInDoubt == talk.isInDoubt &&
      other.talk.logo == talk.logo &&
      other.talk.subscription == talk.subscription;

  @override
  int get hashCode => Object.hash(talk.id, talk.address, unread);
}

/// All of them.
@immutable
final class DrawnTalks {
  DrawnTalks(List<MailTalk> talks, {required bool isSeen})
    : _talks = [for (final talk in talks) DrawnTalk(talk, isSeen: isSeen)];

  final List<DrawnTalk> _talks;

  @override
  bool operator ==(Object other) =>
      other is DrawnTalks && listEquals(other._talks, _talks);

  @override
  int get hashCode => Object.hashAll(_talks);
}

/// A mail that equals every state of it that looks the same.
@immutable
final class DrawnMail {
  const DrawnMail(this.mail);

  final MailItem mail;

  @override
  bool operator ==(Object other) =>
      other is DrawnMail && looksAlike(other.mail, mail);

  @override
  int get hashCode => mail.id.hashCode;
}
