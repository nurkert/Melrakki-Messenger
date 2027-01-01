// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart'
    show AccountsOut, SignedOutService, UnreadableService;
import 'package:matrix/matrix.dart' hide LoginState;
import 'package:meta/meta.dart';

import 'bot_login_store.dart';
import 'bridged_chats.dart';
import 'matrix_client.dart';
import 'quiet.dart';
import 'untrusted.dart' show isEventId;

/// Reads in the chats with the bots of confirmed bridges whether a service has
/// signed the user out. Those chats are hidden, so nobody else would notice.
///
/// A bridge says it in the first private chat that it had with the user, which
/// can be one from another app, or in one that it opens itself. So all of them
/// are read. Only the part of a message that is made for programs counts, and
/// that the server names the bot as its sender: whoever runs that could invent
/// it, but it leads to nothing except one line in the list.
///
/// Of what the user has typed there, perhaps in another app, a bridge says
/// nothing for programs, see [TypedSignOuts]. A list of the accounts that the
/// app has asked for anyway tells the rest, see [listed].
final class BotLogins {
  BotLogins(this._store, this._bridged, {required this._onChanged});

  final BotLoginStore _store;
  final BridgedChats _bridged;
  final void Function() _onChanged;

  /// How far back a chat is read that was never read, or after a gap.
  static const _pageSize = 100;
  static const _mostPages = 3;

  /// How many messages before the new ones are looked at for the command that
  /// they answer.
  static const _context = 30;

  /// A message that only came along with the end of a session proves nothing.
  static const _least = Duration(minutes: 1);

  MatrixClient? _client;
  final _notes = <String, LoginNotes>{};

  /// Messages of a bot, and of the user to it, whose key is not here, by their
  /// chat, the newest first. On a new device it can still come from the backup.
  final _locked = <String, List<Event>>{};
  static const _mostLocked = 20;

  /// How long the key of a message may take before the user hears that nobody
  /// can read it here.
  @visibleForTesting
  static Duration patience = const Duration(minutes: 1);

  /// By chat: what waits for that, and the message for which it is over.
  final _waiting = <String, (String eventId, Timer)>{};
  final _overdue = <String, String>{};

  /// Until when the user knows of such messages, see [BotLoginStore.of].
  final _toldTo = <String, int>{};

  /// Tell that a key has come into a chat with such messages.
  final _keys = <String, StreamSubscription<void>>{};

  /// What the bridges have listed last, and those lists that have to wait until
  /// the notes are here.
  final _lists = <BridgeId, Set<String>>{};
  final _unheard = <ConfirmedBridge>{};

  /// The chats that are to be read, or read again.
  final _wanted = <String>{};

  /// Those for which the server had no answer.
  final _failed = <String>{};
  var _failures = 0;
  Timer? _again;
  Future<void>? _reading;

  void attach(MatrixClient client) {
    _client = client;
    review();
  }

  void detach() {
    _client = null;
    _again?.cancel();
    _again = null;
    _failures = 0;
    [..._notes.keys, ..._locked.keys, ..._keys.keys].forEach(_drop);
    _wanted.clear();
    _failed.clear();
    _lists.clear();
    _unheard.clear();
  }

  /// Whatever is known of [chatId] is read again if it is needed.
  void _drop(String chatId) {
    _notes.remove(chatId);
    _locked.remove(chatId);
    _toldTo.remove(chatId);
    _overdue.remove(chatId);
    _waiting.remove(chatId)?.$2.cancel();
    unawaited(_keys.remove(chatId)?.cancel());
    _wanted.remove(chatId);
    _failed.remove(chatId);
  }

  /// The bridges or their chats can have changed.
  void review() {
    final chats = _bridged.botChats;
    // Nobody reads there while a bridge does not hold. So it begins anew where
    // the notes of the store end.
    [
      for (final id in _notes.keys)
        if (!chats.containsKey(id)) id,
    ].forEach(_drop);
    _want([
      for (final id in chats.keys)
        if (!_notes.containsKey(id)) id,
    ]);
    _onChanged();
  }

  void onSync(SyncUpdate update) {
    (update.rooms?.leave?.keys ?? const <String>[]).forEach(_drop);
    final chats = _bridged.botChats;
    if (chats.isEmpty) return;
    _want([
      for (final MapEntry(key: id, value: room)
          in (update.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries)
        if (chats.containsKey(id) &&
            (room.timeline?.events?.isNotEmpty ?? false))
          id,
    ]);
    // Somebody may have written, so nothing is wrong there.
    if (_overdue.isNotEmpty) _onChanged();
    // Or through an account that was signed out.
    for (final MapEntry(key: id, value: notes) in {..._notes}.entries) {
      final (client, bridge) = (_client, chats[id]);
      if (client == null || bridge == null) continue;
      if (!_seeLife(client, bridge, notes)) continue;
      unawaited(quietly(() => _saveNotes(id)).onError((_, _) {}));
      _onChanged();
    }
  }

  /// The server has answered, [again] if it could not be reached before: then
  /// what could not be read is tried once more.
  void onOnline({required bool again}) {
    if (again) _tryAgain();
  }

  void _tryAgain() {
    _again?.cancel();
    _again = null;
    final failed = {..._failed};
    _failed.clear();
    _want(failed);
  }

  void _want(Iterable<String> chatIds) {
    if (_client == null) return;
    _wanted.addAll(chatIds);
    if (_wanted.isEmpty) return;
    _reading ??= _readAll().whenComplete(() {
      _reading = null;
      // Asked for while the last one was coming to its end.
      _want(const []);
    });
  }

  Future<void> _readAll() async {
    final client = _client;
    if (client == null) return;
    while (_wanted.isNotEmpty && _client == client) {
      final id = _wanted.first;
      _wanted.remove(id);
      final bridge = _bridged.botChats[id];
      if (bridge == null) continue;
      try {
        await quietly(() => _read(client, id, bridge));
      } catch (_) {
        _failed.add(id);
      }
    }
    if (_client != client) return;
    _hearLists();
    if (_failed.isEmpty) {
      _failures = 0;
    } else {
      _again ??= Timer(waitAfter(++_failures + 2), _tryAgain);
    }
    _onChanged();
  }

  Future<void> _read(
    MatrixClient client,
    String chatId,
    ConfirmedBridge bridge,
  ) async {
    final room = client.getRoomById(RoomId(chatId));
    if (room == null) return;
    final row = await _store.of(chatId);
    final notes = _notes[chatId] ??= row?.notes ?? LoginNotes();
    final readTo = row?.readTo;
    _toldTo[chatId] ??= row?.toldTo ?? 0;
    final before = _locked[chatId] ??= [
      for (final json in row?.locked ?? const <Map<String, Object?>>[])
        Event.fromJson(json, room),
    ];
    final locked = <Event>[];
    // All that was opened, the newest first.
    final seen = <String, Event>{};
    bool isOfBoth(Event event) =>
        event.senderId == bridge.bot || event.senderId == client.userID;
    // Opens what it can. The rest is asked for in the backup and tried again
    // once a key has come.
    Future<List<Event>> open(Iterable<Event> events) async {
      final opened = <Event>[];
      for (final event in events) {
        final now = isOfBoth(event) ? await client.readHere(event) : event;
        opened.add(now);
        seen[now.eventId] = now;
        if (isOfBoth(now) && now.type == EventTypes.Encrypted) locked.add(now);
      }
      return opened;
    }

    final wasLocked = before.length;
    late final List<Event> stored;
    // The SDK tells of a sync before it is stored: this waits for the end.
    await client.store.transaction(() async {
      stored = await client.store.getEventList(room, limit: _pageSize);
    });
    final found = [
      for (final event in stored)
        if (isEventId(event.eventId)) event,
    ];
    var hasChanged = _take(
      client,
      bridge,
      notes,
      await open(found.takeWhile((e) => e.eventId != readTo)),
    );
    if (_seeLife(client, bridge, notes)) hasChanged = true;
    if (hasChanged) {
      // Whatever comes of the rest.
      _onChanged();
      await _save(client, chatId, row, readTo, notes, before);
    }
    String? newest = found.firstOrNull?.eventId;
    // What is here already counts, also if the server has no answer now.
    (Object, StackTrace)? failure;
    if (readTo == null || found.every((e) => e.eventId != readTo)) {
      try {
        String? from;
        for (var i = 0; i < _mostPages; i++) {
          final page = await client
              .getRoomEvents(
                RoomId(chatId),
                Direction.b,
                from: from,
                limit: _pageSize,
              )
              .timeout(const Duration(seconds: 30));
          newest ??= page.chunk.firstOrNull?.eventId;
          final events = page.chunk.takeWhile((e) => e.eventId != readTo);
          if (_take(
            client,
            bridge,
            notes,
            await open([
              for (final event in events) Event.fromMatrixEvent(event, room),
            ]),
          )) {
            hasChanged = true;
          }
          if (events.length < page.chunk.length || page.end == null) break;
          from = page.end;
        }
      } catch (error, trace) {
        failure = (error, trace);
        newest = readTo;
      }
    }
    final late = await open(before);
    if (_take(client, bridge, notes, late)) hasChanged = true;
    if (late.any((event) => event.type != EventTypes.Encrypted)) {
      // The answer to a command that could not be read before can be any.
      for (final event in found) {
        if (isOfBoth(event)) {
          seen[event.eventId] ??= await client.readHere(event);
        }
      }
    } else if (seen.isNotEmpty && readTo != null) {
      for (final event
          in found.skipWhile((e) => e.eventId != readTo).take(_context)) {
        if (isOfBoth(event)) {
          seen[event.eventId] ??= await client.readHere(event);
        }
      }
    }
    // In the order of the database, where two have the same time.
    final inOrder = [
      for (final event in found) ?seen.remove(event.eventId),
      ...seen.values,
    ];
    if (_takeTyped(client, bridge, notes, inOrder)) hasChanged = true;
    if (_seeLife(client, bridge, notes)) hasChanged = true;
    if (!_isWanted(client, chatId)) return;
    // The same can be in the database and in the answer of the server.
    final left = _locked[chatId] = [
      for (final isOfBot in [true, false])
        ...{
          for (final event in locked)
            if ((event.senderId == bridge.bot) == isOfBot) event.eventId: event,
        }.values.take(_mostLocked),
    ];
    if (hasChanged) _onChanged();
    if (hasChanged || newest != readTo || left.length != wasLocked) {
      await _save(client, chatId, row, newest ?? readTo, notes, left);
    }
    // Something else can have come of it meanwhile.
    if (!_isWanted(client, chatId)) return;
    _waitForKeys(chatId);
    _askForKeys(client, room, left);
    if (failure case (final error, final trace)?) {
      Error.throwWithStackTrace(error, trace);
    }
  }

  void _askForKeys(MatrixClient client, Room room, List<Event> left) {
    if (left.isEmpty) return;
    final chatId = room.id as String;
    _keys[chatId] ??= room.onSessionKeyReceived.stream.listen(
      (_) => _want([chatId]),
    );
    final keys = client.encryption?.keyManager;
    for (final event in left) {
      if (event.content case {'session_id': final String session}) {
        // Asks once for each, and waits for nothing.
        unawaited(
          Future.sync(
            () => keys?.maybeAutoRequest(
              room,
              session,
              event.content['sender_key'] as String?,
            ),
          ).onError((_, _) {}),
        );
      }
    }
  }

  /// Whether anything is noted of [chatId]: not after the session, nor of a chat
  /// that the user has left or whose bridge does not hold any more.
  bool _isWanted(MatrixClient client, String chatId) =>
      _client == client &&
      _bridged.botChats.containsKey(chatId) &&
      client.getRoomById(RoomId(chatId))?.membership == Membership.join;

  Future<void> _save(
    MatrixClient client,
    String chatId,
    BotLoginRow? before,
    String? readTo,
    LoginNotes notes,
    List<Event> locked,
  ) async {
    if (!_isWanted(client, chatId)) return;
    await _store.save(chatId, (
      readTo: readTo,
      notes: notes,
      locked: [for (final event in locked) event.toJson()],
      toldTo: _toldTo[chatId] ?? before?.toldTo ?? 0,
    ));
  }

  /// The newest message of the bot in [chatId] that nobody can read here.
  Event? _newestLocked(String chatId) {
    final bot = _bridged.botChats[chatId]?.bot;
    Event? newest;
    for (final event in _locked[chatId] ?? const <Event>[]) {
      if (event.senderId == bot &&
          (newest == null ||
              event.originServerTs.isAfter(newest.originServerTs))) {
        newest = event;
      }
    }
    return newest;
  }

  void _waitForKeys(String chatId) {
    final id = _newestLocked(chatId)?.eventId;
    if (id == _overdue[chatId] || id == _waiting[chatId]?.$1) return;
    _overdue.remove(chatId);
    _waiting.remove(chatId)?.$2.cancel();
    if (id == null) return;
    _waiting[chatId] = (
      id,
      Timer(patience, () {
        _waiting.remove(chatId);
        _overdue[chatId] = id;
        _onChanged();
      }),
    );
  }

  /// [events] come as the server lists them, the newest first.
  bool _take(
    MatrixClient client,
    ConfirmedBridge bridge,
    LoginNotes notes,
    List<Event> events,
  ) {
    final registry = _bridged.openRegistry;
    if (registry == null) return false;
    var hasChanged = false;
    for (final event in events.reversed) {
      if (event.senderId != bridge.bot || event.type != EventTypes.Message) {
        continue;
      }
      final account = BotMessage.fromContent(event.content).account;
      if (account != null &&
          notes.take(
            account,
            registry.stateOf(bridge, account.state),
            event.originServerTs,
          )) {
        hasChanged = true;
      }
    }
    return hasChanged;
  }

  /// What somebody has typed to the bot, and what came of it, in
  /// [events], the newest first.
  bool _takeTyped(
    MatrixClient client,
    ConfirmedBridge bridge,
    LoginNotes notes,
    List<Event> events,
  ) {
    final profile = _bridged.openRegistry?.profileOf(bridge);
    final server = partsOfUserId(bridge.bot)?.server;
    if (profile == null || server == null) return false;
    final sorted = [...events.reversed.indexed]
      ..sort((a, b) {
        final order = a.$2.originServerTs.compareTo(b.$2.originServerTs);
        return order != 0 ? order : a.$1.compareTo(b.$1);
      });
    final words = TypedSignOuts(ReplyReader(profile, server: server)).read([
      for (final (_, event) in sorted)
        if (event.type == EventTypes.Message &&
            (event.senderId == bridge.bot || event.senderId == client.userID))
          (
            isBot: event.senderId == bridge.bot,
            message: BotMessage.fromContent(event.content),
            time: event.originServerTs,
          ),
    ]);
    var hasChanged = false;
    void take(String login, LoginState state, DateTime time) {
      final notice = AccountNotice(login: login, state: '');
      if (notes.take(notice, state, time)) hasChanged = true;
    }

    for (final word in words) {
      switch (word) {
        case TypedSignOut(:final login, :final time):
          final known = _knownAt(bridge);
          if (login ?? (known.length > 1 ? null : known.firstOrNull ?? '')
              case final login?) {
            take(login, LoginState.signedOut, time);
          }
        case TypedSignIn(:final name, :final time):
          // It does not say which account that is. Better one too many that
          // counts as connected: nothing of it is out of sight then.
          for (final MapEntry(key: (id, login), value: (_, one))
              in _newest().entries) {
            final isListed = _lists[id]?.contains(login) ?? true;
            if (id == bridge.id &&
                one.isOut &&
                isListed &&
                one.time.isBefore(time) &&
                (one.name == null || one.name == name)) {
              take(login, LoginState.connected, time);
            }
          }
      }
    }
    return hasChanged;
  }

  /// The accounts at [bridge] of which its bot or a chat has spoken.
  Set<String> _knownAt(ConfirmedBridge bridge) => {
    for (final (id, login) in _newest().keys)
      if (id == bridge.id && login.isNotEmpty) login,
    for (final room in _client?.rooms ?? const <Room>[])
      if (_bridged[room.id]?.bridge.id == bridge.id) ?_bridged.loginOf(room.id),
  };

  /// A bridge need not say that an account is back. A message that somebody
  /// wrote to it since then is proof enough, where the chat belongs to it alone.
  bool _seeLife(MatrixClient client, ConfirmedBridge bridge, LoginNotes notes) {
    final out = {
      for (final MapEntry(key: login, value: one) in notes.all.entries)
        if (one.isOut) login: one.time.add(_least),
    };
    if (out.isEmpty) return false;
    var hasChanged = false;
    for (final room in client.rooms) {
      final login = _bridged.loginOf(room.id);
      final since = out[login];
      final last = room.lastEvent;
      if (since == null ||
          last == null ||
          _bridged[room.id]?.bridge.id != bridge.id ||
          !last.originServerTs.isAfter(since) ||
          !(_bridged.openRegistry?.isGhost(bridge, last.senderId) ?? false)) {
        continue;
      }
      if (notes.take(
        AccountNotice(login: login!, state: ''),
        LoginState.connected,
        last.originServerTs,
      )) {
        hasChanged = true;
      }
    }
    return hasChanged;
  }

  Future<void> _saveNotes(String chatId) async {
    final client = _client;
    final notes = _notes[chatId];
    final row = await _store.of(chatId);
    if (client == null || notes == null || !_isWanted(client, chatId)) return;
    await _store.save(chatId, (
      readTo: row?.readTo,
      notes: notes,
      locked: row?.locked ?? const [],
      toldTo: _toldTo[chatId] ?? row?.toldTo ?? 0,
    ));
  }

  /// The newest that was said about each account, in any of the chats with the
  /// bot of the same bridge.
  Map<(BridgeId, String), (String chatId, NotedLogin)> _newest() {
    final result = <(BridgeId, String), (String, NotedLogin)>{};
    for (final MapEntry(key: chatId, value: bridge)
        in _bridged.botChats.entries) {
      for (final MapEntry(key: login, value: one)
          in (_notes[chatId]?.all ?? const <String, NotedLogin>{}).entries) {
        final key = (bridge.id, login);
        final other = result[key]?.$2;
        if (other == null || one.time.isAfter(other.time)) {
          result[key] = (chatId, one);
        }
      }
    }
    return result;
  }

  /// Of what the user has to be told.
  List<SignedOutService> get signedOut => [
    for (final MapEntry(key: (id, login), value: (chatId, one))
        in _newest().entries)
      if (one.isOut && !one.isTold)
        if (_bridged.openRegistry?[id] case final known?)
          SignedOutService(
            id: id.value,
            service: known.bridge.service.value,
            name: known.shown.serviceName.value,
            account: one.name,
            login: login,
            chatId: chatId,
          ),
  ];

  /// All that are signed out, also those of which the user was told.
  Map<String, AccountsOut> get out {
    final known = <BridgeId, Set<String>>{};
    final gone = <BridgeId, Set<String>>{};
    for (final MapEntry(key: (id, login), value: (_, one))
        in _newest().entries) {
      (known[id] ??= {}).add(login);
      if (one.isOut) (gone[id] ??= {}).add(login);
    }
    if (gone.isEmpty) return const {};
    final since = {
      for (final MapEntry(key: (id, login), value: (_, one))
          in _newest().entries)
        if (one.isOut) (id, login): one.time,
    };
    // A bridge need not have said anything about an account that works.
    for (final room in _client?.rooms ?? const <Room>[]) {
      if (_bridged.loginOf(room.id) case final login?) {
        known[_bridged[room.id]?.bridge.id]?.add(login);
      }
    }
    for (final MapEntry(key: id, value: logins) in known.entries) {
      // It stands for an account only as long as no other one is known.
      if (logins.length > 1 && logins.remove('')) gone[id]?.remove('');
    }
    return {
      for (final MapEntry(key: id, value: logins) in gone.entries)
        if (logins.isNotEmpty)
          id.value: AccountsOut(
            logins,
            isAll: known[id]!.length == logins.length,
            since: {for (final login in logins) login: since[(id, login)]!},
          ),
    };
  }

  /// See [ServicesNow.signedIn].
  Map<String, Map<String, DateTime>> get signedIn {
    final result = <String, Map<String, DateTime>>{};
    for (final MapEntry(key: (id, login), value: (_, one))
        in _newest().entries) {
      if (!one.isOut) (result[id.value] ??= {})[login] = one.time;
    }
    return result;
  }

  /// [bridge] has listed [logins] and no other ones. So an account that is known
  /// here and not among them is signed out, whoever has done that.
  void listed(ConfirmedBridge bridge, Set<String> logins) {
    if (_client == null) return;
    _lists[bridge.id] = {...logins};
    _unheard.add(bridge);
    if (_reading == null) _hearLists();
  }

  void _hearLists() {
    for (final bridge in {..._unheard}) {
      final logins = _lists[bridge.id];
      final chats = [
        for (final MapEntry(key: id, value: other) in _bridged.botChats.entries)
          if (other.id == bridge.id) id,
      ];
      if (logins == null || !chats.any(_notes.containsKey)) continue;
      _unheard.remove(bridge);
      final known = _knownAt(bridge);
      final hasChats = _client!.rooms.any(
        (room) =>
            !chats.contains(room.id) &&
            _bridged[room.id]?.bridge.id == bridge.id,
      );
      final newest = _newest();
      for (final login
          in known.isEmpty && logins.isEmpty && hasChats
              ? const ['']
              : known.difference(logins)) {
        if (newest[(bridge.id, login)]?.$2.isOut ?? false) continue;
        _note(bridge, login, LoginState.signedOut);
      }
    }
  }

  /// The user has signed [login] out here, and the list of [bridge] shows it.
  void leave(ConfirmedBridge bridge, String login, {String? name}) =>
      _note(bridge, login, LoginState.signedOut, name: name);

  /// Notes [state] in one chat with the bot, after all that was said there.
  void _note(
    ConfirmedBridge bridge,
    String login,
    LoginState state, {
    String? name,
  }) {
    final client = _client;
    if (client == null) return;
    for (final MapEntry(key: chatId, value: other)
        in _bridged.botChats.entries) {
      final notes = _notes[chatId];
      if (other.id != bridge.id || notes == null) continue;
      // The times of the server, because those of the bot are too.
      final times = [
        for (final all in _notes.values)
          if (all.all[login] case final one?)
            one.time.add(const Duration(milliseconds: 1)),
        ?client.getRoomById(RoomId(chatId))?.lastEvent?.originServerTs,
      ];
      if (times.isEmpty) continue;
      final time = times.reduce((a, b) => a.isAfter(b) ? a : b);
      if (!notes.take(
        AccountNotice(login: login, state: '', name: name),
        state,
        time,
      )) {
        continue;
      }
      unawaited(quietly(() => _saveNotes(chatId)).onError((_, _) {}));
      return _onChanged();
    }
  }

  /// The list of [bridge] shows [login] as signed in. Counts from right after
  /// what was said before, so that anything later still tells of it.
  void prove(ConfirmedBridge bridge, String login) {
    _lists[bridge.id]?.add(login);
    // Otherwise an account without a chat would count for nothing beside one
    // that is signed out.
    final isKnown = _bridged.botChats.entries.any(
      (chat) =>
          chat.value.id == bridge.id &&
          (_notes[chat.key]?.all.containsKey(login) ?? false),
    );
    if (!isKnown) return _note(bridge, login, LoginState.connected);
    var isNews = false;
    for (final MapEntry(key: chatId, value: other)
        in _bridged.botChats.entries) {
      final notes = _notes[chatId];
      final one = notes?.all[login];
      if (other.id != bridge.id || one == null || !one.isOut) continue;
      isNews = true;
      notes!.take(
        AccountNotice(login: login, state: ''),
        LoginState.connected,
        one.time.add(const Duration(milliseconds: 1)),
      );
      unawaited(quietly(() => _saveNotes(chatId)).onError((_, _) {}));
    }
    if (isNews) _onChanged();
  }

  Future<void> tell(SignedOutService service) async {
    final notes = _notes[service.chatId];
    if (notes == null || !notes.tell(service.login)) return;
    _onChanged();
    await quietly(() => _saveNotes(service.chatId));
  }

  /// Bots with a message that nobody can read here and that could say that an
  /// account is signed out. One for each bridge.
  List<UnreadableService> get unreadable {
    final client = _client;
    if (client == null) return const [];
    final result = <BridgeId, UnreadableService>{};
    for (final MapEntry(key: chatId, value: bridge)
        in _bridged.botChats.entries) {
      final event = _newestLocked(chatId);
      if (event == null ||
          event.eventId != _overdue[chatId] ||
          event.originServerTs.millisecondsSinceEpoch <=
              (_toldTo[chatId] ?? 0) ||
          _worksSince(client, bridge, event.originServerTs)) {
        continue;
      }
      if (_bridged.openRegistry?[bridge.id] case final known?) {
        result[bridge.id] ??= UnreadableService(
          id: bridge.id.value,
          service: bridge.service.value,
          name: known.shown.serviceName.value,
          chatId: chatId,
        );
      }
    }
    return [...result.values];
  }

  /// Whether every account at the service of [bridge] was heard of after
  /// [time], from its bot or because somebody wrote through it.
  bool _worksSince(MatrixClient client, ConfirmedBridge bridge, DateTime time) {
    // By account. Null is what cannot be told apart.
    final heard = <String?, DateTime?>{};
    void hear(String? login, DateTime? at) {
      final before = heard[login];
      heard[login] = before == null || at != null && at.isAfter(before)
          ? at
          : before;
    }

    for (final MapEntry(key: id, value: other) in _bridged.botChats.entries) {
      if (other.id != bridge.id) continue;
      for (final MapEntry(key: login, value: one)
          in (_notes[id]?.all ?? const <String, NotedLogin>{}).entries) {
        hear(login, one.time);
      }
    }
    for (final room in client.rooms) {
      if (_bridged[room.id]?.bridge.id != bridge.id) continue;
      final last = room.lastEvent;
      final isLife =
          last != null &&
          (_bridged.openRegistry?.isGhost(bridge, last.senderId) ?? false);
      hear(
        _bridged.loginOf(room.id),
        isLife ? last.originServerTs.subtract(_least) : null,
      );
    }
    bool isLater(DateTime? at) => at != null && at.isAfter(time);
    final logins = heard.keys.nonNulls.toList();
    return logins.length < 2
        ? heard.values.any(isLater)
        : logins.every((login) => isLater(heard[login]));
  }

  Future<void> tellUnreadable(UnreadableService service) async {
    final client = _client;
    if (client == null) return;
    final bridge = _bridged.botChats[service.chatId]?.id;
    // The line speaks for all chats with that bot.
    for (final MapEntry(key: id, value: other) in _bridged.botChats.entries) {
      final event = _newestLocked(id);
      if (other.id != bridge || event == null) continue;
      _toldTo[id] = event.originServerTs.millisecondsSinceEpoch;
      unawaited(quietly(() => _saveNotes(id)).onError((_, _) {}));
    }
    _onChanged();
  }
}
