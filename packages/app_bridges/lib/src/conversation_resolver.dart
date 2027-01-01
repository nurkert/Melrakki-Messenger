// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_registry.dart';
import 'connector.dart';
import 'room_words.dart';

/// What is known of a room. All of it is the word of the server, and the marks
/// that of whoever wrote them.
final class RoomFacts {
  const RoomFacts({
    required this.marks,
    required this.others,
    this.known = const {},
    this.count,
    this.former = const {},
    this.creator,
    this.service,
  });

  final List<BridgeMark> marks;

  /// Everybody but the user who is in it or invited. Null if somebody can be
  /// missing here.
  final Set<String>? others;

  /// Where [others] is null: those of them who are known so far.
  final Set<String> known;

  /// How many others the server counts. Null if it does not say so.
  final int? count;

  /// Those who were in it, invited or put out, and are not in [others].
  final Set<String> former;

  /// Who has made it.
  final String? creator;

  final ServiceMembers? service;
}

/// How a room of a confirmed bridge looks.
final class ResolvedRoom {
  const ResolvedRoom._(
    this.bridge, {
    this.hidden = const {},
    this.people = const {},
    this.contact,
    this.isBotChat = false,
    this.likely,
    this.expected = const {},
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

  /// The one person with whom this is a private chat by all that is known,
  /// while not everybody is known yet. Only for how messages look: it hides
  /// nobody, and nothing that is said about encryption or about who can read
  /// may rest on it. See [ConversationResolver].
  final String? likely;

  /// Everybody beside the user whom [likely] has room for. If somebody else
  /// writes or comes, it is over at once. Empty without it.
  final Set<String> expected;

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
      other.likely == likely &&
      _same(other.expected, expected) &&
      _same(other.hidden, hidden) &&
      _same(other.people, people);

  @override
  int get hashCode => Object.hash(
    bridge.id,
    contact,
    isBotChat,
    likely,
    hidden.length,
    people.length,
  );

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
    final counting = _counting(room);
    if (counting == null) return null;
    final (bridge, marks) = counting;
    if (bridge == null) return _botChat(room);
    final plain = ResolvedRoom._(bridge);
    final others = room.others;
    if (others == null) return _likely(room, bridge, marks) ?? plain;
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
    final hidden = {if (others.contains(bot)) bot, ...own};
    // A program that does not say so may have it said by its profile. A group
    // that others have left stays one.
    final isPrivate = marks.every(
      (mark) =>
          mark.isDirect ||
          !mark.saysKind &&
              (profile?.isAlonePrivate ?? false) &&
              room.former.every((user) => user == bot || own.contains(user)),
    );
    return ResolvedRoom._(
      bridge,
      hidden: hidden,
      people: {...shown},
      contact: shown.length == 1 && isPrivate ? shown.single : null,
    );
  }

  /// A room that looks like a private chat before everybody in it is known.
  /// Until then a chat with one person would look like a group, with their name
  /// above each message, and change while somebody reads it.
  ///
  /// The bridge itself has to call it private, one person of it is known, and
  /// the server counts nobody more than them, the bot and the user at the
  /// service. So whoever is not known is seen by being counted. Null if
  /// anything speaks against it: then everybody is named.
  ResolvedRoom? _likely(
    RoomFacts room,
    ConfirmedBridge bridge,
    List<BridgeMark> marks,
  ) {
    final count = room.count;
    if (count == null || !marks.every((mark) => mark.isDirect)) return null;
    final bot = bridge.bot;
    final profile = _registry.profileOf(bridge);
    final people = room.known.difference({bot});
    if (!people.every((user) => isGhostOf(profile, bot, user))) return null;
    final own = {
      ..._registry.ownOf(bridge).intersection(people),
      // Only the word of the bot, as in [ownIn]. It makes nobody the user here,
      // it only says that this one is expected.
      if (room.service
          case ServiceMembers(
            :final sender,
            users: [final first, final second, ...],
          )
          when sender == bot && second == bot && isGhostOf(profile, bot, first))
        first,
    };
    final others = people.difference(own);
    if (others.length != 1) return null;
    final expected = {bot, ...others, ...own};
    // Some bridges make private chats without their bot. Whoever is counted in
    // its place would be a stranger.
    final isBotHere =
        room.known.contains(bot) ||
        room.creator == bot ||
        marks.any((mark) => mark.sender == bot);
    return count > expected.length - (isBotHere ? 0 : 1)
        ? null
        : ResolvedRoom._(bridge, likely: others.single, expected: expected);
  }

  /// The bridge that made [room], without one if none did, and its marks. Null
  /// where two of them meet: neither can speak for the room.
  (ConfirmedBridge?, List<BridgeMark>)? _counting(RoomFacts room) {
    final marks = <BridgeMark>[];
    ConfirmedBridge? bridge;
    for (final mark in room.marks) {
      final by = _registry.madeBy(mark);
      if (by == null) continue;
      if (bridge != null && !identical(bridge, by)) return null;
      bridge = by;
      marks.add(mark);
    }
    return (bridge, marks);
  }

  /// Who in [room] is the user themself at the service, by the word of the
  /// bridge. Null if it does not say so beyond doubt.
  ///
  /// The framework of the mautrix bridges makes a private chat for one account
  /// with the service members "the user at the service, then the bot". Later it
  /// adds others behind these, such as the assistant of a service that writes
  /// there, who is not the user. And nobody else may ever have been in the
  /// room: whoever uses the same bridge could invite somebody into a chat of
  /// their own and leave, and would be taken for them.
  (ConfirmedBridge, String)? ownIn(RoomFacts room) {
    final (bridge, marks) = _counting(room) ?? (null, const <BridgeMark>[]);
    if (bridge == null) return null;
    final bot = bridge.bot;
    final profile = _registry.profileOf(bridge);
    bool isOfBridge(String user) =>
        user == bot || isGhostOf(profile, bot, user);
    return switch (room) {
      RoomFacts(
        :final others?,
        :final former,
        :final creator,
        service: ServiceMembers(
          :final sender,
          users: [final own, final second, ...],
        ),
      )
          when sender == bot &&
              second == bot &&
              creator == bot &&
              others.contains(own) &&
              isGhostOf(profile, bot, own) &&
              marks.every((m) => m.sender == bot && m.account != null) &&
              others.every(isOfBridge) &&
              former.every(isOfBridge) =>
        (bridge, own),
      _ => null,
    };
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
/// themself, and notes them. What it says of anybody else is not taken, and so
/// nothing where the account has another ID than the person, as at WhatsApp:
/// there [ConversationResolver.ownIn] tells it. Called after a sign-in, where
/// the bridge can look for people. Fails with [BridgeFailure] if the bridge
/// does not answer.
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
    await registry.learnOwn(connector.bridge.id, {user});
  }
}
