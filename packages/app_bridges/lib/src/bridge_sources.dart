// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';
import 'room_words.dart';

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
  const BotProfileAnswer(this.existence, {this.name, this.wait});

  final Existence existence;

  /// The display name. Everybody chooses their own.
  final String? name;

  /// With [Existence.limited], how long the server asks to be left alone. Null
  /// if it does not say.
  final Duration? wait;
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
