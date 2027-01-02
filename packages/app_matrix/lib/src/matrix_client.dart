// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_bridges/app_bridges.dart' show RoomWord, WhoWrote;
import 'package:app_core/app_core.dart';
import 'package:http/http.dart'
    show
        AbortableRequest,
        BaseRequest,
        BaseResponse,
        Request,
        RequestAbortedException,
        Response,
        StreamedResponse;
import 'package:matrix/encryption.dart' show Encryption;
import 'package:matrix/encryption/utils/session_key.dart';
import 'package:matrix/matrix.dart';

import 'attachment_event.dart' show hasPlainFile;
import 'bot_chat_store.dart';
import 'bridge_proof.dart';
import 'bridge_reach.dart';
import 'bridged_chats.dart';
import 'careful_encryption.dart';
import 'chat_abilities.dart';
import 'chat_names.dart';
import 'delayed_events.dart' show delayIdIn;
import 'file_transfers.dart';
import 'fresh_tokens.dart';
import 'identity_guard.dart';
import 'last_event.dart';
import 'link_preview_event.dart';
import 'links.dart';
import 'matrix_store.dart';
import 'message_index.dart' show MessageIndex, newsTypes;
import 'oauth.dart';
import 'old_keys.dart';
import 'quiet.dart' show waitAfter;
import 'room_people.dart';
import 'scheduled_store.dart' show Recipients;
import 'search_notes.dart' show rowKey;
import 'secure_http.dart';
import 'server_talk.dart';
import 'trust_store.dart';
import 'untrusted.dart';
import 'whose_name.dart';
import 'workplace.dart';

/// What the chat list needs first: state without members and one message.
///
/// Only for the first request. Kept for later ones, the limit would tear holes
/// into every timeline. Read receipts are not limited: later syncs deliver
/// only those that changed. See docs/prototypes/04-sync-speed.md.
final slimFilter = Filter(
  presence: EventFilter(limit: 0),
  room: RoomFilter(
    state: StateFilter(lazyLoadMembers: true),
    timeline: StateFilter(lazyLoadMembers: true, limit: 1),
  ),
);

/// Leaves only what is needed of the part of each event that is not the
/// sender's. The SDK keeps its own notes there, such as "still to be sent", and
/// would believe them also from the server: it could make us send its words, or
/// replace a message by naming its ID as the transaction of another one.
void _clean(Iterable<MatrixEvent>? events, String ownId) {
  for (final event in events ?? const <MatrixEvent>[]) {
    final unsigned = event.unsigned;
    if (unsigned == null) continue;
    final transaction = unsigned['transaction_id'];
    event.unsigned = {
      if (event.senderId == ownId &&
          transaction is String &&
          !isEventId(transaction))
        'transaction_id': transaction,
      // Tells which scheduled message it was, under one name.
      if (event.senderId == ownId) 'delay_id': ?delayIdIn(unsigned),
      'prev_content': ?unsigned['prev_content'],
      // An event as well, of which only this is shown.
      if (unsigned.containsKey('redacted_because'))
        'redacted_because': switch (unsigned['redacted_because']) {
          {'sender': final String sender, 'content': final Object? content} => {
            'type': EventTypes.Redaction,
            'sender': sender,
            'content': {
              if (content case {'reason': final String reason})
                'reason': cleanText(reason, maxReason),
            },
          },
          _ => {'type': EventTypes.Redaction, 'sender': ''},
        },
    };
  }
}

/// Makes sure that a deletion names one message only, as [json] came.
///
/// It is named beside the content up to version 10 of a room and in the content
/// from then on. Servers check only the right one and write it to both places.
/// The SDK believes the content, also where nobody has checked it.
void _checkDeletions(Object? json) {
  if (json is! Map) return;
  final events = switch (json) {
    {'chunk': final events} => events,
    {'timeline': {'events': final events}} => events,
    _ => null,
  };
  for (final event in events is List ? events : const <Object?>[]) {
    if (event
        case {
          'type': EventTypes.Redaction,
          'content': final Map<String, Object?> content,
        }
        when content.containsKey('redacts')) {
      // Whether that is right depends on the room.
      if (event['redacts'] == null) continue;
      final isClear = event['redacts'] == content.remove('redacts');
      if (!isClear) event.remove('redacts');
    }
  }
}

/// How much of the reason for a deletion is shown.
const maxReason = 500;

/// A message that is not in the open timeline, with later versions of it.
typedef FetchedMessage = ({Event event, List<Event> edits});

/// A message as the server keeps it until its time, with the type it is sent
/// as. Made by [MatrixClient.sealForLater].
typedef SealedMessage = ({String type, Map<String, Object?> content});

/// The SDK's client with our defaults. All ways of the SDK to create a room,
/// to send a message and to give away a key end in a method overridden here.
final class MatrixClient extends Client with IdentityGuard {
  MatrixClient({
    required this.store,
    required this.trust,
    required this.files,
    required this._network,
    required FreshTokens line,
    required this._waitForSignIn,
    required this.onEnded,
    required this.beforeSync,
    this.limits,
    this.botChats,
  }) : super(
         'account',
         database: store,
         httpClient: line,
         shareKeysWith: ShareKeysWith.crossVerified,
         roomPreviewLastEvents: {...newsTypes},
         // Of a private chat it can say who that is, see `numberIn`, and the
         // list needs that before the chat is opened.
         importantStateEvents: {EventTypes.RoomTopic},
         onSoftLogout: (client) => (client as MatrixClient)._renew(),
         // Until then a message counts as being sent and is tried again.
         sendTimelineEventTimeout: const Duration(days: 1),
       ) {
    files.attach(this);
    limits?.owner = () => userID;
    // Before everybody else who listens. Both end with the client.
    onSyncStatus.stream.listen((update) {
      // With a progress it can also be something that was stored here.
      isStoringNews =
          update.status == SyncStatus.processing &&
          (update.progress == null || isStoringNews);
      // The same answer comes again.
      if (update.status == SyncStatus.error) _unsettled.remove(_answer);
    });
    onSync.stream.listen((update) {
      isStoringNews = false;
      _stored[update] = true;
    });
    line
      ..token = _usableToken
      ..refuses = limits?.refuses;
  }

  static const _requestTimeout = Duration(seconds: 35);

  /// The SDK asks for a new token this long before the end of the old one, or a
  /// little later.
  static const _margin = Duration(minutes: 2);
  static const _ignoredList = 'm.ignored_user_list';

  /// Many times what an honest answer to [ask] has.
  static const _maxAnswer = 5 * 1000 * 1000;

  final MatrixStore store;
  @override
  final TrustStore trust;
  final FileTransfers files;

  /// What this device may take, null on one of the user's own.
  final WorkplaceLimits? limits;

  /// The chats with the bots of bridges, where fewer devices get keys.
  final BotChatStore? botChats;

  /// How the rooms of confirmed bridges look.
  BridgedChats? bridged;

  late OldKeys oldKeys = OldKeys(this);

  /// What stands for [event], for which there is no key. The time is that of the
  /// server of its sender, and it decides nothing but these words.
  UndecryptableContent lockedContent(Event event) {
    final since = _deviceSince ??= int.tryParse(
      trust.own(OwnNote.deviceSince) ?? '',
    );
    return UndecryptableContent(
      isBeforeDevice:
          since != null &&
          event.originServerTs.millisecondsSinceEpoch <
              since + clockError.inMilliseconds,
    );
  }

  int? _deviceSince;

  final SecureHttpClient _network;

  /// Completes when the user has signed in again.
  final Future<void> Function() _waitForSignIn;

  /// The server ended the session for good.
  final Future<void> Function(MatrixClient client) onEnded;

  final _cancelled = <EventId>{};

  /// What the server has of the reactions, edits and votes sent here, by the ID
  /// that they had before. Until that is stored they still look unsent, so one
  /// can be taken back when it is too late for [sendMessage] to notice.
  final _arrived = <String, EventId>{};

  /// What the server called the events sent from here, by their transaction.
  final _sentIds = <String, EventId>{};

  /// Whether a bridge has brought the chat, and not the user themself. Null if
  /// that is not known.
  bool? Function(String chatId)? isBrought;

  /// Told about a reaction or an edit that the server got although it was
  /// taken back. Unlike a message nobody would notice it.
  void Function(RoomId roomId, EventId id)? onArrivedAnyway;

  /// Asked before a reaction goes out, which waits for the answer.
  Future<void> Function(Room room, String message, String symbol)?
  beforeReaction;

  /// Told what a sync says before the SDK forgets what was there.
  final Future<void> Function(MatrixClient client, SyncUpdate update)
  beforeSync;
  final _cancellations = StreamController<void>.broadcast();
  var _stopped = false;
  String? _refusedToken;

  Encryption? _replaced;
  CarefulEncryption? _encryption;

  /// The SDK has no way to be given another one, and makes its own in `init`.
  @override
  CarefulEncryption? get encryption {
    final made = super.encryption;
    if (!identical(made, _replaced)) {
      _replaced = made;
      _encryption = made == null ? null : CarefulEncryption(client: this);
    }
    return _encryption;
  }

  /// Whether the last sync worked. The next one after a failure does not wait
  /// for news, so that the state shows at once.
  var _inStep = false;
  final _arrivals = Expando<Arrival>();

  /// How the news of [update] came here.
  Arrival arrivalOf(SyncUpdate update) => _arrivals[update] ?? Arrival.first;
  var _hasSynced = false;

  @override
  String? get accessToken => super.bearerToken;

  /// Every request asks here. While a new sign-in is needed they would all be
  /// refused, and the SDK repeats those of a waiting message each second.
  @override
  String? get bearerToken =>
      _refusedToken != null && _refusedToken == accessToken
      ? throw const AccountException(AccountFailure.unreachable)
      : super.bearerToken;

  /// Set once the tokens are not those of `init` any more.
  ({DateTime? end})? _renewed;
  String? _clientId;
  Future<void>? _refreshing;

  /// Refused by the server before its time, and there is no new one yet.
  String? _deadToken;

  /// Whether the session is about to be ended here.
  var isLeaving = false;

  /// Whether the session was begun in the browser: its tokens are renewed, and
  /// what the server wants confirmed happens on its own page.
  bool get isFromBrowser => _clientId != null;

  /// Whether new tokens can be had without the user, in either way.
  bool _isRenewable = false;

  @override
  DateTime? get accessTokenExpiresAt =>
      _renewed == null ? super.accessTokenExpiresAt : _renewed!.end;

  bool _endsWithin(Duration time) =>
      accessTokenExpiresAt?.isBefore(DateTime.now().add(time)) ?? false;

  /// `init` does not tell it.
  Future<void> readAccess() async {
    final (:refresh, :clientId) = await store.sessionAccess();
    _clientId = clientId;
    _isRenewable = refresh != null || clientId != null;
  }

  /// The session goes on with what a new sign-in brought.
  Future<void> continueWith(
    String token, {
    DateTime? expiresAt,
    String? refresh,
    String? clientId,
  }) async {
    // Its answer would belong to the tokens from before.
    await _refreshing?.then((_) {}, onError: (_) {});
    await store.renewAccess(
      token: token,
      expiresAt: expiresAt,
      refresh: refresh,
      clientId: clientId,
    );
    _clientId = clientId;
    _isRenewable = refresh != null || clientId != null;
    _use(token, expiresAt);
  }

  void _use(String token, DateTime? expiresAt) {
    accessToken = token;
    _renewed = (end: expiresAt);
    _refusedToken = _deadToken = null;
  }

  /// The SDK calls this when the token ends or the server refuses it. If it
  /// throws, the SDK tries again later.
  Future<void> _renew() async {
    final before = accessToken;
    // The first sync can be faster than what follows on `init`.
    await readAccess();
    if (_isRenewable) {
      try {
        return await refreshAccessToken();
      } on OAuthRefusal catch (e) {
        if (isLeaving) rethrow;
        // Somebody has signed in again meanwhile.
        if (accessToken != before) return;
        if (e.isOver && !isFromBrowser && await _isEndedForGood(before)) {
          // The SDK then ends the session here too.
          throw MatrixException.fromJson({'errcode': 'M_UNKNOWN_TOKEN'});
        }
      } on NoOAuth {
        // Until the token has ended for sure this may be a passing fault.
        if (isLeaving || _endsWithin(_margin) && !_endsWithin(Duration.zero)) {
          rethrow;
        }
        if (accessToken != before) return;
      } catch (_) {
        // The SDK also calls this a minute before the end.
        if (!_endsWithin(_margin)) _deadToken = before;
        rethrow;
      }
    }
    _refusedToken = before;
    await _waitForSignIn();
  }

  /// A token that has run out can be signed in again for, one that was taken
  /// away cannot. The refusal to renew it does not tell them apart, the server
  /// itself does.
  Future<bool> _isEndedForGood(String? token) async {
    final request = Request(
      'GET',
      homeserver!.resolve('/_matrix/client/v3/account/whoami'),
    )..headers['authorization'] = 'Bearer $token';
    try {
      final response = await _network.brief
          .send(request)
          .then(Response.fromStream)
          .timeout(_requestTimeout);
      return response.statusCode == 401 &&
          switch (jsonDecode(utf8.decode(response.bodyBytes))) {
            {'errcode': 'M_UNKNOWN_TOKEN', 'soft_logout': true} => false,
            {'errcode': 'M_UNKNOWN_TOKEN'} => true,
            _ => false,
          };
    } on Exception {
      return false; // the user is asked, and nothing is lost
    }
  }

  /// All who need a new token at the same time get the same one: the server
  /// takes a second use of the old refresh token for a theft.
  ///
  /// Unlike in the SDK the new tokens are stored before they are used. As long
  /// as nobody has used them the server also accepts the old one again, so the
  /// session survives an end of the program at any point.
  @override
  Future<void> refreshAccessToken({Duration? customRefreshTokenLifetime}) =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final (:refresh, :clientId) = await store.sessionAccess();
    if (refresh == null) throw const OAuthRefusal();
    final tokens = clientId == null
        ? await _refreshHere(refresh)
        : await (await _authServer()).refresh(clientId, refresh);
    final isStored = await store.renewAccess(
      token: tokens.access,
      expiresAt: tokens.expiresAt,
      // Without a new one the old one stays valid.
      refresh: tokens.refresh ?? refresh,
      clientId: clientId,
      replaces: refresh,
    );
    if (isStored) _use(tokens.access, tokens.expiresAt);
  }

  /// For a session that began with a password. Until the new token is used, the
  /// server also takes the old [refresh] again.
  Future<OAuthTokens> _refreshHere(String refresh) async {
    final answer = await ServerTalk(
      _network,
      homeserver!,
    ).post('v3/refresh', {'refresh_token': refresh});
    if (answer.json case {'access_token': final String token}
        when answer.isYes && token.isNotEmpty) {
      return OAuthTokens(
        access: token,
        refresh: switch (answer.json['refresh_token']) {
          final String next when next.isNotEmpty => next,
          _ => null,
        },
        lifetime: switch (answer.json['expires_in_ms']) {
          final num ms => Duration(milliseconds: ms.clamp(0, 1 << 41).toInt()),
          _ => null,
        },
      );
    }
    if (answer.isUnknown) throw const OAuthRefusal();
    if (const {'M_UNKNOWN_TOKEN', 'M_FORBIDDEN'}.contains(answer.code)) {
      throw const OAuthRefusal(isOver: true);
    }
    throw answer.isYes
        ? const AccountException(AccountFailure.unreachable)
        : answer.refusal;
  }

  /// A token with which the session can be ended, renewed first if it has run
  /// out. Null if the server has ended the session itself.
  Future<String?> lastToken() async {
    if (_isRenewable && _endsWithin(const Duration(seconds: 5))) {
      try {
        await refreshAccessToken();
      } on OAuthRefusal catch (e) {
        if (e.isOver) return null;
      }
    }
    return accessToken;
  }

  Future<OAuthServer> _authServer() async =>
      await OAuthServer.describedBy(_network, homeserver!) ??
      (throw const NoOAuth());

  /// The token of the session, renewed first if it is about to end.
  Future<String> freshAccessToken() => _usableToken();

  /// Requests that would be refused do not go out.
  Future<String> _usableToken() async {
    if (_endsWithin(const Duration(seconds: 5)) ||
        _deadToken != null && _deadToken == accessToken) {
      try {
        await refreshAccessToken();
      } on OAuthRefusal {
        // The sync finds out too and asks the user.
        throw const AccountException(AccountFailure.unreachable);
      } on NoOAuth {
        throw const AccountException(AccountFailure.unreachable);
      }
    }
    return bearerToken!;
  }

  /// Sends [request] in this moment or fails, with the token that it has. All
  /// others wait for a new one if theirs may have ended.
  Future<StreamedResponse> sendAtOnce(BaseRequest request) => _stopped
      ? throw const AccountException(AccountFailure.wrongState)
      : _network.send(request);

  /// Ends the session on the server. If possible with tokens that are new for
  /// sure: for one that has run out or was replaced the server says yes and
  /// does nothing. Throws [NoOAuth] if the server has no place for it any more.
  Future<void> revoke() async {
    var isFresh = true;
    try {
      await refreshAccessToken();
    } on OAuthRefusal catch (e) {
      if (e.isOver) return;
      isFresh = false;
    }
    final (:refresh, :clientId) = await store.sessionAccess();
    final server = await _authServer();
    try {
      if (refresh != null) await server.revoke(clientId!, refresh);
      // The one above takes this along, if the server accepts it.
      if (!isFresh) {
        await server.revoke(clientId!, accessToken!, isRefresh: false);
      }
    } on OAuthRefusal {
      throw const AccountException(AccountFailure.refused);
    }
  }

  /// The server's page for [action], from its own description of itself. Null
  /// if it has none.
  Future<Uri?> findAccountPage([String? action, String? deviceId]) async =>
      (await OAuthServer.describedBy(
        _network,
        homeserver!,
      ))?.accountPage(action, deviceId);

  Future<Uri> accountPage([String? action, String? deviceId]) async =>
      await findAccountPage(action, deviceId) ??
      (throw const AccountException.refused(RefusalReason.notSupported));

  Future<void>? _listing;

  /// Gives the server the keys of this device again if it has dropped them.
  /// With a session it also deletes the device, and without its keys nobody
  /// could write to it. True if it did.
  Future<bool> listAgain() async {
    if (trust.own(OwnNote.unlisted) == null || _listing != null) return false;
    final done = Completer<void>();
    _listing = done.future;
    try {
      final id = deviceID!;
      final answer = await queryKeys({
        userID!: [id],
      });
      final isListed =
          answer.deviceKeys?[userID]?[id]?.keys['ed25519:$id'] ==
          fingerprintKey;
      if (!isListed) {
        final isSent = await encryption!.olmManager.uploadKeys(
          uploadDeviceKeys: true,
          // The sync tells how many of the others are missing.
          oldKeyCount: null,
          unusedFallbackKey: true,
        );
        if (!isSent) return false;
      }
      await trust.noteOwn(OwnNote.unlisted, null);
      return !isListed;
    } finally {
      _listing = null;
      done.complete();
    }
  }

  /// The SDK takes a [MatrixException] as the final answer to a message, also
  /// if it came while the keys were shared, and tries again after anything
  /// else. A session to be renewed and a fault of the server are not final.
  ///
  /// What stands before the server answers in its own words, which the SDK does
  /// not understand.
  @override
  Never unexpectedResponse(BaseResponse response, Uint8List body) {
    try {
      super.unexpectedResponse(response, body);
    } on MatrixException catch (e) {
      if (response.statusCode < 500 && e.error != MatrixError.M_UNKNOWN_TOKEN) {
        // Left out by the SDK, and M_UNKNOWN alone says nothing.
        if (response.statusCode == 404) {
          e.response ??= Response.bytes(body, response.statusCode);
        }
        rethrow;
      }
      throw const AccountException(AccountFailure.unreachable);
    } catch (_) {
      if (response.statusCode == 429) {
        throw MatrixException.fromJson({'errcode': 'M_LIMIT_EXCEEDED'});
      }
      if (response.statusCode == 413) {
        throw MatrixException.fromJson({'errcode': 'M_TOO_LARGE'});
      }
      if (response.statusCode < 500) rethrow;
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// Ends all work, but deletes nothing and leaves the database open.
  Future<void> stop() async {
    _stopped = true;
    // New tokens are kept if they come soon. If not, the old ones are good.
    await _refreshing
        ?.timeout(const Duration(seconds: 1))
        .then((_) {}, onError: (_) {});
    files.stop();
    await dispose(closeDatabase: false);
    await store.close();
  }

  /// The SDK calls this for every kind of lost session and wipes all data,
  /// also when `init` only failed to read something.
  @override
  Future<void> clear({
    SessionClearReason reason = SessionClearReason.unspecified,
  }) => switch (reason) {
    SessionClearReason.initFailed => stop(),
    SessionClearReason.unknownToken ||
    SessionClearReason.softLogoutRefreshFailed => onEnded(this),
    _ => super.clear(reason: reason),
  };

  /// Without one the SDK would describe a filter for all chats to the server.
  @override
  String? get syncFilterId => limits == null ? super.syncFilterId : '';

  /// What the server calls the filters of a workplace device. They name every
  /// chosen chat, which would be too long for an address.
  final _filters = <String, String>{};

  Future<String> _limitedFilter(Filter filter) async {
    final text = jsonEncode(filter.toJson());
    if (_filters[text] case final known?) return known;
    final path =
        '_matrix/client/v3/user/${Uri.encodeComponent(userID!)}/filter';
    final request = Request('POST', baseUri!.resolve(path))
      ..headers['authorization'] = 'Bearer ${bearerToken!}'
      ..headers['content-type'] = 'application/json'
      ..bodyBytes = utf8.encode(text);
    final response = await httpClient.send(request);
    final body = await response.stream.toBytes();
    // As in [sync].
    if (response.statusCode != 200) super.unexpectedResponse(response, body);
    final answer = jsonDecode(utf8.decode(body));
    return _filters[text] = (answer as Map)['filter_id'] as String;
  }

  /// Decodes the answer in a helper isolate and starts with [slimFilter].
  /// A workplace device asks only for its chats, and what comes all the same
  /// ends here. Otherwise like the generated method; compare them on every SDK update.
  @override
  Future<SyncUpdate> sync({
    String? filter,
    String? since,
    bool? fullState,
    PresenceType? setPresence,
    int? timeout,
    bool? useStateAfter,
  }) async {
    _isReading = hasUnreadNews = false;
    final arrival = !_hasSynced
        ? Arrival.first
        : _inStep
        ? Arrival.live
        : Arrival.late;
    if (!_inStep) timeout = 0;
    _inStep = false;
    if (limits == null && since == null) {
      filter = jsonEncode(slimFilter.toJson());
    }
    final (List<int> body, Set<String>? chosen) = await _askSync(
      (filter) => {
        'filter': ?filter,
        'since': ?since,
        'full_state': ?fullState?.toString(),
        'set_presence': ?setPresence?.name,
        'timeout': ?timeout?.toString(),
        'use_state_after': ?useStateAfter?.toString(),
      },
      filter: filter,
      isFirst: since == null,
    );
    hasUnreadNews = true;
    final whole = await _decode(body, userID!);
    final update = limits?.cut(whole, isAnswer: true) ?? whole;
    await _prepare(update);
    _arrivals[update] = arrival;
    _inStep = _hasSynced = true;
    _askedFor = chosen ?? const {};
    _isReading = true;
    return update;
  }

  /// Whether the answer to a sync is being read. The status of the SDK alone
  /// does not tell: it stays at that also after a message was stored here, until
  /// the next answer.
  bool get isReadingSync =>
      _isReading &&
      const {
        SyncStatus.processing,
        SyncStatus.cleaningUp,
      }.contains(onSyncStatus.value?.status);
  bool _isReading = false;

  /// Whether the events of an answer are being stored, one after the other. Then
  /// [onSync] tells of all of them together, or [onSyncStatus] of an error.
  bool isStoringNews = false;

  /// Whether the answer to a sync has arrived and not all of it was handed on:
  /// from its last byte on, until the next one is asked for.
  bool hasUnreadNews = false;

  /// The chats that the last answer to a sync is about, on a workplace device.
  Set<String> get askedFor => _askedFor;
  Set<String> _askedFor = const {};
  Completer<void>? _choice;

  /// Lets a sync that waits for news ask again, for the chats that are chosen
  /// now. Otherwise the server would answer for the others for half a minute.
  void onChoice() {
    final waiting = _choice;
    _choice = null;
    waiting?.complete();
  }

  Future<(List<int>, Set<String>?)> _askSync(
    Map<String, String> Function(String? filter) query, {
    required String? filter,
    required bool isFirst,
  }) async {
    for (var isFirstTry = true; ; isFirstTry = false) {
      final limits = this.limits;
      final chosen = limits?.chosen;
      final choice = limits == null ? null : _choice = Completer<void>();
      if (limits != null) {
        filter = await _limitedFilter(limits.filter(isFirst: isFirst));
      }
      final address = baseUri!.resolveUri(
        Uri(
          path: '_matrix/client/v3/sync',
          queryParameters: {
            ...query(filter),
            // The SDK does not wait much longer than it wanted at first.
            if (!isFirstTry) 'timeout': '0',
          },
        ),
      );
      final request = choice == null
          ? Request('GET', address)
          : AbortableRequest('GET', address, abortTrigger: choice.future);
      request.headers['authorization'] = 'Bearer ${bearerToken!}';
      try {
        final response = await httpClient.send(request);
        final body = await response.stream.toBytes();
        // Not ours: the loop has to see that the session ended.
        if (response.statusCode != 200) {
          _filters.clear(); // the server may have forgotten them
          super.unexpectedResponse(response, body);
        }
        if (response.headers['date'] case final date?) {
          await _hear(date);
        }
        return (body, chosen);
      } on RequestAbortedException {
        if (!choice!.isCompleted) rethrow;
      }
    }
  }

  Future<void> _hear(String date) async {
    try {
      final time = HttpDate.parse(date);
      final error = time.difference(DateTime.now());
      // Servers tell only whole seconds, and an answer takes a moment.
      if ((error - clockError).abs() > _clockStep) {
        clockError = error.abs() > _clockStep ? error : Duration.zero;
      }
      await limits?.clock?.hear(time);
    } on HttpException {
      // No date after all.
    }
  }

  /// How far the clock of this device is behind the one of the server, by the
  /// last answer to a sync. Zero if it is not known or not worth a word. Only
  /// for what is offered: nothing safe may hang on it.
  Duration clockError = Duration.zero;
  static const _clockStep = Duration(seconds: 3);

  /// Makes the server answer: it gives the same answer to the same question for
  /// a while.
  var _asides = 0;

  /// The answer of the server to a sync of its own, which changes nothing in
  /// that of the session. What comes in it for this device comes again there.
  Future<List<int>> _askAside(Filter filter, {String? name}) => _fetch(
    Request(
      'GET',
      baseUri!.resolveUri(
        Uri(
          path: '_matrix/client/v3/sync',
          queryParameters: {
            'filter': name ?? jsonEncode(filter.toJson()),
            'timeout': '${_asides++}',
          },
        ),
      ),
    )..headers['authorization'] = 'Bearer ${bearerToken!}',
    most: 50 * 1000 * 1000,
    within: const Duration(minutes: 2),
  );

  /// The chats of the account by their names. They are read in a helper isolate
  /// and nothing else of the answer gets out of it.
  Future<List<ChatName>> chatNames() async {
    final body = await _askAside(
      Filter(
        presence: EventFilter(notTypes: ['*']),
        accountData: EventFilter(types: ['m.direct']),
        room: RoomFilter(
          accountData: StateFilter(notTypes: ['*']),
          ephemeral: StateFilter(notTypes: ['*']),
          state: StateFilter(
            types: [
              EventTypes.RoomCreate,
              EventTypes.RoomName,
              EventTypes.RoomCanonicalAlias,
              EventTypes.RoomMember,
            ],
            lazyLoadMembers: true,
          ),
          timeline: StateFilter(limit: 0),
        ),
      ),
    );
    return [
      for (final chat in await readChatNames(body, userID!))
        chatNameOf(
          chat,
          personOf: personSaid,
          isBot: (id) => bridged?.isHiddenBot(id) ?? false,
        ),
    ];
  }

  /// For `WhoseName`: what stands for somebody at no service, by their ID and
  /// what they call themselves.
  final namesOfOthers = <(String, String?), (String name, {bool isReadable})>{};

  final _aboutPeople = Expando<bool>();

  /// Whether [update] is part of an answer to [fetchPeople], which says nothing
  /// but who is where.
  bool isAboutPeople(SyncUpdate update) => _aboutPeople[update] ?? false;

  /// Up to so many rooms are asked for one by one. The other way makes the
  /// server go through all rooms of the account.
  static const _fewRooms = 3;

  /// Asks who is in each of [chatIds] and who has left, for many of them with
  /// one question, and stores it. Returns those that are known now: not one
  /// about which something else came in between. With [writers] it asks for these
  /// alone, and nothing is known of the others.
  Future<Set<String>> fetchPeople(
    Set<String> chatIds, {
    Set<String>? writers,
  }) async {
    final before = {for (final id in chatIds) id: _news[id]};
    final answer = <String, List<MatrixEvent>>{};
    if (writers == null && chatIds.length <= _fewRooms) {
      for (final id in chatIds) {
        answer[id] =
            await getMembersByRoom(RoomId(id)).timeout(_requestTimeout) ??
            const [];
      }
    } else {
      final filter = Filter(
        presence: EventFilter(notTypes: ['*']),
        accountData: EventFilter(notTypes: ['*']),
        room: RoomFilter(
          rooms: [for (final id in chatIds) RoomId(id)],
          accountData: StateFilter(notTypes: ['*']),
          ephemeral: StateFilter(notTypes: ['*']),
          state: StateFilter(
            types: [EventTypes.RoomMember],
            senders: writers == null
                ? null
                : [for (final id in writers) UserId(id)],
          ),
          timeline: StateFilter(limit: 0),
        ),
      );
      // Too long for an address.
      final name = await _limitedFilter(filter);
      _filters.removeWhere((_, value) => value == name);
      final whole = await _decode(await _askAside(filter, name: name), userID!);
      whole.rooms?.join?.forEach((id, room) {
        if (chatIds.contains(id)) {
          answer[id] = [...?room.state, ...?room.timeline?.events];
        }
      });
    }
    final stored = <String>{};
    // In small parts, so that nothing else has to wait for all of them.
    final ids = [...answer.keys];
    for (var i = 0; i < ids.length; i += 50) {
      await store.transaction(() async {
        final rooms = <String, JoinedRoomUpdate>{
          for (final id in ids.skip(i).take(50))
            if (_news[id] == before[id] &&
                getRoomById(RoomId(id))?.membership == Membership.join)
              id: JoinedRoomUpdate(
                state: [
                  for (final event in answer[id]!)
                    if (event.type == EventTypes.RoomMember &&
                        isUserId(event.stateKey))
                      event..unsigned = null,
                ],
              ),
        };
        if (_stopped || rooms.isEmpty) return;
        final update = SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(join: rooms),
        );
        _aboutPeople[update] = true;
        await handleSync(update);
        if (writers == null) {
          for (final id in rooms.keys) {
            store.notePeople(RoomId(id));
          }
        }
        stored.addAll(rooms.keys);
      });
      await Future<void>.delayed(Duration.zero);
    }
    return stored;
  }

  /// Fetches what the server has of a chat that was chosen a moment ago, which
  /// the normal sync does not tell. Null if the user is not in it, false if
  /// something else came in between every time.
  Future<bool?> fetchChosen(String chatId) async {
    for (var tries = 0; tries < 5; tries++) {
      final before = _news[chatId];
      final body = await _askAside(
        Filter(
          presence: EventFilter(notTypes: ['*']),
          accountData: EventFilter(notTypes: ['*']),
          room: RoomFilter(
            rooms: [RoomId(chatId)],
            timeline: StateFilter(limit: Room.defaultHistoryCount),
          ),
        ),
      );
      final whole = await _decode(body, userID!);
      final room = whole.rooms?.join?[chatId];
      if (room == null) return null;
      final update = limits!.cut(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(join: {chatId: room}),
        ),
        isAnswer: true,
      );
      final cut = update.rooms!.join![chatId];
      if (cut == null) return false; // taken out meanwhile
      // Something newer of it can be here already, without what was before.
      cut.timeline = TimelineUpdate(
        events: cut.timeline?.events,
        limited: true,
        prevBatch: cut.timeline?.prevBatch,
      );
      _checkRooms(update);
      var isStored = false;
      await store.transaction(() async {
        if (_stopped || !limits!.allows(chatId) || _news[chatId] != before) {
          return;
        }
        isStored = true;
        await handleSync(update);
      });
      if (isStored) return true;
      if (_stopped) return false;
    }
    return false;
  }

  /// Takes a chat out of the memory of the SDK, and deletes most of it, while
  /// it is still chosen. Nothing of it is sent any more.
  Future<void> forgetChosen(String chatId) async {
    for (final id
        in (await store.unsentIds())[RoomId(chatId)] ?? const <EventId>[]) {
      _cancelled.add(id);
    }
    _cancellations.add(null);
    final room = getRoomById(RoomId(chatId));
    if (room == null) return;
    await encryption?.keyManager.clearOrUseOutboundGroupSession(
      room.id,
      wipe: true,
    );
    await applyLeave(room);
  }

  /// Takes chats that are not chosen out of the memory. News that were on their
  /// way when the choice changed can bring one back there, but not to the disk.
  void dropOthers() {
    if (limits != null) rooms.removeWhere(_refusesChat);
  }

  /// Cuts the lists of the account down to the chats that are chosen now.
  Future<void> cutLists() => store.transaction(
    () => handleSync(
      SyncUpdate(
        nextBatch: '',
        accountData: [
          for (final type in WorkplaceLimits.listsOfChats) ?accountData[type],
        ],
      ),
    ),
  );

  /// Reads them whole from the server and keeps the part for the chats that are
  /// chosen now. The server tells them only when they change.
  Future<void> readLists() async {
    for (final type in WorkplaceLimits.listsOfChats) {
      await changeAccountData(type, (_) => null);
    }
  }

  // Static, so that the closure for the helper isolate captures only bytes.
  static Future<SyncUpdate> _decode(List<int> body, String ownId) =>
      Isolate.run(() {
        final json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
        if (json['rooms'] case final Map<String, Object?> rooms) {
          for (final part in [rooms['join'], rooms['leave']]) {
            if (part is Map) part.values.forEach(_checkDeletions);
          }
        }
        final update = SyncUpdate.fromJson(json);
        for (final room in update.rooms?.join?.values ?? <JoinedRoomUpdate>[]) {
          _clean(room.state, ownId);
          _clean(room.timeline?.events, ownId);
        }
        for (final room in update.rooms?.leave?.values ?? <LeftRoomUpdate>[]) {
          _clean(room.state, ownId);
          _clean(room.timeline?.events, ownId);
        }
        for (final room
            in update.rooms?.invite?.values ?? <InvitedRoomUpdate>[]) {
          // Not a state, whatever the server of the inviter says. A debug build
          // of the SDK stops there and would never get past this answer.
          room.inviteState?.removeWhere((event) => event.stateKey == null);
        }
        return update;
      });

  @override
  Future<GetRoomEventsResponse> getRoomEvents(
    RoomId roomId,
    Direction dir, {
    String? from,
    String? to,
    int? limit,
    String? filter,
  }) async {
    // The SDK asks so for each chat of which a sync has left something out, for
    // all of them at once and only once. See [findLast] instead.
    if (from == null && limit == 1 && filter == _sdkFilterForLast) {
      throw const AccountException(AccountFailure.wrongState);
    }
    // Not through the generated method, which reads the deletions itself.
    final json = await ask(
      'v3/rooms/${Uri.encodeComponent(roomId)}/messages',
      query: {
        'from': ?from,
        'to': ?to,
        'dir': dir.name,
        'limit': ?limit?.toString(),
        'filter': ?filter,
      },
    );
    _checkDeletions(json);
    final page = GetRoomEventsResponse.fromJson(json);
    _clean(page.chunk, userID!);
    _clean(page.state, userID!);
    _dropUnchecked(page.chunk, getRoomById(roomId)?.roomVersion);
    return limits?.cutPage(page) ?? page;
  }

  /// Forgets what a deletion names only in its content, unless the servers of
  /// this kind of room have looked there.
  static void _dropUnchecked(Iterable<MatrixEvent>? events, String? version) {
    // Without a version it is the first one.
    final number = int.tryParse(version ?? '1');
    if (number == null || number > 10) return;
    for (final event in events ?? const <MatrixEvent>[]) {
      if (event.type == EventTypes.Redaction &&
          event.content.containsKey('redacts')) {
        event.redacts = null;
        event.content.remove('redacts');
      }
    }
  }

  @override
  Future<List<MatrixEvent>?> getMembersByRoom(
    RoomId roomId, {
    String? at,
    Membership? membership,
    Membership? notMembership,
  }) async {
    final members = await super.getMembersByRoom(
      roomId,
      at: at,
      membership: membership,
      notMembership: notMembership,
    );
    _clean(members, userID!);
    return members;
  }

  /// How many times the SDK is asking for the devices of people right now.
  var _deviceQueries = 0;

  @override
  Future<void> updateUserDeviceKeys({Set<String>? additionalUsers}) async {
    _deviceQueries++;
    try {
      await super.updateUserDeviceKeys(additionalUsers: additionalUsers);
    } finally {
      _deviceQueries--;
    }
  }

  /// While it asks for a person it did not know, the SDK has an empty list of
  /// their devices, and a message sent then would leave them out without a
  /// word. Without the list it asks and waits.
  @override
  Map<String, DeviceKeysList> get userDeviceKeys {
    final known = super.userDeviceKeys;
    bool isOpen(String user, DeviceKeysList list) =>
        user != userID && list.outdated && list.deviceKeys.isEmpty;
    if (_deviceQueries == 0 ||
        !known.entries.any((e) => isOpen(e.key, e.value))) {
      return known;
    }
    return {
      for (final MapEntry(:key, :value) in known.entries)
        if (!isOpen(key, value)) key: value,
    };
  }

  @override
  Future<MatrixEvent> getOneRoomEvent(RoomId roomId, EventId eventId) async {
    final event = await super.getOneRoomEvent(roomId, eventId);
    _clean([event], userID!);
    return event;
  }

  /// The message [id] from the database or the server, with the stored [edits]
  /// of it. Null if the server does not have or show it. Nothing is stored: it
  /// has no place in the timeline.
  Future<FetchedMessage?> fetchMessage(
    Room room,
    EventId id,
    List<Event> edits,
  ) async {
    final stored = await store.getEventById(id, room);
    if (stored != null) {
      return (event: await _readable(stored), edits: edits);
    }
    final MatrixEvent event;
    MatrixEvent? edit;
    try {
      event = await super.getOneRoomEvent(room.id, id);
      if (event.unsigned case {
        'm.relations': {'m.replace': final Map<String, Object?> newest},
      }) {
        edit = MatrixEvent.fromJson(newest);
      }
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) rethrow;
      return null;
    } on TypeError {
      return null; // not an event
    }
    if (event.eventId != id ||
        event.roomId != null && event.roomId != room.id ||
        (limits?.isOver(event) ?? false)) {
      return null;
    }
    _clean([event, ?edit], userID!);
    return (
      event: await _readable(Event.fromMatrixEvent(event, room)),
      edits: [
        ...edits,
        if (edit != null) await _readable(Event.fromMatrixEvent(edit, room)),
      ],
    );
  }

  /// The key of [event] tells who wrote it, and whom an own message reached.
  Future<void> loadKeyOf(Event event) async {
    final id = (event.originalSource ?? event).content['session_id'];
    if (id is String) {
      await encryption?.keyManager.loadInboundGroupSession(event.room.id, id);
    }
  }

  Future<Event> _readable(Event event) async {
    await loadKeyOf(event);
    return await encryption?.decryptRoomEvent(event) ?? event;
  }

  /// [event] opened with a key that is here. Unlike the SDK's own function it
  /// asks neither the backup nor other devices for a missing one, so it can be
  /// used for any number of messages.
  Future<Event> readHere(Event event) async {
    await loadKeyOf(event);
    return encryption?.decryptRoomEventSync(event) ?? event;
  }

  /// The SDK keeps only a few members in memory. The others come from the
  /// database.
  Future<void> loadMembers(Room room, Set<String> ids) async {
    for (final id in ids) {
      if (room.getState(EventTypes.RoomMember, id) != null) continue;
      if (await store.getUser(UserId(id), room) case final user?) {
        // ignore: invalid_use_of_internal_member, as the SDK's own paging
        room.setState(user);
      }
    }
  }

  /// Whom the list needs of [room]: those that it is called after, whoever has
  /// written last, and the user for the own name and picture.
  Set<String> _namedIn(Room room) => {
    ?room.directChatMatrixID,
    ...?room.summary.mHeroes?.take(5),
    ?room.lastEvent?.senderId,
    userID!,
  };

  /// The SDK keeps nobody of a chat in memory before that is opened, neither
  /// after a start nor after a sync, and everybody would be called by the first
  /// part of their ID.
  Future<void> recallNamed(Iterable<Room> rooms) async {
    final wanted = {
      for (final room in rooms)
        if (room.membership == Membership.join)
          for (final id in _namedIn(room))
            if (room.getState(EventTypes.RoomMember, id) == null)
              rowKey(room.id, id): room,
    };
    final found = await store.membersAt([...wanted.keys]);
    for (final MapEntry(:key, value: room) in wanted.entries) {
      if (found[key] case final event?) {
        _takeNamed(room, Event.fromJson(event, room));
      }
    }
  }

  /// The same for what [update] says, at once: the list may be shown before
  /// anything is read.
  void recallNamedIn(SyncUpdate update) {
    for (final MapEntry(key: id, value: said)
        in (update.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final room = getRoomById(RoomId(id));
      if (room == null || !room.partial) continue;
      final named = _namedIn(room);
      final events = [...?said.state, ...?said.timeline?.events];
      for (final event in events.reversed) {
        if (event.type == EventTypes.RoomMember &&
            named.contains(event.stateKey)) {
          _takeNamed(room, Event.fromMatrixEvent(event, room));
        }
      }
    }
  }

  /// A server names only the people who write, and nobody in a room that has a
  /// name, as many bridges give one. So the person of a private chat can be
  /// missing here, with their name and picture. Asks for each of them once in a
  /// session, one after the other. [onFound] is called after some, and at the
  /// end if there was any.
  Future<void> askForContacts(void Function() onFound) async {
    if (_isAsking) return;
    _isAsking = true;
    var found = 0;
    try {
      while (!_stopped && _hasSynced) {
        final (room, contact) =
            [
              for (final room in rooms)
                if (room.membership == Membership.join)
                  if (room.directChatMatrixID case final contact?
                      when isUserId(contact) &&
                          room.getState(EventTypes.RoomMember, contact) ==
                              null &&
                          !_askedContacts.contains(rowKey(room.id, contact)))
                    (room, contact),
            ].firstOrNull ??
            (null, null);
        if (room == null) break;
        final key = rowKey(room.id, contact!);
        _askedContacts.add(key);
        final User? user;
        try {
          user = await room.requestUser(contact, requestProfile: false);
        } on MatrixException catch (e) {
          if (e.error != MatrixError.M_LIMIT_EXCEEDED) continue;
          _askedContacts.remove(key);
          break; // with the next news
        } on Exception {
          _askedContacts.remove(key);
          break;
        }
        if (user == null) continue;
        found++;
        if (found % 20 == 0) onFound();
      }
      if (found % 20 != 0) onFound();
    } finally {
      _isAsking = false;
    }
  }

  /// Asks for those among [writers] of whom this device knows nothing, each of
  /// them once in a session and all with one question. Returns the rooms in
  /// which somebody is known now.
  Future<List<Room>> askForWriters(Map<Room, String> writers) async {
    if (_sinceRefusal.isRunning &&
        _sinceRefusal.elapsed < waitAfter(_refusals + 2)) {
      return const [];
    }
    final wanted = <Room, String>{};
    for (final MapEntry(key: room, value: id) in writers.entries) {
      if (id == userID ||
          !isUserId(id) ||
          room.getState(EventTypes.RoomMember, id) != null ||
          !_askedContacts.add('last ${rowKey(room.id, id)}')) {
        continue;
      }
      wanted[room] = id;
    }
    if (wanted.isEmpty) return const [];
    Future<List<Room>> found() async {
      for (final MapEntry(key: room, value: id) in wanted.entries) {
        await loadMembers(room, {id});
      }
      return [
        for (final MapEntry(key: room, value: id) in wanted.entries)
          if (room.getState(EventTypes.RoomMember, id) != null) room,
      ];
    }

    // Perhaps they are on the disk.
    final here = await found();
    here.forEach(wanted.remove);
    if (wanted.isEmpty) return here;
    try {
      await fetchPeople(
        {for (final room in wanted.keys) room.id},
        writers: {...wanted.values},
      );
      _refusals = 0;
      _sinceRefusal.stop();
    } catch (_) {
      // With the next news after a pause, which grows.
      _refusals++;
      _sinceRefusal
        ..reset()
        ..start();
      for (final MapEntry(key: room, value: id) in wanted.entries) {
        _askedContacts.remove('last ${rowKey(room.id, id)}');
      }
      if (here.isEmpty) rethrow;
      return here;
    }
    return [...here, ...await found()];
  }

  var _refusals = 0;
  final _sinceRefusal = Stopwatch();

  final _askedContacts = <String>{};
  var _isAsking = false;

  /// What is there already is newer.
  void _takeNamed(Room room, Event event) {
    if (room.getState(EventTypes.RoomMember, event.stateKey!) != null) return;
    // ignore: invalid_use_of_internal_member, as the SDK's own paging
    room.setState(event);
  }

  /// Without keys under a name or for a use that is not their own. The SDK
  /// takes both from the key itself: a device of somebody else, or a false
  /// identity that calls itself one, would pass as signed.
  @override
  Future<QueryKeysResponse> queryKeys(
    Map<String, List<String>> deviceKeys, {
    int? timeout,
  }) async {
    final answer = await super.queryKeys(deviceKeys, timeout: timeout);
    answer.deviceKeys?.forEach(
      (user, devices) => devices.removeWhere(
        (id, device) => device.userId != user || device.deviceId != id,
      ),
    );
    for (final (use, keys) in [
      ('master', answer.masterKeys),
      ('self_signing', answer.selfSigningKeys),
      ('user_signing', answer.userSigningKeys),
    ]) {
      keys?.removeWhere(
        (user, key) =>
            key.userId != user ||
            key.keys.length != 1 ||
            key.usage.length != 1 ||
            key.usage.single != use,
      );
    }
    return answer;
  }

  /// Told about a chat that was created or joined from here, before the next
  /// answer of the server: a workplace device would drop it otherwise.
  Future<void> Function(RoomId id)? onEntered;

  Future<RoomId> _entered(Future<RoomId> entry) async {
    final id = await entry;
    await onEntered?.call(id);
    return id;
  }

  /// Never without encryption, whoever calls it. The SDK's own functions
  /// leave it out when the other person has no keys yet.
  @override
  Future<RoomId> createRoom({
    Map<String, Object?>? creationContent,
    List<StateEvent>? initialState,
    List<UserId>? invite,
    List<Invite3pid>? invite3pid,
    bool? isDirect,
    String? name,
    Map<String, Object?>? powerLevelContentOverride,
    CreateRoomPreset? preset,
    String? roomAliasName,
    String? roomVersion,
    String? topic,
    Visibility? visibility,
  }) async {
    return _entered(
      super.createRoom(
        creationContent: creationContent,
        initialState: [
          ...?initialState?.where(
            (state) => state.type != EventTypes.Encryption,
          ),
          StateEvent(
            type: EventTypes.Encryption,
            stateKey: '',
            content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
          ),
        ],
        invite: invite,
        invite3pid: invite3pid,
        isDirect: isDirect,
        name: name,
        powerLevelContentOverride: powerLevelContentOverride,
        preset: preset,
        roomAliasName: roomAliasName,
        roomVersion: roomVersion,
        topic: topic,
        visibility: visibility,
      ),
    );
  }

  /// The only way to a chat without encryption. The user has decided it.
  Future<RoomId> createUnencryptedRoom({
    String? name,
    required CreateRoomPreset preset,
    required List<StateEvent> initialState,
    Map<String, Object?>? powerLevelContentOverride,
    String? topic,
    String? roomAliasName,
  }) async {
    return _entered(
      super.createRoom(
        name: name,
        preset: preset,
        initialState: initialState,
        powerLevelContentOverride: powerLevelContentOverride,
        topic: topic,
        roomAliasName: roomAliasName,
      ),
    );
  }

  @override
  Future<RoomId> joinRoom(
    String roomIdOrAlias, {
    List<String>? via,
    String? reason,
    ThirdPartySigned? thirdPartySigned,
  }) async {
    return _entered(
      super.joinRoom(
        roomIdOrAlias,
        via: via,
        reason: reason,
        thirdPartySigned: thirdPartySigned,
      ),
    );
  }

  /// Not from a workplace device: the answer is an invitation, which it never
  /// takes.
  @override
  Future<RoomId> knockRoom(
    String roomIdOrAlias, {
    List<String>? via,
    String? reason,
  }) async {
    if (limits != null) throw const AccountException(AccountFailure.wrongState);
    return super.knockRoom(roomIdOrAlias, via: via, reason: reason);
  }

  /// The answer of the server as it is. The SDK's own functions for profiles,
  /// people and previews fail as a whole when one field is odd, and anybody
  /// can write such a field into their profile.
  Future<Map<String, Object?>> ask(
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  }) async {
    final request =
        Request(
            body == null ? 'GET' : 'POST',
            baseUri!.resolveUri(
              Uri(path: '_matrix/client/$path', queryParameters: query),
            ),
          )
          ..headers['authorization'] = 'Bearer ${bearerToken!}'
          ..headers['content-type'] = 'application/json';
    if (body != null) request.bodyBytes = utf8.encode(jsonEncode(body));
    final answer = jsonDecode(utf8.decode(await _fetch(request)));
    if (answer is Map<String, Object?>) return answer;
    throw const AccountException(AccountFailure.unexpected);
  }

  Future<Uint8List> _fetch(
    Request request, {
    int most = _maxAnswer,
    Duration within = _requestTimeout,
  }) => () async {
    final response = await httpClient.send(request);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > most) {
        throw const AccountException(AccountFailure.unexpected);
      }
    }
    final body = bytes.takeBytes();
    if (response.statusCode != 200) unexpectedResponse(response, body);
    return body;
  }().timeout(within);

  /// Waits until the sync shows what the server has accepted. Not for ever:
  /// it is done either way, and shows later.
  Future<void> sees(
    bool Function() isThere, {
    Duration patience = const Duration(seconds: 10),
  }) async {
    if (isThere()) return;
    await onSync.stream
        .firstWhere((_) => isThere())
        .timeout(patience)
        .then<void>((_) {}, onError: (_) {});
  }

  Future<void> setState(
    Room room,
    String type,
    Map<String, Object?> content,
  ) async {
    final id = await setRoomStateWithKey(
      room.id,
      type,
      '',
      content,
    ).timeout(_requestTimeout);
    await sees(
      () => switch (room.getState(type)) {
        final MatrixEvent event => event.eventId == id,
        _ => false,
      },
    );
  }

  /// Changes a state that others change as well. It is read just before, so
  /// that nothing of theirs is lost. [change] gets null if there is none.
  Future<void> changeState(
    Room room,
    String type,
    Map<String, Object?> Function(Map<String, Object?>? now) change,
  ) async {
    Map<String, Object?>? now;
    try {
      now = await getRoomStateWithKey(
        room.id,
        type,
        '',
      ).timeout(_requestTimeout);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    }
    await setState(room, type, change(now));
  }

  /// The SDK writes such a list as it is here. On a workplace device that is
  /// only a part, and the rest would be gone for all devices.
  @override
  Future<void> setAccountData(
    UserId userId,
    String type,
    Map<String, Object?> body,
  ) async {
    if (limits != null && WorkplaceLimits.accountData.contains(type)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await super.setAccountData(userId, type, body);
  }

  Future<void> _accountDataTurn = Future.value();

  /// Changes a list that other devices change as well, read just before. One
  /// after the other. [change] gives null if there is nothing to do.
  Future<void> changeAccountData(
    String type,
    Map<String, Object?>? Function(Map<String, Object?> now) change,
  ) {
    final done = _accountDataTurn.then((_) async {
      var now = const <String, Object?>{};
      try {
        now = await getAccountData(userID!, type).timeout(_requestTimeout);
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      }
      final next = change(now);
      if (next != null) {
        await super
            .setAccountData(userID!, type, next)
            .timeout(_requestTimeout);
      }
      if (_stopped) return;
      // What comes next must not wait for the sync.
      await store.transaction(
        () => handleSync(
          SyncUpdate(
            nextBatch: '',
            accountData: [BasicEvent(type: type, content: next ?? now)],
          ),
        ),
      );
    });
    _accountDataTurn = done.onError((_, _) {});
    return done;
  }

  /// Whether nobody but the user and [userId] is in [room], as far as it is
  /// known here. A mark says little: the inviter sets it for both, and others
  /// can join later.
  bool isOnlyWith(Room room, String userId) {
    final RoomSummary(:mJoinedMemberCount, :mInvitedMemberCount, :mHeroes) =
        room.summary;
    final count = (mJoinedMemberCount ?? 0) + (mInvitedMemberCount ?? 0);
    return count <= 2 &&
        [
          for (final user in room.getParticipants([
            Membership.join,
            Membership.invite,
          ]))
            user.id,
          // With fewer it names people who have left.
          if (count == 2) ...?mHeroes,
        ].every((id) => id == userId || id == userID);
  }

  /// Notes that [chatId] is the chat with [userId] alone, or with null that it
  /// is no such chat any more.
  Future<void> markDirect(String chatId, String? userId) =>
      changeAccountData('m.direct', (now) {
        final next = <String, Object?>{};
        now.forEach((user, chats) {
          final others = chats is List
              ? [
                  for (final chat in chats)
                    if (chat != chatId) chat,
                ]
              : const <Object?>[];
          if (others.isNotEmpty) next[user] = others;
        });
        final isListed = now.values.any((v) => v is List && v.contains(chatId));
        if (userId == null) return isListed ? next : null;
        return {
          ...next,
          userId: [...?next[userId] as List?, chatId],
        };
      });

  BasicEvent? _ignoredFrom;
  Set<String> _ignored = const {};

  /// People of whom nothing is shown. The server leaves out what they write,
  /// but not what is here already.
  Set<String> get ignored {
    final data = accountData[_ignoredList];
    if (!identical(data, _ignoredFrom)) {
      _ignoredFrom = data;
      final users = data?.content['ignored_users'];
      _ignored = Set.unmodifiable({
        if (users is Map)
          for (final id in users.keys)
            if (id != userID && isUserId(id)) id as String,
      });
    }
    return _ignored;
  }

  /// Not through the SDK's own functions: they delete everything that is
  /// stored, also messages that wait to be sent.
  Future<void> setIgnored(String userId, {required bool isIgnored}) =>
      changeAccountData(_ignoredList, (now) {
        final list = now['ignored_users'];
        final users = <String, Object?>{
          if (list is Map<String, Object?>) ...list,
        };
        if (users.containsKey(userId) == isIgnored) return null;
        isIgnored ? users[userId] = <String, Object?>{} : users.remove(userId);
        return {...now, 'ignored_users': users};
      });

  /// Reads the newest messages of [room] again, as after a gap in the sync.
  Future<void> reloadNewest(Room room) async {
    for (var tries = 0; tries < 5; tries++) {
      final before = _news[room.id];
      final page = await getRoomEvents(
        room.id,
        Direction.b,
        limit: Room.defaultHistoryCount,
        filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
      );
      var isStored = false;
      await store.transaction(() async {
        // A sync has brought more in between, which would be dropped.
        if (_stopped || _news[room.id] != before) return;
        isStored = true;
        await handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(
              join: {
                room.id: JoinedRoomUpdate(
                  state: page.state,
                  timeline: TimelineUpdate(
                    events: [...page.chunk.reversed],
                    limited: true,
                    prevBatch: page.end,
                  ),
                ),
              },
            ),
          ),
        );
      });
      if (isStored || _stopped) return;
    }
  }

  /// Counts the updates of each chat that brought events.
  final _news = <String, int>{};

  /// The new identity key of [userId], if it is not the known one. A first
  /// one is known a moment later, when the SDK stores it.
  String? changedIdentityOf(String userId) {
    final current = userDeviceKeys[userId]?.masterKey?.publicKey;
    final known = trust.identityOf(userId);
    return known == null || current == known ? null : current;
  }

  /// Whether the user has proven that the identity the server names is theirs.
  bool get isOwnProven {
    final current = userDeviceKeys[userID]?.masterKey?.publicKey;
    return current != null &&
        current == trust.own(OwnNote.proven) &&
        changedIdentityOf(userID!) == null;
  }

  /// Whether the identity that the server names now has signed [device]. Says
  /// nothing about whose identity that is.
  bool isSigned(DeviceKeys device) =>
      !device.blocked &&
      device.hasValidSignatureChain(
        // A device that was compared once vouches for nobody.
        verifiedOnly: false,
        verifiedByTheirMasterKey: true,
        onlyValidateUserIds: {device.userId},
      );

  /// Whether the known identity of its owner has signed [device]. For the
  /// user's own it has to be proven: the first one seen can be the server's.
  bool isConfirmed(DeviceKeys device) =>
      changedIdentityOf(device.userId) == null &&
      (device.userId != userID || isOwnProven) &&
      isSigned(device);

  /// Also when the server says by now that it is not.
  bool isEncrypted(Room room) =>
      trust.isEncryptedRoom(room.id) ||
      room.getState(EventTypes.Encryption) != null;

  /// The SDK decrypts with any key it was given, whoever gave it and for
  /// whichever chat.
  Protection protectionOf(Event event) => whoWrote(event).protection;

  /// The same, and whether only the signature of a bridge is missing.
  WhoWrote whoWrote(Event event) {
    WhoWrote level(Protection protection) =>
        (protection: protection, isUnsigned: false);
    if (event.type == EventTypes.Encrypted) {
      return level(Protection.unconfirmed);
    }
    final Event(:room, :senderId, :originalSource) = event;
    if (originalSource == null) {
      if (!isEncrypted(room)) return level(Protection.none);
      // The own copy until it comes back, and one whose source is deleted.
      if (!event.status.isSynced) return level(Protection.confirmed);
      return level(event.redacted ? Protection.unconfirmed : Protection.none);
    }
    final sessionId = originalSource.content['session_id'];
    if (sessionId is! String) return level(Protection.unconfirmed);
    final now = protectionBy(room.id, sessionId, senderId);
    return now == Protection.unconfirmed && !_stopped
        ? whoWroteThrough(room.id, sessionId, senderId)
        : level(now);
  }

  /// How sure it is that a device of [senderId] wrote what the key [sessionId]
  /// opens. The key has to be loaded. A bridge writes for others with its own
  /// device: only [whoWrote] knows about that.
  Protection protectionBy(RoomId roomId, String sessionId, String senderId) {
    if (_stopped) return Protection.unconfirmed;
    if (trust.isConfirmedSender(roomId, sessionId, senderId)) {
      return Protection.confirmed;
    }
    final session = encryption?.keyManager.getInboundGroupSession(
      roomId,
      sessionId,
    );
    if (session == null || session.roomId != roomId) {
      return Protection.unconfirmed;
    }
    // Straight from a device, a key has another format (version 2) than from a
    // backup, whose words about the sender nobody can check.
    // A workplace device takes no others, and has shortened some itself.
    final key = session.content['session_key'];
    if (limits == null && (key is! String || !key.startsWith('Ag'))) {
      return Protection.restored;
    }
    final devices = userDeviceKeys[senderId]?.deviceKeys.values;
    final isOwnDevice =
        senderId == userID && session.senderKey == encryption?.identityKey;
    if (!isOwnDevice &&
        !(devices ?? const []).any(
          (d) => d.curve25519Key == session.senderKey && isConfirmed(d),
        )) {
      return Protection.unconfirmed;
    }
    unawaited(trust.confirmSender(roomId, sessionId, senderId));
    return Protection.confirmed;
  }

  /// Includes the own account: whoever replaces its identity can add devices.
  bool hasChangedIdentity(Room room) =>
      isEncrypted(room) &&
      room
          .getParticipants([Membership.join, Membership.invite])
          .map((user) => user.id)
          .followedBy([userID!])
          .any((id) => changedIdentityOf(id) != null);

  static bool isForFullDevices(String type) =>
      type == EventTypes.SecretSend || type == EventTypes.ForwardedRoomKey;

  /// Whether [device] is another full device of the user, as of now.
  bool mayHaveSecrets(DeviceKeys? device) =>
      device != null &&
      device.userId == userID &&
      trust.isFullDevice(device.deviceId, device.ed25519Key) &&
      isConfirmed(device);

  /// Whether [device] may read what is written here to [bot]: another full
  /// device of the user, or a device of the bot that is confirmed or was
  /// compared by hand.
  bool mayReadBotChat(DeviceKeys device, String bot) =>
      changedIdentityOf(userID!) == null &&
      (device.userId == userID
          ? mayHaveSecrets(device)
          : device.userId == bot &&
                changedIdentityOf(bot) == null &&
                (isConfirmed(device) || isCheckedByHand(device, bot)));

  bool isCheckedByHand(DeviceKeys device, String bot) =>
      device.isValid &&
      !device.blocked &&
      (botChats?.isCheckedDevice(bot, device.deviceId, device.ed25519Key) ??
          false);

  /// Whether [device] gets the keys of what is written. In the chat with a bot
  /// it takes more, see [mayReadBotChat].
  bool getsRoomKeys(DeviceKeys device) =>
      isConfirmed(device) ||
      changedIdentityOf(device.userId) == null &&
          isCheckedByHand(device, device.userId);

  /// The user has compared a device, so somebody else gets keys now.
  Stream<void> get compared => _compared.stream;
  final _compared = StreamController<void>.broadcast();

  /// Counts from the next message on, see [shareByHand]: what was written
  /// before stays closed.
  Future<void> trustByHand(String bot, BridgeDevice device) async {
    await botChats!.addCheckedDevice(bot, device.id, device.fingerprint);
    if (!_compared.isClosed) _compared.add(null);
  }

  /// The user takes that back. Whoever has read along so far has the key that
  /// is in use, so the next message gets a new one.
  Future<void> distrustByHand(String bot) async {
    await botChats!.removeCheckedDevices(bot);
    await renewKeysWith(bot);
    if (!_compared.isClosed) _compared.add(null);
  }

  /// Chats with a key that somebody was to get and did not.
  final _unshared = <String>{};

  /// Whether the key of [roomId] did not get to everybody. Asked only once.
  bool takeUnshared(String roomId) => _unshared.remove(roomId);

  /// The SDK notes who gets a key before it is sent. Those that did not get it
  /// are taken out again: the notes tell the user whom a message has reached.
  Future<void> forgetReaders(
    Map<String, dynamic> key,
    Iterable<DeviceKeys> devices,
  ) async {
    final (room, id) = (key['room_id'], key['session_id']);
    if (room is! String || id is! String) return;
    final session = encryption?.keyManager.getInboundGroupSession(
      RoomId(room),
      id,
    );
    if (session == null) return;
    var hasChanged = false;
    for (final DeviceKeys(:userId, :curve25519Key) in devices) {
      final read = session.allowedAtIndex[userId];
      if (read?.remove(curve25519Key) == null) continue;
      hasChanged = true;
      if (read!.isEmpty) session.allowedAtIndex.remove(userId);
    }
    if (hasChanged) await _storeReaders(session);
  }

  Future<void> _storeReaders(SessionKey session) =>
      store.updateInboundGroupSessionAllowedAtIndex(
        jsonEncode(session.allowedAtIndex),
        session.roomId,
        session.sessionId,
      );

  /// Gives the key that is in use in [room] to the devices that the user has
  /// compared by hand, which the SDK leaves out: nobody has signed them. If one
  /// of them is not to have it any more, there is a new key first.
  Future<void> shareByHand(Room room) async {
    final checked = botChats?.checkedBots ?? const <String>{};
    if (checked.isEmpty || botChats!.has(room.id)) return;
    final keys = encryption!.keyManager;
    await keys.prepareOutboundGroupSession(room.id);
    final here = checked.intersection({
      for (final user in room.getParticipants([
        Membership.join,
        Membership.invite,
      ]))
        user.id,
    });
    SessionKey? current() =>
        switch (keys.getOutboundGroupSession(room.id)?.outboundGroupSession) {
          final key? => keys.getInboundGroupSession(room.id, key.sessionId),
          null => null,
        };
    bool isStale(SessionKey session) => checked.any((bot) {
      final now = {
        if (here.contains(bot))
          for (final device in _devicesWithKeys(bot)) device.curve25519Key,
      };
      return !now.containsAll(session.allowedAtIndex[bot]?.keys ?? const []);
    });
    if (current() case final session? when isStale(session)) {
      await _dropWritingKey(room);
      await keys.prepareOutboundGroupSession(room.id);
    }
    final session = current();
    final key = keys.getOutboundGroupSession(room.id)?.outboundGroupSession;
    if (session == null || key == null) return;
    final missing = [
      for (final bot in here)
        for (final device in _devicesWithKeys(bot))
          if (!device.encryptToDevice &&
              !(session.allowedAtIndex[bot]?.containsKey(
                    device.curve25519Key,
                  ) ??
                  false))
            device,
    ];
    if (missing.isEmpty) return;
    for (final device in missing) {
      (session.allowedAtIndex[device.userId] ??= {})[device.curve25519Key!] =
          key.messageIndex;
    }
    await sendToDeviceEncrypted(missing, EventTypes.RoomKey, {
      'algorithm': AlgorithmTypes.megolmV1AesSha2,
      'room_id': room.id,
      'session_id': key.sessionId,
      'session_key': key.sessionKey,
    });
    await _storeReaders(session);
  }

  Iterable<DeviceKeys> _devicesWithKeys(String user) =>
      (userDeviceKeys[user]?.deviceKeys.values ?? const <DeviceKeys>[]).where(
        getsRoomKeys,
      );

  /// The SDK sends a key to twenty devices at once and to the others later. In
  /// the chat with a bot the bot has to be among the first.
  @override
  Future<void> sendToDeviceEncryptedChunked(
    List<DeviceKeys> deviceKeys,
    String eventType,
    Map<String, dynamic> message,
  ) async {
    final bot = botChats?.botIn(message['room_id']);
    Future<void> sendTo(Iterable<DeviceKeys> devices) =>
        super.sendToDeviceEncryptedChunked([...devices], eventType, message);
    if (bot == null) {
      return eventType == EventTypes.RoomKey
          ? _shareInParts(deviceKeys, message)
          : sendTo(deviceKeys);
    }
    final readers = deviceKeys.where((device) => mayReadBotChat(device, bot));
    await sendTo(readers.where((device) => device.userId == bot));
    await sendTo(readers.where((device) => device.userId != bot));
  }

  static const _partOfDevices = 20;

  /// The SDK sends a key to twenty devices before the message leaves and to the
  /// others later, and ends without a word at the first part that fails. Here
  /// each is tried, more than once, and the first has those that tell whether the message
  /// arrives: the bot of a bridge, and the devices of others before our own.
  Future<void> _shareInParts(
    List<DeviceKeys> deviceKeys,
    Map<String, dynamic> message,
  ) async {
    final devices = [
      for (final device in deviceKeys)
        if (!device.blocked &&
            (device.userId != userID || device.deviceId != deviceID))
          device,
    ];
    final room = getRoomById(RoomId('${message['room_id']}'));
    final bot = room == null ? null : bridgeBotIn(room);
    int rank(DeviceKeys device) => device.userId == bot
        ? 0
        : device.userId == userID
        ? 2
        : 1;
    devices.sort((a, b) {
      final order = rank(a).compareTo(rank(b));
      return order != 0 ? order : b.lastActive.compareTo(a.lastActive);
    });
    Future<void> share(int from) => sendToDeviceEncrypted(
      devices.skip(from).take(_partOfDevices).toList(),
      EventTypes.RoomKey,
      message,
    );
    if (devices.isEmpty) return;
    await share(0);
    unawaited(() async {
      for (var i = _partOfDevices; i < devices.length; i += _partOfDevices) {
        // A connection that ends in the wrong moment is no reason to leave
        // twenty devices without the key.
        for (var tries = 1; tries <= 3; tries++) {
          await Future<void>.delayed(Duration(milliseconds: 50 * tries));
          if (_stopped) return;
          try {
            await share(i);
            break;
          } catch (_) {
            // Noted there: the next message gets a new key.
          }
        }
      }
    }());
  }

  /// Room keys go to confirmed devices, secrets and old room keys only to those
  /// of the user that are full devices as well. A workplace device gives none
  /// and asks for none, whatever the SDK begins after a comparison.
  @override
  Future<void> sendToDeviceEncrypted(
    List<DeviceKeys> deviceKeys,
    String eventType,
    Map<String, dynamic> message, {
    String? messageId,
    bool onlyVerified = false,
  }) async {
    if (limits case final limits?
        when WorkplaceLimits.unsent.contains(eventType) ||
            eventType == EventTypes.RoomKey &&
                !limits.allows(message['room_id'])) {
      encryption?.ssss.pendingShareRequests.remove(message['request_id']);
      return;
    }
    final bot = botChats?.botIn(message['room_id']);
    final allowed = switch (eventType) {
      EventTypes.RoomKey when bot != null => deviceKeys.where(
        (d) => mayReadBotChat(d, bot),
      ),
      EventTypes.RoomKey => deviceKeys.where(
        (d) => getsRoomKeys(d) && changedIdentityOf(userID!) == null,
      ),
      final type when isForFullDevices(type) => deviceKeys.where(
        mayHaveSecrets,
      ),
      _ => deviceKeys,
    }.toList();
    final isKey = eventType == EventTypes.RoomKey;
    if (isKey && allowed.length < deviceKeys.length) {
      await forgetReaders(message, {...deviceKeys}.difference({...allowed}));
    }
    if (allowed.isEmpty) return;
    try {
      await super.sendToDeviceEncrypted(
        allowed,
        eventType,
        message,
        messageId: messageId,
        onlyVerified: onlyVerified,
      );
    } catch (_) {
      // The SDK goes on without a word if the key was in use before.
      if (isKey) {
        _unshared.add('${message['room_id']}');
        await forgetReaders(message, allowed);
      }
      rethrow;
    }
  }

  /// The SDK asks other devices for a missing message key with this, and takes
  /// the question back.
  @override
  Future<void> sendToDevice(
    String eventType,
    String txnId,
    Map<String, Map<String, Map<String, dynamic>>> messages,
  ) async {
    if (limits != null && WorkplaceLimits.unsent.contains(eventType)) return;
    await super.sendToDevice(eventType, txnId, messages);
  }

  /// The last step of every message, after its keys were shared.
  @override
  Future<EventId> sendMessage(
    RoomId roomId,
    String eventType,
    String txnId,
    Map<String, Object?> body,
  ) async {
    // Never answered, so the message stays marked as unsent in the database.
    if (_stopped) return Completer<EventId>().future;
    final room = getRoomById(roomId);
    if (room?.sendingQueueEventsByTxId.contains(txnId) ?? false) {
      _offered.add(txnId);
    }
    if (_cancelled.contains(txnId) ||
        room == null ||
        _refusesChat(room) ||
        // The SDK sends plain text when it could not load its encryption, and
        // when the server says that the user left and joined a plain chat.
        eventType != EventTypes.Encrypted &&
            isEncrypted(room) &&
            !(eventType == EventTypes.Reaction && isBareReaction(body)) ||
        hasChangedIdentity(room)) {
      throw _refused;
    }
    // An encrypted one has its files by now.
    final whole =
        eventType == EventTypes.Message || eventType == EventTypes.Sticker
        ? await files.complete(room, body, isEncrypted: false)
        : body;
    // It could have been encrypted meanwhile.
    if (!identical(whole, body) && isEncrypted(room)) throw _refused;
    final related = await _withSentIds(
      room,
      eventType == EventTypes.Message ? withPreviewChoice(whole) : whole,
    );
    if (related['m.relates_to'] case {
      'rel_type': RelationshipTypes.reaction,
      'event_id': final String message,
      'key': final String symbol,
    }) {
      await beforeReaction?.call(room, message, symbol);
      if (_cancelled.contains(txnId)) throw _refused;
    }
    if (related['m.relates_to'] case {
      'rel_type': RelationshipTypes.edit,
      'event_id': final String message,
    }) {
      await _requireInTime(room, EventId(message));
    }
    if (_stopped) return Completer<EventId>().future;
    try {
      final id = await super
          .sendMessage(roomId, eventType, txnId, related)
          .timeout(_requestTimeout);
      _sentIds[txnId] = id;
      if (related['m.relates_to'] case {
        'rel_type': RelationshipTypes.thread,
        'event_id': final String root,
      }) {
        // Its row can name the first message by the ID that it had before.
        await store.threads.add(rowKey(roomId, id), root).onError((_, _) {});
      }
      if (eventType != EventTypes.Reaction) {
        await files.markSent(roomId, txnId, id).onError((_, _) {});
      }
      if ((related['m.relates_to'] as Map?)?['rel_type'] != null) {
        if (_cancelled.contains(txnId)) {
          onArrivedAnyway?.call(roomId, id);
        } else {
          _arrived[txnId] = id;
        }
      }
      return id;
    } catch (e) {
      if (e is MatrixException && e.errcode == 'M_DUPLICATE_ANNOTATION') {
        // The reaction is there already, from another device.
        await cancel(room, EventId(txnId));
      }
      if (e is EventTooLarge || e is MatrixException) rethrow;
      await Future.any([
        onSyncStatus.stream.firstWhere((s) => s.status == SyncStatus.finished),
        _cancellations.stream.first,
      ]);
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// An edit can wait for days until there is a connection. If the service behind
  /// the chat takes it no longer, nobody there would get it, while it would look
  /// changed here. So it fails, says so and keeps its words.
  Future<void> _requireInTime(Room room, EventId message) async {
    if (bridged?.connectionOf(room.id) == null) return;
    await room.postLoad();
    final event = await store.getEventById(message, room);
    if (event == null) return;
    final end = RoomAbilities(
      this,
      room,
    ).now.editsUntilFor(event.originServerTs);
    if (end != null && !DateTime.now().add(clockError).isBefore(end)) {
      throw _refused;
    }
  }

  /// Before the files of a message are sent, as [sendMessage] does it after.
  void requireSendable(Room room) {
    if (_refusesChat(room) || hasChangedIdentity(room)) throw _refused;
  }

  /// It can still be in memory when it is not chosen any more.
  bool _refusesChat(Room room) => !(limits?.allows(room.id) ?? true);

  /// [content] of a new message as the server may have it before its time:
  /// encrypted where the chat is. Its files have to be there already, see
  /// [FileTransfers.uploadForLater]. It uses up a number of
  /// the message key, so the result is kept and handed over as it is. So in a
  /// thread it names the message that is the last one there now, not at its
  /// time.
  ///
  /// Not for edits and reactions.
  Future<SealedMessage> sealForLater(
    Room room,
    Map<String, Object?> content,
  ) async {
    // What it says about another message is completed in place.
    final named = await _withSentIds(room, content.copy());
    final isEncrypted = this.isEncrypted(room);
    if (hasChangedIdentity(room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
    final whole = await files.completeForLater(
      room,
      named,
      isEncrypted: isEncrypted,
    );
    // One from before the chat was encrypted, scheduled on another device.
    if (isEncrypted && hasPlainFile(whole)) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    // A workplace device shortens and deletes its keys with the days. This one
    // has to open the message whenever that comes, and nothing else.
    final ownKey = isEncrypted && limits != null;
    if (ownKey) await _dropWritingKey(room);
    final SealedMessage message;
    try {
      message = (
        type: isEncrypted ? EventTypes.Encrypted : EventTypes.Message,
        content: isEncrypted
            ? await encryption!.encryptGroupMessagePayload(room.id, whole)
            : withPreviewChoice(whole),
      );
    } finally {
      if (ownKey && !_stopped) await _dropWritingKey(room);
    }
    requireSealed(room, message);
    return message;
  }

  /// The next message in [room] gets a new key.
  Future<void> _dropWritingKey(Room room) async {
    final keys = encryption!.keyManager;
    if (keys.getOutboundGroupSession(room.id) == null) {
      await keys.loadOutboundGroupSession(room.id);
    }
    await keys.clearOrUseOutboundGroupSession(room.id, wipe: true);
  }

  /// Whether [content], as it is before [sealForLater], is surely too long for
  /// the server. Encrypted it is about a third longer.
  bool isTooLongForLater(Room room, Map<String, Object?> content) {
    final length = utf8.encode(jsonEncode(content)).length;
    return (isEncrypted(room) ? length * 4 ~/ 3 : length) > maxPDUSize;
  }

  /// Whether a message with this [content] has to wait for another one of the
  /// user: the server does not have the message that it is about.
  Future<bool> waitsForOther(Room room, Map<String, Object?> content) async {
    final relation = content['m.relates_to'];
    if (relation is! Map) return false;
    final answered = relation['m.in_reply_to'];
    for (final id in [
      relation['event_id'],
      if (answered is Map) answered['event_id'],
    ]) {
      if (id is! String || isEventId(id)) continue;
      if (await sentIdOf(room, id) == null &&
          await store.getEventById(EventId(id), room) != null) {
        return true;
      }
    }
    return false;
  }

  /// Everybody but the user who gets the keys of what is written in [room] now,
  /// with their identity and those of their devices that get them. Loads what
  /// is not known. [isSure] asks the server who is in the chat.
  Future<Recipients> recipientsOf(Room room, {bool isSure = false}) async {
    final people = await room.requestParticipants(
      const [Membership.join, Membership.invite],
      true,
      true,
      isSure,
    );
    final unknown = {
      for (final user in people)
        if (user.id != userID && userDeviceKeys[user.id] == null) user.id,
    };
    if (unknown.isNotEmpty) {
      await updateUserDeviceKeys(additionalUsers: unknown);
    }
    return {
      for (final user in people)
        if (user.id != userID)
          user.id: (
            identity: userDeviceKeys[user.id]?.masterKey?.publicKey,
            devices: {
              for (final device
                  in userDeviceKeys[user.id]?.deviceKeys.values ??
                      const <DeviceKeys>[])
                if (device.deviceId case final id? when isConfirmed(device)) id,
            },
          ),
    };
  }

  /// Whether the user has another device that could have cancelled something.
  bool get hasOtherDevices =>
      userDeviceKeys[userID]?.deviceKeys.keys.any((id) => id != deviceID) ??
      false;

  /// The newest pages of what the user wrote in [chatId], as the server has it
  /// and back to [since]. Nothing of it is stored, and nothing is left out, also
  /// not what is deleted or too old for this device.
  Stream<List<MatrixEvent>> ownEvents(String chatId, DateTime since) async* {
    String? from;
    for (var i = 0; i < _mostPages; i++) {
      final json = await ask(
        'v3/rooms/${Uri.encodeComponent(chatId)}/messages',
        query: {
          'from': ?from,
          'dir': 'b',
          'limit': '50',
          'filter': jsonEncode({
            'senders': [userID!],
            'types': [EventTypes.Encrypted, EventTypes.Message],
          }),
        },
      );
      final chunk = json['chunk'];
      final page = [
        for (final event in chunk is List ? chunk : const <Object?>[])
          if (event is Map<String, Object?> && event['sender'] == userID)
            ?_eventIn(event),
      ];
      yield page;
      final next = json['end'];
      if (next is! String ||
          next == from ||
          page.isNotEmpty && page.last.originServerTs.isBefore(since)) {
        return;
      }
      from = next;
    }
  }

  static const _mostPages = 100;

  static MatrixEvent? _eventIn(Map<String, Object?> json) {
    try {
      return MatrixEvent.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static const _sealed = {
    'algorithm',
    'ciphertext',
    'device_id',
    'sender_key',
    'session_id',
    'm.relates_to',
  };

  /// Whether [message] may go to the server now. The SDK gives a text back as
  /// it is when it takes the chat for one without encryption.
  void requireSealed(Room room, SealedMessage message) {
    if (_stopped) throw const AccountException(AccountFailure.wrongState);
    final (:type, :content) = message;
    final isSealed =
        type == EventTypes.Encrypted &&
        content['algorithm'] == AlgorithmTypes.megolmV1AesSha2 &&
        content['ciphertext'] is String &&
        content.keys.every(_sealed.contains);
    final isPlain = type == EventTypes.Message && !isEncrypted(room);
    final relation = content.tryGetMap<String, Object?>('m.relates_to');
    if (!isSealed && !isPlain ||
        !const {
          null,
          RelationshipTypes.thread,
        }.contains(relation?['rel_type'])) {
      throw const AccountException(AccountFailure.refused);
    }
    // As the SDK refuses it for a message that goes out at once. Synapse takes
    // it for later and drops it at its time without a word.
    if (utf8.encode(jsonEncode(content)).length > maxPDUSize) {
      throw const AccountException.refused(RefusalReason.tooLong);
    }
    if (hasChangedIdentity(room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
  }

  static MatrixException get _refused =>
      MatrixException.fromJson({'errcode': 'M_FORBIDDEN'});

  /// An answer, an edit or a reaction can be written before the message it is
  /// about has reached the server. Here it has, as they go out in order.
  ///
  /// A message in a thread that answers nothing names the last one there, for
  /// apps without threads. Which one that is shows only now: others may have
  /// written since, and own ones that waited have their ID.
  Future<Map<String, Object?>> _withSentIds(
    Room room,
    Map<String, Object?> body,
  ) async {
    final relation = body.tryGetMap<String, Object?>('m.relates_to');
    if (relation == null) return body;
    final target = relation['event_id'];
    if (target is String && !isEventId(target)) {
      relation['event_id'] = await sentIdOf(room, target) ?? (throw _refused);
    }
    final answered = relation['is_falling_back'] == true
        ? null
        : relation.tryGetMap<String, Object?>('m.in_reply_to')?['event_id'];
    if (answered is String && !isEventId(answered)) {
      final id = await sentIdOf(room, answered);
      if (id != null) {
        relation['m.in_reply_to'] = {'event_id': id};
      } else if (await store.getEventById(EventId(answered), room) == null) {
        relation.remove('m.in_reply_to'); // taken back
      } else {
        throw _refused;
      }
    }
    if (relation
        case {
          'rel_type': RelationshipTypes.thread,
          'event_id': final String root,
        }
        when relation['is_falling_back'] == true ||
            !relation.containsKey('m.in_reply_to')) {
      relation['is_falling_back'] = true;
      relation['m.in_reply_to'] = {
        'event_id': await newestInThread(room, root) ?? root,
      };
    }
    return {
      for (final MapEntry(:key, :value) in body.entries)
        if (key != 'm.relates_to') key: value,
      if (relation.isNotEmpty) 'm.relates_to': relation,
    };
  }

  Future<String?> newestInThread(Room room, String root) =>
      store.newestInThread(room, root, skips: isOnlyWord);

  /// Whether [event] is only what a bridge says about an own message that is
  /// here. The conversation shows that at the message.
  Future<bool> isOnlyWord(Event event) async {
    final bridge = bridged?.madeBy(event.room.id);
    if (bridge == null || bridge.bot != event.senderId || event.redacted) {
      return false;
    }
    final about = bridged?.reader
        ?.messageWord(
          bridge,
          RoomWord(
            type: event.type,
            sender: event.senderId,
            content: event.content,
            stateKey: event.stateKey,
          ),
          time: event.originServerTs,
        )
        ?.about;
    if (about == null || !isEventId(about)) return false;
    final message = await store.getEventById(EventId(about), event.room);
    return message?.senderId == userID;
  }

  /// The same without a look into the database.
  String nowCalled(String id) => _sentIds[id] ?? id;

  /// What the server calls the event that was sent as [transaction].
  Future<EventId?> sentIdOf(Room room, String transaction) async =>
      _sentIds[transaction] ?? await store.sentIdOf(room, transaction);

  /// Stores the event and starts sending it.
  Future<void> post(
    Room room,
    Map<String, Object?> content, {
    String type = EventTypes.Message,
    String? id,
  }) => _enqueue(
    room,
    EventId(id ?? generateUniqueTransactionId()),
    content,
    type,
  );

  /// Sends an event outside of the queue, a single time: it is not stored, and
  /// nothing sends it again. False if it is not known whether it has arrived.
  Future<bool> tellOnce(
    Room room,
    String type,
    Map<String, Object?> content,
  ) async {
    final sealed = isEncrypted(room)
        ? await encryption!.encryptGroupMessagePayload(room.id, {
            ...content,
          }, type: type)
        : null;
    try {
      await sendMessage(
        room.id,
        sealed == null ? type : EventTypes.Encrypted,
        generateUniqueTransactionId(),
        sealed ?? content,
      );
      return true;
    } on MatrixException {
      rethrow;
    } on AccountException catch (e) {
      // [sendMessage] says this of every answer that did not come.
      if (e.failure != AccountFailure.unreachable) rethrow;
      return false;
    } on Exception {
      return false;
    }
  }

  /// Also with other words, if the server refused the first ones.
  Future<void> postAgain(Event event, {Map<String, Object?>? content}) =>
      _enqueue(event.room, event.eventId, content ?? event.content, event.type);

  /// Completes when the message is stored and has its place in the SDK's queue,
  /// which sends one after the other.
  Future<void> _enqueue(
    Room room,
    EventId id,
    Map<String, Object?> content,
    String type,
  ) async {
    final stored = onTimelineEvent.stream.firstWhere((e) => e.eventId == id);
    final sent = room.sendEvent({...content}, type: type, txid: id);
    unawaited(
      sent.then<void>(
        (_) => _offered.remove(id),
        onError: (_) => _letNextGo(room, id),
      ),
    );
    // The second one fails if the message could not be stored.
    await Future.any([stored, sent]);
    sent.ignore();
    stored.ignore();
    await store.transaction(() async {}); // the one that stores it has ended
  }

  /// The transactions of the SDK's queues that have come to [sendMessage], until
  /// they are over.
  final _offered = <String>{};

  /// The SDK sends one message of a chat after the other. If it cannot store
  /// what the server has said about one, as on a full disk, it gives up without
  /// making way, and nothing of the chat would be sent until the next start.
  /// That message itself stays marked as unsent until a sync brings it.
  void _letNextGo(Room room, String id) {
    final wasItsTurn = _offered.remove(id);
    // Otherwise the SDK has done so itself.
    if (!room.sendingQueueEventsByTxId.remove(id) || !wasItsTurn) return;
    // ignore: invalid_use_of_visible_for_testing_member, nothing else frees it
    final queue = room.sendingQueue;
    // Only the first one is ever offered.
    if (queue.isNotEmpty) queue.removeAt(0).complete();
  }

  bool isCancelled(Event event) => isCancelledId(event.eventId);

  bool isCancelledId(String id) => _cancelled.contains(id);

  /// Completes when the message [id] is taken back.
  Future<void> cancelled(String id) async {
    while (!isCancelledId(id)) {
      await _cancellations.stream.first;
    }
  }

  /// Does not wait for the SDK's queue, which can stand still for days. When it
  /// is this message's turn, [sendMessage] refuses it.
  Future<void> cancel(Room room, EventId id) async {
    _cancelled.add(id);
    _cancellations.add(null);
    if (_arrived.remove(id) case final arrived?) {
      onArrivedAnyway?.call(RoomId(room.id), arrived);
    }
    await store.transaction(() async {
      await store.removeEvent(id, room.id);
      if (room.lastEvent?.eventId != id) return;
      // The SDK would show a deleted message in the chat list.
      final others = await store.getEventList(room, limit: 30);
      // ignore: invalid_use_of_internal_member, nothing else repairs it
      room.lastEvent = others
          .where((e) => roomPreviewLastEvents.contains(e.type))
          .firstOrNull;
      await store.storeRoomUpdate(
        room.id,
        JoinedRoomUpdate(),
        room.lastEvent,
        this,
      );
    });
    await files.forget(room.id, id);
    onCancelSendEvent.add(id);
  }

  /// The SDK stores its own messages through here at every step, a refused one
  /// again as failed. One that was taken back stays away. If the server was
  /// faster it has a new ID by now and is stored.
  @override
  Future<void> handleSync(SyncUpdate sync, {Direction? direction}) async {
    sync = limits?.cut(sync) ?? sync;
    for (final MapEntry(key: id, value: update)
        in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final events = update.timeline?.events;
      if (events == null) continue;
      events.removeWhere((e) => _cancelled.contains(e.eventId));
      for (final event in events.toList()) {
        if (await _hasComeBack(id, event)) events.remove(event);
      }
    }
    await _dropSecondCopies(sync);
    _countNews(sync);
    if (direction != Direction.b) _unsettle(sync);
    try {
      await super.handleSync(sync, direction: direction);
    } catch (_) {
      _unsettled.remove(sync);
      rethrow;
    }
    await _forgetLeft(sync);
  }

  /// A server that was stopped at the wrong moment can send a scheduled message
  /// twice. The second one could not be read, because its number was used.
  Future<void> _dropSecondCopies(SyncUpdate sync) async {
    for (final MapEntry(key: id, value: update)
        in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final events = update.timeline?.events;
      final seen = <String, String>{};
      for (final event in [...?events]) {
        final delayId = event.senderId == userID
            ? delayIdIn(event.unsigned)
            : null;
        if (delayId == null) continue;
        final room = getRoomById(RoomId(id));
        final first =
            seen[delayId] ??
            (room == null
                ? null
                : (await store.sentLater(room, delayId))?.eventId);
        if (first == null) {
          seen[delayId] = event.eventId;
        } else if (first != event.eventId) {
          events!.remove(event);
        }
      }
    }
  }

  /// Whether [event] only says that a message was sent which a sync has brought
  /// already. Open timelines would take it for the newer one. It is as it was
  /// written here: without the addresses of its files, and an edit of it would
  /// have none either.
  Future<bool> _hasComeBack(String chatId, MatrixEvent event) async {
    final unsigned = event.unsigned;
    if (unsigned?[messageSendingStatusKey] != EventStatus.sent.intValue) {
      return false;
    }
    final room = getRoomById(RoomId(chatId));
    if (room == null) return false;
    final known = await store.getEventById(event.eventId, room);
    return known != null &&
        known.status.isSynced &&
        known.transactionId == unsigned?['transaction_id'];
  }

  /// The SDK deletes only the messages.
  Future<void> _forgetLeft(SyncUpdate sync) async {
    for (final id in sync.rooms?.leave?.keys ?? const <String>[]) {
      await files.forgetChat(id);
      // Gone from the memory, but not from the database: storing that has
      // failed. The SDK passes over a chat that it does not know.
      final roomId = RoomId(id);
      if (getRoomById(roomId) == null &&
          await store.getSingleRoom(this, roomId, loadImportantStates: false) !=
              null) {
        await store.transaction(() => store.forgetRoom(roomId));
      }
    }
  }

  void _countNews(SyncUpdate sync) => sync.rooms?.join?.forEach((id, update) {
    // Also a gap in which nothing can be shown: who is there can have changed.
    if ((update.timeline?.limited ?? false) ||
        (update.timeline?.events?.isNotEmpty ?? false) ||
        (update.state?.isNotEmpty ?? false)) {
      _news[id] = (_news[id] ?? 0) + 1;
    }
  });

  /// By update, the chats that are new with it or begin anew after a gap. While
  /// it is stored they have no name for a moment, or a time that says nothing.
  final _unsettled = Map<SyncUpdate, Set<String>>.identity();
  final _stored = Expando<bool>();

  /// The last answer to a sync.
  SyncUpdate? _answer;

  void _unsettle(SyncUpdate update) {
    final chats = {
      for (final MapEntry(key: id, value: room)
          in (update.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries)
        if ((room.timeline?.limited ?? false) ||
            getRoomById(RoomId(id))?.membership != Membership.join)
          id,
    };
    if (chats.isNotEmpty) _unsettled[update] = chats;
  }

  /// Whether what is known of [chatId] is from the middle of an update, so that
  /// no list may go by it. Ends with [settle].
  bool isUnsettled(String chatId) =>
      _unsettled.values.any((chats) => chats.contains(chatId));

  /// All of [update] is stored. Without one, all whose update was
  /// stored before anybody listened.
  void settle([SyncUpdate? update]) => update == null
      ? _unsettled.removeWhere((update, _) => _stored[update] ?? false)
      : _unsettled.remove(update);

  /// Before the SDK handles a sync, which does not go through [handleSync].
  ///
  /// The SDK would keep what the inviter said about a chat wherever the chat
  /// itself says nothing, such as a topic or an encryption. The server sends
  /// the whole state after joining.
  Future<void> _prepare(SyncUpdate sync) async {
    await roomsLoading;
    await _dropSecondCopies(sync);
    _countNews(sync);
    _checkRooms(sync);
    if (!_stopped) {
      await beforeSync(this, sync);
      await _forgetLeft(sync);
    }
    for (final id in sync.rooms?.join?.keys ?? const <String>[]) {
      final room = getRoomById(RoomId(id));
      if (_stopped || room?.membership != Membership.invite) continue;
      await store.transaction(() => store.forgetRoom(RoomId(id)));
      rooms.remove(room);
    }
    if (_stopped) return;
    _unsettled.remove(_answer);
    _unsettle(_answer = sync);
  }

  void _checkRooms(SyncUpdate sync) => sync.rooms?.join?.forEach((id, update) {
    final events = update.timeline?.events;
    final created = [...?update.state, ...?events]
        .where((e) => e.type == EventTypes.RoomCreate && e.stateKey == '')
        .firstOrNull;
    _dropUnchecked(
      events,
      created == null
          ? getRoomById(RoomId(id))?.roomVersion
          : created.content.tryGet<String>('room_version'),
    );
  });

  /// Shows and stores now what the next sync will say as well.
  Future<void> applyLocally(Room room, JoinedRoomUpdate update) =>
      store.transaction(
        () => handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(join: {room.id: update}),
          ),
        ),
      );

  /// Sends what was not sent when the program ended, before anything new.
  Future<void> resumeSending() async {
    for (final (:chatId, :messageId) in await files.store.unsent()) {
      final room = getRoomById(RoomId(chatId));
      // Also of one that arrived while the program ended.
      final sent = room == null ? null : await sentIdOf(room, messageId);
      if (sent != null) {
        await files.markSent(chatId, messageId, sent);
      } else if (files.store.isHeld(messageId)) {
        // It goes out later.
        continue;
      } else if (room == null ||
          await store.getEventById(EventId(messageId), room) == null) {
        // The program ended before the message was stored.
        await files.forget(chatId, messageId);
      }
    }
    for (final MapEntry(key: roomId, value: ids)
        in (await store.unsentIds()).entries) {
      final room = getRoomById(roomId);
      if (room == null) continue;
      // All before the first is sent: reading an old one marks it as failed in
      // the database, and sending has to come after that.
      final events = [
        for (final id in ids) ?await store.getEventById(id, room),
      ];
      for (final event in events) {
        if (event.status.isSending) await postAgain(event);
      }
    }
  }

  /// Removes a chat here that the server does not have any more.
  Future<void> applyLeave(Room room) => store.transaction(
    () => handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(leave: {room.id: LeftRoomUpdate()}),
      ),
    ),
  );

  late final _sdkFilterForLast = jsonEncode(
    StateFilter(types: roomPreviewLastEvents.toList()).toJson(),
  );

  /// How many events of each page are asked for. Mostly the first one is enough,
  /// but there can be many edits after a message.
  static const _pagesForLast = [10, 100, 100];

  /// Finds the last message of [room], of which none is known, and notes it in
  /// its place, or that there is none. Asks the server only for what is not
  /// here. False if something else has come in between, or if the message lies
  /// further back than this looks.
  Future<bool> findLast(Room room) async {
    final before = room.lastEvent?.eventId;
    final (:event, :state, :isSure) = await _lastIn(room);
    if (!isSure) return false;
    return _noteLast(
      room,
      before,
      event ??
          LastEvent.none(
            room,
            isBrought: LastEvent.isBrought(room) ?? isBrought?.call(room.id),
          ),
      state,
    );
  }

  /// Notes that nobody knows the last message of [room], because [last] is none.
  Future<void> forgetLast(Room room, Event last) => _noteLast(
    room,
    last.eventId,
    LastEvent.unknown(
      room,
      isBrought: isBrought?.call(room.id),
      time: last.originServerTs,
    ),
    const [],
  );

  /// Without an event and not sure if the server has older ones.
  Future<({Event? event, List<MatrixEvent> state, bool isSure})> _lastIn(
    Room room,
  ) async {
    // What is stored has no hole up to now.
    Future<Event?> storedLast() async {
      final events = await store.getEventList(room, limit: 100);
      final last = LastEvent.among(events, MessageIndex(this, room));
      return last?.edit ?? last?.message;
    }

    if (await storedLast() case final event?) {
      return (event: event, state: const <MatrixEvent>[], isSure: true);
    }
    final stored = await store.getEventList(room, limit: 100);
    if (stored.any((e) => e.type == EventTypes.RoomCreate)) {
      return (event: null, state: const <MatrixEvent>[], isSure: true);
    }

    final events = <Event>[];
    final state = <MatrixEvent>[];
    final index = MessageIndex(this, room);
    String? from;
    for (final limit in _pagesForLast) {
      final page = await getRoomEvents(
        room.id,
        Direction.b,
        from: from,
        limit: limit,
        filter: jsonEncode(
          StateFilter(types: [...newsTypes], lazyLoadMembers: true).toJson(),
        ),
      );
      state.addAll(page.state ?? const []);
      for (final event in page.chunk) {
        // Whatever else a server sends is not what was asked for.
        if (!newsTypes.contains(event.type) || event.stateKey != null) continue;
        events.add(await _readable(Event.fromMatrixEvent(event, room)));
      }
      if (LastEvent.among(events, index) case (:final message, :final edit)) {
        if (edit == null) return (event: message, state: state, isSure: true);
        // The list shows its newest words only with both of them here.
        for (var tries = 0; tries < _pagesForLast.length; tries++) {
          await loadHistory(room);
          if (await storedLast() case final event?) {
            return (event: event, state: state, isSure: true);
          }
        }
        return (event: message, state: state, isSure: true);
      }
      // An empty page is not the end: some servers look for the kinds of events
      // only after they have cut it.
      from = page.end;
      if (from == null) return (event: null, state: state, isSure: true);
    }
    return (event: null, state: state, isSure: false);
  }

  Future<bool> _noteLast(
    Room room,
    String? before,
    Event event,
    List<MatrixEvent> state,
  ) async {
    var isNoted = false;
    await store.transaction(() async {
      if (_stopped ||
          !identical(getRoomById(room.id), room) ||
          room.lastEvent?.eventId != before) {
        return;
      }
      isNoted = true;
      // ignore: invalid_use_of_internal_member, nothing else can put it there
      room.lastEvent = event;
      // Stores it with the chat. As history nothing newer is written over.
      final update = SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              state: await _newIn(room, state),
              timeline: TimelineUpdate(limited: false),
            ),
          },
        ),
      );
      _ofHistory[update] = true;
      await handleSync(update, direction: Direction.b);
    });
    return isNoted;
  }

  final _ofHistory = Expando<bool>();

  /// Whether [update] only brings what was written long ago. Who came and went
  /// there says nothing about who is in the chat now.
  bool isHistory(SyncUpdate update) => _ofHistory[update] ?? false;

  /// The [state] that came with older messages, without those of its people of
  /// whom something newer is stored. The SDK compares only with what is in its
  /// memory, and after a start that is nobody. So somebody who has left long ago
  /// would be there again, and a chat with one person would be a group.
  Future<List<MatrixEvent>> _newIn(Room room, List<MatrixEvent>? state) async {
    final result = <MatrixEvent>[];
    for (final event in state ?? const <MatrixEvent>[]) {
      if (event.type == EventTypes.RoomMember && isUserId(event.stateKey)) {
        final known = await store.getUser(UserId(event.stateKey!), room);
        // What came with an invitation has no time, and proves nothing.
        if (known?.originServerTs?.isBefore(event.originServerTs) == false) {
          continue;
        }
        event.unsigned = {...?event.unsigned, KnownPeople.ofHistory: true};
      }
      result.add(event);
    }
    return result;
  }

  /// Fetches and stores a page of older messages.
  ///
  /// The SDK's own function overwrites the position that a sync with a gap has
  /// set in the meantime, and what lies in the gap can never be loaded.
  Future<void> loadHistory(Room room) async {
    // Joined again, it is another room to the SDK.
    bool isOpen() => identical(getRoomById(room.id), room);
    while (room.prev_batch != null && isOpen()) {
      final from = room.prev_batch;
      final page = await getRoomEvents(
        room.id,
        Direction.b,
        from: from,
        limit: Room.defaultHistoryCount,
        filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
      );
      var isStored = false;
      final storing = store.transaction(() async {
        if (room.prev_batch != from || !isOpen()) return;
        isStored = true;
        // ignore: invalid_use_of_internal_member, as the function replaced here
        room.prev_batch = page.end;
        await store.setRoomPrevBatch(page.end, room.id, this);
        if (page.chunk.isEmpty) return;
        final update = SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                state: await _newIn(room, page.state),
                timeline: TimelineUpdate(
                  events: page.chunk,
                  limited: false,
                  prevBatch: page.end,
                ),
              ),
            },
          ),
        );
        _ofHistory[update] = true;
        await handleSync(update, direction: Direction.b);
      });
      try {
        await storing;
      } catch (_) {
        // The page is not here. Going on after it would leave a hole that nobody
        // fills again.
        // ignore: invalid_use_of_internal_member, as above
        if (isStored && room.prev_batch == page.end) room.prev_batch = from;
        rethrow;
      }
      if (isStored) return;
    }
  }

  /// The keys used so far went out without this person.
  Future<void> renewKeysWith(String userId) async {
    final keys = encryption!.keyManager;
    for (final room in rooms.where((room) => room.encrypted)) {
      await keys.loadOutboundGroupSession(room.id);
      if (keys.getOutboundGroupSession(room.id)?.devices.containsKey(userId) ??
          false) {
        await keys.clearOrUseOutboundGroupSession(room.id, wipe: true);
      }
    }
  }
}
