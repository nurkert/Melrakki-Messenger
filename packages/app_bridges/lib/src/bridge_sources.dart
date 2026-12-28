// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';
import 'conversation_resolver.dart';

/// What a room says about the bridge that made it. A claim of [sender]: anybody
/// who may change a room can write one, also with the name of a real bot in it.
final class BridgeMark {
  const BridgeMark._(
    this.sender,
    this.bot,
    this.protocol,
    this.name, {
    required this.isDirect,
    this.isAccountSpace = false,
    this.account,
  });

  /// The user who wrote it, by the word of the server.
  final String sender;

  /// The bot that it names.
  final String bot;

  /// How the bridge calls its service.
  final String protocol;

  /// The same for people, from whoever wrote it.
  final BridgeText? name;

  /// Whether it calls the room a chat with one person. The older word for that
  /// also stands at groups, so whoever uses this has to count the people.
  final bool isDirect;

  /// Whether it calls the room a collection of all chats of one account of the
  /// user at the service.
  final bool isAccountSpace;

  /// At a private chat, to which account at the service it belongs. Null where
  /// only the older word calls it private.
  final String? account;

  /// Null if a part that is needed is missing or could hide something.
  static BridgeMark? of({
    required Object? sender,
    required Object? bot,
    required Object? protocol,
    Object? name,
    Object? type,
    Object? olderType,
    Object? account,
  }) {
    if (sender is! String ||
        bot is! String ||
        protocol is! String ||
        protocol.isEmpty ||
        protocol.length > maxProtocol ||
        !isVisibleLine(protocol)) {
      return null;
    }
    final text = name is String ? BridgeText(name, max: 40) : null;
    return BridgeMark._(
      sender,
      bot,
      protocol,
      text == null || text.isEmpty ? null : text,
      // The older word counts only where the newer one is missing altogether.
      isDirect: (type ?? olderType) == 'dm',
      isAccountSpace: type == 'personal_filtering_space',
      account:
          type == 'dm' &&
              account is String &&
              account.isNotEmpty &&
              account.length <= maxAccount
          ? account
          : null,
    );
  }

  /// From the [content] of a state event of one of the [types].
  static BridgeMark? read(String sender, Map<Object?, Object?> content) =>
      switch (content) {
        {'bridgebot': final bot, 'protocol': final Map<Object?, Object?> of} =>
          BridgeMark.of(
            sender: sender,
            bot: bot,
            protocol: of['id'],
            name: of['displayname'],
            type: content[typeKey],
            olderType: content[olderTypeKey],
            account: switch (content['channel']) {
              final Map<Object?, Object?> channel => channel[accountKey],
              _ => null,
            },
          ),
        _ => null,
      };

  static const types = {'m.bridge', 'uk.half-shot.bridge'};
  static const typeKey = 'com.beeper.room_type.v2';
  static const olderTypeKey = 'com.beeper.room_type';

  /// Stands in the part about the chat, `channel`.
  static const accountKey = 'fi.mau.receiver';
  static const maxProtocol = 100;
  static const maxAccount = 200;
}

/// What the account of the user is called for which a bridge has made the
/// collection [room], or null. The framework of the mautrix bridges calls that
/// "WhatsApp (+1 555 0100)". Only for showing it: it is the word of the bot.
BridgeText? accountIn(MarkedRoom room, String bot) {
  final (sender, name) = room.spaceName ?? ('', '');
  if (sender != bot ||
      !room.marks.any((m) => m.isAccountSpace && m.sender == bot)) {
    return null;
  }
  final start = name.indexOf('(');
  if (start < 0 || !name.endsWith(')')) return null;
  final text = BridgeText(name.substring(start + 1, name.length - 1), max: 60);
  return text.isEmpty ? null : text;
}

/// Whom a room calls its service members: a claim of [sender] as well. Alone it
/// hides nobody. See [ConversationResolver.ownIn].
final class ServiceMembers {
  const ServiceMembers(this.sender, this.users);

  final String sender;

  /// In the order in which they stand there. The first two are enough.
  final List<String> users;

  static const type = 'io.element.functional_members';
  static const usersKey = 'service_members';
}

/// A room that the user is in and that has a mark.
final class MarkedRoom {
  const MarkedRoom({
    required this.id,
    required this.marks,
    this.others,
    this.spaceName,
  });

  final String id;
  final List<BridgeMark> marks;

  /// Everybody else who is in it or invited, as far as this device was told.
  /// Null if it knows that somebody is missing. Good for counting, but before
  /// anything is sent the server has to be asked.
  final Set<String>? others;

  /// Set if it is no chat but a collection of them: what it is called, and who
  /// has called it that. See [accountIn].
  final (String sender, String name)? spaceName;

  bool get isSpace => spaceName != null;
}

/// What the server says about the profile of somebody.
enum Existence {
  there,

  /// The own server says that there is nobody of that name.
  missing,

  /// It did not say. Never to be taken for [missing].
  unknown,

  /// It wants no more questions for now.
  limited,
}

final class BotProfileAnswer {
  const BotProfileAnswer(this.existence, {this.name});

  final Existence existence;

  /// The display name. Everybody chooses their own.
  final String? name;
}

/// To whom a name on the own server belongs.
enum NameState {
  /// To an application service. Nobody else can register it.
  reserved,

  /// To an account like any other.
  ordinary,

  /// To nobody. Anybody who can register could take it.
  free,
  unknown,

  /// The server answers no such question, so there is no use in going on. That
  /// is usual where nobody can register.
  refused,

  /// It wants no more questions for now.
  limited,
}

/// The encryption identity of a bot, as the server names it.
final class BotIdentity {
  const BotIdentity(this.key, {this.isChanged = false});

  /// Null if it has none.
  final String? key;

  /// Whether this device knew another one of the same user before.
  final bool isChanged;
}

/// Something that can concern a confirmed bridge: marks that have just come,
/// and perhaps another identity of somebody.
final class BridgeNews {
  const BridgeNews([this.marks = const []]);

  final List<BridgeMark> marks;
}

/// What can be learned about bots without writing to anybody. It can only read,
/// but for [acceptIdentity], which changes something on this device alone.
///
/// Whoever implements it knows Matrix; what uses it does not. Every answer can
/// fail, be late or never come.
abstract interface class BridgeSources {
  /// The full Matrix ID of the user.
  String get account;

  /// The rooms with a mark that the user is in, but none to which they are only
  /// invited. Asks nobody.
  Future<List<MarkedRoom>> markedRooms();

  /// Who is alone with the user in a room that both have joined. Asks nobody.
  Future<Set<String>> privateContacts();

  /// Asks the own server, which asks that of [user] if it is another one.
  Future<BotProfileAnswer> profileOf(String user);

  /// Asks the own server about [name], without its `@` and the server.
  Future<NameState> nameState(String name);

  /// Asks for the identities of [users]. Without those it learned nothing of.
  Future<Map<String, BotIdentity>> askIdentities(Set<String> users);

  /// The identity of [user] as this device knows it at this moment. Null if it
  /// knows of none.
  BotIdentity? identityOf(String user);

  /// Makes [identity] the known one of [user], to which they have agreed. Fails
  /// if it is not the present one.
  Future<void> acceptIdentity(String user, String identity);

  /// Never carries an error. Ends with the session.
  Stream<BridgeNews> get news;
}

/// A confirmed bridge as it is stored. Only the registry writes these.
final class StoredBridge {
  const StoredBridge({
    required this.id,
    required this.bot,
    required this.service,
    required this.confirmedAt,
    required this.isForNewChats,
    required this.shown,
    this.identity,
    this.stop,
  });

  final String id;
  final String bot;
  final String service;
  final DateTime confirmedAt;
  final bool isForNewChats;

  /// The encryption identity of the bot that counts.
  final String? identity;

  /// What the user saw when they confirmed it, as JSON.
  final String shown;

  /// What has changed since then, as JSON.
  final String? stop;
}

/// The encrypted place of the confirmed bridges of one account.
abstract interface class BridgeRecords {
  /// A new random ID, from the library that makes them for everything else.
  String newBridgeId();

  Future<List<StoredBridge>> readBridges();

  /// Stores [saved] and deletes [removed], all or nothing.
  Future<void> writeBridges(List<StoredBridge> saved, {String? removed});
}
