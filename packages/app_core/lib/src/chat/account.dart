// SPDX-License-Identifier: AGPL-3.0-or-later
import '../lanes/lane.dart';
import '../notices/news.dart';
import '../search/message_search.dart';
import '../sharing/state_sharing.dart';
import 'browser_sign_in.dart';
import 'chat.dart';
import 'chat_services.dart';
import 'chat_settings.dart';
import 'directory.dart';
import 'draft.dart';
import 'joined_people.dart';
import 'kept_chats.dart';
import 'own_identity.dart';
import 'pins.dart';
import 'profile_pictures.dart';
import 'scheduled.dart';
import 'sign_up.dart';
import 'timeline.dart';

enum SignInMethod { password, browser }

/// A server that answered, and the ways to sign in that it offers.
final class ServerInfo {
  ServerInfo(
    this.address,
    Set<SignInMethod> methods, {
    this.usesOAuth = false,
    String? name,
  }) : methods = Set.unmodifiable(methods),
       name = name ?? address.authority;

  /// What people call it, such as `example.org`. Their accounts end with it.
  final String name;

  /// Where it answers. What somebody types goes there and nowhere else.
  final Uri address;
  final Set<SignInMethod> methods;

  /// Whether [SignInMethod.browser] is the way with a proof of who asked, and
  /// not the older one. A sign-in never falls back from it.
  final bool usesOAuth;

  /// Whether it answers at an address that does not belong to its [name], so
  /// that somebody can see where their password goes.
  bool get answersElsewhere {
    final host = Uri.tryParse('https://$name')?.host ?? '';
    return address.host != host && !address.host.endsWith('.$host');
  }
}

/// Who is signed in, and where.
final class AccountIdentity {
  const AccountIdentity({required this.userId, required this.server});

  final String userId;
  final Uri server;
}

enum AccountState {
  signedOut,

  /// Signed in, not in step with the server yet.
  connecting,
  online,
  offline,

  /// The server wants the user to sign in again, with the password or in the
  /// browser. Nothing is lost.
  passwordNeeded,

  /// The server ended the session. Keys are gone and the messages hidden;
  /// they are deleted by [ChatAccount.deleteEndedData] or after seven days. On
  /// a workplace device they are gone already.
  ended,
}

enum AccountFailure {
  invalidServer,

  /// Plain HTTP or a certificate that does not hold.
  insecureConnection,

  /// The server did not answer. What was asked may have happened all the same.
  unreachable,

  /// Needs a connection, and there is none. Nothing was asked and nothing has
  /// changed.
  offline,
  wrongCredentials,
  tooManyAttempts,

  /// The encryption library is missing. Nothing is sent without it.
  encryptionUnavailable,

  /// Stored data could not be opened. It was left as it is.
  startFailed,

  /// The clock of a workplace device has gone ahead by so much that it is taken
  /// for wrong, and the server could not be asked. Nothing was deleted.
  clockDoubtful,

  /// Signing out now would lose messages that nobody else can open again.
  keysNotBackedUp,

  /// Something in the chat was not sent, see [KeptChats.remove].
  unsentMessages,

  /// Somebody in the chat has a new identity that is not confirmed yet.
  identityChanged,

  /// Not possible in the current [AccountState].
  wrongState,

  /// Not the recovery key or passphrase of this account.
  wrongRecoveryKey,

  /// The key is right, but the server names an identity it does not belong to.
  identityMismatch,

  /// The account has an identity by now, perhaps from another device.
  identityExists,

  /// The user did not approve it.
  cancelled,

  /// The answer of the browser came too late, or belongs to nothing here.
  signInExpired,
  refused,
  unexpected,
}

/// More about [AccountFailure.refused], where it is known.
enum RefusalReason {
  /// No such person, chat or address, or nobody who knows it answered.
  notFound,

  /// The user may not do this. Joining: not without an invitation, or banned.
  notAllowed,

  /// Something entered cannot be an ID, an address or a name.
  invalidInput,
  tooLong,

  /// The time that was chosen for it is over.
  timePassed,

  /// Too many messages go out in the same minute.
  timeTaken,

  /// The server keeps no more messages for later.
  tooManyWaiting,
  addressTaken,

  /// The server left out the encryption of a new chat. It exists, and nothing
  /// is sent there.
  notEncrypted,

  /// The server or this version cannot do it.
  notSupported,

  /// The user name belongs to another server than the one that was asked. The
  /// password was not sent.
  otherServer,

  /// The server has locked or closed the account.
  accountLocked,

  /// The server takes no password from an app, or none for this account.
  passwordNotTaken,

  /// While an account is made, see [SignUp].
  nameTaken,

  /// The server does not allow this user name.
  nameNotAllowed,
  weakPassword,
  wrongCode,
  mailTaken,

  /// Not an address, or not one that the server takes.
  mailNotAllowed,

  /// Nobody has opened the link in the mail yet.
  mailNotConfirmed,

  /// The account is there, and somebody has to approve it first.
  awaitsApproval,
}

/// Carries no text of the cause, which could contain messages or tokens.
final class AccountException implements Exception {
  const AccountException(this.failure, [this.reason, this.wait]);

  const AccountException.refused(RefusalReason this.reason)
    : failure = AccountFailure.refused,
      wait = null;

  final AccountFailure failure;
  final RefusalReason? reason;

  /// How long the server asks to wait, with [AccountFailure.tooManyAttempts].
  /// Null if it does not say.
  final Duration? wait;

  @override
  String toString() =>
      'AccountException(${[failure.name, ?reason?.name].join(', ')})';
}

/// One account for chats. Its methods throw only [AccountException].
abstract interface class ChatAccount {
  AccountState get state;
  Stream<AccountState> get states;

  /// Null while signed out.
  AccountIdentity? get identity;

  /// The public key of the own identity, which others compare. Null without
  /// one, or while this device is not confirmed.
  String? get identityKey;

  OwnIdentity get ownIdentity;

  /// The pictures of people and chats, and the one of the user.
  ProfilePictures get pictures;

  /// Which chats this device may have. Null on a device of the user's own,
  /// which has all of them.
  KeptChats? get keptChats;

  /// Newest activity first.
  List<Chat> get chats;
  Stream<List<Chat>> get chatUpdates;

  /// Who of [chats] is the same person, as the user has said.
  PeopleJoins get joins;

  /// Whether chats of confirmed bridges look like chats with the people at the
  /// service. Otherwise everybody in them is shown, the bot too. True at first,
  /// for this device alone and until the account closes. Counts at once.
  bool get hidesBots;
  set hidesBots(bool value);

  /// The chats that are only for talking to the bot of a bridge. They are not
  /// among [chats], and nothing tells of what is written there. They change
  /// together with those. Empty without [hidesBots]: then they are listed.
  List<Chat> get chatsWithBots;

  /// Notes that [userId], whom the bridge of [chatId] has made, is the user
  /// themself at that service, or takes it back. It holds for all chats of the
  /// bridge, on this device.
  Future<void> setOwnAtService(
    String chatId,
    String userId, {
    required bool isOwn,
  });

  /// The services to which the server is connected.
  ChatServices get services;

  /// What comes from the server, for notices.
  Stream<AccountNews> get news;

  /// Finds the server for a name such as `example.org` or an address.
  Future<ServerInfo> findServer(String name);

  /// Signs in with a password, which goes to [server] once and is kept nowhere.
  /// [user] is a user name, a whole ID or an email address. An ID of another
  /// server fails with [RefusalReason.otherServer] before anything is sent.
  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  });

  /// How the session can be continued in [AccountState.passwordNeeded].
  Future<ServerInfo> ownServer();

  /// Continues the session in [AccountState.passwordNeeded].
  Future<void> continueSession(String password);

  /// Asks what [server] wants for a new account. Null if it lets no app make
  /// one, or wants something that this app does not know. Nothing exists on the
  /// server before [SignUp.create].
  Future<SignUp?> beginSignUp(ServerInfo server);

  /// An account that was being made when the app was locked or ended. Null
  /// after a day, and once somebody has signed in.
  BegunSignUp? get begunSignUp;

  /// Goes on with [begunSignUp]. Null as for [beginSignUp].
  Future<SignUp?> resumeSignUp();
  Future<void> forgetSignUp();

  /// Goes on with [signUp], which began before the app was left and this account
  /// opened again. Asks nobody. Null if it belongs to something else.
  SignUp? continueSignUp(SignUp signUp);

  /// Begins a sign-in on a page of [server], which leads back to [returnTo].
  /// While somebody is signed in it continues their session, and [server] has
  /// to be the own one. It takes the place of an earlier one.
  ///
  /// With [isNewAccount] the page is the one for a new account, if the server
  /// has one.
  Future<BrowserSignIn> beginInBrowser(
    ServerInfo server, {
    required Uri returnTo,
    required AppIntroduction app,
    bool isNewAccount = false,
  });

  /// The one that waits for its answer, also after a restart.
  BrowserSignIn? get browserSignIn;

  /// Signs in with the address that the page led back to. It works once,
  /// whatever comes of it.
  Future<void> finishInBrowser(Uri answer);

  Future<void> cancelInBrowser();

  /// Whether the server has a page for devices, password and identity, however
  /// this session was begun.
  bool get hasAccountPage;

  /// The address of that page, as the server names it now.
  Future<Uri> accountPage();

  /// Ends the session on the server, then deletes everything of this account
  /// here. Fails with [AccountFailure.keysNotBackedUp] unless [loseKeys].
  ///
  /// What this device has scheduled goes out all the same if the server has it.
  /// With [cancelsScheduled] the server is asked to cancel it first, and as
  /// long as it has not said so this fails with [AccountFailure.unreachable]
  /// and nobody is signed out.
  Future<void> signOut({bool loseKeys = false, bool cancelsScheduled = false});

  /// Deletes what is left in [AccountState.ended].
  Future<void> deleteEndedData();

  /// Creates an encrypted chat and returns its ID. With one person and no
  /// [name] it is a direct chat. With a slow connection the ID can come before
  /// the chat is in [chats].
  Future<String> createChat(List<String> userIds, {String? name});

  Future<ChatTimeline> openTimeline(String chatId);

  /// Finds messages that are on this device.
  MessageSearch get search;

  /// What goes out later, in all chats.
  ScheduledMessages get scheduled;

  /// Finds people and chats, and holds the invitations.
  ChatDirectory get directory;

  Future<ChatSettings> openSettings(String chatId);

  /// Leaves a chat for good and deletes it here and from the server's list.
  /// Its open timelines and settings close. Others keep what was written.
  ///
  /// What is scheduled there is cancelled. Unless [losesScheduled] this fails
  /// with [AccountFailure.unsentMessages] if there is something, whichever
  /// device it is from, and nothing has happened.
  Future<void> leave(String chatId, {bool losesScheduled = false});

  /// Whether a bridge has marked the chat, or somebody who says to be one: the
  /// user need not have confirmed it. What is done there can then also count at
  /// the other service, as that server has set it up, and nobody can tell here.
  Future<bool> isFromBridge(String chatId);

  /// About which messages of a chat the user is told, on all devices. The
  /// server knows it. Needs a connection.
  Future<void> setNotices(String chatId, ChatNotices notices);

  /// IDs of the people of whom nothing is shown.
  Set<String> get ignoredPeople;
  Stream<Set<String>> get ignoredUpdates;

  /// Hides the messages and invitations of a person on all devices. They are
  /// not told, but the server knows it. The chats with them stay. Needs a
  /// connection.
  Future<void> ignore(String userId);

  /// Shows a person again, also what they wrote in the meantime.
  Future<void> stopIgnoring(String userId);

  /// Marks a chat as read up to [messageId], or all of it. Nothing moves back.
  /// Kept while offline and sent later.
  ///
  /// The own devices always learn it, and so does the server. The others in
  /// the chat are told only with [tellOthers].
  ///
  /// [lanes] takes the place of [messageId] when only some lanes were on
  /// screen: the newest message that was seen of each, by [Message.threadId].
  /// The others stay unread, for the server too. One that knows no lanes is told
  /// nothing until all of them are read together. Fails if a message stands in
  /// another lane than it is named for, and then nothing is read.
  Future<void> markRead(
    String chatId, {
    String? messageId,
    Map<String?, String>? lanes,
    required bool tellOthers,
  });

  /// Marks a chat as unread for the own devices. [markRead] ends it.
  Future<void> markUnread(String chatId);

  /// Puts a chat aside, or back into the list, for all devices of the user. It
  /// is the mark that other Matrix apps call low priority, so the server can
  /// read it. A service that the chat comes from hears nothing of it.
  Future<void> setQuiet(String chatId, {required bool isQuiet});

  /// The numbers of the chats that the user keeps at [place], also of those
  /// that are not on this device yet.
  PinOrder orderAt(KeptPlace place);

  /// Keeps chats at [place] with these [numbers], which [PinOrder.place] gives,
  /// and nowhere else. Also moves them there. The list changes at once.
  ///
  /// The server never learns which chats are at the top, see [sharing]. Those at
  /// the end have a tag of their own, which the server can read and other apps
  /// pass over. Completes once it is stored, at the end by the server; if that
  /// fails, the chat is where it was.
  Future<void> keep(KeptPlace place, Map<String, int> numbers);

  /// The chat goes back into the ordinary list.
  Future<void> letGo(String chatId);

  /// What was written into a chat and not sent. Other people never see it, and
  /// the server cannot read it, see [sharing].
  /// Null in [AccountState.ended], where nobody writes any more.
  Draft? draftOf(String chatId);

  /// All drafts by their chats. Still there in [AccountState.ended], so that
  /// nobody loses a text.
  Map<String, Draft> get drafts;

  /// Holds at once and completes once it is stored, a moment later. Null or an
  /// empty draft deletes it. Can be called for every letter. What [isUrgent] is
  /// stored without the pause.
  Future<void> saveDraft(String chatId, Draft? draft, {bool isUrgent = false});

  /// The chats whose draft was changed by something else than [saveDraft], such
  /// as leaving the chat or another device. If others remove the user, the
  /// draft stays. Also those whose [otherDraftOf] was changed.
  Stream<String> get draftChanges;

  /// What was written into the same chat on another device, or here, without
  /// knowing [draftOf]: the later one is that, and this one lost. It stays until
  /// it is taken or dropped. The latest, if there are several.
  Draft? otherDraftOf(String chatId);

  /// All of them, from every chat, as long as [drafts] are there.
  Iterable<Draft> get otherVersions;

  /// Exchanges [draftOf] and [otherDraftOf]. Twice gives back the first state.
  Future<void> swapDraft(String chatId);
  Future<void> dropOtherDraft(String chatId);

  /// Null where nothing is shared between the devices of the user: on a
  /// workplace device, while nobody is signed in, and in every build but one
  /// for development as long as the names on the server are provisional.
  StateSharing? get sharing;

  /// Takes over the [drafts] that an earlier version of the app kept elsewhere.
  /// Once this has completed, they are stored and can be deleted there. It
  /// works only once: later calls change nothing, because what is here is newer
  /// then.
  Future<void> moveDrafts(Map<String, Draft> drafts);

  /// How much was written to and fro in each of these chats since then, where a
  /// message of the user counts [ownCountsAs] times. Only from what this device
  /// has: no server is asked. Of a chat with very much it is worked out from a
  /// part. Empty for one that is not here.
  Future<Map<String, int>> useOf(
    Iterable<String> chatIds, {
    required DateTime since,
  });

  /// What this device remembers of the lanes of a chat: their columns and which
  /// the user has finished. Leaving the chat deletes it.
  Future<List<LaneNote>> laneNotes(String chatId);
  Future<void> saveLaneNote(String chatId, LaneNote note);

  /// Accepts the new [identity] of a person, as named by [RecipientIssue]. The
  /// own one needs a proof, see [ownIdentity].
  Future<void> confirmIdentity(String userId, String identity);

  /// Closes the databases. Unsent messages are sent after the next start. A
  /// sign-in that is still running ends without a session.
  Future<void> close();
}
