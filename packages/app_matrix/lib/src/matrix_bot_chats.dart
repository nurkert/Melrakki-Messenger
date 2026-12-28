// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'bot_chat_store.dart';
import 'bot_chat_sweep.dart';
import 'matrix_bot_room.dart';
import 'matrix_client.dart';
import 'notices.dart';
import 'quiet.dart';

/// The chats with the bots of bridges: finds or makes the right one, and cleans
/// up in all of them as long as somebody is signed in.
final class MatrixBotChats implements BotChats {
  MatrixBotChats(
    this._signedIn,
    this._store, {
    required this._now,
    required this._onHidden,
  });

  /// Fails while nobody is signed in.
  final MatrixClient Function() _signedIn;
  final BotChatStore _store;
  final DateTime Function() _now;

  /// Told about a chat that the app does not show any more.
  final Future<void> Function(String chatId) _onHidden;

  static const _requestTimeout = Duration(seconds: 35);

  /// How many chats with a bot are looked at.
  static const _mostChats = 10;

  final _sweeps = <String, BotChatSweep>{};
  final _rooms = <String, MatrixBotRoom>{};
  final _subscriptions = <StreamSubscription<void>>[];

  /// The last chat that was opened: the next one finds what that has made.
  Future<void> _turn = Future.value();

  /// While a chat is made, the news of it can be faster than the answer. These
  /// were there before.
  Set<String>? _before;

  /// Null while nobody is signed in.
  MatrixClient? _client;

  Future<void> attach(MatrixClient client) async {
    _client = client;
    // Heard first, so that nothing is missed while the rest is read.
    _subscriptions
      ..add(client.onTimelineEvent.stream.listen(_onEvent))
      ..add(
        client.onDecryptedTimelineEvent.stream.listen(
          (event) => _rooms[event.room.id]?.onOpened(event),
        ),
      )
      ..add(client.onSync.stream.listen((sync) => _onSync(client, sync)))
      ..add(
        client.onSyncStatus.stream
            .where((update) => update.status == SyncStatus.finished)
            .listen((_) {
              for (final room in [..._rooms.values]) {
                room.onRead();
              }
              for (final sweep in _sweeps.values) {
                sweep.onOnline();
              }
            }),
      );
    if (client.limits != null) return;
    for (final chatId in _store.chatIds) {
      await _sweepOf(client, chatId);
    }
  }

  Future<void> detach() async {
    _client = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    for (final room in _rooms.values) {
      room.close();
    }
    _rooms.clear();
    final sweeps = [..._sweeps.values];
    _sweeps.clear();
    await Future.wait([for (final sweep in sweeps) sweep.stop()]);
  }

  /// Before the user signs out: tries once more to delete what is left.
  Future<void> finish() async {
    for (final room in [..._rooms.values]) {
      room.close();
    }
    await Future.wait([for (final sweep in _sweeps.values) sweep.finish()]);
  }

  Future<BotChatSweep> _sweepOf(MatrixClient client, String chatId) async {
    // Locked while the chat was being opened.
    if (_client != client) {
      throw const AccountException(AccountFailure.wrongState);
    }
    if (_sweeps[chatId] case final sweep?) return sweep;
    final sweep = _sweeps[chatId] = BotChatSweep(client, _store, chatId, _now);
    await sweep.start();
    return sweep;
  }

  /// Whether the app leaves [room] out: of the list, the search and notices.
  bool hides(Room room) =>
      _store.has(room.id) ||
      _before != null && !_before!.contains(room.id) && _countIn(room) == 1;

  bool isBot(String userId) => _store.isBot(userId);

  // What happens

  void _onEvent(Event event) {
    final chatId = event.room.id;
    _sweeps[chatId]?.onEvent(event);
    _rooms[chatId]?.onEvent(event);
  }

  void _onSync(MatrixClient client, SyncUpdate sync) {
    for (final chatId in sync.rooms?.leave?.keys ?? const <String>[]) {
      _rooms.remove(chatId)?.close();
      if (_sweeps.remove(chatId) case final sweep?) unawaited(sweep.stop());
    }
    for (final MapEntry(key: chatId, value: update)
        in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final sweep = _sweeps[chatId];
      if (sweep == null) continue;
      // Who came in can stand here alone, if much has happened.
      for (final event in update.state ?? const <MatrixEvent>[]) {
        _rooms[chatId]?.onEvent(
          Event.fromMatrixEvent(event, client.getRoomById(RoomId(chatId))!),
        );
      }
      final timeline = update.timeline;
      // Our own deletion is shown at once. On the server it stands behind what
      // no sync has brought yet, so a gap cannot be read up to it.
      if (sync.nextBatch.isEmpty && !(timeline?.limited ?? false)) continue;
      final last = sweep.newest;
      if (timeline?.events?.lastOrNull?.eventId case final newest?
          when BotChatSweep.isServerId(newest)) {
        sweep.onRead(newest);
      }
      if ((timeline?.limited ?? false) && last.isNotEmpty) {
        unawaited(
          quietly(() => _fillGap(client, chatId, timeline!.prevBatch, last)),
        );
      }
    }
  }

  static const _mostPages = 20;

  /// Reads what a sync has left out since the event [last], and asks until the
  /// server says it: something in it may have to be deleted.
  Future<void> _fillGap(
    MatrixClient client,
    String chatId,
    String? from,
    String last,
  ) async {
    for (var failures = 1; _client == client; failures++) {
      try {
        return await _readGap(client, chatId, from, last);
      } catch (error) {
        await Future<void>.delayed(limitOf(error) ?? waitAfter(failures));
      }
    }
  }

  Future<void> _readGap(
    MatrixClient client,
    String chatId,
    String? from,
    String last,
  ) async {
    final missed = <MatrixEvent>[];
    for (var i = 0; i < _mostPages && from != null; i++) {
      final page = await client
          .getRoomEvents(RoomId(chatId), Direction.b, from: from, limit: 100)
          .timeout(_requestTimeout);
      final events = page.chunk.takeWhile((e) => e.eventId != last).toList();
      missed.addAll(events);
      if (events.length < page.chunk.length) break;
      from = page.end;
    }
    final room = client.getRoomById(RoomId(chatId));
    if (room == null) return;
    for (final event in missed.reversed) {
      final opened = await client.readHere(Event.fromMatrixEvent(event, room));
      _sweeps[chatId]?.onEvent(opened);
      _rooms[chatId]?.onEvent(opened, isOld: true);
    }
  }

  // The first contact

  @override
  Future<BotChatOpening> open(
    String bot, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
    Duration patience = const Duration(seconds: 15),
    Duration silence = const Duration(seconds: 10),
  }) async {
    // What they do belongs to whoever asks, not to the quiet zone.
    final asks = Zone.current.bindCallback(holds);
    final reads = Zone.current.bindUnaryCallback(isComplaint);
    final opening = _turn.then(
      (_) => quietly(
        () => _open(
          _signedIn(),
          bot,
          mayBeReadable: mayBeReadable,
          isComplaint: reads,
          holds: asks,
          patience: patience,
          silence: silence,
        ),
      ),
    );
    _turn = opening.then<void>((_) {}, onError: (_) {});
    try {
      return await opening;
    } on AccountException {
      return const BotChatNotOpened(ContactProblem.unreachable);
    }
  }

  Future<BotChatOpening> _open(
    MatrixClient client,
    String bot, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
    required Duration patience,
    required Duration silence,
  }) async {
    // It never writes to a bot.
    if (client.limits != null) {
      return const BotChatNotOpened(ContactProblem.notAllowedHere);
    }
    if (_store.chatsWith(bot).any((id) => !(_rooms[id]?.isOver ?? true))) {
      return const BotChatNotOpened(ContactProblem.isOpen);
    }
    // Loads its devices for the first time where that is needed.
    if (client.userDeviceKeys[bot] == null) {
      await client.updateUserDeviceKeys(additionalUsers: {bot});
    }
    var chat = await _usable(client, bot, isEncrypted: !mayBeReadable);
    if (!holds()) return const BotChatNotOpened(ContactProblem.notConfirmed);
    final isNew = chat == null;
    chat ??= await _make(client, bot, isEncrypted: !mayBeReadable);
    final room = client.getRoomById(RoomId(chat.id));
    if (room == null) {
      return const BotChatNotOpened(ContactProblem.unreachable);
    }
    if (!isNew) await _hide(client, room, bot);
    final sweep = await _sweepOf(client, chat.id);
    final opened = MatrixBotRoom(client, room, sweep, isComplaint: isComplaint);
    _rooms[chat.id] = opened;
    var isKept = false;
    try {
      final problem = await _enter(client, opened, patience, holds);
      if (problem != null) return BotChatNotOpened(problem);
      if (!mayBeReadable) {
        final devices = await botDevices(bot);
        if (devices.isEmpty) {
          return const BotChatNotOpened(ContactProblem.cannotRead);
        }
        if (!devices.any((device) => device.mayRead)) {
          return BotChatNotOpened(
            ContactProblem.botNotChecked,
            devices: devices,
          );
        }
      }
      BotMessage? greeting;
      var hasSpoken = false;
      if (chat.isFresh) {
        greeting = await opened.firstMessage
            .then((message) {
              hasSpoken = !opened.isOver;
              return message;
            })
            .timeout(silence, onTimeout: () => null);
      }
      if (opened.isOver) {
        return BotChatNotOpened(
          opened.isUnsafe ? ContactProblem.notAlone : ContactProblem.declined,
        );
      }
      isKept = true;
      return BotChatOpened(
        opened,
        isNew: chat.isFresh,
        greeting: greeting,
        hasSpoken: hasSpoken,
        answersReadable: () => opened.hasReadable,
      );
    } finally {
      if (!isKept) opened.close();
    }
  }

  /// Invites the bot and waits until it is in the chat. Says why not if it does
  /// not come.
  Future<ContactProblem?> _enter(
    MatrixClient client,
    MatrixBotRoom chat,
    Duration patience,
    bool Function() holds,
  ) async {
    final bot = chat.bot;
    final watch = Stopwatch()..start();
    var isInvited = false;
    while (true) {
      final people = await peopleIn(client, chat.chatId);
      if (people == null) return ContactProblem.unreachable;
      final (:joined, :invited) = people;
      if (chat.isSafe(people)) return null;
      if (chat.strangers.isNotEmpty) return ContactProblem.notAlone;
      if (!joined.contains(bot) && !invited.contains(bot)) {
        if (!isInvited) {
          // Nothing goes to a bot that is not what the user has confirmed.
          if (!holds()) return ContactProblem.notConfirmed;
          isInvited = true;
          await client
              .setRoomStateWithKey(
                RoomId(chat.chatId),
                EventTypes.RoomMember,
                bot,
                {'membership': 'invite', 'is_direct': true},
              )
              .timeout(_requestTimeout);
          continue;
        }
        // It has said no, so this chat is of no use any more.
        await client
            .leaveRoom(RoomId(chat.chatId))
            .timeout(_requestTimeout)
            .then<void>((_) {}, onError: (_) {});
        return ContactProblem.declined;
      }
      if (watch.elapsed >= patience) return ContactProblem.notThere;
      await client.onSync.stream
          .firstWhere(
            (sync) => sync.rooms?.join?.containsKey(chat.chatId) ?? false,
          )
          .timeout(const Duration(seconds: 2))
          .then<void>((_) {}, onError: (_) {});
    }
  }

  /// A chat with [bot] that may be used, the one in use first. Fresh is one in
  /// which the bot is not yet.
  Future<({String id, bool isFresh})?> _usable(
    MatrixClient client,
    String bot, {
    required bool isEncrypted,
  }) async {
    final known = _store.chatsWith(bot);
    final others =
        [
          for (final room in client.rooms)
            if (!known.contains(room.id) &&
                !room.isSpace &&
                _countIn(room) == 2 &&
                ((room.summary.mHeroes?.contains(bot) ?? false) ||
                    room.getState(EventTypes.RoomMember, bot) != null))
              room,
        ]..sort(
          (a, b) =>
              b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
        );
    final all = [
      for (final id in known) ?client.getRoomById(RoomId(id)),
      ...others,
    ];
    final marked = await client.store.bridgeMarks.read();
    for (final room in all.take(_mostChats)) {
      // A chat that a bridge has made is one with other people, even if none of
      // them is in it yet.
      if (marked.containsKey(room.id)) continue;
      if (room.membership != Membership.join ||
          client.isEncrypted(room) != isEncrypted ||
          isEncrypted &&
              room.encryptionAlgorithm != AlgorithmTypes.megolmV1AesSha2) {
        continue;
      }
      await room.postLoad();
      if (room.isExtinct) continue;
      final people = await peopleIn(client, room.id);
      if (people == null) continue;
      final (:joined, :invited) = people;
      final isWaiting =
          known.contains(room.id) &&
          joined.length == 1 &&
          invited.every((user) => user == bot);
      final isBoth =
          invited.isEmpty && joined.length == 2 && joined.contains(bot);
      if (!isBoth && !isWaiting || !joined.contains(client.userID)) continue;
      if (await _bothMayDelete(client, room, bot)) {
        return (id: room.id, isFresh: isWaiting);
      }
    }
    return null;
  }

  static int _countIn(Room room) =>
      (room.summary.mJoinedMemberCount ?? 0) +
      (room.summary.mInvitedMemberCount ?? 0);

  /// Whether both may delete the messages of both, and nobody can come in or
  /// read along without an invitation.
  Future<bool> _bothMayDelete(
    MatrixClient client,
    Room room,
    String bot,
  ) async {
    Future<Map<String, Object?>> state(String type) async {
      try {
        return await client
            .getRoomStateWithKey(RoomId(room.id), type, '')
            .timeout(_requestTimeout);
      } on MatrixException catch (e) {
        if (e.error == MatrixError.M_NOT_FOUND) return const {};
        rethrow;
      }
    }

    for (final type in [
      EventTypes.RoomJoinRules,
      EventTypes.HistoryVisibility,
    ]) {
      if (MatrixBotRoom.isOpen(type, await state(type))) return false;
    }
    final levels = await state(EventTypes.RoomPowerLevels);
    final creator = room.getState(EventTypes.RoomCreate);
    final version = int.tryParse(room.roomVersion ?? '1') ?? 1;
    int number(Object? value, int other) => value is int ? value : other;
    int levelOf(String user) {
      final others = creator?.content['additional_creators'];
      if (version >= 12 &&
          (creator?.senderId == user ||
              others is List && others.contains(user))) {
        return 1 << 53;
      }
      final users = levels['users'];
      return number(
        users is Map ? users[user] : null,
        number(levels['users_default'], 0),
      );
    }

    final events = levels['events'];
    final toSend = number(
      events is Map ? events[EventTypes.Redaction] : null,
      number(levels['events_default'], 0),
    );
    final toDelete = number(levels['redact'], 50);
    return [client.userID!, bot].every((user) {
      final level = levelOf(user);
      return level >= toSend && level >= toDelete;
    });
  }

  /// Makes a chat with [bot] in which both may delete, and nobody but the user
  /// may invite others or change anything.
  Future<({String id, bool isFresh})> _make(
    MatrixClient client,
    String bot, {
    required bool isEncrypted,
  }) async {
    _before = {for (final room in client.rooms) room.id};
    try {
      // Without names: newer servers refuse the creator there, and older ones
      // would take its rights away if it was missing.
      const levels = {'redact': 0, 'invite': 100, 'state_default': 100};
      const preset = CreateRoomPreset.privateChat;
      final id =
          await (isEncrypted
                  ? client.createRoom(
                      preset: preset,
                      powerLevelContentOverride: levels,
                    )
                  : client.createUnencryptedRoom(
                      preset: preset,
                      initialState: const [],
                      powerLevelContentOverride: levels,
                    ))
              .timeout(_requestTimeout);
      if (isEncrypted) await client.trust.rememberEncryptedRoom(id);
      await _store.use(id, bot);
      await client.sees(() {
        final room = client.getRoomById(id);
        return room?.membership == Membership.join &&
            (!isEncrypted || room!.getState(EventTypes.Encryption) != null);
      });
      _mute(client, id);
      return (id: id, isFresh: true);
    } finally {
      _before = null;
    }
  }

  /// Takes a chat that was there before out of everything that shows chats.
  Future<void> _hide(MatrixClient client, Room room, String bot) async {
    final isKnown = _store.has(room.id);
    await _store.use(room.id, bot);
    if (isKnown) return;
    if (client.isEncrypted(room)) await dropWritingKey(client, RoomId(room.id));
    await _onHidden(room.id);
    _mute(client, room.id);
  }

  /// So that other apps and the server do not call for it either. It works
  /// without.
  void _mute(MatrixClient client, String chatId) => unawaited(
    NoticeRules().set(client, chatId, ChatNotices.none).onError((_, _) {}),
  );

  /// The chat of [room], for "Open the chat with the bot".
  String chatIdOf(BotRoom room) => (room as MatrixBotRoom).chatId;

  @override
  Future<List<BotDevice>> botDevices(String bot) async {
    final client = _signedIn();
    return [
      for (final device
          in client.userDeviceKeys[bot]?.deviceKeys.values ??
              const <DeviceKeys>[])
        if (device.isValid)
          BotDevice(
            id: device.deviceId!,
            fingerprint: device.ed25519Key!,
            isSigned: client.isConfirmed(device),
            mayRead: client.mayReadBotChat(device, bot),
          ),
    ];
  }

  @override
  Future<bool> checkByHand(String bot, BotDevice device) async {
    // Only for what is there now with this very key.
    final isThere = (await botDevices(bot)).any(
      (one) => one.id == device.id && one.fingerprint == device.fingerprint,
    );
    if (!isThere) return false;
    await _store.addCheckedDevice(bot, device.id, device.fingerprint);
    return true;
  }
}
