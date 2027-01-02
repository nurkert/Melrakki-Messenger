// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show HasConnections, HasNumbers;
import 'package:app_core/app_core.dart';

import 'fake_connections.dart';
import 'fake_directory.dart';
import 'fake_identity.dart';
import 'fake_joins.dart';
import 'fake_kept_chats.dart';
import 'fake_numbers.dart';
import 'fake_pictures.dart';
import 'fake_scheduled.dart';
import 'fake_search.dart';
import 'fake_services.dart';
import 'fake_settings.dart';
import 'fake_sharing.dart';
import 'fake_sign_up.dart';
import 'fake_timeline.dart';

export 'fake_connections.dart';
export 'fake_directory.dart';
export 'fake_joins.dart';
export 'fake_kept_chats.dart';
export 'fake_numbers.dart';
export 'fake_pictures.dart';
export 'fake_scheduled.dart';
export 'fake_search.dart';
export 'fake_services.dart';
export 'fake_settings.dart';
export 'fake_sharing.dart';
export 'fake_sign_up.dart';
export 'fake_timeline.dart';

Chat chat(
  String id, {
  String? name,
  List<String> people = const ['Ben'],
  List<PersonMark> nameless = const [],
  PersonMark? contactMark,
  int? count,
  bool isDirect = true,
  String? contactId,
  String? likelyId,
  String? number,
  String? pictureId,
  bool isEncrypted = true,
  int unread = 0,
  int mentions = 0,
  bool isMarkedUnread = false,
  ChatNotices notices = ChatNotices.all,
  int? pinOrder,
  int? endOrder,
  bool isQuiet = false,
  String? goesOnIn,
  Message? last,
  ChatBridge? bridge,
  bool isWithBot = false,
  bool isLastUnknown = false,
}) => Chat(
  id: id,
  name: name,
  people: people,
  nameless: nameless,
  contactMark: contactMark,
  count: count,
  isDirect: isDirect,
  contactId: contactId,
  likelyId: likelyId,
  number: number,
  pictureId: pictureId,
  isEncrypted: isEncrypted,
  unread: unread,
  mentions: mentions,
  isMarkedUnread: isMarkedUnread,
  notices: notices,
  pinOrder: pinOrder,
  endOrder: endOrder,
  isQuiet: isQuiet,
  goesOnIn: goesOnIn,
  lastMessage: last,
  bridge: bridge,
  isWithBot: isWithBot,
  isLastUnknown: isLastUnknown,
);

/// An account without a server. Everything it answers can be set, and what is
/// done with it shows as with a real one.
final class FakeAccount
    with FakeCalls
    implements ChatAccount, HasConnections, HasNumbers {
  FakeAccount({
    this._state = AccountState.online,
    this._chats = const [],
    Map<String, List<Message>> messages = const {},
  }) {
    for (final MapEntry(:key, :value) in messages.entries) {
      timelines[key] = FakeTimeline(value);
    }
    for (final place in KeptPlace.values) {
      kept[place] = {
        for (final chat in _chats)
          if (chat.orderAt(place) case final number?) chat.id: number,
      };
    }
  }

  /// The numbers of the chats at each place. A chat that comes later takes its
  /// place among them.
  final kept = {for (final place in KeptPlace.values) place: <String, int>{}};

  /// The IDs of the chats at the top, in their order.
  List<String> get pins => orderAt(KeptPlace.top).ids;
  set pins(List<String> ids) =>
      kept[KeptPlace.top] = {for (final (i, id) in ids.indexed) id: i << 20};

  /// Those at the end.
  List<String> get ends => orderAt(KeptPlace.end).ids;

  AccountState _state;
  List<Chat> _chats;
  final _states = StreamController<AccountState>.broadcast();
  final _updates = StreamController<List<Chat>>.broadcast();
  final _ignoredUpdates = StreamController<Set<String>>.broadcast();
  final _news = StreamController<AccountNews>.broadcast();
  final timelines = <String, FakeTimeline>{};
  final settings = <String, FakeSettings>{};
  final _draftChanges = StreamController<String>.broadcast();

  /// The drafts by who wrote them and by their chats. They outlast the account,
  /// as a database does, when the next one gets the same map.
  Map<String, Map<String, Draft>> storedDrafts = {};

  /// The chats whose draft was stored without a pause.
  final urgentDrafts = <String>[];

  /// Storing one fails as long as this is set.
  AccountFailure? draftFailure;
  Map<String, Draft> get _drafts => storedDrafts.putIfAbsent(userId, () => {});

  @override
  late final FakeDirectory directory = FakeDirectory(this);

  @override
  final FakeServices services = FakeServices();

  @override
  final FakeJoins joins = FakeJoins();

  @override
  final FakeConnections connections = FakeConnections();

  @override
  late final FakeNumbers numbers = FakeNumbers(this);

  /// Null as on a device of the user's own.
  @override
  FakeKeptChats? keptChats;

  @override
  late final FakePictures pictures = FakePictures(this);

  @override
  final FakeSearch search = FakeSearch();

  @override
  final FakeScheduled scheduled = FakeScheduled();

  /// Who is signed in.
  String userId = anna;

  @override
  final FakeIdentity ownIdentity = FakeIdentity();

  @override
  String? identityKey = 'ownkey12ownkey34';

  Set<SignInMethod> methods = {SignInMethod.password};
  bool isClosed = false;

  /// Closing waits for this.
  Future<void> closing = Future.value();

  @override
  AccountState get state => _state;
  set state(AccountState value) {
    if (value == AccountState.signedOut) {
      storedDrafts.clear();
      for (final numbers in kept.values) {
        numbers.clear();
      }
      directory.entries = Entries();
      ignoredPeople = const {};
    }
    _states.add(_state = value);
  }

  @override
  Stream<AccountState> get states => _states.stream;

  @override
  AccountIdentity? get identity => _state == AccountState.signedOut
      ? null
      : AccountIdentity(userId: userId, server: Uri.https('example.org'));

  @override
  List<Chat> get chats => [
    for (final one in _chats)
      switch (one.number == null ? numbers.of(one.contactId) : null) {
        null => one,
        final number => _copy(
          one,
          pinOrder: one.pinOrder,
          endOrder: one.endOrder,
          number: number,
        ),
      },
  ];
  set chats(List<Chat> value) {
    _chats = [
      for (final c in value)
        _copy(
          c,
          pinOrder: kept[KeptPlace.top]![c.id],
          endOrder: kept[KeptPlace.end]![c.id],
        ),
    ];
    tellChats();
  }

  void tellChats() {
    if (!_updates.isClosed) _updates.add(chats);
  }

  static Chat _copy(
    Chat c, {
    required int? pinOrder,
    required int? endOrder,
    String? number,
  }) => chat(
    c.id,
    name: c.name,
    people: c.people,
    isDirect: c.isDirect,
    contactId: c.contactId,
    number: number ?? c.number,
    likelyId: c.likelyId,
    pictureId: c.pictureId,
    isEncrypted: c.isEncrypted,
    unread: c.unread,
    mentions: c.mentions,
    isMarkedUnread: c.isMarkedUnread,
    notices: c.notices,
    pinOrder: pinOrder,
    endOrder: endOrder,
    isQuiet: c.isQuiet,
    goesOnIn: c.goesOnIn,
    last: c.lastMessage,
    bridge: c.bridge,
    isWithBot: c.isWithBot,
    isLastUnknown: c.isLastUnknown,
  );

  /// What the chats are once somebody has changed [hidesBots].
  List<Chat> Function({required bool hides})? onHidesBots;
  var _hidesBots = true;
  @override
  bool get hidesBots => _hidesBots;
  @override
  set hidesBots(bool value) {
    if (value == _hidesBots) return;
    _hidesBots = value;
    chats = onHidesBots?.call(hides: value) ?? _chats;
  }

  /// In no list, see [ChatAccount.chatsWithBots].
  @override
  List<Chat> chatsWithBots = [];

  /// What the bridge would show after [setOwnAtService].
  void Function(String userId, {required bool isOwn})? onOwn;

  @override
  Future<void> setOwnAtService(
    String chatId,
    String userId, {
    required bool isOwn,
  }) async {
    await call('setOwn $chatId $userId $isOwn');
    onOwn?.call(userId, isOwn: isOwn);
  }

  @override
  PinOrder orderAt(KeptPlace place) => PinOrder.of(kept[place]!, place: place);

  @override
  Future<void> keep(KeptPlace place, Map<String, int> numbers) async {
    final before = {
      for (final MapEntry(:key, :value) in kept.entries) key: {...value},
    };
    for (final MapEntry(key: id, value: number) in numbers.entries) {
      _chat(id);
      for (final one in KeptPlace.values) {
        one == place ? kept[one]![id] = number : kept[one]!.remove(id);
      }
    }
    final ids = orderAt(place).ids;
    chats = _chats;
    try {
      for (final id in numbers.keys) {
        final at = ids.indexOf(id);
        final word = place == KeptPlace.top ? 'pin' : 'end';
        await call('$word $id ${at == 0 ? null : ids[at - 1]}');
      }
    } on AccountException {
      kept.addAll(before);
      chats = _chats;
      rethrow;
    }
  }

  @override
  Future<void> letGo(String chatId) async {
    await call('unpin $chatId');
    for (final numbers in kept.values) {
      numbers.remove(chatId);
    }
    chats = _chats;
  }

  /// As another device does it, where nothing but chats is kept.
  Future<void> pin(String chatId, {required String? after}) =>
      keep(KeptPlace.top, orderAt(KeptPlace.top).place(chatId, after: after));
  Future<void> unpin(String chatId) => letGo(chatId);

  @override
  Stream<List<Chat>> get chatUpdates => _updates.stream;

  @override
  Stream<AccountNews> get news => _news.stream;

  /// What the server says about a chat of the list: which messages nobody has
  /// read, newest first. The first of them has just come.
  void tell(String chatId, List<Message> unread) {
    changeChat(
      chatId,
      unread: unread.length,
      mentions: unread.where((m) => m.mentionsMe).length,
    );
    _news.add(
      AccountNews(
        Arrival.live,
        chats: [
          ChatNews(
            _chat(chatId),
            unread: unread,
            arrived: {?unread.firstOrNull?.id},
          ),
        ],
      ),
    );
  }

  /// Somebody wants the user in chats that [directory] has already.
  void tellInvitations(Set<String> chatIds) =>
      _news.add(AccountNews(Arrival.live, invitations: chatIds));

  bool get _isSignedIn =>
      _state != AccountState.signedOut && _state != AccountState.ended;

  Chat _chat(String id) {
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    return _chats.firstWhere(
      (c) => c.id == id,
      orElse: () =>
          throw const AccountException.refused(RefusalReason.notFound),
    );
  }

  /// Puts a chat on top of the list.
  void addChat(Chat chat) {
    timelines[chat.id] ??= FakeTimeline([]);
    chats = [chat, ..._chats.where((c) => c.id != chat.id)];
  }

  /// Changes one line of the list.
  void changeChat(
    String id, {
    String? Function()? name,
    bool? isEncrypted,
    int? unread,
    int? mentions,
    bool? isMarkedUnread,
    ChatNotices? notices,
    String? Function()? pictureId,
    bool? isQuiet,
  }) => chats = [
    for (final c in _chats)
      if (c.id != id)
        c
      else
        chat(
          id,
          name: name == null ? c.name : name(),
          people: c.people,
          isDirect: c.isDirect,
          contactId: c.contactId,
          number: c.number,
          pictureId: pictureId == null ? c.pictureId : pictureId(),
          isEncrypted: isEncrypted ?? c.isEncrypted,
          unread: unread ?? c.unread,
          mentions: mentions ?? c.mentions,
          isMarkedUnread: isMarkedUnread ?? c.isMarkedUnread,
          notices: notices ?? c.notices,
          isQuiet: isQuiet ?? c.isQuiet,
          goesOnIn: c.goesOnIn,
          last: c.lastMessage,
          bridge: c.bridge,
        ),
  ];

  /// The chat is gone, as after leaving it or being removed. Only leaving
  /// deletes the draft.
  Future<void> removeChat(String id) async {
    pins = [...pins]..remove(id);
    chats = [..._chats.where((c) => c.id != id)];
    await timelines.remove(id)?.end();
    await settings.remove(id)?.end();
  }

  /// Somebody puts the user out of a chat.
  Future<void> endChat(
    String id, {
    EndingKind kind = EndingKind.removed,
    String by = mira,
    String? reason,
  }) async {
    final name = _chat(id).name;
    await removeChat(id);
    directory.entries = Entries(
      invitations: directory.entries.invitations,
      requests: directory.entries.requests,
      endings: [
        ...directory.entries.endings,
        ChatEnding(
          chatId: id,
          kind: kind,
          name: name,
          by: person(by),
          reason: reason,
          time: DateTime.now(),
        ),
      ],
    );
  }

  @override
  Future<ServerInfo> findServer(String name) async {
    await call('findServer $name');
    return ServerInfo(Uri.https(host ?? 'matrix.$name'), methods, name: name);
  }

  /// Where the server answers, if not below its own name.
  String? host;

  /// What the server wants for a new account. Null if no app can make one.
  FakeSignUp? desk;

  @override
  BegunSignUp? begunSignUp;

  @override
  Future<SignUp?> beginSignUp(ServerInfo server) async {
    await call('beginSignUp ${server.name}');
    return desk
      ?..account = this
      ..server = server;
  }

  @override
  Future<SignUp?> resumeSignUp() async {
    await call('resumeSignUp');
    return desk
      ?..account = this
      ..server = ServerInfo(
        Uri.https('matrix.${begunSignUp!.server}'),
        methods,
        name: begunSignUp!.server,
      );
  }

  @override
  SignUp? continueSignUp(SignUp signUp) =>
      signUp is FakeSignUp ? (signUp..account = this) : null;

  @override
  Future<void> forgetSignUp() async {
    await call('forgetSignUp');
    begunSignUp = null;
  }

  @override
  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  }) async {
    await call('signIn $user $password');
    state = AccountState.online;
  }

  @override
  Future<void> continueSession(String password) async {
    await call('continueSession $password');
    state = AccountState.online;
  }

  @override
  Future<ServerInfo> ownServer() async {
    await call('ownServer');
    return ServerInfo(identity!.server, methods);
  }

  @override
  BrowserSignIn? browserSignIn;

  /// Each sign-in in the browser has a state of its own.
  var _attempts = 0;

  @override
  Future<BrowserSignIn> beginInBrowser(
    ServerInfo server, {
    required Uri returnTo,
    required AppIntroduction app,
    bool isNewAccount = false,
  }) async {
    await call(
      'beginInBrowser ${server.address.host} $returnTo'
      '${isNewAccount ? ' new' : ''}',
    );
    final state = 'state${++_attempts}';
    return browserSignIn = BrowserSignIn(
      server: server.address,
      page: Uri.https('login.example.org', '/authorize', {'state': state}),
      state: state,
      until: DateTime.now().add(const Duration(minutes: 10)),
      isRenewal: _isSignedIn,
      isNewAccount: isNewAccount,
    );
  }

  @override
  Future<void> finishInBrowser(Uri answer) async {
    browserSignIn = null;
    await call('finishInBrowser $answer');
    state = AccountState.online;
  }

  @override
  Future<void> cancelInBrowser() async {
    await call('cancelInBrowser');
    browserSignIn = null;
  }

  @override
  bool hasAccountPage = false;

  @override
  Future<Uri> accountPage() async {
    await call('accountPage');
    return Uri.https('login.example.org', '/account/', {
      'action': 'org.matrix.profile',
    });
  }

  @override
  Future<void> signOut({
    bool loseKeys = false,
    bool cancelsScheduled = false,
  }) async {
    await call('signOut $loseKeys${cancelsScheduled ? ' cancels' : ''}');
    state = AccountState.signedOut;
  }

  @override
  Future<void> deleteEndedData() async {
    await call('deleteEndedData');
    state = AccountState.signedOut;
  }

  @override
  Future<String> createChat(List<String> userIds, {String? name}) async {
    await call('createChat ${userIds.join(' ')} $name');
    timelines['new'] = FakeTimeline([]);
    addChat(chat('new', name: name));
    return 'new';
  }

  /// Chats that take as long as this to open.
  final opening = <String, Future<void>>{};

  /// And those that do not open.
  final openFailures = <String, AccountFailure>{};

  @override
  Future<ChatTimeline> openTimeline(String chatId) async {
    await call('openTimeline $chatId');
    await opening[chatId];
    if (openFailures[chatId] case final failure?) {
      throw AccountException(failure);
    }
    return timelines.putIfAbsent(chatId, () => FakeTimeline([]))
      ..ignored = ignoredPeople
      ..closes = 0;
  }

  @override
  Future<ChatSettings> openSettings(String chatId) async {
    await call('openSettings $chatId');
    final chat = _chat(chatId);
    return settings.putIfAbsent(chatId, () => FakeSettings(this, chat))
      ..closes = 0;
  }

  @override
  Future<void> leave(String chatId, {bool losesScheduled = false}) async {
    await call('leave $chatId');
    _chat(chatId);
    if (scheduled.all.any((m) => m.chatId == chatId)) {
      if (!losesScheduled) {
        throw const AccountException(AccountFailure.unsentMessages);
      }
      scheduled.all = [
        for (final message in scheduled.all)
          if (message.chatId != chatId) message,
      ];
    }
    if (_drafts.remove(chatId) != null) _draftChanges.add(chatId);
    await removeChat(chatId);
  }

  /// Chats that a bridge has marked, confirmed or not.
  final fromBridge = <String>{};

  @override
  Future<bool> isFromBridge(String chatId) async {
    await call('isFromBridge $chatId');
    return fromBridge.contains(chatId);
  }

  @override
  Future<void> setNotices(String chatId, ChatNotices notices) async {
    await call('setNotices $chatId ${notices.name}');
    _chat(chatId);
    changeChat(chatId, notices: notices);
  }

  @override
  Set<String> ignoredPeople = const {};

  @override
  Stream<Set<String>> get ignoredUpdates => _ignoredUpdates.stream;

  @override
  Future<void> ignore(String userId) async {
    await call('ignore $userId');
    require(
      isUserId(userId) && userId != this.userId,
      RefusalReason.invalidInput,
    );
    _setIgnored({...ignoredPeople, userId});
  }

  @override
  Future<void> stopIgnoring(String userId) async {
    await call('stopIgnoring $userId');
    _setIgnored({...ignoredPeople}..remove(userId));
  }

  void _setIgnored(Set<String> people) {
    _ignoredUpdates.add(ignoredPeople = Set.unmodifiable(people));
    for (final timeline in timelines.values) {
      timeline.ignored = people;
    }
    directory.hideIgnored();
  }

  /// Ends the count of a chat that is read to its end.
  @override
  Future<void> markRead(
    String chatId, {
    String? messageId,
    Map<String?, String>? lanes,
    required bool tellOthers,
  }) async {
    await call('markRead $chatId ${lanes ?? messageId} $tellOthers');
    _chat(chatId);
    if (lanes != null) {
      final timeline = timelines[chatId];
      if (timeline == null) return;
      final left = {...timeline.state.unreadOf}
        ..removeWhere((thread, _) => lanes.containsKey(thread));
      timeline.readLanes(lanes, unreadOf: left);
      changeChat(chatId, unread: left.values.fold<int>(0, (a, b) => a + b));
      return;
    }
    final messages = timelines[chatId]?.state.messages ?? const <Message>[];
    int? positionOf(String? id) {
      final i = messages.indexWhere((m) => m.id == id);
      return i < 0 ? null : i;
    }

    final position = messageId == null ? 0 : positionOf(messageId);
    // Older than all that are here.
    if (position == null) return;
    final before = positionOf(timelines[chatId]?.state.readUpTo);
    // Nothing moves back.
    if (before == null || position < before) {
      timelines[chatId]?.readUpTo = messages.elementAtOrNull(position)?.id;
    }
    if (position == 0) timelines[chatId]?.unreadOf = const {};
    final others = messages.take(position).where((m) => !m.isMine);
    changeChat(
      chatId,
      unread: others.length,
      mentions: others.where((m) => m.mentionsMe).length,
      isMarkedUnread: false,
    );
  }

  @override
  Future<void> markUnread(String chatId) async {
    await call('markUnread $chatId');
    _chat(chatId);
    changeChat(chatId, isMarkedUnread: true);
  }

  @override
  Future<void> setQuiet(String chatId, {required bool isQuiet}) async {
    await call('setQuiet $chatId $isQuiet');
    _chat(chatId);
    changeChat(chatId, isQuiet: isQuiet);
  }

  @override
  Draft? draftOf(String chatId) => _isSignedIn ? _drafts[chatId] : null;

  @override
  Map<String, Draft> get drafts =>
      _state == AccountState.signedOut ? const {} : {..._drafts};

  @override
  Stream<String> get draftChanges => _draftChanges.stream;

  /// Another device has written this into the field of a chat.
  void receiveDraft(String chatId, Draft? draft) {
    draft == null ? _drafts.remove(chatId) : _drafts[chatId] = draft;
    _draftChanges.add(chatId);
  }

  /// The other version of each draft, by its chat.
  final otherDrafts = <String, Draft>{};

  @override
  Draft? otherDraftOf(String chatId) =>
      _isSignedIn ? otherDrafts[chatId] : null;

  @override
  Iterable<Draft> get otherVersions =>
      _state == AccountState.signedOut ? const [] : otherDrafts.values;

  @override
  Future<void> swapDraft(String chatId) async {
    final other = otherDrafts.remove(chatId);
    if (other == null) return;
    if (_drafts[chatId] case final draft?) otherDrafts[chatId] = draft;
    _drafts[chatId] = other;
    _draftChanges.add(chatId);
  }

  @override
  Future<void> dropOtherDraft(String chatId) async {
    if (otherDrafts.remove(chatId) != null) _draftChanges.add(chatId);
  }

  /// Another device has written something else, or has decided about it.
  void receiveOther(String chatId, Draft? other) {
    other == null ? otherDrafts.remove(chatId) : otherDrafts[chatId] = other;
    _draftChanges.add(chatId);
  }

  /// Null as in a release.
  @override
  FakeSharing? sharing;

  @override
  Future<void> moveDrafts(Map<String, Draft> drafts) async {
    await call('moveDrafts');
    _drafts.addAll(drafts);
  }

  /// Not among [calls], because it can come with every letter.
  @override
  Future<void> saveDraft(
    String chatId,
    Draft? draft, {
    bool isUrgent = false,
  }) async {
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    if (draftFailure case final failure?) throw AccountException(failure);
    if (isUrgent) urgentDrafts.add(chatId);
    draft == null || draft.isEmpty
        ? _drafts.remove(chatId)
        : _drafts[chatId] = draft;
  }

  /// What is stored of the lanes, by chat. Outlasts the account as
  /// [storedDrafts] do.
  Map<String, Map<LaneId, LaneNote>> storedLaneNotes = {};

  /// Reading them waits for this.
  Future<void> readingLaneNotes = Future.value();

  /// What [useOf] says, and how often it was asked.
  final Map<String, int> use = {};
  int usesAsked = 0;

  @override
  Future<Map<String, int>> useOf(
    Iterable<String> chatIds, {
    required DateTime since,
  }) async {
    usesAsked++;
    return {for (final id in chatIds) id: use[id] ?? 0};
  }

  @override
  Future<List<LaneNote>> laneNotes(String chatId) async {
    await readingLaneNotes;
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    return [...?storedLaneNotes[chatId]?.values];
  }

  @override
  Future<void> saveLaneNote(String chatId, LaneNote note) async {
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    (storedLaneNotes[chatId] ??= {})[note.lane] = note;
  }

  @override
  Future<void> confirmIdentity(String userId, String identity) async {
    await call('confirmIdentity $userId $identity');
    for (final timeline in timelines.values) {
      timeline.issues = [];
    }
  }

  @override
  Future<void> close() async {
    await closing;
    isClosed = true;
    await ownIdentity.close();
    await search.close();
    await scheduled.close();
    await _states.close();
    await _updates.close();
    await _ignoredUpdates.close();
    await _draftChanges.close();
    await directory.close();
    await services.close();
  }
}
