// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:app_bridges/app_bridges.dart'
    show
        ApiTokens,
        AskedNumbers,
        BridgeInvitation,
        BridgeRegistry,
        ConfirmedBridge,
        HasConnections,
        HasNumbers,
        OpenBridgeApi,
        OpenConnections,
        ResolvedRoom,
        Unnumbered;
import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'action_queue.dart';
import 'bot_logins.dart';
import 'bridge_api_tokens.dart';
import 'bridge_invitations.dart';
import 'bridge_proof.dart';
import 'bridge_sharing.dart';
import 'bridged_chats.dart';
import 'browser_attempt.dart';
import 'chat_overviews.dart';
import 'end_places.dart';
import 'file_crypto.dart';
import 'file_store.dart';
import 'file_transfers.dart';
import 'fresh_tokens.dart';
import 'kept_clock.dart';
import 'kept_days.dart';
import 'last_event.dart';
import 'last_messages.dart';
import 'links.dart';
import 'matrix_bot_chats.dart';
import 'matrix_bridges.dart';
import 'matrix_client.dart';
import 'matrix_directory.dart';
import 'matrix_joins.dart';
import 'matrix_kept_chats.dart';
import 'matrix_pictures.dart';
import 'matrix_services.dart';
import 'matrix_settings.dart';
import 'matrix_sharing.dart';
import 'matrix_sign_up.dart';
import 'matrix_store.dart';
import 'matrix_timeline.dart';
import 'message_search.dart';
import 'new_session.dart';
import 'notices.dart';
import 'oauth.dart';
import 'own_identity.dart';
import 'own_keys.dart';
import 'picture_shelf.dart';
import 'quiet.dart';
import 'read_marks.dart';
import 'scheduled_messages.dart';
import 'schema_steps.dart' show deleteForGood;
import 'secure_http.dart';
import 'server_talk.dart';
import 'shared_store.dart';
import 'timeline_attachments.dart' show NewMessage;
import 'trust_store.dart';
import 'whose_name.dart';
import 'whose_picture.dart';
import 'work_store.dart';
import 'workplace.dart';

/// Opens the encrypted database [name] of this account. The app passes
/// app_vault's function, so this package never sees a key.
typedef OpenDatabase = Future<Database> Function(String name);

/// A [ChatAccount] on a Matrix server.
final class MatrixAccount implements ChatAccount, HasConnections, HasNumbers {
  MatrixAccount._(
    this._http,
    this._messages,
    this._trustDatabase,
    this._trust,
    this._workDatabase,
    this._work,
    this._fileDatabase,
    this._files,
    this._now,
    this._preparePicture,
    this._crypto,
    this._filePatience,
    this._limits,
    this._firstChosen,
    this._sharedTypes,
    this._sharingClock,
    this._scheduleTiming,
    this._picturePauses,
    this._loadProfiles,
    this._openBridgeApi,
    OpenSearchIndex? openSearchIndex,
  ) : search = MatrixSearch(_messages, openSearchIndex);

  static const _keepEndedData = Duration(days: 7);

  final SecureHttpClient _http;
  final Database _messages;
  final Database _trustDatabase;
  final TrustStore _trust;
  final Database _workDatabase;
  final WorkStore _work;
  final Database _fileDatabase;
  final FileStore _files;
  final DateTime Function() _now;
  final PreparePicture? _preparePicture;
  final FileCrypto _crypto;
  final Duration _filePatience;

  /// Null on a device of the user's own.
  final WorkplaceLimits? _limits;

  final ScheduleTiming? _scheduleTiming;
  final List<Duration> _picturePauses;
  final LoadProfiles? _loadProfiles;
  final OpenBridgeApi? _openBridgeApi;

  /// What a test has chosen for the first session.
  Set<String>? _firstChosen;

  /// Says what a server calls what is shared, or that nothing may be.
  final SharedTypes? Function(Uri server) _sharedTypes;
  final SharingClock? _sharingClock;

  late final _sharing = MatrixSharing(
    _trust,
    _work.shared,
    _own,
    now: _now,
    isOpen: (chatId) => _timelines.any((t) => t.chatId == chatId),
    clock: _sharingClock,
  );

  late final KeptSweep? _sweep = switch (_limits) {
    null => null,
    final limits => KeptSweep(_messages, _trust, _work, _files, search, limits),
  };

  @override
  late final MatrixKeptChats? keptChats = switch (_limits) {
    null => null,
    final limits => MatrixKeptChats(
      limits,
      _trust,
      _sweep!,
      signedIn: () => _signedIn,
      queue: () => _queue,
      close: _closeChat,
      draftOf: (chatId) => draftOf(chatId) ?? otherDraftOf(chatId),
      scheduledIn: (chatId) =>
          scheduled.all.where((m) => m.isFromHere && m.chatId == chatId).length,
      lettingGo: (chatId, end, {required cancels}) =>
          scheduled.letGo(end, chatId: chatId, cancels: cancels),
      publish: _publishChats,
    ),
  };

  @override
  late final MatrixPictures pictures = MatrixPictures(
    _files.pictures,
    _preparePicture,
    pauses: _picturePauses,
  );

  @override
  late final MatrixDirectory directory = MatrixDirectory(
    () => _signedIn,
    _work,
    _publishChats,
    takes: _arriving.takes,
    onByHand: (chatId) => _arriving.onByHand(chatId),
  );
  final _noticeRules = NoticeRules();

  /// For whoever looks for bridges and keeps those that the user confirms.
  late final bridges = MatrixBridges(() => _signedIn, _work.bridges);

  /// How those travel to the other devices of the user. Null where nothing is
  /// shared, as on a workplace device.
  BridgeSharing? get _bridgeShares =>
      _sharing.isAttached ? BridgeSharing(_sharing) : null;

  /// How the chats of those look.
  late final BridgedChats _bridged = BridgedChats(
    bridges,
    _work.botChats,
    _loadProfiles,
    onChanged: (chatIds, {required isAll}) {
      isAll ? _connections.clear() : chatIds.forEach(_connections.remove);
      for (final timeline in _timelines) {
        if (chatIds.contains(timeline.chatId)) timeline.refreshIgnored();
      }
      isAll ? _publishChats() : _publishNews();
      _countAgain(isAll ? null : chatIds);
      _lookAtGrounds();
      _logins?.review();
    },
    shares: () => _bridgeShares,
    told: (bridge, user) => numbers?.of(bridge, user),
    onBridges: () {
      connections.review();
      _arriving.look();
      _logins?.review();
      for (final timeline in _timelines) {
        timeline.refreshIssues();
      }
      // What was brought by itself can be a request again.
      _publishChats();
      _lookAtGrounds();
    },
  );

  @override
  late final MatrixJoins joins = MatrixJoins(
    _work.shared,
    account: () => _writer,
    newId: () => _signedIn.generateUniqueTransactionId(),
    now: _now,
  );

  /// What the levels of bridged messages rest on, by chat, as of the last look.
  /// Null until the first one.
  Map<String, String>? _grounds;

  /// Looks again at everything that has come through a bridge if the bridge, the
  /// proof of its device or the word about who the user is there has changed: in
  /// open conversations, in the list, in what notices say and in the search.
  void _lookAtGrounds() {
    final (client, before) = (_client, _grounds);
    if (client == null || before == null) return;
    final now = _grounds = _bridged.grounds(client.vouchedDevicesOf);
    final changed = {
      for (final id in {...before.keys, ...now.keys})
        if (before[id] != now[id]) id,
    };
    if (changed.isEmpty) return;
    for (final timeline in _timelines) {
      if (changed.contains(timeline.chatId)) timeline.refreshBridge();
    }
    _publishNews();
    // In parts, from the top of the list: a yes can concern hundreds of chats.
    _toCount.addAll(changed);
    if (!_isCounting) unawaited(_countOn());
    unawaited(search.lookAtEdits(changed));
  }

  /// The chats into which their bots invite the user.
  late final BridgeInvitations _arriving = BridgeInvitations(
    _bridged,
    join: (client, chatId) => directory.bring(client, chatId),
    onChanged: () => services.publish(),
  );

  /// Finds what the list shows of chats that nobody has opened yet.
  late final _lastMessages = LastMessages(isAsked: (room) => !_isBotRoom(room));

  /// What their bots say about accounts. Null on a workplace device, which has
  /// nothing to do with them.
  late final BotLogins? _logins = _limits != null
      ? null
      : BotLogins(
          _work.botLogins,
          _bridged,
          onChanged: () => services.publish(),
        );

  @override
  late final MatrixServices services = MatrixServices(
    bridges,
    _bridged,
    _arriving,
    _logins,
  );

  /// The telephone numbers that bridges were asked for. It begins and ends with
  /// the contacts of this device, see `AddressBookKeeper` in the app.
  @override
  late final AskedNumbers? numbers = _limits != null
      ? null
      : AskedNumbers(
          people: _unnumbered,
          bridges: () => _bridged.confirmed,
          holds: (bridge) => _bridged.openRegistry?.holds(bridge) ?? false,
          isOnline: () => _client != null && state == AccountState.online,
          open: _openBridgeApi,
          now: _now,
          // At once: what was kept stands in the first frame.
          onChanged: () {
            _connections.clear();
            _publishChats();
          },
        );

  /// Who is in a private chat of a bridge, and whose number it does not show.
  Iterable<Unnumbered> _unnumbered() sync* {
    for (final chat in chats) {
      if (chat.contactId case final user? when chat.bridge != null) {
        final room = _client?.getRoomById(RoomId(chat.id));
        final bridge = _bridged.madeBy(chat.id);
        if (room == null || bridge == null) continue;
        final isKnown = [
          user,
          ...chat.formerIds,
        ].any((id) => _bridged.numberIn(room, id, isSeen: true) != null);
        if (!isKnown) yield (bridge: bridge, user: user);
      }
    }
  }

  /// What the chats say of their bridges, as long as it is true.
  final _connections = <String, ChatBridge>{};

  /// The bridges that the user has confirmed. There is one registry for each
  /// session, and it ends with that. The profiles of bridges are read when it
  /// is needed for the first time. Throws `BridgesUnavailable`.
  Future<BridgeRegistry> bridgeRegistry() => _bridged.registry();

  /// The connections to those bridges, for as long as the session.
  @override
  late final OpenConnections connections = OpenConnections(
    registry: () => _bridged.openRegistry,
    profiles: _bridged.profiles,
    chats: botChats,
    looksLikeOwnKey: looksLikeOwnKey,
    onProven: (bridge, login) => _logins?.prove(bridge, login.id.value),
    onSignedOut: (bridge, login) =>
        _logins?.leave(bridge, login.id.value, name: login.name.value),
    onListed: (bridge, logins) =>
        _logins?.listed(bridge, {for (final login in logins) login.value}),
    places: _limits != null ? null : _bridged,
    groups: _limits != null ? null : botChats,
    now: _now,
  );

  /// The chats with their bots, which nothing else here shows.
  late final botChats = MatrixBotChats(
    () => _signedIn,
    _work.botChats,
    now: _now,
    shares: () => _bridgeShares,
    leave: (client, room) => directory.leave(client, room),
    onShown: (chatId) {
      _bridged.arrived(chatId);
      _publishChats();
    },
    onHidden: (chatId) async {
      await _work.saveDraft(_writer, chatId, null);
      await _work.unpin(_writer, chatId);
      _publishChats();
      await search.lookAgain(chatId);
    },
  );

  @override
  late final MatrixScheduledMessages scheduled = MatrixScheduledMessages(
    _work.scheduled,
    prepare: _prepareForLater,
    prepareFiles: _prepareFilesForLater,
    isOnline: () => state == AccountState.online,
    now: _now,
    timing: _scheduleTiming,
  );

  @override
  final MatrixSearch search;

  late final _own = MatrixIdentity(_trust, accepts: _http.accepts);

  MatrixClient? _client;
  ActionQueue? _queue;
  ChatOverviews? _overviews;
  Future<void> _looking = Future.value();
  AccountIdentity? _identity;
  Timer? _deletion;
  Completer<void>? _signedInAgain;

  /// The last step that changed the session, see [_inTurn].
  Future<void> _turn = Future.value();
  Future<void>? _closing;
  final _subscriptions = <StreamSubscription<void>>[];
  final _timelines = <MatrixTimeline>{};
  final _settings = <MatrixSettings>{};
  final _states = StreamController<AccountState>.broadcast();
  final _chatUpdates = StreamController<List<Chat>>.broadcast();
  final _ignoredUpdates = StreamController<Set<String>>.broadcast();
  final _news = StreamController<AccountNews>.broadcast();

  @override
  Set<String> ignoredPeople = const {};

  @override
  AccountState state = AccountState.signedOut;

  @override
  List<Chat> chats = const [];

  /// Opens the account and continues its session without waiting for the
  /// server. When this fails, all data stays as it is.
  ///
  /// [profile] says what may be stored here. On a workplace device that is no
  /// chat until some are chosen, see [keptChats]. What may not stay there any
  /// longer is deleted before this completes. If that fails, so does this.
  ///
  /// [uptime] is how long the computer runs, with its sleep. It keeps the days
  /// going on a workplace device whose clock was set back.
  ///
  /// The encryption library has to be loaded before. [loadLibrary] does the same
  /// in the helper isolates that encrypt and open files. Without [preparePicture],
  /// which the app takes from `pictures.dart`, no picture can be set. Without
  /// [loadProfiles] nothing is known about bridges, so everybody is shown. Without
  /// [openBridgeApi] no bridge is asked for numbers, see [numbers]. Without
  /// [openSearchIndex], or if it fails, nothing can be found.
  static Future<MatrixAccount> open({
    required DeviceProfile profile,
    required OpenDatabase openDatabase,
    OpenSearchIndex? openSearchIndex,
    http.Client? httpClient,
    PreparePicture? preparePicture,
    LoadProfiles? loadProfiles,
    OpenBridgeApi? openBridgeApi,
    required LoadLibrary loadLibrary,
    @visibleForTesting int? fileBudget,
    @visibleForTesting Duration filePatience = FileTransfers.standardPatience,
    @visibleForTesting bool allowLoopbackHttp = false,
    @visibleForTesting Set<String>? chosenChats,
    @visibleForTesting
    SharedTypes? Function(Uri server) sharedTypes = SharedTypes.forServer,
    @visibleForTesting SharingClock? sharingClock,
    @visibleForTesting ScheduleTiming? scheduleTiming,
    @visibleForTesting
    List<Duration> picturePauses = MatrixPictures.standardPauses,
    DateTime Function() now = DateTime.now,
    Duration Function() uptime = _noUptime,
  }) => quietly(() async {
    if (!vod.isInitialized()) {
      throw const AccountException(AccountFailure.encryptionUnavailable);
    }
    final opened = <Database>[];
    MatrixAccount? account;
    try {
      for (final name in [
        'matrix',
        'matrix_trust',
        'matrix_work',
        'matrix_files',
      ]) {
        opened.add(await openDatabase(name));
        await _requireEncrypted(opened.last);
      }
      final trust = await TrustStore.open(opened[1]);
      if (chosenChats != null) {
        for (final id in trust.keptChats) {
          if (!chosenChats.contains(id)) await trust.dropChat(id);
        }
        for (final id in chosenChats) {
          await trust.keepChat(id, isFetched: true);
        }
      }
      account = MatrixAccount._(
        SecureHttpClient(inner: httpClient, allowLoopback: allowLoopbackHttp),
        opened[0],
        opened[1],
        trust,
        opened[2],
        await WorkStore.open(opened[2], now: now),
        opened[3],
        await FileStore.open(
          opened[3],
          budget:
              fileBudget ??
              switch (profile) {
                PersonalProfile() => FileStore.standardBudget,
                WorkplaceProfile() => FileStore.smallBudget,
              },
          pictureBudget: switch (profile) {
            PersonalProfile() => PictureShelf.standardBudget,
            WorkplaceProfile() => PictureShelf.smallBudget,
          },
        ),
        now,
        preparePicture,
        FileCrypto(loadLibrary),
        filePatience,
        switch (profile) {
          PersonalProfile() => null,
          WorkplaceProfile() => WorkplaceLimits(
            profile,
            chosen: trust.keptChats,
            clock: KeptClock(trust, now, uptime),
          ),
        },
        chosenChats,
        sharedTypes,
        sharingClock,
        scheduleTiming,
        picturePauses,
        loadProfiles,
        openBridgeApi,
        openSearchIndex,
      );
      if (account._limits case final limits?) {
        account._files
          ..takes = limits.allows
          ..pictures.now = limits.now;
      }
      await account._inTurn(account._resume);
      return account;
    } catch (e) {
      await account?._stop();
      await account?._files.close();
      for (final database in opened) {
        await database.close();
      }
      if (e case AccountException(failure: AccountFailure.clockDoubtful)) {
        rethrow;
      }
      throw const AccountException(AccountFailure.startFailed);
    }
  });

  static Duration _noUptime() => Duration.zero;

  static Future<void> _requireEncrypted(Database database) async {
    final status = await database.rawQuery('PRAGMA cipher_status');
    if ('${status.firstOrNull?.values.first}' != '1') {
      throw const AccountException(AccountFailure.startFailed);
    }
  }

  Future<void> _resume() async {
    final ended = _trust.ended;
    if (_limits case final limits?) {
      if (ended != null) await _wipe();
      if (limits.clock case final clock?) {
        await _checkClock(limits, clock);
        await clock.note();
      }
      await _sweep!.all();
    } else if (ended != null) {
      // Again, in case the program was stopped in between.
      await search.clear();
      await MatrixStore.wipe(_messages, keepMessages: true);
      await _showEnded(ended);
      return;
    }
    final client = await _newClient();
    await client.init(waitForFirstSync: false);
    if (client.isLogged()) {
      // The app ended between the first sign-in and what follows on it.
      if (_trust.own(OwnNote.signUp) != null) {
        final made = SignUpNote.fromJson(_trust.own(OwnNote.signUp));
        final isNew =
            made?.user != null &&
            made!.user == client.userID?.localpart &&
            made.address == client.homeserver;
        await _noteMade(isNew ? Origin.app : null);
      }
      return _started(client);
    }
    // An address and a code are not kept longer than they are good for.
    if (_signUpNote == null) await _trust.noteOwn(OwnNote.signUp, null);
    // In case the program ended while the user signed out.
    unawaited(search.clear());
    for (final clear in [
      () => _trust.clearSession(keep: const {OwnNote.signUp}),
      _limits == null ? _work.clear : _work.clearForGood,
      _clearFiles,
    ]) {
      await clear().onError((_, _) {});
    }
  }

  Future<void> _clearFiles() async {
    await _files.clear();
    if (_limits != null) await _files.keepOnly(const {}, oldest: _now());
  }

  /// Everything here would go at once if a clock that is wrong counted. So the
  /// server is asked for the time first. If it does not answer, a clock that
  /// can be right is believed, and with any other nothing opens.
  Future<void> _checkClock(WorkplaceLimits limits, KeptClock clock) async {
    if (limits.chosen.isEmpty || clock.jump.inDays < limits.days.days) return;
    final server = await MatrixStore.serverIn(_messages);
    if (server == null) return;
    try {
      final answer = await _http
          .get(server.resolve('/_matrix/client/versions'))
          .timeout(const Duration(seconds: 5));
      return await clock.hear(HttpDate.parse(answer.headers['date'] ?? ''));
    } on Exception {
      if (!clock.isBeyondBelief) return;
      throw const AccountException(AccountFailure.clockDoubtful);
    }
  }

  Future<MatrixClient> _newClient() async {
    final line = FreshTokens(_http);
    final files = FileTransfers(_files, line, _crypto, patience: _filePatience);
    _files.isHeld = (messageId) => _work.scheduled[messageId] != null;
    return MatrixClient(
      store: await MatrixStore.init(
        _messages,
        _trust,
        files,
        limits: _limits,
        botChats: _work.botChats,
      ),
      trust: _trust,
      files: files,
      network: _http,
      line: line,
      waitForSignIn: () {
        _setState(AccountState.passwordNeeded);
        return (_signedInAgain = Completer()).future;
      },
      onEnded: _onEnded,
      beforeSync: directory.beforeSync,
      limits: _limits,
      botChats: _work.botChats,
    );
  }

  /// Runs what begins or ends a session one after the other. Two at once would
  /// delete each other's data.
  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) {
      _requireOpen();
      return step();
    });
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  void _requireOpen() {
    if (_closing != null) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  Future<void> _started(MatrixClient client) async {
    // The SDK goes on without encryption when it cannot load it.
    if (!(client.encryption?.enabled ?? false)) {
      await client.stop();
      throw const AccountException(AccountFailure.encryptionUnavailable);
    }
    await client.readAccess();
    await client.recallNamed(client.rooms);
    _client = client;
    _work.shared.device = client.deviceID!;
    _identity = AccountIdentity(
      userId: client.userID!,
      server: client.homeserver!,
    );
    final queue = _queue = ActionQueue(_work, client);
    _overviews = ChatOverviews(client, queue, _isOwnAtService);
    ignoredPeople = client.ignored;
    _subscriptions
      ..add(client.onSync.stream.listen(_onSync))
      ..add(
        client.onDecryptedTimelineEvent.stream.listen(
          (event) => _look([event.room]),
        ),
      )
      ..add(
        queue.changes.listen((id) => _look([?client.getRoomById(RoomId(id))])),
      )
      ..add(client.onCancelSendEvent.stream.listen((_) => _publishChats()))
      ..add(
        _work.shared.changes
            .where((place) => place.kind == SharedKind.pins)
            .listen((_) => _publishSoon()),
      )
      ..add(client.onSyncStatus.stream.listen(_onSyncStatus));
    client
      ..onEntered = keptChats?.onEntered
      ..isBrought = _arriving.isBrought;
    _lastMessages.attach(client);
    if (_limits == null) {
      if (_sharedTypes(client.homeserver!) case final types?) {
        _sharing.attach(client, types);
      }
    }
    _own.attach(client);
    pictures.attach(client);
    bridges.attach(client);
    joins.attach();
    await botChats.attach(client);
    await _bridged.attach(client);
    _grounds = _bridged.grounds(client.vouchedDevicesOf);
    _subscriptions.add(client.compared.listen((_) => _lookAtGrounds()));
    _logins?.attach(client);
    services.attach(client);
    final isAnswered = state == AccountState.online;
    _setState(AccountState.connecting);
    // The first list that is seen has its order already.
    await _overviews?.settleFirst(client.rooms).onError((_, _) {});
    client.settle();
    _publishChats();
    _look([...client.rooms]);
    _arriving.attach(client);
    // The first answer can be here before all of that was read. Nothing would
    // say so again until the next one, half a minute later.
    if (isAnswered && _client == client) {
      _onSyncStatus(const SyncStatusUpdate(SyncStatus.finished));
    }
    if (_limits == null) {
      unawaited(_files.pictures.dropForgotten().onError((_, _) => false));
    }
    search.attach(client, queue);
    unawaited(client.store.threads.noteAllOlder());
    await client.resumeSending();
    await queue.sendHeldVotes();
    queue.start();
    if (_client == client) scheduled.attach(client);
  }

  void _onSync(SyncUpdate update) {
    _client
      ?..dropOthers()
      ..recallNamedIn(update)
      ..settle(update);
    if (_client?.isAboutPeople(update) ?? false) {
      return _bridged.onSync(update, isAnswer: true);
    }
    _bridged.onSync(update, isHistory: _client?.isHistory(update) ?? false);
    _logins?.onSync(update);
    _arriving
      ..onSync(update)
      ..look();
    // What it notes is in memory at once.
    unawaited(directory.onSync(update));
    keptChats?.onLeft(update.rooms?.leave?.keys ?? const []);
    if (update.accountData?.isNotEmpty ?? false) _onAccountData();
    final joined = update.rooms?.join ?? const <String, JoinedRoomUpdate>{};
    _look(
      [for (final id in joined.keys) ?_client?.getRoomById(RoomId(id))],
      arrival: _client?.arrivalOf(update) ?? Arrival.first,
      arrived: {
        for (final MapEntry(key: id, value: room) in joined.entries)
          id: _arrivedIn(id, room),
      },
      invitations: _invitedIn(update),
    );
  }

  /// The IDs of the events that are new in a chat. What was written before the
  /// user came in is not, although it comes together with that.
  Set<String> _arrivedIn(String chatId, JoinedRoomUpdate update) {
    final events = update.timeline?.events ?? const <MatrixEvent>[];
    bool isEntry(MatrixEvent event) {
      if (event.type != EventTypes.RoomMember ||
          event.stateKey != _identity?.userId ||
          event.content['membership'] != 'join') {
        return false;
      }
      final before = event.unsigned?['prev_content'];
      return before is! Map || before['membership'] != 'join';
    }

    final entry = events.lastIndexWhere(isEntry);
    final added = _arriving.addedAt(chatId);
    return {
      for (final event in events.skip(entry + 1))
        if (BridgeInvitation.isNews(
          added: added,
          written: event.originServerTs,
        ))
          event.eventId,
    };
  }

  /// Those about which the user is asked.
  Set<String> _invitedIn(SyncUpdate update) => {
    for (final id in update.rooms?.invite?.keys ?? const <String>[])
      if (_client?.getRoomById(RoomId(id)) case final room?
          when _arriving.isAsked(_client!, room))
        id,
  };

  void _onAccountData() {
    final client = _client;
    if (client == null) return;
    final before = ignoredPeople;
    final now = client.ignored;
    if (before.length == now.length && before.containsAll(now)) return;
    ignoredPeople = now;
    _ignoredUpdates.add(now);
    for (final timeline in _timelines) {
      timeline.refreshIgnored();
    }
    _look([...client.rooms]);
    unawaited(_showAgain(client, before.difference(now)).onError((_, _) {}));
  }

  /// The server has left out what [people] wrote while they were ignored.
  Future<void> _showAgain(MatrixClient client, Set<String> people) async {
    if (people.isEmpty) return;
    for (final room in [...client.rooms]) {
      if (room.membership != Membership.join) continue;
      for (final id in people) {
        if (room.directChatMatrixID == id ||
            await client.store.getUser(UserId(id), room) != null) {
          await client.reloadNewest(room);
          break;
        }
      }
    }
  }

  /// Looks into [rooms], shows the list once that is done, and then tells what
  /// is new.
  void _look(
    List<Room> rooms, {
    Arrival arrival = Arrival.live,
    Map<String, Set<String>> arrived = const {},
    Set<String> invitations = const {},
  }) {
    final overviews = _overviews;
    if (overviews == null) return;
    rooms = [
      for (final room in rooms)
        if (!_isBotRoom(room)) room,
    ];
    _looking = _looking.then((_) async {
      if (_overviews != overviews) return;
      try {
        await _client?.recallNamed(rooms);
        if (_overviews != overviews) return;
        // As after the first sync. The list is not held up, only its counts are.
        if (rooms.length > 20) {
          await overviews.settleFirst(rooms);
          if (_overviews != overviews) return;
          _publishChats();
        }
        await overviews.refresh(
          rooms,
          open: {..._timelines.map((t) => t.chatId)},
        );
      } catch (_) {
        // Closed meanwhile, or the database failed. The list stays usable.
      }
      if (_overviews != overviews) return;
      // Nobody is told of a message that the list does not show yet. What a
      // bridge brings of long ago is no such message.
      arrived.values.any((ids) => ids.isNotEmpty)
          ? _publishChats()
          : _publishNews();
      unawaited(
        _client
            ?.askForContacts(() {
              if (_overviews == overviews) _publishNews();
            })
            .onError((_, _) {}),
      );
      unawaited(_nameWriters(overviews).onError((_, _) {}));
      for (final timeline in _timelines) {
        timeline.showUnread(overviews.unreadIn(timeline.chatId));
      }
      final client = _client;
      // As they are now: without a new message the list can follow later.
      final pins = _pins;
      _news.add(
        AccountNews(
          arrival,
          chats: [
            for (final room in rooms)
              if (client != null && _isListed(room))
                ChatNews(
                  _toChat(client, room, pinOrder: pins[room.id]),
                  unread: overviews.unreadMessages(room),
                  arrived: arrived[room.id] ?? const {},
                ),
          ],
          invitations: invitations,
        ),
      );
    });
  }

  /// Those who have written last in the chats at the top of the list can be
  /// unknown: a server names whoever writes only once. One question for all.
  Future<void> _nameWriters(ChatOverviews overviews) async {
    final client = _client;
    if (client == null || state != AccountState.online) return;
    final wanted = <Room, String>{};
    for (final chat in chats.take(_mostWriters)) {
      final writer = chat.lastMessage?.senderId;
      final room = client.getRoomById(RoomId(chat.id));
      if (writer != null &&
          room != null &&
          _bridged.nameIn(chat.id, writer) == null) {
        wanted[room] = writer;
      }
    }
    final named = await client.askForWriters(wanted);
    if (named.isEmpty || _overviews != overviews) return;
    _look(named);
  }

  /// More than a screen shows.
  static const _mostWriters = 60;

  void _onSyncStatus(SyncStatusUpdate update) {
    if (update.status == SyncStatus.finished) {
      if (_client case final client? when state != AccountState.online) {
        unawaited(_lookForPage(client).onError((_, _) {}));
        pictures.onOnline();
      }
      // The lists of devices are current now.
      _lookAtGrounds();
      final isAgain = state != AccountState.online;
      _bridged.onOnline(again: isAgain);
      _arriving.onOnline(again: isAgain);
      _lastMessages.onOnline(again: isAgain);
      _logins?.onOnline(again: isAgain);
      services.onOnline();
      _setState(AccountState.online);
      if (isAgain) numbers?.look();
      _look(const []);
      keptChats?.onAnswer();
      unawaited(_listAgain().onError((_, _) {}));
    } else if (update.status == SyncStatus.error) {
      final isExpected = switch (update.error?.exception) {
        // The SDK gives the first sync only ten seconds, then tries again
        // without a limit.
        TimeoutException() => _client?.prevBatch == null,
        // Has its own states.
        MatrixException(error: MatrixError.M_UNKNOWN_TOKEN) => true,
        _ => false,
      };
      if (!isExpected) {
        _setState(AccountState.offline);
        _lastMessages.onOffline();
        keptChats?.onUnreachable();
      }
    }
  }

  Future<void> _listAgain() async {
    if (await _client?.listAgain() ?? false) await _own.signThisAgain();
  }

  void _setState(AccountState value) {
    if (state == value) return;
    state = value;
    _states.add(value);
  }

  /// How long the last look at all chats took, how long ago it was, and the
  /// next one if that waits.
  var _publishCost = Duration.zero;
  final _sincePublished = Stopwatch()..start();
  Timer? _publishLater;

  /// The most that somebody waits for a change that others have made.
  static const _latest = Duration(milliseconds: 600);

  /// After news of the server. Each time all chats are looked at, and a bridge
  /// that brings a hundred of them causes hundreds of changes in a row. So this
  /// takes a sixth of the time at most. One change alone is shown at once.
  void _publishNews() {
    if (_publishLater != null) return;
    final pause = _publishCost * 5;
    final rest = (pause < _latest ? pause : _latest) - _sincePublished.elapsed;
    if (rest <= Duration.zero) return _publishChats();
    _publishLater = Timer(rest, _publishChats);
  }

  void _publishChats() {
    _publishLater?.cancel();
    _publishLater = null;
    if (_chatUpdates.isClosed) return;
    final watch = Stopwatch()..start();
    _publishAll();
    _publishCost = watch.elapsed;
    _sincePublished.reset();
  }

  Map<String, int> get _pins => switch (_identity) {
    final identity? => _work.pinsOf(identity.userId).numbers,
    null => const {},
  };

  late final _ends = EndPlaces(onChanged: _publishChats);

  /// Whether the list has a line for [room].
  bool _isListed(Room room) =>
      room.membership == Membership.join && !room.isSpace && !_isUnlisted(room);

  void _publishAll() {
    final client = _client;
    final pins = _pins;
    final all = <({Chat chat, DateTime time})>[
      if (client != null)
        for (final room in client.rooms)
          if (_isListed(room)) ?_lineOf(client, room, pinOrder: pins[room.id]),
    ];
    _lines = {for (final line in all) line.chat.id: line};
    // The newest activity first: that of the message which the list shows. The
    // order of the SDK also goes by marks of other apps, such as a favourite, by
    // edits and by whatever else has come last. So it does not decide between
    // two of the same time either.
    all.sort((a, b) {
      final byTime = b.time.compareTo(a.time);
      return byTime != 0 ? byTime : a.chat.id.compareTo(b.chat.id);
    });
    chats = List.unmodifiable([for (final (:chat, time: _) in all) chat]);
    if (client != null && _limits == null) joins.follow(chats);
    _chatUpdates.add(chats);
    directory.refresh(client);
    _lastMessages.onList(chats);
    if (_limits == null) joins.carryNames(chats);
    numbers?.look();
  }

  /// The list as it was shown last, by chat.
  var _lines = const <String, ({Chat chat, DateTime time})>{};

  /// What the list shows of [room], and the time that gives it its place. While
  /// something of it is still to be read, a chat keeps its message and its
  /// place, and a new one is not there yet: nothing is shown where it would not
  /// stay.
  ({Chat chat, DateTime time})? _lineOf(
    MatrixClient client,
    Room room, {
    required int? pinOrder,
  }) {
    final last = _lines[room.id];
    final isUnsettled = client.isUnsettled(room.id);
    if (isUnsettled && last == null) return null;
    final keeps =
        last != null &&
        (isUnsettled || (_overviews?.awaitsLook(room) ?? false));
    final chat = _toChat(
      client,
      room,
      pinOrder: pinOrder,
      kept: keeps ? last.chat : null,
    );
    return (
      chat: chat,
      time: keeps
          ? last.time
          : _cameAt(
              room,
              chat.lastMessage?.id,
              chat.lastMessage?.time ?? _beginOf(client, room),
            ),
    );
  }

  /// How far ahead the clocks of others may be.
  static const _aheadAtMost = Duration(minutes: 5);

  /// The [time] of what the list shows of [room]. Who wrote it can have named any
  /// time, and with one in the future the chat would stand above all others until
  /// then. So when it was here first counts instead.
  DateTime _cameAt(Room room, String? messageId, DateTime time) {
    final now = _now();
    if (!time.isAfter(now.add(_aheadAtMost))) return time;
    final id = messageId ?? room.lastEvent?.eventId ?? '';
    if (_trust.arrivalOf(room.id, id) case final known?) {
      return known.isAfter(now) ? now : known;
    }
    unawaited(
      _trust
          .noteArrival(room.id, id, now, isOnly: _limits == null)
          .onError((_, _) {}),
    );
    return now;
  }

  /// For a chat without a message that is known: when the user came in, or when
  /// it was made. Nobody has meant the time at which a bridge has brought it, so
  /// it stands below all others until there is a message.
  DateTime _beginOf(MatrixClient client, Room room) {
    final last = room.lastEvent;
    final known = last == null || last.originServerTs == _never
        ? null
        : last.originServerTs;
    if (LastEvent.isBrought(room) ?? _arriving.isBrought(room.id) ?? false) {
      return known ?? _never;
    }
    final own = room.getState(EventTypes.RoomMember, client.userID!);
    // Not when only the own name or picture has changed.
    final isEntry =
        own is MatrixEvent &&
        switch (own.unsigned?['prev_content']) {
          {'membership': 'join'} => false,
          _ => true,
        };
    final made = switch (room.getState(EventTypes.RoomCreate)) {
      final MatrixEvent created => created.originServerTs,
      _ => _never,
    };
    final begin = known ?? made;
    return isEntry && own.originServerTs.isAfter(begin)
        ? own.originServerTs
        : begin;
  }

  static final _never = DateTime.fromMillisecondsSinceEpoch(0);

  bool _isUnlisted(Room room) =>
      _bridged.hides && (_isBotRoom(room) || _bridged.isComing(room.id));

  @override
  bool get hidesBots => _bridged.hides;

  @override
  set hidesBots(bool value) {
    if (value == _bridged.hides) return;
    _bridged.hides = value;
    _connections.clear();
    for (final timeline in _timelines) {
      timeline.refreshIgnored();
    }
    _publishChats();
    _countAgain(null);
    _lookAtGrounds();
  }

  /// Who the user is at a service can have changed, and with it what is unread
  /// in [chatIds], in all chats if null. So can the names in what was read of a
  /// chat for the list and for notices.
  void _countAgain(Set<String>? chatIds) {
    final overviews = _overviews;
    for (final room in _client?.rooms ?? const <Room>[]) {
      final isRead = overviews?.holds(room.id) ?? false;
      final isMeant =
          chatIds?.contains(room.id) ??
          (_bridged[room.id] != null ||
              // One whose bridge is gone has the names of before.
              isRead && overviews!.hasOldNames(room));
      if (isMeant && (isRead || room.notificationCount > 0)) {
        _toCount.add(room.id);
      }
    }
    if (!_isCounting && _toCount.isNotEmpty) unawaited(_countOn());
  }

  final _toCount = <String>{};
  var _isCounting = false;

  /// So many at once that a new message does not wait for hundreds of chats.
  static const _countedAtOnce = 20;

  /// What stands at the top of the list comes first.
  Future<void> _countOn() async {
    _isCounting = true;
    try {
      while (_toCount.isNotEmpty) {
        final client = _client;
        if (client == null) return _toCount.clear();
        final listed = [
          for (final chat in chats)
            if (_toCount.contains(chat.id)) chat.id,
        ];
        final part = {
          ...(listed.isEmpty ? _toCount : listed).take(_countedAtOnce),
        };
        _toCount.removeAll(part);
        _look([for (final id in part) ?client.getRoomById(RoomId(id))]);
        await _looking;
      }
    } finally {
      _isCounting = false;
    }
  }

  bool _isOwnAtService(String chatId, String userId) =>
      switch (_bridged[chatId]) {
        null => false,
        final look => _bridged.ownOf(look).contains(userId),
      };

  /// Whether nobody but a bot is there to talk to. What is said there is told
  /// nowhere else, whatever the user has chosen.
  bool _isBotRoom(Room room) =>
      botChats.hides(room) && !_bridged.isLeftOver(room.id) ||
      _bridged.isBotChat(room.id);

  @override
  List<Chat> get chatsWithBots => switch (_client) {
    null => const [],
    final client => [
      for (final room in client.rooms)
        if (room.membership == Membership.join &&
            _bridged.hides &&
            _isBotRoom(room))
          _toChat(client, room, pinOrder: null),
    ],
  };

  @override
  Future<void> setOwnAtService(
    String chatId,
    String userId, {
    required bool isOwn,
  }) => quietly(() => _bridged.setOwn(chatId, userId, isOwn: isOwn));

  bool _publishesSoon = false;

  /// Many pins can arrive one after the other. The list is shown once.
  void _publishSoon() {
    if (_publishesSoon) return;
    _publishesSoon = true;
    Timer.run(() {
      _publishesSoon = false;
      _publishChats();
    });
  }

  /// With [kept] its last message is that of before, see [_lineOf].
  Chat _toChat(
    MatrixClient client,
    Room room, {
    required int? pinOrder,
    Chat? kept,
  }) {
    final contact = client.contactIn(room);
    final look = _bridged[room.id];
    // How it is called and looks does not wait until everybody is known.
    final likely = client.likelyIn(room);
    final person = contact ?? likely;
    final people = [
      for (final id
          in look != null && look.isResolved
              ? look.people.take(_mostNamed)
              : likely != null
              ? [likely]
              : {?room.directChatMatrixID, ...?room.summary.mHeroes})
        if (id != client.userID) _personIn(client, room, id),
    ];
    // The name that a bridge gives a private chat is that of the person, who has
    // one of their own here.
    final name = person != null && look != null && client.isNamedByBridge(room)
        ? ''
        : switch (cleanName(room.name)) {
            // As if it were the number of the person.
            final number when person != null && isNumberLike(number) =>
              statedNumber(number),
            final name => name,
          };
    final isWithBot = _isBotRoom(room);
    final former = contact == null
        ? const <String>[]
        : _bridged.formerIn(room.id);
    return Chat(
      id: room.id,
      name: name.isEmpty ? null : name,
      people: [
        for (final person in people)
          if (person.name.isNotEmpty) person.name,
      ],
      nameless: [
        for (final person in people)
          if (person.name.isEmpty) ?person.mark,
      ],
      contactMark: people.where((p) => p.id == person).firstOrNull?.mark,
      count: _countIn(room, look),
      isDirect: contact != null,
      contactId: contact,
      likelyId: likely,
      pictureId: client.pictureOfChat(room, contactId: person),
      formerIds: former,
      number: person == null
          ? null
          // Also the one that the bridge had for them before.
          : [
              person,
              ...former,
            ].map((id) => _bridged.numberIn(room, id)).nonNulls.firstOrNull,
      isEncrypted: client.isEncrypted(room),
      unread: isWithBot ? 0 : _overviews!.unread(room),
      mentions: isWithBot ? 0 : _overviews!.mentions(room),
      isMarkedUnread: !isWithBot && _queue!.isMarkedUnread(room),
      notices: _noticeRules.of(client, room.id),
      pinOrder: pinOrder,
      endOrder: isWithBot ? null : _ends.orderOf(room),
      goesOnIn: isWithBot ? null : _successorOf(client, room),
      isQuiet: !isWithBot && room.tags.containsKey(TagType.lowPriority),
      lastMessage: isWithBot
          ? null
          : kept != null
          ? kept.lastMessage
          : _overviews!.lastMessage(room),
      isLastUnknown: kept?.isLastUnknown ?? LastEvent.isUnknown(room),
      isWithBot: isWithBot,
      bridge: look == null
          ? null
          : _connections[room.id] ??= _bridgeOf(client, room, look),
    );
  }

  /// Where the chat of a bridge goes on. Whoever may change the state of a room
  /// can write that, and it puts the chat out of sight. So it counts only by the
  /// word of the bot that also made the other chat, or if both chats are of one
  /// bridge and name each other.
  String? _successorOf(MatrixClient client, Room room) {
    final end = room.getState(EventTypes.RoomTombstone);
    if (end is! Event) return null;
    final next = end.content['replacement_room'];
    if (next is! String || next == room.id) return null;
    final to = client.getRoomById(RoomId(next));
    final bridge = _bridged.madeBy(next);
    if (to == null || to.membership != Membership.join || bridge == null) {
      return null;
    }
    // Otherwise two that name each other would both go.
    if (to.getState(EventTypes.RoomTombstone)?.content['replacement_room'] ==
        room.id) {
      return null;
    }
    // What one bridge has made is not for the bot of another to end.
    final own = _bridged.madeBy(room.id);
    if (own != null && own.id != bridge.id) return null;
    if (end.senderId == bridge.bot) return next;
    final before = to.getState(EventTypes.RoomCreate)?.content['predecessor'];
    return own != null && before is Map && before['room_id'] == room.id
        ? next
        : null;
  }

  /// As many as a server names of a chat without a name.
  static const _mostNamed = 5;

  /// Without its ID nobody could see that a name is not theirs.
  static Person _personIn(MatrixClient client, Room room, String id) {
    final person = client.personIn(room, id);
    return posesAsId(person.name, userId: id)
        ? client.personFound(id, null)
        : person;
  }

  /// How many are in it with the user, without those who are hidden.
  static int? _countIn(Room room, ResolvedRoom? look) =>
      switch (room.summary.mJoinedMemberCount) {
        final count? when count > (look?.hidden.length ?? 0) =>
          count - (look?.hidden.length ?? 0),
        _ => null,
      };

  ChatBridge _bridgeOf(MatrixClient client, Room room, ResolvedRoom look) {
    final ConfirmedBridge(:bot, :service) = look.bridge;
    Person person(String id) => _personIn(client, room, id);
    return ChatBridge(
      id: look.bridge.id.value,
      account: _bridged.loginOf(room.id),
      service: service.value,
      name: _bridged.knownOf(look)?.shown.serviceName.value ?? service.value,
      bot: person(bot),
      hidden: [for (final id in look.hidden) person(id)],
      own: _bridged.ownOf(look),
      ownNumber: _bridged
          .ownOf(look)
          .map((id) => _bridged.numberIn(room, id))
          .nonNulls
          .firstOrNull,
      people: look.people,
      botChatId: _bridged.botChatWith(bot),
    );
  }

  @override
  Stream<AccountState> get states => _states.stream;

  @override
  AccountIdentity? get identity => _identity;

  @override
  String? get identityKey => _own.publicKey;

  @override
  OwnIdentity get ownIdentity => _own;

  @override
  Stream<List<Chat>> get chatUpdates => _chatUpdates.stream;

  @override
  Stream<AccountNews> get news => _news.stream;

  static final _hostName = RegExp(r'^[\w.:-]+$');

  @override
  Future<ServerInfo> findServer(String name) => quietly(() async {
    final entered = Uri.tryParse(name.contains('://') ? name : 'https://$name');
    if (entered == null ||
        !_hostName.hasMatch(entered.host) ||
        // Looks like one server and leads to another.
        entered.userInfo.isNotEmpty) {
      throw const AccountException(AccountFailure.invalidServer);
    }
    if (!_http.accepts(entered)) throw const InsecureAddress();
    return _waysOf(await _delegated(entered) ?? entered, entered.authority);
  });

  @override
  Future<ServerInfo> ownServer() => quietly(() async {
    final client = _signedIn;
    final info = await _waysOf(client.homeserver!, client.userID!.domain!);
    // What was begun in the browser goes on there.
    return client.isFromBrowser && info.usesOAuth
        ? ServerInfo(
            info.address,
            const {SignInMethod.browser},
            usesOAuth: true,
            name: info.name,
          )
        : info;
  });

  /// A password is offered wherever the server lists one, also beside the
  /// browser. If it says nothing about that, there is none.
  Future<ServerInfo> _waysOf(Uri address, String name) async {
    final talk = ServerTalk(_http, address);
    final bool usesOAuth;
    ServerAnswer? answer;
    try {
      await _api(address).getVersions().timeout(_lookupTimeout);
      usesOAuth = await OAuthServer.find(_http.brief, address) != null;
      try {
        answer = await talk.get('v3/login');
        if (!answer.isYes && !usesOAuth) throw answer.refusal;
      } catch (_) {
        if (!usesOAuth) rethrow;
      }
    } on Exception catch (e) {
      if (failureOf(e)
          case AccountFailure.refused || AccountFailure.unexpected) {
        throw const AccountException(AccountFailure.invalidServer);
      }
      rethrow;
    }
    final types = {
      if (answer?.json['flows'] case final List<Object?> flows)
        for (final flow in flows)
          if (flow case {'type': final String type}) type,
    };
    return ServerInfo(
      address,
      {
        if (usesOAuth || types.contains(AuthenticationTypes.sso))
          SignInMethod.browser,
        if (types.contains(AuthenticationTypes.password)) SignInMethod.password,
      },
      usesOAuth: usesOAuth,
      name: name,
    );
  }

  static const _lookupTimeout = Duration(seconds: 30);

  MatrixApi _api(Uri address, [String? token]) => MatrixApi(
    homeserver: address,
    accessToken: token,
    httpClient: _http.brief,
  );

  /// The address that a domain names for its Matrix server.
  Future<Uri?> _delegated(Uri domain) async {
    final http.Response response;
    try {
      response = await _http.brief
          .getFollowing(domain.resolve('/.well-known/matrix/client'))
          .timeout(_lookupTimeout);
    } on InsecureAddress {
      rethrow;
    } on Exception {
      return null; // the server itself decides whether it can be reached
    }
    if (response.statusCode != 200) return null;
    final Uri address;
    try {
      address = DiscoveryInformation.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>,
      ).mHomeserver.baseUrl;
    } catch (_) {
      return null; // some websites answer every address with a page
    }
    if (!_http.accepts(address) || address.userInfo.isNotEmpty) {
      throw const InsecureAddress();
    }
    return address;
  }

  @override
  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  }) => _step(() async {
    _require(AccountState.signedOut);
    await _requireAt(server, user);
    final session = await logIn(
      ServerTalk(_http, server.address),
      user: user,
      password: password,
      deviceName: deviceName,
    );
    await _begin(server.address, session, deviceName);
  });

  /// A whole ID names its server. The password goes there or nowhere.
  Future<void> _requireAt(ServerInfo server, String user) async {
    final home = serverOfId(user);
    if (home == null && user.contains(':')) {
      // Meant as a whole ID, but nobody can say of which server.
      throw const AccountException(AccountFailure.wrongCredentials);
    }
    if (home == null || home.toLowerCase() == server.name.toLowerCase()) return;
    try {
      final at = Uri.parse('https://$home');
      if ((await _delegated(at) ?? at) == server.address) return;
    } on Exception {
      // Whoever knows more about it asks for that server by its name.
    }
    throw const AccountException.refused(RefusalReason.otherServer);
  }

  /// [origin] says that the account was made just now.
  Future<void> _begin(
    Uri server,
    NewSession session,
    String deviceName, {
    Origin? origin,
  }) async {
    // Until the session is stored, only this knows of a new account.
    const kept = {OwnNote.signUp};
    try {
      _requireOpen();
      await _wipe(keep: kept);
      final chosen = _firstChosen ?? const <String>{};
      _firstChosen = null;
      _limits?.choose(chosen);
      await _limits?.clock?.note();
      for (final id in chosen) {
        await _trust.keepChat(id, isFetched: true);
      }
      final client = await _newClient();
      await client.init(
        newToken: session.token,
        newTokenExpiresAt: session.expiresAt,
        newRefreshToken: session.refresh,
        newOidcClientId: session.oauth?.clientId,
        newHomeserver: server,
        newUserID: UserId(session.userId),
        newDeviceID: DeviceId(session.deviceId),
        newDeviceName: deviceName,
        waitForFirstSync: false,
      );
      await _noteMade(origin);
      await _started(client);
    } catch (_) {
      // Nothing of the new session was in use yet.
      try {
        await _stop();
        _setState(AccountState.signedOut);
        await _wipe(keep: kept);
      } finally {
        await _drop(server, session).onError((_, _) {});
      }
      rethrow;
    }
  }

  /// The session is stored: how the account came to be is noted beside it, and
  /// nothing of its making is left.
  Future<void> _noteMade(Origin? origin) async {
    // A device that somebody else manages sets up no identity.
    if (origin != null && _limits == null) {
      await _trust.noteOwn(OwnNote.origin, origin.name);
    }
    await _trust.noteOwn(
      OwnNote.deviceSince,
      '${_now().millisecondsSinceEpoch}',
    );
    await _trust.noteOwn(OwnNote.signUp, null);
  }

  SignUpNote? get _signUpNote {
    final note = SignUpNote.fromJson(_trust.own(OwnNote.signUp));
    return note != null && note.until.isAfter(_now()) ? note : null;
  }

  @override
  BegunSignUp? get begunSignUp => switch (_signUpNote) {
    final note? when _client == null => BegunSignUp(
      server: note.name,
      mail: note.mail?.address,
      name: note.user,
    ),
    _ => null,
  };

  @override
  Future<SignUp?> beginSignUp(ServerInfo server) => quietly(() async {
    _require(AccountState.signedOut);
    return MatrixSignUp.begin(
      server,
      _desk(server),
      before: _signUpNote,
      now: _now(),
    );
  });

  @override
  SignUp? continueSignUp(SignUp signUp) =>
      signUp is MatrixSignUp && state == AccountState.signedOut
      ? signUp.at(_desk(signUp.server))
      : null;

  SignUpDesk _desk(ServerInfo server) => (
    network: _http,
    save: (note) => _trust.noteOwn(OwnNote.signUp, note?.toJson()),
    run: (step) => _step(() {
      _require(AccountState.signedOut);
      return step();
    }),
    enter: (session, deviceName) =>
        _begin(server.address, session, deviceName, origin: Origin.app),
  );

  @override
  Future<SignUp?> resumeSignUp() => quietly(() async {
    final note = _signUpNote;
    if (note == null) throw const AccountException(AccountFailure.wrongState);
    // At the same address, whatever the name leads to by now: the mail and the
    // code belong to it.
    return beginSignUp(await _waysOf(note.address, note.name));
  });

  @override
  Future<void> forgetSignUp() =>
      _step(() => _trust.noteOwn(OwnNote.signUp, null));

  @override
  Future<void> continueSession(String password) => _step(() async {
    _require(AccountState.passwordNeeded);
    final client = _client!;
    final session = await logIn(
      ServerTalk(_http, client.homeserver!),
      user: client.userID!,
      password: password,
      deviceId: client.deviceID,
      deviceName: client.deviceName ?? '',
    );
    await _continue(client, session);
  });

  Future<void> _continue(MatrixClient client, NewSession session) async {
    if (session.userId != client.userID ||
        session.deviceId != client.deviceID) {
      await _drop(client.homeserver!, session);
      throw const AccountException(AccountFailure.refused);
    }
    if (session.oauth != null || client.isFromBrowser) {
      // Before the tokens, so that an end of the program does not lose it.
      await _trust.noteOwn(OwnNote.unlisted, 'perhaps');
    }
    // Not through `init`: the SDK keeps a new token there only together with
    // a refresh token.
    await client.continueWith(
      session.token,
      expiresAt: session.expiresAt,
      refresh: session.refresh,
      clientId: session.oauth?.clientId,
    );
    _setState(AccountState.connecting);
    final waiting = _signedInAgain;
    _signedInAgain = null;
    waiting?.complete();
  }

  @override
  BrowserSignIn? get browserSignIn => _trust.attempt?.shown;

  @override
  Future<BrowserSignIn> beginInBrowser(
    ServerInfo server, {
    required Uri returnTo,
    required AppIntroduction app,
    bool isNewAccount = false,
  }) async {
    late final BrowserSignIn begun;
    await _step(() async {
      final client = _client;
      if (client == null) _require(AccountState.signedOut);
      if (client != null && server.address != client.homeserver) {
        throw const AccountException(AccountFailure.wrongState);
      }
      final attempt = await BrowserAttempt.begin(
        _http,
        server,
        returnTo: returnTo,
        app: app,
        deviceId: client?.deviceID,
        isNewAccount: isNewAccount && client == null,
        now: _now(),
      );
      await _trust.setAttempt(attempt);
      begun = attempt.shown;
    });
    return begun;
  }

  @override
  Future<void> cancelInBrowser() => _step(() => _trust.setAttempt(null));

  @override
  Future<void> finishInBrowser(Uri answer) => _step(() async {
    final attempt = _trust.attempt;
    if (attempt == null) {
      throw const AccountException(AccountFailure.signInExpired);
    }
    // Before anything is done with it, so that no answer works twice.
    await _trust.setAttempt(attempt.spent);
    try {
      await _use(attempt, answer);
    } catch (_) {
      // Whoever opens the app next has to learn that the lock was faster.
      await _trust
          .setAttempt(_closing == null ? null : attempt.spent)
          .onError((_, _) {});
      rethrow;
    }
    await _trust.setAttempt(null);
  });

  Future<void> _use(BrowserAttempt attempt, Uri answer) async {
    final given = attempt.read(answer, _now());
    final client = _client;
    if (attempt.shown.isRenewal
        ? client == null || client.deviceID != attempt.deviceId
        : state != AccountState.signedOut) {
      throw const AccountException(AccountFailure.signInExpired);
    }
    final server = attempt.shown.server;
    final session = attempt.oauth == null
        ? await _loginWith(given, attempt)
        : await _exchange(given, attempt);
    if (client != null) {
      await _continue(client, session);
    } else {
      await _begin(
        server,
        session,
        attempt.deviceName,
        origin: attempt.shown.isNewAccount ? Origin.browser : null,
      );
    }
    if (session.oauth != null) {
      // The page cannot be told the name. Without it the session works too.
      unawaited(
        _client!
            .updateDevice(
              DeviceId(session.deviceId),
              displayName: attempt.deviceName,
            )
            .onError((_, _) {}),
      );
    }
  }

  Future<NewSession> _loginWith(String token, BrowserAttempt attempt) async {
    final answer = await ServerTalk(_http, attempt.shown.server).post(
      'v3/login',
      {
        'type': AuthenticationTypes.token,
        'token': token,
        if (attempt.shown.isRenewal) 'device_id': attempt.deviceId,
        'initial_device_display_name': attempt.deviceName,
        'refresh_token': true,
      },
    );
    if (!answer.isYes) throw answer.refusal;
    return NewSession.maybeFrom(answer.json) ??
        (throw const AccountException(AccountFailure.refused));
  }

  Future<NewSession> _exchange(String code, BrowserAttempt attempt) async {
    final oauth = attempt.oauth!;
    final OAuthTokens tokens;
    try {
      tokens = await OAuthServer.askForTokens(_http.brief, oauth.tokens, {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': '${attempt.returnTo}',
        'client_id': oauth.clientId,
        'code_verifier': oauth.verifier,
      });
    } on OAuthRefusal {
      throw const AccountException(AccountFailure.refused);
    }
    NewSession session(String userId) => NewSession.withOAuth(
      userId: userId,
      deviceId: attempt.deviceId,
      tokens: tokens,
      clientId: oauth.clientId,
      revocation: oauth.revocation,
    );
    try {
      final owner = await _api(
        attempt.shown.server,
        tokens.access,
      ).getTokenOwner().timeout(_lookupTimeout);
      // Another device would mean that the tokens belong to another sign-in.
      if (owner.deviceId != attempt.deviceId || !isUserId(owner.userId)) {
        throw const AccountException(AccountFailure.refused);
      }
      return session(owner.userId);
    } catch (_) {
      await _drop(attempt.shown.server, session('')).onError((_, _) {});
      rethrow;
    }
  }

  /// What the server said last. Null until it has answered.
  bool? _hasPage;

  /// Servers can get such a page, or lose it, during a session.
  Future<void> _lookForPage(MatrixClient client) async {
    final page = await client.findAccountPage();
    if (_client == client) _hasPage = page != null;
  }

  @override
  bool get hasAccountPage => _hasPage ?? _client?.isFromBrowser ?? false;

  @override
  Future<Uri> accountPage() =>
      quietly(() => _signedIn.accountPage('org.matrix.profile'));

  @override
  Future<void> signOut({
    bool loseKeys = false,
    bool cancelsScheduled = false,
  }) => _step(() async {
    final client = _client;
    if (client == null) throw const AccountException(AccountFailure.wrongState);
    // The backup is no help if the only key to it goes with this device.
    final holdsOnlyKey = _own.heldKey != null && !_own.status.hasOtherDevices;
    if (!loseKeys &&
        (holdsOnlyKey ||
            (await client.store.getInboundGroupSessionsToUpload())
                .isNotEmpty)) {
      throw const AccountException(AccountFailure.keysNotBackedUp);
    }
    await scheduled.letGo(() => _endSession(client), cancels: cancelsScheduled);
    _setState(AccountState.signedOut);
  });

  Future<void> _endSession(MatrixClient client) async {
    // What was written here last is for the other devices.
    await _sharing.finish();
    await connections.close(patience: const Duration(seconds: 4));
    // Afterwards nobody could delete what was entered there.
    await botChats.finish();
    client.isLeaving = true;
    try {
      if (!client.isFromBrowser || !await _revoke(client)) {
        // A token that has run out would end nothing.
        final token = await client.lastToken();
        if (token != null) await _logOut(client.homeserver!, token);
      }
    } catch (_) {
      client.isLeaving = false;
      rethrow;
    }
    await _stop();
    await _wipe();
  }

  /// False if the server has given up the way on which the session was begun.
  /// Then the token counts like any other, or not at all.
  Future<bool> _revoke(MatrixClient client) async {
    try {
      await client.revoke();
      return true;
    } on NoOAuth {
      return false;
    }
  }

  /// Ends a session that never came into use here.
  Future<void> _drop(Uri server, NewSession session) async {
    final oauth = session.oauth;
    if (oauth == null) return _logOut(server, session.token);
    final refresh = session.refresh;
    await OAuthServer.endSession(
      _http,
      oauth.revocation,
      oauth.clientId,
      refresh ?? session.token,
      isRefresh: refresh != null,
    );
  }

  /// If the server cannot be reached this fails: the session would live on.
  Future<void> _logOut(Uri server, String token) async {
    try {
      await _api(server, token).logout().timeout(_lookupTimeout);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_UNKNOWN_TOKEN) rethrow;
    }
  }

  Future<void> _onEnded(MatrixClient client) => _inTurn(() async {
    // Signed out in the meantime: a rejected token was the expected answer.
    if (_client != client) return;
    final session = (identity: _identity!, since: _now());
    _sharing.detach(); // or it could write its key down once more
    await _trust.markEnded(session);
    await _stop();
    if (_limits != null) {
      // Nothing waits there for a new sign-in. Only who it was is still shown.
      await _wipe();
      _identity = session.identity;
      return _setState(AccountState.ended);
    }
    await search.clear();
    await MatrixStore.wipe(_messages, keepMessages: true);
    await _showEnded(session);
  });

  Future<void> _showEnded(EndedSession session) async {
    final left = session.since.add(_keepEndedData).difference(_now());
    if (left <= Duration.zero) return _wipe();
    _identity = session.identity;
    _setState(AccountState.ended);
    _deletion = Timer(left, () => unawaited(deleteEndedData()));
  }

  @override
  Future<void> deleteEndedData() => _step(() async {
    _require(AccountState.ended);
    await _wipe();
    _setState(AccountState.signedOut);
  });

  /// Closes everything that shows or changes messages.
  Future<void> _stop() async {
    await keptChats?.finish();
    for (final timeline in _timelines.toList()) {
      await timeline.close();
    }
    for (final settings in _settings.toList()) {
      await settings.close();
    }
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    await connections.close();
    numbers?.pause();
    await scheduled.detach();
    await search.detach();
    _sharing.detach();
    _arriving.detach();
    _lastMessages.detach();
    _logins?.detach();
    _bridged.detach();
    joins.detach();
    _grounds = null;
    services.detach();
    _connections.clear();
    bridges.detach();
    pictures.detach();
    await botChats.detach();
    await _own.detach();
    final client = _client;
    _client = null;
    _hasPage = null;
    _overviews = null;
    ignoredPeople = const {};
    await _queue?.stop();
    _queue = null;
    await client?.stop();
    // The next session can be that of somebody else.
    _limits?.choose(const {});
    _publishChats();
  }

  Future<void> _wipe({Set<OwnNote> keep = const {}}) async {
    _deletion?.cancel();
    _identity = null;
    await search.clear();
    if (_limits == null) {
      await MatrixStore.wipe(_messages);
      await _trust.clear(keep: keep);
      await _work.clear();
      return _clearFiles();
    }
    // The app says that everything is gone, so this waits until it is.
    await deleteForGood(_messages, () => MatrixStore.wipe(_messages));
    await _trust.clear(keep: keep);
    await _trust.keepOnly(chosen: const {}, known: (_) => false);
    await _work.clearForGood();
    await _clearFiles();
  }

  Future<void> _step(Future<void> Function() step) =>
      quietly(() => _inTurn(step));

  void _require(AccountState expected) {
    if (state != expected) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  MatrixClient get _signedIn =>
      _client ?? (throw const AccountException(AccountFailure.wrongState));

  /// For the API of a bridge. They belong to the session of this moment.
  ApiTokens get apiTokens => MatrixApiTokens(_signedIn);

  @override
  Future<String> createChat(List<String> userIds, {String? name}) =>
      directory.createChat(userIds, name: name);

  @override
  Future<ChatTimeline> openTimeline(String chatId) => quietly(() async {
    final client = _signedIn;
    final room = _joined(chatId);
    final timeline = await MatrixTimeline.open(
      client,
      room,
      queue: _queue!,
      onClosed: _onClosed,
    );
    _timelines.add(timeline);
    if (timeline.canHaveOlderUnread) {
      try {
        await _overviews?.refresh([room], open: {chatId});
      } catch (_) {
        // Closed meanwhile, or the database failed. It shows what it has.
      }
      timeline.showUnread(_overviews?.unreadIn(chatId) ?? const []);
    }
    if (_client != client) {
      await timeline.close();
      throw const AccountException(AccountFailure.wrongState);
    }
    return timeline;
  });

  /// What a new text is in a chat, whether that is open or not.
  Future<Map<String, Object?>> _prepareForLater(
    String chatId,
    String text,
    SendTarget target,
  ) => _withTimeline(chatId, (chat) => chat.textForLater(text, target));

  Future<List<NewMessage>> _prepareFilesForLater(
    String chatId,
    List<NewAttachment> files,
    SendTarget target,
  ) => _withTimeline(chatId, (chat) => chat.filesForLater(files, target));

  Future<T> _withTimeline<T>(
    String chatId,
    Future<T> Function(MatrixTimeline timeline) act,
  ) async {
    if (_isBotChat(chatId)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final open = _timelines.where((t) => t.chatId == chatId).firstOrNull;
    if (open != null) return act(open);
    final own = await MatrixTimeline.open(
      _signedIn,
      _joined(chatId),
      queue: _queue!,
      onClosed: (_) {},
    );
    try {
      return await act(own);
    } finally {
      await own.close();
    }
  }

  /// Not an invitation, of which nothing may be loaded.
  Room _joined(String chatId) {
    final room = _signedIn.getRoomById(RoomId(chatId));
    if (room?.membership != Membership.join) {
      throw const AccountException.refused(RefusalReason.notFound);
    }
    return room!;
  }

  Future<void> _closeChat(String chatId) async {
    for (final timeline in _timelines.toList()) {
      if (timeline.chatId == chatId) await timeline.close();
    }
    for (final settings in _settings.toList()) {
      if (settings.chatId == chatId) await settings.close();
    }
  }

  @override
  Future<ChatSettings> openSettings(String chatId) => quietly(() async {
    final client = _signedIn;
    final settings = await MatrixSettings.open(
      client,
      _joined(chatId),
      preparePicture: _preparePicture,
      onClosed: _settings.remove,
    );
    _settings.add(settings);
    if (_client != client) {
      await settings.close();
      throw const AccountException(AccountFailure.wrongState);
    }
    return settings;
  });

  @override
  Future<void> leave(String chatId, {bool losesScheduled = false}) =>
      quietly(() async {
        if (!losesScheduled && await scheduled.hasIn(chatId)) {
          throw const AccountException(AccountFailure.unsentMessages);
        }
        Future<void> leave() async {
          await directory.leave(_signedIn, _joined(chatId));
          await scheduled.cancelIn(chatId);
        }

        await (keptChats?.leaving(chatId, leave) ?? leave());
        await _closeChat(chatId);
      });

  @override
  Future<bool> isFromBridge(String chatId) => quietly(() async {
    if (_bridged[chatId] != null || _bridged.isBotChat(chatId)) return true;
    final marks = await _signedIn.store.bridgeMarks.read({chatId});
    return marks[chatId]?.isNotEmpty ?? false;
  });

  @override
  Future<void> setNotices(String chatId, ChatNotices notices) =>
      quietly(() async {
        await _noticeRules.set(_signedIn, _joined(chatId).id, notices);
        _publishChats();
      });

  @override
  Stream<Set<String>> get ignoredUpdates => _ignoredUpdates.stream;

  @override
  Future<void> ignore(String userId) => _setIgnored(userId, isIgnored: true);

  @override
  Future<void> stopIgnoring(String userId) =>
      _setIgnored(userId, isIgnored: false);

  Future<void> _setIgnored(String userId, {required bool isIgnored}) =>
      quietly(() async {
        final client = _signedIn;
        if (!isUserId(userId) || userId == client.userID) {
          throw const AccountException.refused(RefusalReason.invalidInput);
        }
        await client.setIgnored(userId, isIgnored: isIgnored);
      });

  @override
  Future<void> markRead(
    String chatId, {
    String? messageId,
    Map<String?, String>? lanes,
    required bool tellOthers,
  }) => quietly(() async {
    final room = _joined(chatId);
    final (client, queue) = (_signedIn, _queue!);
    await (lanes == null
        ? readAll(
            client,
            room,
            queue,
            messageId: messageId,
            tellOthers: tellOthers,
          )
        : readLanes(client, room, queue, lanes, tellOthers: tellOthers));
  });

  @override
  Future<void> markUnread(String chatId) => quietly(() async {
    if (_queue!.isMarkedUnread(_joined(chatId))) return;
    await _queue!.add(chatId, ActionKind.markUnread);
  });

  @override
  Future<void> setQuiet(String chatId, {required bool isQuiet}) =>
      quietly(() async {
        final room = _joined(chatId);
        if (_isBotChat(chatId)) {
          throw const AccountException(AccountFailure.wrongState);
        }
        await (isQuiet
            ? room.addTag(TagType.lowPriority)
            : room.removeTag(TagType.lowPriority));
        // What did not go out there has to be known before it is folded away.
        _look([room]);
      });

  void _onClosed(MatrixTimeline timeline) {
    _timelines.remove(timeline);
    if (!_timelines.any((t) => t.chatId == timeline.chatId)) {
      _sharing.onLeft(timeline.chatId);
    }
  }

  @override
  StateSharing? get sharing => _sharing.isAttached ? _sharing : null;

  @override
  PinOrder orderAt(KeptPlace place) => switch (place) {
    KeptPlace.top => PinOrder.of(_pins),
    KeptPlace.end => PinOrder.of({
      for (final room in _client?.rooms ?? const <Room>[])
        if (_isListed(room)) room.id: ?_ends.orderOf(room),
    }, place: place),
  };

  @override
  Future<void> keep(KeptPlace place, Map<String, int> numbers) => quietly(
    () async {
      final pins = _pins;
      final rooms = <Room, int>{};
      for (final MapEntry(key: chatId, :value) in numbers.entries) {
        // One that stands there already may be on another device only.
        if (place == KeptPlace.top && pins.containsKey(chatId)) {
          if (_client?.getRoomById(RoomId(chatId)) case final room?) {
            rooms[room] = value;
          }
          continue;
        }
        rooms[_joined(chatId)] = value;
        if (!_mayKeep(chatId) || _isBotChat(chatId)) {
          throw const AccountException(AccountFailure.wrongState);
        }
      }
      if (place == KeptPlace.top) {
        final writing = _work.pin(_writer, numbers);
        _publishChats();
        await writing;
        final ends = {
          for (final room in rooms.keys)
            if (_ends.orderOf(room) != null) room: null,
        };
        // Without a connection it stays there, and the top counts.
        if (ends.isNotEmpty) _ends.set(ends).ignore();
        return;
      }
      final before = {
        for (final id in numbers.keys)
          if (pins[id] case final order?) id: order,
      };
      final writing = [for (final id in before.keys) _work.unpin(_writer, id)];
      final telling = _ends.set(rooms);
      try {
        await telling;
      } on Object {
        if (before.isNotEmpty) {
          await _work.pin(_writer, before);
          _publishChats();
        }
        rethrow;
      } finally {
        await writing.wait;
      }
    },
  );

  @override
  Future<void> letGo(String chatId) => quietly(() async {
    final writing = _work.unpin(_writer, chatId);
    _publishChats();
    await writing;
    final room = _client?.getRoomById(RoomId(chatId));
    if (room != null && _ends.orderOf(room) != null) {
      await _ends.set({room: null});
    }
  });

  /// Also while the account is closing: a message that was just stored takes its
  /// draft along.
  String get _writer {
    final identity = _identity;
    if (identity == null || state == AccountState.ended) {
      throw const AccountException(AccountFailure.wrongState);
    }
    return identity.userId;
  }

  @override
  Draft? draftOf(String chatId) =>
      _identity == null || state == AccountState.ended
      ? null
      : _work.draftOf(_writer, chatId);

  @override
  Map<String, Draft> get drafts => switch (_identity) {
    null => const {},
    final identity => _work.draftsOf(identity.userId),
  };

  @override
  Future<void> saveDraft(
    String chatId,
    Draft? draft, {
    bool isUrgent = false,
  }) => quietly(() async {
    // The field of a chat may close only after the chat was taken out.
    if (!_mayKeep(chatId) && !(draft?.isEmpty ?? true)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    if (_isBotChat(chatId)) return;
    await _work.saveDraft(_writer, chatId, draft, isUrgent: isUrgent);
  });

  @override
  Draft? otherDraftOf(String chatId) =>
      _identity == null || state == AccountState.ended
      ? null
      : _work.otherDraftOf(_writer, chatId);

  @override
  Iterable<Draft> get otherVersions => switch (_identity) {
    null => const [],
    final identity => _work.otherVersionsOf(identity.userId),
  };

  @override
  Future<void> swapDraft(String chatId) =>
      quietly(() => _work.swapDraft(_writer, chatId));

  @override
  Future<void> dropOtherDraft(String chatId) =>
      quietly(() => _work.dropOtherDraft(_writer, chatId));

  /// Not on a workplace device where the chat is not chosen.
  bool _mayKeep(String chatId) => _limits?.allows(chatId) ?? true;

  /// What is typed to a bot can be a secret: it is not kept and not shared.
  bool _isBotChat(String chatId) =>
      _work.botChats.has(chatId) || _bridged.isBotChat(chatId);

  @override
  Stream<String> get draftChanges => _work.shared.changes
      .where(
        (place) =>
            place.kind == SharedKind.drafts &&
            place.accountId == _identity?.userId,
      )
      .map((place) => place.key);

  @override
  Future<void> moveDrafts(Map<String, Draft> drafts) => quietly(() async {
    final identity = _identity;
    if (identity == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await _work.moveDrafts(identity.userId, {
      for (final MapEntry(:key, :value) in drafts.entries)
        if (_mayKeep(key) && !_isBotChat(key)) key: value,
    });
  });

  @override
  Future<Map<String, int>> useOf(
    Iterable<String> chatIds, {
    required DateTime since,
  }) => quietly(() async {
    final client = _signedIn;
    final found = <String, int>{};
    for (final id in chatIds) {
      final room = client.getRoomById(RoomId(id));
      if (room == null) continue;
      final look = client.bridged?[id];
      final own = {
        ?client.userID,
        if (look != null) ...client.bridged!.ownOf(look),
      };
      found[id] = await client.store.useOf(room, since, own);
    }
    return found;
  });

  @override
  Future<List<LaneNote>> laneNotes(String chatId) =>
      quietly(() async => _work.laneNotes(_writer, chatId));

  @override
  Future<void> saveLaneNote(String chatId, LaneNote note) => quietly(() async {
    // As with a draft, the chat can be gone by now.
    if (_mayKeep(chatId)) await _work.saveLaneNote(_writer, chatId, note);
  });

  @override
  Future<void> confirmIdentity(String userId, String identity) =>
      quietly(() async {
        final client = _signedIn;
        // The own one needs a proof, which a click is not.
        if (userId == client.userID) {
          throw const AccountException(AccountFailure.wrongState);
        }
        // It may have changed again since the user looked at it.
        if (client.changedIdentityOf(userId) != identity) {
          throw const AccountException(AccountFailure.identityChanged);
        }
        await client.renewKeysWith(userId);
        await _trust.confirm(userId, identity);
      });

  /// For tests that act as the server or another device.
  @visibleForTesting
  Client? get sdkClient => _client;

  @visibleForTesting
  SharedStore get sharedStore => _work.shared;

  @override
  Future<void> close() => _closing ??= quietly(() async {
    numbers?.pause();
    // What was typed is safe before anything can take long.
    await _work.finish().onError((_, _) {});
    // A sign-in that is running can still end its session on the server, and
    // one at a bridge that there too. The lock must not wait longer for it.
    await Future.wait([
      connections.close(patience: const Duration(seconds: 1)),
      _turn.timeout(const Duration(seconds: 2), onTimeout: () {}),
      _sharing.finish(),
    ]);
    _deletion?.cancel();
    if (_trust.keptChats.isNotEmpty) {
      await _limits?.clock?.note().onError((_, _) {});
    }
    await _stop();
    _http.close();
    await search.close();
    await _messages.close();
    await _trustDatabase.close();
    await _own.close();
    // Late, because a message that was just stored takes its draft along.
    await _work.close().onError((_, _) {});
    await _workDatabase.close();
    await _files.close();
    await _fileDatabase.close();
    unawaited(_states.close());
    unawaited(_chatUpdates.close());
    unawaited(_ignoredUpdates.close());
    unawaited(_news.close());
    directory.close();
    services.close();
    unawaited(joins.close());
    keptChats?.close();
    pictures.close();
    _sharing.close();
  });
}
