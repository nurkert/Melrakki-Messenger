// SPDX-License-Identifier: AGPL-3.0-or-later
import 'mail_limits.dart';
import 'mail_news.dart';
import 'mail_values.dart';

/// What the server is to be told. The names of the kinds are in the database.
sealed class EntryWork {
  const EntryWork();
}

/// Marks a mail in all of its folders.
final class FlagWork extends EntryWork {
  const FlagWork({this.add = MailFlags.none, this.remove = MailFlags.none});

  final MailFlags add;
  final MailFlags remove;
}

/// Archiving, deleting and spam are moves too: nothing is deleted for ever.
final class MoveWork extends EntryWork {
  const MoveWork({
    required this.from,
    required this.to,
    this.add = MailFlags.none,
    this.remove = MailFlags.none,
    this.most,
  });

  /// Null once the folder does not exist any more.
  final int? from;
  final int? to;

  /// So many copies of the mail go, the ones that came last, or with null all
  /// that lie in [from]. To take back several moves each has to bring its own.
  final int? most;

  /// Marks that change with it, such as that it is spam. Left out where the
  /// server takes no such mark.
  final MailFlags add;
  final MailFlags remove;
}

final class SendWork extends EntryWork {
  SendWork({
    required String sender,
    required List<String> recipients,
    this.about,
  }) : sender = nameOrRefuse(sender, MailLimits.address),
       recipients = List.unmodifiable([
         for (final one in recipients) nameOrRefuse(one, MailLimits.address),
       ]) {
    if (recipients.isEmpty || recipients.length > MailLimits.recipients) {
      refuse();
    }
  }

  final String sender;

  /// Everybody who gets it, also those of Bcc, who stand nowhere in the mail.
  final List<String> recipients;

  /// Another mail of the account, and the marks that it gets once this one is
  /// out: that it was passed on.
  final ({int mailId, MailFlags flags})? about;
}

/// Puts a mail into a folder of the server, usually the one for sent mails.
final class UploadWork extends EntryWork {
  const UploadWork({required this.to, this.flags = MailFlags.seen});

  final int? to;
  final MailFlags flags;
}

enum EntryState {
  /// Nothing has reached the server.
  waiting,

  /// Was written down before the first byte left. When the vault opens again,
  /// such an entry is [unknown].
  onItsWay,

  /// Perhaps the server has done it. A mail in this state never goes out again
  /// unless the user says so.
  unknown,

  /// The server has not done it, and nothing tries again by itself.
  failed,
}

/// Why something has not worked. Names in the database, never the words of a
/// server.
enum EntryProblem {
  noConnection,
  signIn,
  refused,
  recipientRefused,
  tooLarge,
  folderGone,

  /// The app ended in the middle.
  interrupted,

  /// The server does not let this account write from that address.
  senderRefused,
}

final class MailEntry {
  const MailEntry({
    required this.id,
    required this.mailId,
    required this.work,
    required this.state,
    required this.due,
    required this.tries,
    required this.problem,
    required this.places,
    this.isByContent = false,
  });

  final int id;
  final int mailId;
  final EntryWork work;
  final EntryState state;

  /// Not before: the time to undo it, or the pause after a failure.
  final DateTime due;
  final int tries;
  final EntryProblem? problem;

  /// Where the mail was when the user decided it, without what has gone since.
  /// What the server is told is about these places only: whoever puts another
  /// copy there meanwhile, or another mail, has not been decided about. Only a
  /// way back, see [MoveWork.most], and what is [isByContent] have those at which
  /// the mail is when it begins.
  final List<MailPlace> places;

  /// It was begun at another mailbox. Nothing that is known by number counts,
  /// only a mail with the same header block and size.
  final bool isByContent;
}

/// What became of an entry.
sealed class EntryEnd {
  const EntryEnd({this.news = const []});

  /// What the server said about its folders while it did it. Stored in the same
  /// step.
  final List<FolderNews> news;
}

/// The server has done it. [next] waits from now on.
final class EntryDone extends EntryEnd {
  const EntryDone({super.news, this.next = const []});

  final List<EntryWork> next;
}

/// The server has certainly not done it, and it may go again from [until] on.
final class EntryPostponed extends EntryEnd {
  const EntryPostponed(this.until, this.problem, {super.news});

  final DateTime until;
  final EntryProblem problem;
}

/// The server has certainly not done it, and will not.
final class EntryFailed extends EntryEnd {
  const EntryFailed(this.problem, {super.news});

  final EntryProblem problem;
}

/// Nobody knows.
final class EntryUnknown extends EntryEnd {
  const EntryUnknown(this.problem, {super.news});

  final EntryProblem problem;
}
