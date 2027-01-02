// SPDX-License-Identifier: AGPL-3.0-or-later
import '../mail/mail_desk.dart';
import '../mail/mail_words.dart';
import 'address_book.dart';
import 'given_names.dart';
import 'message.dart';
import 'names.dart';
import 'pins.dart';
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
    this.likelyId,
    this.formerIds = const [],
    this.number,
    this.entry,
    this.givenName,
    this.pictureId,
    this.pinOrder,
    this.endOrder,
    this.isQuiet = false,
    this.goesOnIn,
    this.bridge,
    this.isWithBot = false,
    this.isLastUnknown = false,
    List<Chat> joined = const [],
    List<MailTalk> mails = const [],
  }) : people = List.unmodifiable(people),
       nameless = List.unmodifiable(nameless),
       joined = List.unmodifiable(joined),
       mails = List.unmodifiable(mails);

  /// One line for several chats with the same person, the newest one first. It
  /// stands for that one, and is called and looks like [lead].
  ///
  /// One in which nobody has written yet, such as a bridge makes for everybody
  /// it knows, can come before those with messages: it says nothing for the
  /// others, or the line would be folded away with it.
  ///
  /// With [mails], conversations by mail with the same person, one chat is
  /// enough.
  factory Chat.joined(
    List<Chat> chats, {
    required Chat lead,
    List<MailTalk> mails = const [],
  }) {
    final first = chats.firstWhere(
      (chat) => chat.lastMessage != null,
      orElse: () => chats.first,
    );
    int? lowest(Iterable<int> orders) =>
        orders.isEmpty ? null : orders.reduce((a, b) => a < b ? a : b);
    final isMuted = chats.every((chat) => chat.notices == ChatNotices.none);
    final entry =
        lead.entry ??
        chats.map((c) => c.entry).nonNulls.firstOrNull ??
        mails.map((talk) => talk.entry).nonNulls.firstOrNull;
    // Nobody can be sure of a name in a mail that is not confirmed.
    final named = mails
        .where(
          (talk) => talk.newest.isOwn || talk.newest.mark == SenderMark.none,
        )
        .map((talk) => talk.name)
        .nonNulls
        .where(
          (name) =>
              nameRank(name) <
              nameRank(lead.name ?? lead.people.firstOrNull ?? ''),
        )
        .firstOrNull;
    return Chat(
      id: first.id,
      name: named ?? lead.name,
      people: lead.people,
      nameless: lead.nameless,
      contactMark: lead.contactMark,
      count: first.count,
      isDirect: chats.every((chat) => chat.isDirect),
      contactId: first.contactId,
      // One of them can still wait for its people.
      likelyId: chats.every((chat) => chat.isDirect) ? null : first.personId,
      formerIds: first.formerIds,
      number: first.number,
      entry: entry,
      givenName:
          lead.givenName ??
          chats.map((c) => c.givenName).nonNulls.firstOrNull ??
          mails.map((talk) => talk.ownName).nonNulls.firstOrNull,
      pictureId:
          lead.pictureId ??
          chats.map((c) => c.pictureId).nonNulls.firstOrNull ??
          entry?.pictureId,
      isEncrypted: chats.every((chat) => chat.isEncrypted),
      unread: chats.fold(0, (sum, chat) => sum + chat.unread),
      mentions: chats.fold(0, (sum, chat) => sum + chat.mentions),
      isMarkedUnread: chats.any((chat) => chat.isMarkedUnread),
      notices: isMuted
          ? ChatNotices.none
          : chats
                .firstWhere((chat) => chat.notices != ChatNotices.none)
                .notices,
      pinOrder: lowest(
        chats
            .map((chat) => chat.pinOrder)
            .followedBy(mails.map((talk) => talk.pinOrder))
            .nonNulls,
      ),
      endOrder: lowest(
        chats
            .map((chat) => chat.endOrder)
            .followedBy(mails.map((talk) => talk.endOrder))
            .nonNulls,
      ),
      isQuiet: chats.every((chat) => chat.isQuiet),
      bridge: first.bridge,
      lastMessage: first.lastMessage,
      isLastUnknown: first.lastMessage == null
          ? chats.any((chat) => chat.isLastUnknown)
          : first.isLastUnknown,
      joined: chats,
      mails: mails,
    );
  }

  /// The same chat with somebody who stands in the address book of this device.
  Chat inBook(BookEntry entry) => _with(entry: entry, givenName: givenName);

  /// The same chat with the name that the user gives it, or with null without.
  Chat called(String? name) => _with(entry: entry, givenName: name);

  Chat _with({required BookEntry? entry, required String? givenName}) => Chat(
    id: id,
    name: name,
    people: people,
    nameless: nameless,
    contactMark: contactMark,
    count: count,
    isDirect: isDirect,
    isEncrypted: isEncrypted,
    unread: unread,
    lastMessage: lastMessage,
    mentions: mentions,
    isMarkedUnread: isMarkedUnread,
    notices: notices,
    contactId: contactId,
    likelyId: likelyId,
    formerIds: formerIds,
    number: number,
    entry: entry,
    givenName: givenName,
    pictureId: entry?.pictureId ?? pictureId,
    pinOrder: pinOrder,
    endOrder: endOrder,
    isQuiet: isQuiet,
    goesOnIn: goesOnIn,
    bridge: bridge,
    isWithBot: isWithBot,
    isLastUnknown: isLastUnknown,
    joined: joined,
    mails: mails,
  );

  final String id;

  /// The name somebody gave the chat. Otherwise [people] name it.
  final String? name;

  /// Names of a few other members.
  final List<String> people;

  /// What stands for those of them who have no name.
  final List<PersonMark> nameless;

  /// See [Person.mark], for the person of [personId].
  final PersonMark? contactMark;

  /// How many are in it with the user, without those who are hidden. Null if the
  /// server did not say.
  final int? count;

  /// A chat with one person, and nobody else is in it now.
  final bool isDirect;

  /// The ID of that person. Somebody else can have written there before, so a
  /// message by neither of the two needs the name of its sender.
  final String? contactId;

  /// The person with whom a chat of a bridge most probably is, while nobody can
  /// say yet who else is in it. It decides how the chat looks and is called, so
  /// that it does not change while somebody reads it. Whatever is said about
  /// encryption and about who can read, and whatever cannot be taken back, goes
  /// by [isDirect] alone.
  final String? likelyId;

  /// Who stood for that person in this chat before, if its bridge has given them
  /// another user since. Messages by them are those of [contactId], see
  /// [Message.writer].
  final List<String> formerIds;

  /// Whom the chat is shown to be with. Null where everybody is named.
  String? get personId => contactId ?? likelyId;

  /// Whether the chat looks like one with one person, see [likelyId].
  bool get looksDirect => isDirect || likelyId != null;

  /// The telephone number of that person with its country, such as +4915550100.
  /// Only where a confirmed bridge itself knows it, never from a name.
  final String? number;

  /// That person in the address book of this device, if it says something about
  /// them. It gives them the name and the picture, and proves nothing. Nothing
  /// of it may leave the device.
  final BookEntry? entry;

  /// What the user calls the person or the group, for themself alone. It comes
  /// before every other name, see [GivenNames].
  final String? givenName;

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
  /// stands before a higher one. Two devices can give the same one, see
  /// [compareKept].
  final int? pinOrder;
  bool get isPinned => pinOrder != null;

  /// The same for the end of the list. The server can read this one. If devices
  /// that were apart have put a chat at both, the top counts.
  final int? endOrder;
  bool get isAtEnd => endOrder != null && !isPinned;

  /// Where the user keeps it. Null for a chat in the ordinary list.
  KeptPlace? get kept => isPinned
      ? KeptPlace.top
      : isAtEnd
      ? KeptPlace.end
      : null;

  /// Its number at [place].
  int? orderAt(KeptPlace place) => switch (place) {
    KeptPlace.top => pinOrder,
    KeptPlace.end => endOrder,
  };

  /// Put aside by the user, or by a bridge for them, such as a chat that is
  /// archived at its service. The server can read this, unlike [pinOrder].
  final bool isQuiet;

  /// The ID of the chat in which this one goes on, if the same confirmed bridge
  /// has replaced it. Nobody reads any more what is written here.
  final String? goesOnIn;

  /// Whether the list folds it away at its end: not what the user keeps at a
  /// place, nor what names them, nor where their last message did not arrive.
  bool get isFolded =>
      (isQuiet || goesOnIn != null || isBlank) &&
      kept == null &&
      mentions == 0 &&
      !_isLastLost;

  /// A bridge makes a chat for everybody whom its service knows, also where
  /// nobody has ever written. Whoever joined two of them wants to find them.
  bool get isBlank =>
      joined.isEmpty &&
      bridge != null &&
      lastMessage == null &&
      !isLastUnknown &&
      unread == 0 &&
      !isMarkedUnread;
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

  /// The chats for which this line stands, if there are several, see
  /// [Chat.joined].
  final List<Chat> joined;

  /// The same, or only this one.
  List<Chat> get all => joined.isEmpty ? [this] : joined;

  /// The conversations by mail for which it stands as well. Then [joined] is
  /// never empty. [unread] and [lastMessage] say nothing of them.
  final List<MailTalk> mails;

  /// Whether this line stands for the chat or conversation by mail [id].
  bool holds(String? id) =>
      this.id == id ||
      joined.any((chat) => chat.id == id) ||
      mails.any((talk) => talk.id == id);

  /// The one with the newest mail that may speak for the person.
  MailTalk? get newestMail => mails
      .where((talk) => talk.newest.mayStandWithPerson)
      .fold(
        null,
        (a, b) => a == null || b.newest.time.isAfter(a.newest.time) ? b : a,
      );

  /// Whether a mail is the last that happened here.
  bool get isNewestMail => switch ((newestMail, lastMessage)) {
    (null, _) => false,
    (_, null) => true,
    (final mail?, final message?) => mail.newest.time.isAfter(message.time),
  };

  /// When something was written last, in a chat or by mail.
  DateTime? get lastTime =>
      isNewestMail ? newestMail!.newest.time : lastMessage?.time;

  /// Mails that nobody has read. Like [unread] none of somebody who is muted.
  int get unreadMails => notices == ChatNotices.none
      ? 0
      : mails.fold(
          0,
          (sum, talk) =>
              sum +
              talk.unread -
              (talk.newest.isUnread && !talk.newest.mayStandWithPerson ? 1 : 0),
        );

  /// Whether a message needs the name of its sender. In a chat with one person
  /// it does not, unless somebody else wrote it, who has left since, or a bot,
  /// or somebody of whom nobody knew, see [likelyId].
  bool namesSenderOf(Message message) => namesPerson(message.senderId);

  /// The same for whatever else [userId] does there, such as writing.
  bool namesPerson(String userId) =>
      !looksDirect || personId != null && userId != personId;

  /// Whether [userId] speaks against [likelyId]: neither that person nor the
  /// bot or the user at the service. What they do is never left out.
  bool isUnexpected(String userId) =>
      likelyId != null &&
      userId != likelyId &&
      userId != bridge?.bot.id &&
      !(bridge?.own.contains(userId) ?? false);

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
    this.ownNumber,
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

  /// The telephone number of the user there, see [Chat.number].
  final String? ownNumber;

  /// IDs of all others that the bridge has made for people at the service.
  /// Empty like [hidden].
  final Set<String> people;

  /// The chat with [bot], which is in no list, see [ChatAccount.chatsWithBots].
  final String? botChatId;
}
