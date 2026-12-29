// SPDX-License-Identifier: AGPL-3.0-or-later
import 'message.dart';
import 'names.dart';
import 'service_report.dart';

/// About which messages of a chat the user is told.
enum ChatNotices { all, mentions, none }

/// One line of the chat list.
final class Chat {
  Chat({
    required this.id,
    required this.name,
    required List<String> people,
    List<PersonMark> nameless = const [],
    this.contactMark,
    this.count,
    required this.isDirect,
    required this.isEncrypted,
    required this.unread,
    required this.lastMessage,
    this.mentions = 0,
    this.isMarkedUnread = false,
    this.notices = ChatNotices.all,
    this.contactId,
    this.pictureId,
    this.pinOrder,
    this.isQuiet = false,
    this.goesOnIn,
    this.bridge,
    this.isWithBot = false,
    this.isLastUnknown = false,
  }) : people = List.unmodifiable(people),
       nameless = List.unmodifiable(nameless);

  final String id;

  /// The name somebody gave the chat. Otherwise [people] name it.
  final String? name;

  /// Names of a few other members.
  final List<String> people;

  /// What stands for those of them who have no name.
  final List<PersonMark> nameless;

  /// See [Person.mark], for the person of [contactId].
  final PersonMark? contactMark;

  /// How many are in it with the user, without those who are hidden. Null if the
  /// server did not say.
  final int? count;

  /// A chat with one person, and nobody else is in it now.
  final bool isDirect;

  /// The ID of that person. Somebody else can have written there before, so a
  /// message by neither of the two needs the name of its sender.
  final String? contactId;

  /// The picture that stands for the chat, see `ProfilePictures`: in a chat with
  /// one person that of the person, otherwise that of the chat. Null without
  /// one.
  final String? pictureId;
  final bool isEncrypted;

  /// Unread messages, without those of a muted chat.
  final int unread;

  /// Unread messages that name the user, also in a muted chat.
  final int mentions;

  /// Set by hand, until the chat is read again.
  final bool isMarkedUnread;
  final ChatNotices notices;

  /// Set for a chat that the user keeps at the top of the list: a lower number
  /// stands before a higher one, and no two are equal.
  final int? pinOrder;
  bool get isPinned => pinOrder != null;

  /// Put aside by the user, or by a bridge for them, such as a chat that is
  /// archived at its service. The server can read this, unlike [pinOrder].
  final bool isQuiet;

  /// The ID of the chat in which this one goes on, if the same confirmed bridge
  /// has replaced it. Nobody reads any more what is written here.
  final String? goesOnIn;

  /// Whether the list folds it away at its end: not what the user keeps at the
  /// top, nor what names them, nor where their last message did not arrive.
  bool get isFolded =>
      (isQuiet || goesOnIn != null) &&
      !isPinned &&
      mentions == 0 &&
      !_isLastLost;
  bool get _isLastLost =>
      lastMessage?.delivery == Delivery.failed ||
      lastMessage?.unreached != null ||
      switch (lastMessage?.report?.answer) {
        ServiceAnswer.refused || ServiceAnswer.unsure => true,
        ServiceAnswer.arrived || ServiceAnswer.trying || null => false,
      };
  final Message? lastMessage;

  /// Whether nobody has looked yet if there is a newer message. Then none is no
  /// promise, and [lastMessage] is what was known before.
  final bool isLastUnknown;

  /// Set if a bridge that the user has confirmed made this chat.
  final ChatBridge? bridge;

  /// A chat that is only for talking to the bot of a bridge. What is written
  /// there can be a secret, so [lastMessage] is null and nothing counts.
  final bool isWithBot;

  /// Whether a message needs the name of its sender. In a chat with one person
  /// it does not, unless somebody else wrote it, who has left since, or a bot.
  bool namesSenderOf(Message message) =>
      !isDirect || contactId != null && message.senderId != contactId;

  /// Whether the user is told of [message] outside the app, here and by push.
  /// Not of what the hidden bot says, and not of what they have written at the
  /// service themself. Where nobody is hidden, everybody counts.
  bool tellsOf(Message message) {
    final bridge = this.bridge;
    return !isWithBot &&
        (bridge == null ||
            !bridge.own.contains(message.senderId) &&
                !bridge.hidden.any((p) => p.id == message.senderId));
  }
}

/// The way of a chat to its service, and who of it is not shown among the
/// people. They read along all the same: whatever is said about encryption and
/// about who can read has to count them.
final class ChatBridge {
  ChatBridge({
    this.id = '',
    this.account,
    required this.service,
    required this.name,
    required this.bot,
    List<Person> hidden = const [],
    this.own = const {},
    this.people = const {},
    this.botChatId,
  }) : hidden = List.unmodifiable(hidden);

  /// The connection itself, see `ShownService.id`.
  final String id;

  /// To which account of the user at the service the chat belongs, in the words
  /// of the bridge. Not to be shown. Null where nobody can tell.
  final String? account;

  /// What the service is called in the data, such as `whatsapp`. Nothing but a
  /// colour and a sign may depend on it.
  final String service;

  /// What people call it.
  final String name;

  /// The bot of the bridge, also if it is not in this chat.
  final Person bot;

  /// Who is in the chat, but not among the people that are shown: the bot, and
  /// the user themself at the service. Empty if anybody is there who does not
  /// belong to the bridge: then everybody is shown.
  final List<Person> hidden;

  /// IDs of those who stand for the user themself at the service.
  final Set<String> own;

  /// IDs of all others that the bridge has made for people at the service.
  /// Empty like [hidden].
  final Set<String> people;

  /// The chat with [bot], which is in no list, see [ChatAccount.chatsWithBots].
  final String? botChatId;
}
