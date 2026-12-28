// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' show SignedOutService;
import 'package:matrix/matrix.dart' hide LoginState;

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
final class BotLogins {
  BotLogins(this._store, this._bridged, {required this._onChanged});

  final BotLoginStore _store;
  final BridgedChats _bridged;
  final void Function() _onChanged;

  /// How far back a chat is read that was never read, or after a gap.
  static const _pageSize = 100;
  static const _mostPages = 3;

  /// A message that only came along with the end of a session proves nothing.
  static const _least = Duration(minutes: 1);

  MatrixClient? _client;
  final _notes = <String, LoginNotes>{};

  /// Messages of a bot whose key is not here, by their chat, the newest first.
  /// On a new device it can still come from the backup.
  final _locked = <String, List<Event>>{};
  static const _mostLocked = 20;

  /// Tell that a key has come into a chat with such messages.
  final _keys = <String, StreamSubscription<void>>{};

  /// The chats that are to be read, or read again.
  final _wanted = <String>{};

  /// Those for which the server had no answer.
  final _failed = <String>{};
  Future<void>? _reading;

  void attach(MatrixClient client) {
    _client = client;
    review();
  }

  void detach() {
    _client = null;
    for (final subscription in _keys.values) {
      unawaited(subscription.cancel());
    }
    _keys.clear();
    _locked.clear();
    _notes.clear();
    _wanted.clear();
    _failed.clear();
  }

  /// The bridges or their chats can have changed.
  void review() {
    _want([
      for (final id in _bridged.botChats.keys)
        if (!_notes.containsKey(id)) id,
    ]);
    _onChanged();
  }

  void onSync(SyncUpdate update) {
    final chats = _bridged.botChats;
    if (chats.isEmpty) return;
    for (final id in update.rooms?.leave?.keys ?? const <String>[]) {
      _notes.remove(id);
      _locked.remove(id);
      unawaited(_keys.remove(id)?.cancel());
      _wanted.remove(id);
    }
    _want([
      for (final MapEntry(key: id, value: room)
          in (update.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries)
        if (chats.containsKey(id) &&
            (room.timeline?.events?.isNotEmpty ?? false))
          id,
    ]);
    // Somebody may have written through an account that was signed out.
    for (final MapEntry(key: id, value: notes) in {..._notes}.entries) {
      final (client, bridge) = (_client, chats[id]);
      if (client == null || bridge == null) continue;
      if (!_seeLife(client, bridge, notes)) continue;
      unawaited(quietly(() => _save(id)).onError((_, _) {}));
      _onChanged();
    }
  }

  /// The server has answered, [again] if it could not be reached before: then
  /// what could not be read is tried once more.
  void onOnline({required bool again}) {
    if (!again) return;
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
    if (_client == client) _onChanged();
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
    final before = _locked[chatId] ??= [
      for (final json in row?.locked ?? const <Map<String, Object?>>[])
        Event.fromJson(json, room),
    ];
    final locked = <Event>[];
    // Opens what it can. The rest is asked for in the backup and tried again
    // once a key has come.
    Future<List<Event>> open(Iterable<Event> events) async {
      final opened = <Event>[];
      for (final event in events) {
        final now = event.senderId == bridge.bot
            ? await client.readHere(event)
            : event;
        opened.add(now);
        if (now.senderId == bridge.bot && now.type == EventTypes.Encrypted) {
          locked.add(now);
        }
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
      await _store.save(chatId, readTo, notes, _asJson(before));
    }
    String? newest = found.firstOrNull?.eventId;
    if (readTo == null || found.every((e) => e.eventId != readTo)) {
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
    }
    if (_take(client, bridge, notes, await open(before))) hasChanged = true;
    if (_seeLife(client, bridge, notes)) hasChanged = true;
    if (_client != client) return;
    if (hasChanged) _onChanged();
    // The same can be in the database and in the answer of the server.
    final left = _locked[chatId] = [
      ...{for (final event in locked) event.eventId: event}.values
          .take(_mostLocked),
    ];
    if (hasChanged || newest != readTo || left.length != wasLocked) {
      await _store.save(chatId, newest ?? readTo, notes, _asJson(left));
    }
    if (left.isEmpty) return;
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

  static List<Map<String, Object?>> _asJson(List<Event> events) => [
    for (final event in events) event.toJson(),
  ];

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

  Future<void> _save(String chatId) async {
    final row = await _store.of(chatId);
    await _store.save(
      chatId,
      row?.readTo,
      _notes[chatId]!,
      row?.locked ?? const [],
    );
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
            service: known.bridge.service.value,
            name: known.shown.serviceName.value,
            account: one.name,
            login: login,
            chatId: chatId,
          ),
  ];

  Future<void> tell(SignedOutService service) async {
    final notes = _notes[service.chatId];
    if (notes == null || !notes.tell(service.login)) return;
    _onChanged();
    await quietly(() => _save(service.chatId));
  }
}
