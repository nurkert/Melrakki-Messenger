// SPDX-License-Identifier: AGPL-3.0-or-later
import 'chat.dart';
import 'values.dart';

/// What speaks against showing the chats of a service without a closer look.
/// Each has its own words on the page about it.
enum ServiceDoubt {
  /// Another server runs it.
  otherServer,

  /// It has made no chat for the user, so nothing shows what it is.
  noChats,

  /// Its bot does not have the name that such a bot usually has, and the server
  /// does not vouch for it either.
  unusualName,

  /// The server says that its bot is an account like any other.
  ordinaryAccount,

  /// The server did not say whose name that is, though it could have.
  notChecked,

  /// The server answers no questions about names, and there is no chat either
  /// that would say more.
  notSaid,

  /// There is another one for the same service.
  several,

  /// It speaks for other services as well, see [FoundService.otherNames].
  otherService,

  /// Its encryption identity is not the one that this device knew.
  otherIdentity,

  /// Nothing that came with the app describes it.
  unknownService,
}

/// A connection to another service that was found on the server of the user. It
/// is a guess until they have said yes. All words about it are cleaned.
final class FoundService {
  FoundService({
    required this.id,
    required this.service,
    required this.name,
    required this.bot,
    this.isReserved = false,
    this.isUsual = false,
    this.isTyped = false,
    Set<ServiceDoubt> doubts = const {},
    Set<String> otherNames = const {},
    this.chats,
    this.isAtLeast = false,
    List<String> accounts = const [],
  }) : doubts = Set.unmodifiable(doubts),
       otherNames = Set.unmodifiable(otherNames),
       accounts = List.unmodifiable(accounts);

  /// The same for the same bot and service, also after a restart.
  final String id;

  /// What the service is called in the data, see `ChatBridge.service`.
  final String service;

  /// What people call it.
  final String name;

  /// The full ID of the account that speaks for it.
  final String bot;

  /// Whether the server itself says that nobody else can have this name.
  final bool isReserved;

  /// Whether it has the usual name of such a bot, on the server of the user.
  final bool isUsual;

  /// Whether the user has typed its ID.
  final bool isTyped;

  /// Empty only where everything speaks for it.
  final Set<ServiceDoubt> doubts;

  /// In its own words, with [ServiceDoubt.otherService].
  final Set<String> otherNames;

  /// How many chats it has made, only those in which everybody belongs to it.
  /// Null if nobody can tell.
  final int? chats;

  /// Whether there are more than [chats].
  final bool isAtLeast;

  /// What the accounts of the user there are called, as far as the chats say it.
  final List<String> accounts;

  /// Whether it may be chosen in advance.
  bool get isSure => doubts.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is FoundService &&
      other.id == id &&
      other.name == name &&
      other.isReserved == isReserved &&
      other.chats == chats &&
      other.isAtLeast == isAtLeast &&
      _same(other.doubts, doubts) &&
      _same(other.otherNames, otherNames) &&
      sameItems(other.accounts, accounts);

  @override
  int get hashCode => Object.hash(id, name, chats, doubts.length);

  static bool _same<T>(Set<T> a, Set<T> b) =>
      a.length == b.length && a.containsAll(b);
}

/// Why nothing of a service counts any more until the user has looked at it.
/// Its chats show everybody meanwhile.
final class ServiceStop {
  ServiceStop({
    this.hasOtherIdentity = false,
    this.hasIdentity = true,
    this.hasOtherDescription = false,
    Set<String> otherNames = const {},
    Set<ServiceDoubt> doubts = const {},
    this.isProposal = false,
    this.isUnchecked = false,
    this.isTold = false,
    this.isNew = false,
  }) : otherNames = Set.unmodifiable(otherNames),
       doubts = Set.unmodifiable(doubts);

  /// Its bot has another encryption identity than before.
  final bool hasOtherIdentity;

  /// With [hasOtherIdentity], whether it has one at all now.
  final bool hasIdentity;

  /// What was added to describe it is gone or not the same any more.
  final bool hasOtherDescription;

  /// Other services for which it speaks now, in its own words.
  final Set<String> otherNames;

  /// What speaks against it here, and was not said where the user said yes.
  final Set<ServiceDoubt> doubts;

  /// The user has said yes on another device, and this one has not found the
  /// same.
  final bool isProposal;

  /// With [isProposal], that nobody could say yet whether it is the same.
  final bool isUnchecked;

  /// Another device of the user has stopped it.
  final bool isTold;

  /// The user has said yes only on another device, never on this one.
  final bool isNew;

  /// Whether it only waits for the user here: nobody has stopped it, and it was
  /// not found to be another one.
  bool get isOnlyNew =>
      isNew &&
      !isProposal &&
      !isTold &&
      !hasOtherIdentity &&
      !hasOtherDescription &&
      otherNames.isEmpty;

  /// Whether nothing is wrong with it, so that nobody has to be warned.
  bool get isQuiet => isUnchecked || isOnlyNew;
}

/// A service whose chats the user has chosen to see like all others.
final class ShownService {
  const ShownService({
    required this.id,
    required this.service,
    required this.name,
    required this.bot,
    this.canSignIn = false,
    this.hasAccounts = false,
    this.accounts = const [],
    this.stop,
  });

  final String id;
  final String service;
  final String name;
  final String bot;

  /// Whether there is a way to sign in to it with this app.
  final bool canSignIn;

  /// Whether the accounts of the user there can be looked at and signed out
  /// here.
  final bool hasAccounts;

  /// What the accounts of the user there are called, as far as the chats say
  /// it. Empty until somebody has looked.
  final List<String> accounts;

  /// Null while all is well.
  final ServiceStop? stop;
}

/// A service has signed out an account of the user, so nothing comes from there
/// any more. The bot of its bridge says so in the chat with it.
final class SignedOutService {
  const SignedOutService({
    required this.id,
    required this.service,
    required this.name,
    required this.account,
    required this.login,
    required this.chatId,
  });

  /// See [ShownService.id].
  final String id;

  /// See [FoundService.service].
  final String service;
  final String name;

  /// What the account is called. Null if that is not known.
  final String? account;

  /// Which account it is, in the words of the bridge. Not to be shown.
  final String login;

  /// The chat in which it was said, see `ChatAccount.chatsWithBots`.
  final String chatId;
}

/// The bot of a bridge has written something that cannot be read on this device,
/// so nobody knows whether an account is still signed in. The chat with it is
/// hidden, so the user has to hear of that.
final class UnreadableService {
  const UnreadableService({
    required this.id,
    required this.service,
    required this.name,
    required this.chatId,
  });

  /// See [ShownService.id].
  final String id;

  /// See [FoundService.service].
  final String service;
  final String name;

  /// The chat in which it stands, see `ChatAccount.chatsWithBots`.
  final String chatId;
}

/// The accounts of the user at one service that are signed out there, whether or
/// not the user was told.
final class AccountsOut {
  AccountsOut(
    Set<String> accounts, {
    required this.isAll,
    Map<String, DateTime> since = const {},
  }) : accounts = Set.unmodifiable(accounts),
       since = Map.unmodifiable(since);

  /// See `ChatBridge.account`. An empty one stands for an account of which
  /// nothing but its end is known.
  final Set<String> accounts;

  /// When it was last said of each of them, by the clock of the server.
  final Map<String, DateTime> since;

  /// Whether no other account is known there.
  final bool isAll;
}

/// All that is known about connections to other services at one moment.
final class ServicesNow {
  ServicesNow({
    Set<String> unanswered = const {},
    List<FoundService>? found,
    List<FoundService>? byName,
    this.typed,
    this.isLooking = false,
    this.isSearching = false,
    this.isSearchOpen = false,
    List<ShownService> shown = const [],
    List<SignedOutService> signedOut = const [],
    List<UnreadableService> unreadable = const [],
    Map<String, AccountsOut> out = const {},
    Map<String, Map<String, DateTime>> signedIn = const {},
    this.isSure = true,
    this.arriving = 0,
    List<String> missing = const [],
  }) : unanswered = Set.unmodifiable(unanswered),
       found = found == null ? null : List.unmodifiable(found),
       byName = byName == null ? null : List.unmodifiable(byName),
       shown = List.unmodifiable(shown),
       signedOut = List.unmodifiable(signedOut),
       unreadable = List.unmodifiable(unreadable),
       out = Map.unmodifiable(out),
       signedIn = Map.unmodifiable(signedIn),
       missing = List.unmodifiable(missing);

  /// The IDs of those that have made chats here and that the user has not
  /// chosen. Nobody was asked about them: anybody can cause such an entry, so
  /// this is only a reason for [ChatServices.look].
  final Set<String> unanswered;

  /// What came of looking at them. Null until somebody has asked for it.
  final List<FoundService>? found;
  final bool isLooking;

  /// What [ChatServices.search] has found besides, by its name alone. Null until
  /// the user has asked for it.
  final List<FoundService>? byName;

  /// The last one that [ChatServices.typed] has found, as it is by now.
  final FoundService? typed;
  final bool isSearching;

  /// Whether the server did not answer everything, so that more can be there.
  final bool isSearchOpen;

  /// Oldest first.
  final List<ShownService> shown;

  /// What the user has not been told yet, or has not put away.
  final List<SignedOutService> signedOut;

  /// The same. Only those whose key had time to come, and after which nothing
  /// shows that the account still works.
  final List<UnreadableService> unreadable;

  /// By [ShownService.id]. Only what the bot of a connection that holds has
  /// said.
  final Map<String, AccountsOut> out;

  /// The accounts of which it is known that they are signed in, by
  /// [ShownService.id], with the time at which that was last heard. An account
  /// that is in neither of the two is one of which nobody has said anything.
  final Map<String, Map<String, DateTime>> signedIn;

  /// Whether [shown] is what the user has chosen. After a start it is empty for
  /// a moment.
  final bool isSure;

  /// Whether nothing comes through [bridge] into its chat, because the account
  /// to which the chat belongs is signed out.
  bool isOut(ChatBridge bridge) => switch (out[bridge.id]) {
    null => false,
    final gone =>
      bridge.account == null
          ? gone.isAll
          : gone.accounts.contains(bridge.account),
  };

  /// What the services are called that this app knows and of which there is no
  /// sign on the server of the user. Empty until somebody has looked.
  final List<String> missing;

  /// How many chats of these services are still to be added.
  final int arriving;

  /// Those that do not hold.
  Iterable<ShownService> get stopped => shown.where((one) => one.stop != null);
}

enum ServiceProblem {
  /// Something is not any more as it was shown.
  changed,

  /// Nobody could say what the identity of its bot is now.
  noAnswer,

  /// It could not be done.
  failed,
}

/// Why an ID that the user has typed leads no further.
enum AddressProblem {
  /// It is no full Matrix ID.
  notAnAddress,

  /// It is the ID of the user.
  own,

  /// The user has said yes to it already.
  known,

  /// The server of the user says that there is nobody of that name.
  notThere,

  /// Its name does not tell which service it is for, so the user has to say it.
  whichService,

  /// It could not be done.
  failed,
}

/// What came of looking at an ID that the user has typed: either [found] or
/// [problem].
final class TypedAddress {
  const TypedAddress(FoundService this.found)
    : problem = null,
      services = const {};
  const TypedAddress.not(
    AddressProblem this.problem, {
    this.services = const {},
  }) : found = null;

  final FoundService? found;
  final AddressProblem? problem;

  /// With [AddressProblem.whichService], the names of those that could be meant,
  /// by [FoundService.service].
  final Map<String, String> services;
}

/// The services to which the server of the user is connected, and which of them
/// the user wants to see like all other chats. Nothing here writes to a bot.
abstract interface class ChatServices {
  ServicesNow get now;
  Stream<ServicesNow> get changes;

  /// Looks closer at [ServicesNow.unanswered], which asks the server. Ends in
  /// time and never fails.
  Future<void> look();

  /// Asks the server once for each usual name of such a bot. Only when the user
  /// wants it. Ends in time and never fails.
  Future<void> search();

  /// Asks for the bot with the full ID [address], which the user has typed. It is
  /// for [service], see [FoundService.service], if its name does not say that.
  /// Never fails.
  Future<TypedAddress> typed(String address, {String? service});

  /// The user has seen [service] with all of its doubts and says yes. Counts at
  /// once for all chats. Null if it worked.
  Future<ServiceProblem?> show(FoundService service);

  /// The user has seen the [ShownService.stop] of [service] and says yes to it
  /// as it is now. That also answers every question about the identity of its
  /// bot in single chats.
  Future<ServiceProblem?> showAgain(ShownService service);

  /// Takes the yes back. The chats stay and show everybody again.
  Future<ServiceProblem?> stopShowing(String id);

  /// The user was told of [service]. It is not said again before the account
  /// was in between.
  Future<void> dismiss(SignedOutService service);

  /// The user was told of [service]. It is said again only for a later message.
  Future<void> dismissUnreadable(UnreadableService service);
}
