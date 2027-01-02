// SPDX-License-Identifier: AGPL-3.0-or-later
import 'mail_limits.dart';
import 'mail_values.dart';

/// A mail that is in a folder now.
sealed class FolderArrival {
  FolderArrival(this.uid, this.flags) {
    checkUid(uid);
  }

  final int uid;
  final MailFlags flags;
}

/// Whether it is a copy of one that is stored finds the store out.
final class ArrivedMail extends FolderArrival {
  ArrivedMail(super.uid, super.flags, this.mail);

  final NewMail mail;
}

/// One that is stored for certain: the server itself has said so, by COPYUID or
/// by its own ID of the mail.
final class ArrivedCopy extends FolderArrival {
  ArrivedCopy(super.uid, super.flags, this.mailId);

  final int mailId;
}

/// From the first to the last, both included.
typedef UidRange = (int, int);

void checkUid(int uid) {
  if (uid < 1 || uid > MailLimits.uid) refuse();
}

/// What a server has said about one folder. It is stored whole or not at all,
/// and nothing else ever changes what is known of the server.
final class FolderNews {
  FolderNews({
    required this.folderId,
    required this.uidValidity,
    this.gone = const [],
    this.arrived = const [],
    this.flags = const {},
    this.uidNext,
    this.modSeq,
    this.isLook = false,
  }) {
    checkUid(uidValidity);
    for (final (first, last) in gone) {
      checkUid(first);
      checkUid(last);
    }
    flags.keys.forEach(checkUid);
    if (uidNext case final uid?) checkUid(uid);
    if (modSeq case final modSeq? when modSeq < 0) refuse();
  }

  final int folderId;

  /// Under which all UIDs here count.
  final int uidValidity;

  /// Counts before [arrived].
  final List<UidRange> gone;
  final List<FolderArrival> arrived;

  /// New marks of mails that are known. Others are ignored.
  final Map<int, MailFlags> flags;

  /// How far the folder is known with this. Only for the last portion, once
  /// everything before it was given: null leaves it as it was.
  final int? uidNext;
  final int? modSeq;

  /// The folder was read because somebody looked into it. What has [arrived] by
  /// that stands in no conversation.
  final bool isLook;
}

/// What has changed in the vault. Sent once it is written, in that order.
final class MailChange {
  const MailChange(
    this.accountId, {
    this.hasNewSettings = false,
    this.hasNewFolders = false,
    this.folders = const {},
    this.mails = const {},
    this.entries = const {},
    this.conversations = const {},
  });

  final String accountId;

  /// The account came, went or was changed, or one of its identities.
  final bool hasNewSettings;

  /// A folder came or went, or has another name or role.
  final bool hasNewFolders;

  /// Whose lists or numbers are different now.
  final Set<int> folders;

  /// Of which anything is different, also those that are gone.
  final Set<int> mails;

  /// Of the queue, also those that are gone.
  final Set<int> entries;

  /// In which anything is different, with their lanes, also those that are gone.
  final Set<int> conversations;
}
