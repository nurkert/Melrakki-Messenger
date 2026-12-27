// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_registry.dart';
import 'bridge_sources.dart';
import 'connector.dart';

/// What is known of a room. All of it is the word of the server, and the marks
/// that of whoever wrote them.
final class RoomFacts {
  const RoomFacts({
    required this.marks,
    required this.others,
    this.former = const {},
    this.creator,
  });

  final List<BridgeMark> marks;

  /// Everybody but the user who is in it or invited. Null if somebody can be
  /// missing here.
  final Set<String>? others;

  /// Those who were in it, invited or put out, and are not in [others].
  final Set<String> former;

  /// Who has made it.
  final String? creator;
}

/// How a room of a confirmed bridge looks.
final class ResolvedRoom {
  const ResolvedRoom._(
    this.bridge, {
    this.hidden = const {},
    this.people = const {},
    this.contact,
    this.isBotChat = false,
  });

  /// It made the room, or [isBotChat]. Its bot reads along in any case.
  final ConfirmedBridge bridge;

  /// Who is in the room and not shown among its people: the bot, and the user
  /// themself at the service. Empty if anybody is there who is not known.
  /// Whatever is said about encryption and about who can read has to name them
  /// all the same.
  final Set<String> hidden;

  /// The people of the service who are shown, always in the same order. Empty
  /// where nobody may be hidden: then everybody is shown.
  final Set<String> people;

  /// The one person of a private chat. Null in every other room.
  final String? contact;

  /// Whether it is only for talking to the bot. It belongs into no list.
  final bool isBotChat;

  /// Whether this says who is shown. Otherwise it is a room like any other.
  bool get isResolved => people.isNotEmpty;

  /// The same with everybody in sight, as Matrix has it.
  ResolvedRoom get inFull => ResolvedRoom._(bridge, isBotChat: isBotChat);

  @override
  bool operator ==(Object other) =>
      other is ResolvedRoom &&
      identical(other.bridge, bridge) &&
      other.contact == contact &&
      other.isBotChat == isBotChat &&
      _same(other.hidden, hidden) &&
      _same(other.people, people);

  @override
  int get hashCode =>
      Object.hash(bridge.id, contact, isBotChat, hidden.length, people.length);

  static bool _same(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}

/// Decides whether a bridge may stay out of sight in a room.
///
/// One rule stands above all: nobody is hidden unless the mark is from the
/// confirmed bridge itself and everybody in the room is known to belong to it.
/// Whatever is missing, odd or forged leads to a room in which everybody is
/// seen.
final class ConversationResolver {
  const ConversationResolver(this._registry);

  final BridgeRegistry _registry;

  /// Null for a room that has nothing to do with a bridge that holds.
  ResolvedRoom? resolve(RoomFacts room) {
    final counting = <BridgeMark>[];
    ConfirmedBridge? bridge;
    for (final mark in room.marks) {
      final by = _registry.madeBy(mark);
      if (by == null) continue;
      // Two bridges in one room: neither of them can speak for it.
      if (bridge != null && !identical(bridge, by)) return null;
      bridge = by;
      counting.add(mark);
    }
    if (bridge == null) return _botChat(room);
    final plain = ResolvedRoom._(bridge);
    final others = room.others;
    if (others == null) return plain;
    final bot = bridge.bot;
    final profile = _registry.profileOf(bridge);
    final people = {
      for (final user in others)
        if (user != bot) user,
    };
    if (!people.every((user) => isGhostOf(profile, bot, user))) return plain;
    final own = _registry.ownOf(bridge).intersection(people);
    // Notes to oneself are a chat with somebody too.
    if (own.length == people.length) own.clear();
    final shown = people.difference(own).toList()..sort();
    if (shown.isEmpty) return plain;
    return ResolvedRoom._(
      bridge,
      hidden: {if (others.contains(bot)) bot, ...own},
      people: {...shown},
      contact: shown.length == 1 && counting.every((mark) => mark.isDirect)
          ? shown.single
          : null,
    );
  }

  /// A chat in which there has never been anybody but the user and the bot. One
  /// that was made by somebody else, or in which others have been, holds words
  /// that the user has to find.
  ResolvedRoom? _botChat(RoomFacts room) {
    if (room.marks.isNotEmpty ||
        room.former.isNotEmpty ||
        room.others?.length != 1) {
      return null;
    }
    final other = room.others!.single;
    for (final known in _registry.bridges) {
      final bridge = known.bridge;
      if (bridge.bot == other &&
          (room.creator == other || room.creator == bridge.account) &&
          _registry.holds(bridge)) {
        return ResolvedRoom._(bridge, isBotChat: true);
      }
    }
    return null;
  }
}

/// Asks the bridge which of its users stand for the accounts of the user
/// themself, and notes them. What it says of anybody else is not taken. Called
/// after a sign-in, where the bridge can look for people. Fails with
/// [BridgeFailure] if the bridge does not answer.
Future<void> learnOwn(
  BridgeRegistry registry,
  BridgeConnector connector,
  Iterable<LoginId> logins,
) async {
  final people = connector.people;
  if (people == null) return;
  for (final login in logins) {
    final person = await people.resolve(login, login.value);
    final user = person?.user;
    if (user == null || person!.id != login.value) continue;
    try {
      await registry.setOwn(connector.bridge.id, user, isOwn: true);
    } on NotConfirmed {
      // It is none of its users, or the bridge has stopped meanwhile.
    }
  }
}
