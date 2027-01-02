// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'attachment.dart';
import 'formatted_text.dart';
import 'geo_point.dart';
import 'names.dart';
import 'service_report.dart';
import 'values.dart';

part 'attachment_content.dart';
part 'call.dart';
part 'link_preview.dart';
part 'place.dart';
part 'poll.dart';
part 'poll_tally.dart';
part 'sticker.dart';

enum Delivery {
  /// Stored here and on its way. Also while offline and after a restart.
  sending,
  sent,

  /// The server refused it, or sending was stopped. Can be sent again.
  failed,
}

/// Whom an own message in an encrypted chat has not reached, although the
/// server has it: they did not get its key, and cannot get it later either.
enum Unreached {
  /// Nobody but the user can read it.
  everybody,

  /// The bridge of the chat cannot, so it is not at the service. Somebody else
  /// in the chat can read it.
  service,

  /// It arrived, but its newest text did not get to everybody who has it.
  change,
}

sealed class MessageContent {
  const MessageContent();

  /// Whether somebody wants to hear of it. What is not news stands quietly in
  /// the conversation: it is never unread, never the last message of a chat and
  /// never in a notice.
  bool get isNews => true;
}

/// Something new to send that is neither text nor attachment. Each kind stands
/// beside the [MessageContent] that it becomes, in a part of this library.
sealed class NewContent {
  const NewContent();
}

final class TextContent extends MessageContent {
  const TextContent(this.text, {this.formatted, this.preview});

  /// As it was typed, also with the signs for a format.
  final String text;

  /// How its writer wants it to look. Null for plain words.
  final FormattedText? formatted;

  /// The words that somebody sees who reads the message.
  String get words => formatted?.words ?? text;

  /// Null if there is none that could be shown. Not part of the text: search,
  /// quotes and copies do not have it.
  final LinkPreview? preview;

  @override
  bool operator ==(Object other) =>
      other is TextContent &&
      other.text == text &&
      other.formatted == formatted &&
      other.preview == preview;

  @override
  int get hashCode => Object.hash(text, formatted, preview);
}

final class RedactedContent extends MessageContent {
  const RedactedContent({this.byId, this.byName, this.byMark, this.reason});

  /// Who deleted it, if the server says so.
  final String? byId;
  final String? byName;

  /// See [Person.mark].
  final PersonMark? byMark;
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is RedactedContent &&
      other.byId == byId &&
      other.byName == byName &&
      other.byMark == byMark &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(byId, byName, reason);
}

/// The key for this message is missing or does not fit.
final class UndecryptableContent extends MessageContent {
  const UndecryptableContent({this.isBeforeDevice = false});

  /// It was written before the user signed in on this device, so nobody could
  /// give it the key then.
  final bool isBeforeDevice;

  @override
  bool operator ==(Object other) =>
      other is UndecryptableContent && other.isBeforeDevice == isBeforeDevice;

  @override
  int get hashCode => Object.hash(UndecryptableContent, isBeforeDevice);
}

/// Something this version cannot show.
final class UnsupportedContent extends MessageContent {
  const UnsupportedContent();
}

/// What is known about who wrote a message.
enum Protection {
  /// Not encrypted: anyone between could have written or read it.
  none,

  /// Encrypted, but nothing shows that the sender wrote it. It is unreadable
  /// or deleted, or its key came from somebody else or an unconfirmed device.
  unconfirmed,

  /// Encrypted, and its key came from the backup. Whoever runs the server can
  /// add keys there, so it does not show who wrote the message.
  restored,

  /// Encrypted by the bridge of the chat, which the user has confirmed: by a
  /// signed or compared device of its bot. It is secured up to the bridge, which
  /// can read it and invent words for everybody it writes for. So this is never
  /// called confirmed or end-to-end encrypted. See `whoWrote` in `app_bridges`.
  bridged,

  /// Encrypted by a device that the sender's known identity has signed.
  confirmed;

  /// Whether a new version with this level may stand in place of a message with
  /// the level [before]: only one that is as safe. Otherwise the server could
  /// replace the words of a confirmed message by its own.
  ///
  /// What the user has written here they can change at the service too. That
  /// comes through the bridge and has to say so, see [MessageEdit.isBridged].
  /// [isOwnText] is only for that: a message of the user, and no poll.
  bool mayReplace(Protection before, {required bool isOwnText}) =>
      index >= before.index || isOwnText && this == bridged;
}

/// Somebody in a chat, with the name and the picture they chose.
final class Person {
  const Person(this.id, this.name, {this.pictureId, this._mark});

  final String id;

  /// Empty if they have none that could be shown.
  final String name;
  final PersonMark? _mark;

  /// What tells who this is where the name does not. Null if the ID does.
  PersonMark? get mark => _mark ?? PersonMark.of(id);

  /// For `ProfilePictures`. Null without a picture, for somebody the user
  /// ignores, and where it may not be loaded, such as with an invitation.
  final String? pictureId;

  /// The name on one line. Empty if there is none that could be shown, or if
  /// it poses as the ID of somebody else.
  String get shownName => cleanPersonName(name, id);

  @override
  bool operator ==(Object other) =>
      other is Person &&
      other.id == id &&
      other.name == name &&
      other._mark == _mark &&
      other.pictureId == pictureId;

  @override
  int get hashCode => Object.hash(id, name);
}

/// The people who reacted to a message with the same symbol.
///
/// Reactions are not encrypted, also not in encrypted chats: the server can
/// read them and could invent some.
final class Reaction {
  Reaction(
    this.symbol,
    List<Person> people, {
    required this.isMine,
    this.ownAtService = const {},
  }) : people = List.unmodifiable(people);

  final String symbol;

  /// In the order they reacted.
  final List<Person> people;

  /// Whether the own account is among [people].
  final bool isMine;

  /// Those of [people] who stand for the user themself at a service: they have
  /// reacted in its own app. It cannot be taken back from here.
  final Set<String> ownAtService;

  /// Whether the user has reacted, wherever that was.
  bool get isOwn => isMine || ownAtService.isNotEmpty;

  int get count => people.length;

  @override
  bool operator ==(Object other) =>
      other is Reaction &&
      other.symbol == symbol &&
      other.isMine == isMine &&
      other.isOwn == isOwn &&
      sameItems(other.people, people);

  @override
  int get hashCode => Object.hash(symbol, isMine, people.length);
}

/// Somebody has read up to a message, as their app told the server.
final class ReadReceipt {
  const ReadReceipt(this.person, this.time);

  final Person person;
  final DateTime time;

  @override
  bool operator ==(Object other) =>
      other is ReadReceipt && other.person == person && other.time == time;

  @override
  int get hashCode => Object.hash(person, time);
}

/// That a message is not the first version of itself.
final class MessageEdit {
  const MessageEdit(
    this.time, {
    this.hidesNewer = false,
    this.isBridged = false,
    this.count = 1,
  });

  /// When the newest version was written.
  final DateTime time;

  /// The newest version is not shown: it cannot be read here, or nothing shows
  /// that the sender wrote it.
  final bool hidesNewer;

  /// The words that are shown came through the bridge of the chat, and those
  /// before did not. For an own message that means: it was changed at the
  /// service, or the bridge says so.
  final bool isBridged;

  /// How often it was changed, as far as this device knows.
  final int count;

  @override
  bool operator ==(Object other) =>
      other is MessageEdit &&
      other.count == count &&
      other.time == time &&
      other.hidesNewer == hidesNewer &&
      other.isBridged == isBridged;

  @override
  int get hashCode => Object.hash(time, hidesNewer, isBridged);
}

/// One wording of an edited message.
final class MessageVersion {
  const MessageVersion(this.content, this.time, this.protection);

  final MessageContent content;
  final DateTime time;
  final Protection protection;
}

enum ChangeKind {
  edit,
  reaction,
  takeBackReaction,
  delete,
  pin,
  unpin,

  /// An own vote in a poll, also one that takes the vote before back.
  vote,
}

/// Something done with a message that the server has not accepted yet. The
/// message already shows it while it is sent, and no longer when it failed.
final class PendingChange {
  const PendingChange({
    required this.id,
    required this.kind,
    required this.delivery,
    this.text,
    this.report,
  });

  /// For `ChatTimeline.retry` and `ChatTimeline.cancel`.
  final String id;
  final ChangeKind kind;

  /// [Delivery.sending] or [Delivery.failed].
  final Delivery delivery;

  /// The new text or the symbol, so that nothing written is lost.
  final String? text;

  /// Why it is not at the service, although the server has it. Null for what the
  /// server itself has not.
  final ServiceReport? report;

  @override
  bool operator ==(Object other) =>
      other is PendingChange &&
      other.id == id &&
      other.kind == kind &&
      other.delivery == delivery &&
      other.text == text &&
      other.report == report;

  @override
  int get hashCode => Object.hash(id, kind, delivery, text);
}

enum ReferenceState {
  /// Not here yet. It is fetched, or will be when the server can be reached.
  notLoaded,
  found,

  /// The server does not have it or does not show it.
  missing,
}

/// A message that another one answers, or a pinned one.
///
/// Which message is meant is not encrypted: the server could point to another.
final class MessageReference {
  const MessageReference(this.id, this.state, [this.message]);

  final String id;
  final ReferenceState state;

  /// With [ReferenceState.found]. It names no answered message itself and its
  /// text may be cut. It can also be deleted or unreadable.
  final Message? message;

  @override
  bool operator ==(Object other) =>
      other is MessageReference &&
      other.id == id &&
      other.state == state &&
      other.message == message;

  @override
  int get hashCode => Object.hash(id, state, message);
}

/// Two messages are equal if they look the same. Lists given to it must not
/// change afterwards.
final class Message {
  const Message({
    required this.id,
    required this.senderId,
    required this.senderName,
    this.senderMark,
    this.senderPictureId,
    this.isNameShared = false,
    this.writer,
    required this.time,
    required this.content,
    required this.protection,
    this.isBridgeUnsigned = false,
    this.isAtService = false,
    this.delivery,
    String? key,
    this.replyTo,
    this.threadId,
    this.edit,
    this.mentionsMe = false,
    this.reactions = const [],
    this.readBy = const [],
    this.pending = const [],
    this.unreached,
    this.report,
  }) : key = key ?? id;

  /// Changes once when the server accepts an own message.
  final String id;

  /// Stays the same when [id] changes, for the rows of a list.
  final String key;
  final String senderId;
  final String senderName;

  /// See [Person.mark].
  final PersonMark? senderMark;

  /// See [Person.pictureId].
  final String? senderPictureId;

  /// Whether somebody else in the chat has the same name. Then only
  /// [senderId] tells the two apart.
  final bool isNameShared;

  /// Who has written it, where a bridge had another user for the person of
  /// [senderId] then. Null if that is the same one. The details name them, and
  /// whatever is said about encryption goes by them.
  final Person? writer;
  final DateTime time;

  /// Of the newest version.
  final MessageContent content;

  final Protection protection;

  /// With [Protection.unconfirmed]: all that is missing is that the bridge of
  /// the chat identifies itself. That is said once for the chat.
  final bool isBridgeUnsigned;

  /// The user has written it at the service, and the bridge brings it under
  /// another ID than theirs. It is [isMine], but it cannot be changed here.
  final bool isAtService;

  /// Null for messages from others.
  final Delivery? delivery;

  final MessageReference? replyTo;

  /// The first message of the thread this one is in. Null in the main lane.
  /// A quoted or pinned message says it too.
  final String? threadId;

  /// Null if it was never edited.
  final MessageEdit? edit;
  final bool mentionsMe;

  /// A symbol keeps its place as long as somebody uses it.
  final List<Reaction> reactions;

  /// Others who have read up to this message and not further.
  final List<ReadReceipt> readBy;

  final List<PendingChange> pending;

  /// Null if it reached somebody, and where this device does not know: only the
  /// one that has sent a message knows who got its key.
  final Unreached? unreached;

  /// What the bridge says about an own message that the server has, and about
  /// its deletion once it is deleted. Null where nothing was said, and with
  /// [unreached], which is known for certain and at once.
  final ServiceReport? report;

  bool get isMine => delivery != null;

  Person get sender => Person(
    senderId,
    senderName,
    pictureId: senderPictureId,
    mark: senderMark,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Message &&
          other.id == id &&
          other.key == key &&
          other.senderId == senderId &&
          other.senderName == senderName &&
          other.senderMark == senderMark &&
          other.senderPictureId == senderPictureId &&
          other.isNameShared == isNameShared &&
          other.writer == writer &&
          other.time == time &&
          other.content == content &&
          other.protection == protection &&
          other.isBridgeUnsigned == isBridgeUnsigned &&
          other.isAtService == isAtService &&
          other.delivery == delivery &&
          other.replyTo == replyTo &&
          other.threadId == threadId &&
          other.edit == edit &&
          other.mentionsMe == mentionsMe &&
          sameItems(other.reactions, reactions) &&
          sameItems(other.readBy, readBy) &&
          sameItems(other.pending, pending) &&
          other.unreached == unreached &&
          other.report == report;

  @override
  int get hashCode => Object.hash(id, content, protection, delivery);
}
