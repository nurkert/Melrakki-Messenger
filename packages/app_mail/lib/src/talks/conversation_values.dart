// SPDX-License-Identifier: AGPL-3.0-or-later
import '../store/mail_limits.dart';
import '../store/mail_values.dart';
import 'filing_rules.dart';

/// One line of the list of conversations.
final class MailConversation {
  const MailConversation({
    required this.id,
    required this.kind,
    required this.key,
    this.addresses = const [],
    required this.address,
    required this.name,
    required this.claimedNames,
    required this.count,
    required this.unread,
    required this.newest,
  });

  /// Only on this device. It stays the same as long as a mail of it is stored,
  /// also if that is in another conversation for now, or the user has named it,
  /// and is never given again. What joins several
  /// people or accounts refers to it, so no mail has to move for that.
  final int id;
  final ConversationKind kind;

  /// The address of the person as it is compared, or the ID of the list.
  /// Otherwise empty. Only [address] is for showing and for writing.
  final String key;

  /// All that are one here and show a mail, as [key], the one known longest
  /// first.
  final List<String> addresses;

  /// Of a person: as it stands in the newest mail that shows, before all in one
  /// from that person, otherwise in one to them. Empty for all others.
  final String address;

  /// What the user calls it. Counts before [claimedNames].
  final String? name;

  /// What the senders of the newest mails call themselves or their list, in the
  /// order in which they count: a short one that is used often, then the newest
  /// first, and behind them those of mails whose sender is not confirmed. Only real names, see `realName`. They are
  /// chosen freely, so none stands without [address] or [key].
  final List<String> claimedNames;

  /// How many mails it shows.
  final int count;
  final int unread;

  /// What the line under the name is about. Null if it shows nothing at the
  /// moment: it has a name, or its mails are hidden or somewhere else.
  final StoredMail? newest;
}

/// Behind which conversation a page begins. While mails arrive, conversations
/// move to the front, so a later page can miss one: it is on the first one then.
/// While mails go they move back, so a later page can have one a second time.
typedef ConversationCursor = ({int time, int id});

typedef ConversationPage = ({
  List<MailConversation> conversations,
  ConversationCursor? next,
});

/// A thread within a conversation.
final class MailLane {
  const MailLane({
    required this.id,
    required this.conversationId,
    required this.name,
    required this.subject,
    required this.count,
    required this.unread,
    required this.newest,
  });

  /// Only on this device, never given again. If two lanes become one, the
  /// smaller number is that of both; the other one still finds it, see
  /// `MailConversations.lane`. If they part again, each has its own again.
  final int id;
  final int conversationId;

  /// What the user calls it.
  final String? name;

  /// Of its oldest mail.
  final String subject;
  final int count;
  final int unread;
  final DateTime newest;
}

typedef LanePage = ({List<MailLane> lanes, ConversationCursor? next});

/// A mail in its conversation.
final class FiledMail {
  const FiledMail({
    required this.mail,
    required this.flags,
    required this.conversationId,
    required this.laneId,
    required this.isOwn,
    required this.copies,
  });

  final StoredMail mail;

  /// Of all its places that are not in spam, trash or drafts.
  final MailFlags flags;
  final int conversationId;
  final int laneId;

  /// It says that the user wrote it. That is a claim like every other sender:
  /// only a mail from the folder for sent ones, or with a verdict that says so,
  /// is known to be.
  final bool isOwn;

  /// Further copies of the same own mail, which are not shown. Whatever is done
  /// with [mail] has to be done with them.
  final List<int> copies;

  /// Where it stands, to go on from here.
  MailCursor get cursor => (time: millisOf(mail.received), id: mail.id);
}

/// What is needed of a mail to do something with all of its conversation. The
/// values are those of [FiledMail].
typedef BriefMail = ({
  MailCursor cursor,
  MailAddress? from,
  bool isOwn,
  List<int> copies,
});

/// The newest first.
typedef FiledPage = ({List<FiledMail> mails, bool hasOlder, bool hasNewer});

/// A mail in the view of a whole thread, which goes through conversations.
typedef ThreadMail = ({FiledMail filed, bool isStranger});

/// In the order in which the server got them.
final class MailThread {
  const MailThread(this.mails, {required this.isCut});

  /// With `isStranger` nobody who belongs to the thread has written to the
  /// author, as far as the mails here say. Such a mail only says that it is an
  /// answer, which anybody can who knows a Message-ID.
  final List<ThreadMail> mails;

  /// There is more than is shown, see [MailLimits.thread].
  final bool isCut;
}
