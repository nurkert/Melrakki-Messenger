// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_registry.dart' show ConfirmedBridge;
import 'bridge_text.dart';
import 'fail_reason.dart';
import 'sign_in.dart';
import 'telephone_number.dart' show numberToSend;

/// Open on purpose: a service nobody has heard of works without an update.
extension type const ServiceId(String value) {}

/// Random, made by the app, never derived from a bot, an address or a service.
extension type const BridgeId(String value) {}

/// What the bridge calls an account at the service.
extension type const LoginId(String value) {}

/// Where an entry of the user lies until it is deleted. A fact about the way
/// to the bridge, shown to the user, not a setting.
enum SecretTrail {
  /// Goes straight to the bridge.
  none,

  /// Lies in an encrypted chat until bot and app have deleted it.
  encryptedChat,

  /// Lies readable on the homeserver until then. Needs consent.
  readableChat,
}

/// What a bridge can do beyond signing in. Strings, so that a bridge can be
/// ahead of the app: unknown ones are ignored.
abstract final class BridgeAbility {
  static const contacts = 'contacts';
  static const search = 'search';
  static const resolveIdentifier = 'resolveIdentifier';
  static const createDm = 'createDm';
  static const createGroup = 'createGroup';
  static const joinByLink = 'joinByLink';
  static const communities = 'communities';

  /// Those of [PeopleSearch].
  static const ofPeople = {contacts, search, resolveIdentifier, createDm};
}

/// What this bridge offers this user right now. What is missing here is not
/// shown: a bridge that does not say that it has something does not have it.
final class BridgeAbilities {
  const BridgeAbilities({
    required this.signInMethods,
    this.actions = const {},
    this.accountNeeded = const {},
  });

  final List<SignInMethod> signInMethods;
  final Set<String> actions;

  /// Actions for which the account has to be named.
  final Set<String> accountNeeded;

  /// Those of [signInMethods] that can be used on this device. [hasWindow] says
  /// whether the app can show the page of this service in a window of its own.
  /// Where it can and the bridge offers a page, that comes before any fields of
  /// the app for name and password.
  List<SignInMethod> waysHere({required bool hasWindow}) {
    bool isPage(SignInMethod method) => method.kind == SignInKind.web;
    final showsPage = hasWindow && signInMethods.any(isPage);
    final here = [
      for (final method in signInMethods)
        if (showsPage ? !method.isWithoutWindow : !isPage(method)) method,
    ];
    if (!showsPage) return here;
    bool isLater(SignInMethod method) =>
        method.kind == SignInKind.password && !method.isForExperts;
    final firstPage = here.indexWhere(isPage);
    final moved = here.take(firstPage).where(isLater).toList();
    return [
      ...here.take(firstPage).where((method) => !isLater(method)),
      here[firstPage],
      ...moved,
      ...here.skip(firstPage + 1),
    ];
  }
}

/// Chooses picture and wording; [other] falls back to the text of the bridge.
enum SignInKind { qr, phone, password, web, token, other }

final class SignInMethod {
  const SignInMethod({
    required this.id,
    required this.kind,
    this.isRecommended = false,
    this.isForExperts = false,
    this.isWithoutWindow = false,
    this.text,
  });

  /// Goes back to the bridge unchanged and means nothing to the app.
  final String id;
  final SignInKind kind;
  final bool isRecommended;
  final bool isForExperts;

  /// Whether it stands in for the page of the service where the app cannot show
  /// that. See [BridgeAbilities.waysHere].
  final bool isWithoutWindow;
  final BridgeText? text;
}

/// What the user can do about the state of an account.
enum LoginHelp {
  /// There is nothing to do.
  nothing,

  /// It comes back by itself.
  wait,
  signIn,

  /// The service wants something in its own app. Signing in again here does not
  /// help and can make it worse.
  openApp,
  unknown,
}

enum LoginState {
  connecting,
  importing,
  connected,
  interrupted,
  signInAgain,
  signedOut,
  unknown;

  /// What helps as long as nothing more is known.
  LoginHelp get help => switch (this) {
    connected => LoginHelp.nothing,
    connecting || importing || interrupted => LoginHelp.wait,
    signInAgain || signedOut => LoginHelp.signIn,
    unknown => LoginHelp.unknown,
  };
}

/// An account at a service to which the bridge is signed in.
final class BridgeLogin {
  const BridgeLogin({
    required this.id,
    required this.name,
    required this.state,
    this._help,
  });

  final LoginId id;
  final BridgeText name;
  final LoginState state;
  final LoginHelp? _help;

  /// The word alone is not enough: a service that waits for an answer in its
  /// app looks like one that has signed the account out.
  LoginHelp get help => _help ?? state.help;
}

final class BridgeStatus {
  const BridgeStatus({
    required this.isReachable,
    required this.logins,
    required this.asOf,
    this.managementChat,
  });

  final bool isReachable;
  final List<BridgeLogin> logins;

  /// Says how old this is where the bridge has to be asked.
  final DateTime asOf;

  /// The chat with the bot, hidden in the list of chats. Null without one.
  final String? managementChat;
}

/// One way of talking to one confirmed bridge. No screen knows which.
abstract interface class BridgeConnector {
  ConfirmedBridge get bridge;
  SecretTrail get secretTrail;

  /// The last value first, then every change.
  Stream<BridgeStatus> get status;
  Future<BridgeAbilities> abilities();

  /// The [BridgeAbilities.actions] as far as they are known, without asking.
  Set<String> get actions;

  /// With [renew] an account signs in again and keeps its chats. If a sign-in
  /// from elsewhere is open, this one fails with [FailReason.busy]; with
  /// [takeOver], to which the user has agreed, it ends that one first.
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  });
  Future<void> signOut(LoginId login);

  /// Answers what the service wants to know of an account that is signed in
  /// already, such as letters to read. Ends with [CheckDone]. Fails with
  /// [FailReason.notFound] if the service wants nothing.
  Future<SignIn> check(LoginId login);

  /// Null where the bridge has no such part.
  PeopleSearch? get people;
  GroupCreation? get groups;
  LinkJoining? get links;
  Communities? get communities;
  Future<void> close();
}

/// Somebody at the service.
final class BridgePerson {
  const BridgePerson({
    required this.id,
    required this.name,
    this.user,
    this.chat,
    this.numbers = const [],
  });

  /// What the bridge calls this person.
  final String id;
  final BridgeText name;

  /// The Matrix ID that stands for this person, if there is one.
  final String? user;

  /// The chat with this person, if there is one already.
  final String? chat;

  /// The telephone numbers that the bridge names, with their countries, as
  /// [numberToSend] writes them.
  final List<String> numbers;
}

/// What of it works stands in [BridgeAbilities.actions]. The rest fails with
/// [FailReason.notSupported].
abstract interface class PeopleSearch {
  Future<List<BridgePerson>> contacts(LoginId login);
  Future<List<BridgePerson>> search(LoginId login, String query);

  /// Null if the service does not know [identifier].
  Future<BridgePerson?> resolve(LoginId login, String identifier);

  /// The ID of the chat, which may exist already. The word of the bridge alone:
  /// only the room itself shows whether it is a chat of this bridge, see
  /// `ConversationResolver`.
  Future<String> startChat(LoginId login, String person);
}

enum GroupName { none, optional, required }

/// What a service asks of a new group.
final class GroupNeeds {
  const GroupNeeds({
    this.minPeople = 1,
    this.name = GroupName.optional,
    this.maxName,
  });

  /// Without oneself.
  final int minPeople;
  final GroupName name;
  final int? maxName;
}

abstract interface class GroupCreation {
  GroupNeeds get needs;

  /// [people] are Matrix IDs of this bridge.
  Future<CreatedGroup> create(
    LoginId login,
    List<String> people, {
    String? name,
  });
}

final class CreatedGroup {
  const CreatedGroup(this.chat, {this.notAdded = const {}});

  /// The ID of the chat.
  final String chat;

  /// Those of the chosen people who are not in it.
  final Set<String> notAdded;
}

abstract interface class LinkJoining {
  bool accepts(String link);

  /// Null if the bridge cannot look before joining.
  Future<BridgeText?> preview(LoginId login, String link);

  /// Returns what the bridge calls it, if it says so.
  Future<BridgeText?> join(LoginId login, String link);
}

final class BridgeCommunity {
  const BridgeCommunity({
    required this.id,
    required this.name,
    required this.isConnected,
  });

  final String id;
  final BridgeText name;
  final bool isConnected;
}

abstract interface class Communities {
  Future<List<BridgeCommunity>> list(LoginId login);
  Future<void> connect(LoginId login, String community);
  Future<void> disconnect(LoginId login, String community);
}

/// Why an action of a bridge came to nothing.
final class BridgeFailure implements Exception {
  const BridgeFailure(this.reason, [this.text, this.chat]);

  final FailReason reason;
  final BridgeText? text;

  /// The room that was made for it, if it may have happened there.
  final String? chat;

  @override
  String toString() => 'BridgeFailure(${reason.name})';
}
