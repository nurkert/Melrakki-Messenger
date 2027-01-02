// SPDX-License-Identifier: AGPL-3.0-or-later

/// A mail says how to get no more of its kind. Whether that can be trusted is
/// only known after a press, see `OpenMailTalk.unsubscribeWays`.
final class MailSubscription {
  const MailSubscription(this.mailId, {this.ended});

  /// The mail that names the way.
  final String mailId;

  /// When the user has unsubscribed from this sender and list, if that has
  /// worked or is waiting to go out.
  final DateTime? ended;

  @override
  bool operator ==(Object other) =>
      other is MailSubscription &&
      other.mailId == mailId &&
      other.ended == ended;

  @override
  int get hashCode => Object.hash(mailId, ended);
}

/// One way to unsubscribe, as the mail names it.
sealed class UnsubscribeWay {
  const UnsubscribeWay();
}

/// One request, and that is all (RFC 8058).
final class UnsubscribeByClick extends UnsubscribeWay {
  const UnsubscribeByClick(this.address);

  /// Always `https` at a name of the open internet.
  final Uri address;

  @override
  bool operator ==(Object other) =>
      other is UnsubscribeByClick && other.address == address;

  @override
  int get hashCode => Object.hash(UnsubscribeByClick, address);
}

/// A mail to an address of the sender.
final class UnsubscribeByMail extends UnsubscribeWay {
  const UnsubscribeByMail(
    this.address, {
    required this.subject,
    this.text = '',
  });

  final String address;

  /// Both are words of the sender, by which its program knows who it is.
  final String subject;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is UnsubscribeByMail &&
      other.address == address &&
      other.subject == subject &&
      other.text == text;

  @override
  int get hashCode => Object.hash(address, subject, text);
}

/// A page on which the user does the rest. Nobody here learns whether it worked.
final class UnsubscribeOnPage extends UnsubscribeWay {
  const UnsubscribeOnPage(this.page);

  /// Always `https` at a name of the open internet.
  final Uri page;

  @override
  bool operator ==(Object other) =>
      other is UnsubscribeOnPage && other.page == page;

  @override
  int get hashCode => Object.hash(UnsubscribeOnPage, page);
}

/// Why the app itself asks nobody, though the mail names a way. Any sign of life
/// would tell a stranger that somebody reads at this address.
enum UnsubscribeDoubt {
  /// It lies in the spam folder.
  spam,

  /// The sender is false.
  falseSender,

  /// Nobody can confirm the sender.
  notConfirmed,

  /// The sender could not be checked now. Another try can help.
  notNow,
}

/// What can be done about a mail, once its sender was looked at.
final class UnsubscribeOffer {
  const UnsubscribeOffer(this.ways) : doubt = null;
  const UnsubscribeOffer.doubtful(
    UnsubscribeDoubt this.doubt, [
    this.ways = const [],
  ]);

  /// The best first. With a [doubt] at most a page that the user opens, which is
  /// no more than a link in the mail. None in spam and of a false sender.
  final List<UnsubscribeWay> ways;
  final UnsubscribeDoubt? doubt;
}
