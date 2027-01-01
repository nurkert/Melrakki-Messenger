// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/chat.dart';
import '../chat/message.dart';
import '../mail/mail_desk.dart';

/// How something came to this device.
enum Arrival {
  /// With the first answer of the server after the account was opened: what
  /// has happened while the app was closed or locked.
  first,

  /// With the first answer after the connection was lost.
  late,

  /// As it happened.
  live,
}

/// What has just happened in the chats. Comes after `ChatAccount.chatUpdates`
/// shows it.
final class AccountNews {
  AccountNews(
    this.arrival, {
    List<ChatNews> chats = const [],
    Set<String> invitations = const {},
  }) : chats = List.unmodifiable(chats),
       invitations = Set.unmodifiable(invitations);

  final Arrival arrival;

  /// Chats in which something is different now, whatever it is.
  final List<ChatNews> chats;

  /// IDs of the chats to which the user has just been invited.
  final Set<String> invitations;
}

final class ChatNews {
  ChatNews(
    this.chat, {
    List<Message> unread = const [],
    Set<String> arrived = const {},
  }) : unread = List.unmodifiable(unread),
       arrived = Set.unmodifiable(arrived);

  final Chat chat;

  /// The messages of others that nobody has read on any device of the user,
  /// newest first. Without deleted ones and those of ignored people, and only
  /// from the newest part of the chat.
  final List<Message> unread;

  /// IDs of what the server has just delivered, also of what is no message.
  final Set<String> arrived;
}

/// What has just come into an inbox, and later what became of it.
final class MailNews {
  MailNews(this.arrival, List<MailTalkNews> talks)
    : talks = List.unmodifiable(talks);

  /// Never [Arrival.first]: nobody is told of those.
  final Arrival arrival;
  final List<MailTalkNews> talks;
}

final class MailTalkNews {
  MailTalkNews(
    this.talkId, {
    List<MailItem> unread = const [],
    Set<String> arrived = const {},
  }) : unread = List.unmodifiable(unread),
       arrived = Set.unmodifiable(arrived);

  /// As [MailTalk.id].
  final String talkId;

  /// Those that came since the desk was opened, are still in the inbox and were
  /// read nowhere, the newest first. Without own ones and those whose sender was
  /// found to be false.
  final List<MailItem> unread;

  /// IDs of those that have come just now.
  final Set<String> arrived;
}
