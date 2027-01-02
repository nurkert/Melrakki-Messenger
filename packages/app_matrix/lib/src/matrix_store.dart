// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
// Needed for overrides, but not exported.
// ignore: implementation_imports
import 'package:matrix/encryption/utils/ssss_cache.dart';
// ignore: implementation_imports
import 'package:matrix/encryption/utils/stored_inbound_group_session.dart';
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'bot_chat_store.dart';
import 'bridge_marks.dart';
import 'delayed_events.dart' show delayIdIn;
import 'file_transfers.dart';
import 'last_event.dart';
import 'link_preview_event.dart';
import 'matrix_client.dart' show MatrixClient;
import 'message_index.dart';
import 'room_people.dart';
import 'search_notes.dart';
import 'shared_key.dart';
import 'thread_notes.dart';
import 'trust_store.dart';
import 'untrusted.dart';
import 'workplace.dart';

/// The SDK's tables in our encrypted database. Without `fileStorageLocation`
/// and `secureStorage` the SDK keeps nothing anywhere else.
///
/// On a workplace device it is the last barrier: it refuses in silence what the
/// device may not keep, whatever way it came. A new function of the SDK that
/// writes something fails in `workplace_test.dart` until it is looked at.
final class MatrixStore extends MatrixSdkDatabase {
  MatrixStore._(
    this._db,
    this._trust,
    this._files,
    this._access,
    this._limits,
    this._botChats,
  ) : super.buildWithoutOpen('account', database: _access);

  /// What is left of an ended session: messages and the chats they are in.
  static const _messageTables = {
    'box_events',
    'box_timeline_fragments',
    'box_rooms',
    'box_room_members',
    'box_preload_room_states',
    'box_non_preload_room_states',
  };

  final Database _db;
  final TrustStore _trust;
  final FileTransfers _files;
  final _Access _access;
  final WorkplaceLimits? _limits;
  final BotChatStore? _botChats;

  /// Which thread each message is in, also a deleted one.
  late final threads = ThreadNotes(_access.require);

  /// What the rooms say about the bridges that made them.
  late final bridgeMarks = BridgeMarks(_access.require);

  /// Who is in them, and whether that is everybody.
  late final people = KnownPeople(_access.require);

  /// Within a [transaction] that stores all people of [roomId], also those who
  /// have left.
  void notePeople(RoomId roomId) => KnownPeople.note(_access.running!, roomId);

  /// Only called after a gap in the sync.
  @override
  Future<void> deleteTimelineForRoom(RoomId roomId) async {
    await people.drop(roomId);
    await super.deleteTimelineForRoom(roomId);
  }

  static Future<MatrixStore> init(
    Database db,
    TrustStore trust,
    FileTransfers files, {
    WorkplaceLimits? limits,
    BotChatStore? botChats,
  }) async {
    // The SDK would clear its cache for a newer version as for an older one.
    if ((await _tables(db)).contains('box_client')) {
      final rows = await db.query(
        'box_client',
        columns: ['v'],
        where: "k = 'version'",
      );
      final version = rows.isEmpty ? 0 : int.parse(rows.single['v']! as String);
      if (version > MatrixSdkDatabase.version) {
        throw const AccountException(AccountFailure.startFailed);
      }
    }
    await _look(db, isWorkplace: limits != null);
    final store = MatrixStore._(
      db,
      trust,
      files,
      _Access(db),
      limits,
      botChats,
    );
    await store.open();
    await store.threads.install();
    await store.people.install();
    await store._recallMembers();
    return store;
  }

  /// What [init] and the SDK do once for a new version of either. Needs no
  /// client, so nothing connects.
  static Future<void> bringForward(
    Database db, {
    required bool isWorkplace,
  }) async {
    await _look(db, isWorkplace: isWorkplace);
    await MatrixSdkDatabase.init('account', database: db);
  }

  static Future<void> _look(Database db, {required bool isWorkplace}) async {
    if (!isWorkplace) return findLostMessages(db);
    // The fault could not happen there: such a device keeps no pictures of
    // links. Without the number the file would seem to be an old one for ever.
    final [version] = await db.rawQuery('PRAGMA user_version');
    if (version.values.single == 0) {
      await db.execute('PRAGMA user_version = $looks');
    }
  }

  /// The number of the file: how many kinds of looks such as [findLostMessages]
  /// it has had.
  static const looks = 1;

  /// Versions from 26 December 2026 on could store messages without noting them
  /// in the list of their chat, together with the place in the syncs, so the
  /// server did not send them again. Looks once for chats with such messages, and
  /// lets them begin anew as after a gap in the syncs: the server gives their
  /// history again, in its order. Nothing is deleted but the list.
  ///
  /// The rows of the messages are numbered as they came, see [ThreadNotes]. After
  /// a gap the SDK makes the list anew and leaves the older messages where they
  /// are. So one without a place in the list, but with a higher number than one
  /// that has a place, is lost, or an older one that was changed since. For that
  /// one the way through the server is needless, but does no harm.
  @visibleForTesting
  static Future<void> findLostMessages(Database db) =>
      db.transaction((t) async {
        final [version] = await t.rawQuery('PRAGMA user_version');
        if (version.values.single != 0) return;
        await t.execute('PRAGMA user_version = $looks');
        final tables = await t.query(
          'sqlite_master',
          where: "name IN ('box_events', 'box_timeline_fragments')",
        );
        if (tables.length < 2) return;
        final place = await t.query('box_client', where: "k = 'prev_batch'");
        if (place.isEmpty) return;
        for (final row in await t.rawQuery(_chatsWithLost)) {
          final key = row['chat']! as String;
          final chat = key.substring(0, key.length - 1);
          final rooms = await t.query(
            'box_rooms',
            where: 'k = ?',
            whereArgs: [chat],
          );
          if (rooms.isEmpty) continue;
          final room = jsonDecode(rooms.single['v']! as String) as Map;
          await t.update(
            'box_rooms',
            {
              'v': jsonEncode({...room, 'prev_batch': place.single['v']}),
            },
            where: 'k = ?',
            whereArgs: [chat],
          );
          await t.delete(
            'box_timeline_fragments',
            where: 'k = ?',
            whereArgs: [key],
          );
        }
      });

  /// Only through the indexes, without reading a message. The keys of a chat are
  /// those between its ID with "|" and with the sign after it.
  static const _chatsWithLost = '''
WITH listed(chat, n) AS MATERIALIZED (
  SELECT l.k, e.rowid FROM box_timeline_fragments l
  JOIN json_each(l.v) j JOIN box_events e ON e.k = l.k || j.value
  WHERE l.k NOT LIKE '%|SENDING'
), chats(chat, first, count) AS MATERIALIZED (
  SELECT chat, min(n), count(DISTINCT n) FROM listed GROUP BY chat
), waiting(k) AS MATERIALIZED (
  SELECT substr(l.k, 1, length(l.k) - 7) || j.value
  FROM box_timeline_fragments l JOIN json_each(l.v) j
  WHERE l.k LIKE '%|SENDING'
)
SELECT chat FROM chats WHERE count < (
  SELECT count(*) FROM box_events e
  WHERE e.k > chat AND e.k < substr(chat, 1, length(chat) - 1) || '}'
  AND e.rowid >= first AND e.k NOT IN (SELECT k FROM waiting)
)''';

  /// The stored memberships by their [keys], see [rowKey], in few questions.
  Future<Map<String, Map<String, Object?>>> membersAt(
    List<String> keys,
  ) async => {
    for (var at = 0; at < keys.length; at += _keysAtOnce)
      for (final row in await _access.query(
        'box_room_members',
        where:
            'k IN (${List.filled(min(_keysAtOnce, keys.length - at), '?').join(',')})',
        whereArgs: [...keys.skip(at).take(_keysAtOnce)],
      ))
        row['k']! as String:
            jsonDecode(row['v']! as String) as Map<String, Object?>,
  };

  /// SQLite takes no more than some hundreds everywhere.
  static const _keysAtOnce = 500;

  /// The answers of the server say only who is new or has left.
  Future<void> _recallMembers() async {
    final limits = _limits;
    if (limits == null || limits.chosen.isEmpty) return;
    for (final row in await _access.query('box_room_members')) {
      limits.recall(row['k']! as String, row['v']! as String);
    }
  }

  /// A chat can be here that is not chosen any more: the program can end before
  /// it is deleted.
  @override
  Future<List<Room>> getRoomList(Client client) async =>
      (await super.getRoomList(client))
        ..removeWhere((room) => _refusesChat(room.id));

  @override
  Future<Room?> getSingleRoom(
    Client client,
    RoomId roomId, {
    bool loadImportantStates = true,
  }) async => _refusesChat(roomId)
      ? null
      : await super.getSingleRoom(
          client,
          roomId,
          loadImportantStates: loadImportantStates,
        );

  @override
  Future<Map<String, BasicEvent>> getAccountData() async {
    final all = await super.getAccountData();
    final limits = _limits;
    return limits == null
        ? all
        : {
            for (final data in all.values)
              data.type: ?limits.cutAccountData(data),
          };
  }

  @override
  Future<SSSSCache?> getSSSSCache(String type) async =>
      _limits == null ? await super.getSSSSCache(type) : null;

  bool _refusesChat(RoomId roomId) => !(_limits?.allows(roomId) ?? true);

  bool _refusesPerson(UserId userId) => !(_limits?.knows(userId) ?? true);

  /// Called when messages or keys of this session were written.
  set onWritten(void Function()? tell) => _access.onWritten = tell;

  /// Ends the access of one session once its running writes are done. Work of
  /// the SDK that is still waiting for the server fails from now on, so that it
  /// cannot write into what was deleted or belongs to the next session. The
  /// database itself stays open.
  @override
  Future<void> close() => transaction(() async => _access.isClosed = true);

  /// The access of the session that is here. The two last are null for one that
  /// was begun with a password.
  Future<({String? refresh, String? clientId})> sessionAccess() async {
    final rows = await _access.query(
      'box_client',
      where: "k IN ('refresh_token', 'oidc_client_id')",
    );
    final values = {for (final row in rows) row['k']: row['v'] as String?};
    return (
      refresh: values['refresh_token'],
      clientId: values['oidc_client_id'],
    );
  }

  /// Gives the session new tokens, all or none, and leaves alone what a sync
  /// may be writing meanwhile. Unless [replaces] is still the refresh token:
  /// then somebody has signed in again, and it returns false.
  Future<bool> renewAccess({
    required String token,
    DateTime? expiresAt,
    String? refresh,
    String? clientId,
    String? replaces,
  }) => _access.require().transaction((t) async {
    if (replaces != null) {
      final now = await t.query(
        'box_client',
        where: "k = 'refresh_token' AND v = ?",
        whereArgs: [replaces],
      );
      if (now.isEmpty) return false;
    }
    for (final MapEntry(:key, :value) in {
      'token': token,
      'token_expires_at': expiresAt?.millisecondsSinceEpoch.toString(),
      'refresh_token': refresh,
      'oidc_client_id': clientId,
    }.entries) {
      if (value == null) {
        await t.delete('box_client', where: 'k = ?', whereArgs: [key]);
      } else {
        await t.insert('box_client', {
          'k': key,
          'v': value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    return true;
  });

  /// Every state of a chat the SDK learns about passes here.
  @override
  Future<void> storeEventUpdate(
    RoomId roomId,
    StrippedStateEvent event,
    EventUpdateType type,
    Client client,
  ) async {
    _access.require();
    if (_limits case final limits?) {
      if (!limits.allows(roomId) || type == EventUpdateType.inviteState) return;
      final user = event.stateKey;
      if (user != null &&
          event.type == EventTypes.RoomMember &&
          type != EventUpdateType.history) {
        limits.noteMember(roomId, user, event.content);
      }
      final now = limits.now();
      if (event is MatrixEvent &&
          isEventId(event.eventId) &&
          event.originServerTs.isAfter(now)) {
        await _trust.noteArrival(roomId, event.eventId, now);
      }
      if (event is MatrixEvent) _cutPreviews(event);
    }
    // An invitation only claims it: whoever sends one could make a chat of
    // others unusable here.
    // And without a state key it is a message, which every member can write.
    if (event.type == EventTypes.Encryption &&
        event.stateKey == '' &&
        type != EventUpdateType.inviteState) {
      await _trust.rememberEncryptedRoom(roomId);
    }
    if (event is MatrixEvent && type == EventUpdateType.history) {
      await _deleteLate(client.getRoomById(roomId), event);
    }
    final deleted = event is MatrixEvent && event.type == EventTypes.Redaction
        ? event.redacts
        : null;
    final room = deleted == null ? null : client.getRoomById(roomId);
    final before = room == null ? null : await getEventById(deleted!, room);
    if (deleted != null && room != null && before == null) {
      _earlyDeletions[rowKey(roomId, deleted)] ??= Event.fromMatrixEvent(
        event as MatrixEvent,
        room,
      );
    }
    // It can also come deleted already.
    final isDeleted =
        event is MatrixEvent && event.unsigned?['redacted_because'] != null;
    await _keepThread(
      isDeleted
          ? await getEventById(
              event.eventId,
              client.getRoomById(roomId) ?? Room(id: roomId, client: client),
            )
          : before,
    );
    if (event is MatrixEvent) {
      final root = threadOf(event);
      if (isEventId(root)) {
        threads.remember(rowKey(roomId, event.eventId), root!);
      }
    }
    await super.storeEventUpdate(roomId, event, type, client);
    for (final id in [?deleted, if (isDeleted) event.eventId]) {
      await _files.forget(roomId, id);
      // Once this has been written.
      if (client.getRoomById(roomId) case final room?) {
        unawaited(_forgetFilesOfEdits(room, id).onError((_, _) {}));
      }
    }
    if (event is MatrixEvent && type == EventUpdateType.timeline) {
      final edited = relatedTo(event, RelationshipTypes.edit);
      final room = client.getRoomById(roomId);
      if (isEventId(edited) && isEventId(event.eventId) && room != null) {
        unawaited(
          _forgetFormerPictures(room, edited!, event).onError((_, _) {}),
        );
      }
    }
    // An own message can come back before the answer to it does, or without one.
    // Its files go with it at once, or a second try would not find them.
    if (event is MatrixEvent &&
        event.senderId == client.userID &&
        isEventId(event.eventId)) {
      final sentAs = event.unsigned?['transaction_id'];
      if (sentAs is String) {
        await _files.markSent(roomId, sentAs, event.eventId);
      }
    }
    if (before != null && isHiddenMessage(before)) {
      final gone = (await getEventById(deleted!, room!))!;
      gone.unsigned = {...?gone.unsigned, deletedNoMessage: true};
      // As history it keeps its place.
      await super.storeEventUpdate(
        roomId,
        gone,
        EventUpdateType.history,
        client,
      );
    }
  }

  /// Deletions of what was not here when they came.
  final _earlyDeletions = <String, Event>{};

  /// A server can have said what [event] was before somebody deleted it, and be
  /// heard only after that. Nobody would say it again.
  Future<void> _deleteLate(Room? room, MatrixEvent event) async {
    if (room == null || event.unsigned?['redacted_because'] != null) return;
    // From before a gap it can still be here.
    final known = await getEventById(event.eventId, room);
    if (known != null && known.redacted) {
      event
        ..content = known.content
        ..unsigned = known.unsigned;
      return;
    }
    final deletion = _earlyDeletions[rowKey(room.id, event.eventId)];
    if (deletion == null) return;
    final gone = Event.fromMatrixEvent(event, room);
    await _keepThread(gone);
    final isNoMessage = isHiddenMessage(gone);
    // ignore: invalid_use_of_internal_member, as the SDK does with one it has
    gone.setRedactionEvent(deletion);
    event
      ..content = gone.content
      ..unsigned = {...?gone.unsigned, if (isNoMessage) deletedNoMessage: true};
  }

  /// A workplace device never shows the preview of a link, so it keeps none.
  static void _cutPreviews(MatrixEvent event) {
    if (event.type != EventTypes.Message) return;
    event.content = withoutPreviews(event.content);
    if (event.unsigned case final unsigned?) {
      event.unsigned = withoutPreviews(unsigned);
    }
  }

  /// The picture of a preview belongs to the edit that brought it.
  Future<void> _forgetFilesOfEdits(Room room, String messageId) async {
    if (!await _files.hasLinkPictures(room.id)) return;
    for (final edit
        in (await editsOf(room, {messageId}))[messageId] ?? <Event>[]) {
      await _files.forget(room.id, edit.eventId);
    }
  }

  /// Only the newest words of a message show a preview, so the pictures of the
  /// others go. If one of them counts again, its picture is loaded again.
  Future<void> _forgetFormerPictures(
    Room room,
    String messageId,
    MatrixEvent edit,
  ) async {
    if (!await _files.hasLinkPictures(room.id)) return;
    final sender = edit.senderId;
    // Nobody else can change it.
    if ((await getEventById(EventId(messageId), room))?.senderId != sender) {
      return;
    }
    // This one is perhaps not written yet.
    final times = {
      for (final other
          in (await editsOf(room, {messageId}))[messageId] ?? <Event>[])
        if (other.senderId == sender) other.eventId: other.originServerTs,
      edit.eventId: edit.originServerTs,
    };
    final newest = times.keys.reduce(
      (a, b) => times[a]!.isAfter(times[b]!) ? a : b,
    );
    for (final id in {messageId, ...times.keys}..remove(newest)) {
      await _files.forget(room.id, id, part: AttachmentPart.linkPicture);
    }
  }

  /// Before [event] is deleted. The database has noted its thread by itself,
  /// unless it was stored before there were notes, or a moment ago.
  Future<void> _keepThread(Event? event) async {
    if (event == null) return;
    final key = rowKey(event.room.id, event.eventId);
    final root = threadOf(event) ?? threads.justStored(key);
    if (isEventId(root)) await threads.add(key, root!);
    await threads.recall([key]);
  }

  /// With the thread of a deleted one, see [ThreadNotes.ofDeleted].
  @override
  Future<Event?> getEventById(EventId eventId, Room room) async {
    final event = await super.getEventById(eventId, room);
    if (event?.redacted ?? false) {
      await threads.recall([rowKey(room.id, eventId)]);
    }
    return event;
  }

  /// The message that was written last in the thread [root] of [room], as far
  /// as they are here in one piece with now. Null if there is none that is not
  /// deleted. [skips] is for what others see as a message and we do not.
  Future<String?> newestInThread(
    Room room,
    String root, {
    required Future<bool> Function(Event event) skips,
  }) async {
    // Writes of the SDK that are not finished.
    await transaction(() async {});
    final all = await threads.messagesIn(room.id, root);
    if (all.isEmpty) return null;
    for (final id in await eventIds(room)) {
      if (!all.contains(id)) continue;
      final event = await getEventById(EventId(id), room);
      if (event != null && !needsOthers(event) && !await skips(event)) {
        return id;
      }
    }
    return null;
  }

  @override
  Future<void> forgetRoom(RoomId roomId) async {
    _access.require();
    await people.forget(roomId);
    await super.forgetRoom(roomId);
    _limits?.forget(roomId);
    await _trust.forgetArrivalsIn(roomId);
    await _files.forgetChat(roomId);
  }

  /// With the keys, which tell who wrote a message, and the threads of deleted
  /// ones.
  @override
  Future<List<Event>> getEventList(
    Room room, {
    int start = 0,
    bool onlySending = false,
    int? limit,
  }) async {
    final events = await super.getEventList(
      room,
      start: start,
      onlySending: onlySending,
      limit: limit,
    );
    await threads.recall([
      for (final event in events)
        if (event.redacted) rowKey(room.id, event.eventId),
    ]);
    for (final event in events) {
      if (event.originalSource?.content['session_id'] case final String id) {
        await room.client.encryption?.keyManager.loadInboundGroupSession(
          room.id,
          id,
        );
      }
    }
    return events;
  }

  /// The most that are looked at for [useOf].
  static const _mostForUse = 1000;

  /// See [ChatAccount.useOf]. Nothing is opened for it: who wrote when is enough.
  Future<int> useOf(Room room, DateTime since, Set<String> own) async {
    const page = 200;
    var use = 0;
    DateTime? newest, oldest;
    for (var start = 0; start < _mostForUse; start += page) {
      final events = await super.getEventList(room, start: start, limit: page);
      for (final event in events) {
        final time = event.originServerTs;
        if (time.isBefore(since)) return use;
        newest ??= time;
        oldest = time;
        if (shownTypes.contains(event.type)) {
          use += own.contains(event.senderId) ? ownCountsAs : 1;
        }
      }
      if (events.length < page) return use;
    }
    // As if it had gone on like that.
    final seen = newest!.difference(oldest!).inMinutes;
    final all = newest.difference(since).inMinutes;
    return seen <= 0 ? use : use * all ~/ seen;
  }

  /// Every list of devices the SDK learns about passes here.
  @override
  Future<void> storeDeviceKeysList(DeviceKeysList deviceKeysList) async {
    _access.require();
    if (_refusesPerson(deviceKeysList.userId)) return;
    final masterKey = deviceKeysList.masterKey?.publicKey;
    if (masterKey != null) {
      await _trust.remember(deviceKeysList.userId, masterKey);
    }
    await super.storeDeviceKeysList(deviceKeysList);
  }

  @override
  Future<void> storeRoomUpdate(
    RoomId roomId,
    SyncRoomUpdate roomUpdate,
    Event? lastEvent,
    Client client,
  ) async {
    // One that was left is deleted, whether it was chosen or not.
    if (roomUpdate is! LeftRoomUpdate &&
        (_refusesChat(roomId) ||
            _limits != null && roomUpdate is! JoinedRoomUpdate)) {
      return;
    }
    if (_limits != null && lastEvent != null) _cutPreviews(lastEvent);
    if (roomUpdate is JoinedRoomUpdate) {
      lastEvent = await _knownLast(roomId, roomUpdate, lastEvent, client);
    }
    await super.storeRoomUpdate(roomId, roomUpdate, lastEvent, client);
  }

  /// The SDK puts something with the time of now in the place of a message that a
  /// sync has left out, and forgets the one before. See [LastEvent].
  Future<Event?> _knownLast(
    RoomId roomId,
    JoinedRoomUpdate update,
    Event? last,
    Client client,
  ) async {
    final room = client.getRoomById(roomId);
    if (room == null) return last;
    if (LastEvent.isOurs(last)) return last;
    final MatrixClient(:isBrought, :isCancelledId) = client as MatrixClient;
    final mark = isBrought?.call(roomId);
    if (last == null ? !(mark ?? false) : !LastEvent.isPlaceholder(last)) {
      return last;
    }
    final before = await super.getSingleRoom(
      client,
      roomId,
      loadImportantStates: false,
    );
    final known = switch (before?.lastEvent) {
      final Event event when isCancelledId(event.eventId) => null,
      final event => event,
    };
    // Nothing was left out this time: what was to be asked still is.
    if (LastEvent.isOurs(known) && !(update.timeline?.limited ?? false)) {
      // ignore: invalid_use_of_internal_member, the SDK would ask again
      room.lastEvent = Event.fromJson(known!.toJson(), room);
      final former = LastEvent.formerIn(room);
      // The SDK deletes only what stands there itself.
      if (former != null &&
          (update.timeline?.events?.any((e) => e.redacts == former.eventId) ??
              false)) {
        // ignore: invalid_use_of_internal_member, as above
        room.lastEvent = LastEvent.unknown(
          room,
          isBrought: LastEvent.isBrought(room),
          former: await getEventById(former.eventId, room),
          time: former.originServerTs,
          id: known.eventId,
        );
      }
      return room.lastEvent;
    }
    final former = before != null && LastEvent.isPlaceholder(known)
        ? LastEvent.formerIn(before)
        : known;
    // ignore: invalid_use_of_internal_member, as above
    return room.lastEvent = LastEvent.unknown(
      room,
      isBrought: before == null ? mark : LastEvent.isBrought(before) ?? mark,
      // A workplace device keeps nothing beside what its days are counted for.
      former: _limits != null || former == null
          ? null
          // This sync can have deleted it.
          : await getEventById(former.eventId, room) ?? former,
      time: known?.originServerTs,
    );
  }

  @override
  Future<void> storeRoomAccountData(RoomId roomId, BasicEvent event) async {
    if (_refusesChat(roomId)) return;
    final part = _limits == null ? event : WorkplaceLimits.cutChatData(event);
    if (part != null) await super.storeRoomAccountData(roomId, part);
  }

  @override
  Future<void> storeLatestReceiptState(
    RoomId roomId,
    LatestReceiptState receiptState,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.storeLatestReceiptState(roomId, receiptState);
  }

  /// The SDK does not ask whether it knows the chat of a key.
  @override
  Future<void> storeInboundGroupSession(
    RoomId roomId,
    String sessionId,
    String pickle,
    String content,
    String indexes,
    String allowedAtIndex,
    String senderKey,
    String senderClaimedKey,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.storeInboundGroupSession(
      roomId,
      sessionId,
      pickle,
      content,
      indexes,
      allowedAtIndex,
      senderKey,
      senderClaimedKey,
    );
    // It never gets into a backup from here, so nothing waits for that.
    if (_limits case final limits?) {
      await super.markInboundGroupSessionAsUploaded(roomId, sessionId);
      await _trust.noteKey(roomId, sessionId, limits.now());
    }
  }

  /// The SDK writes the whole key again with this, from its memory.
  @override
  Future<void> updateInboundGroupSessionIndexes(
    String indexes,
    RoomId roomId,
    String sessionId,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.updateInboundGroupSessionIndexes(indexes, roomId, sessionId);
  }

  @override
  Future<void> updateInboundGroupSessionAllowedAtIndex(
    String allowedAtIndex,
    RoomId roomId,
    String sessionId,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.updateInboundGroupSessionAllowedAtIndex(
      allowedAtIndex,
      roomId,
      sessionId,
    );
  }

  /// Keys of chats with bots never get into the backup: other apps of the user
  /// can open that, also those which are not to read what was entered there.
  @override
  Future<List<StoredInboundGroupSession>>
  getInboundGroupSessionsToUpload() async {
    while (true) {
      final sessions = await super.getInboundGroupSessionsToUpload();
      final kept = [
        for (final session in sessions)
          if (_botChats?.has(session.roomId) ?? false) session,
      ];
      if (kept.isEmpty) return sessions;
      // They would fill the few places of each round.
      for (final session in kept) {
        await super.markInboundGroupSessionAsUploaded(
          session.roomId,
          session.sessionId,
        );
      }
    }
  }

  @override
  Future<void> markInboundGroupSessionsAsNeedingUpload() async {
    if (_limits == null) await super.markInboundGroupSessionsAsNeedingUpload();
  }

  @override
  Future<void> storeOutboundGroupSession(
    RoomId roomId,
    String pickle,
    String deviceIds,
    int creationTime,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.storeOutboundGroupSession(
      roomId,
      pickle,
      deviceIds,
      creationTime,
    );
  }

  @override
  Future<void> storeAccountData(
    String type,
    Map<String, Object?> content,
  ) async {
    if (_limits case final limits?) {
      final part = limits.cutAccountData(
        BasicEvent(type: type, content: content),
      );
      if (part == null) return;
      content = part.content;
    }
    await super.storeAccountData(type, content);
  }

  @override
  Future<void> storePresence(UserId userId, CachedPresence presence) async {
    if (_limits == null) await super.storePresence(userId, presence);
  }

  /// The secret parts of the identity and the key of the backup.
  @override
  Future<void> storeSSSSCache(
    String type,
    String keyId,
    String ciphertext,
    String content,
  ) async {
    if (_limits != null) return;
    await super.storeSSSSCache(type, keyId, ciphertext, content);
  }

  @override
  Future<void> storeUserProfile(
    UserId userId,
    CachedProfileInformation profile,
  ) async {
    if (_refusesPerson(userId)) return;
    await super.storeUserProfile(userId, profile);
  }

  @override
  Future<void> setLastSentMessageUserDeviceKey(
    String lastSentMessage,
    UserId userId,
    DeviceId deviceId,
  ) async {
    if (_refusesPerson(userId)) return;
    // It would lie here also after sharing has ended. A device that could not
    // read the answer asks again.
    if (lastSentMessage.contains(EventTypes.SecretSend)) {
      final key = SharingNote.fromJson(_trust.own(OwnNote.sharing)).key;
      if (key != null && lastSentMessage.contains(key.secret)) {
        return super.removeLastSentMessageUserDeviceKey(userId, deviceId);
      }
    }
    await super.setLastSentMessageUserDeviceKey(
      lastSentMessage,
      userId,
      deviceId,
    );
  }

  /// Takes back what waits to be sent to devices under the name [transaction].
  Future<void> dropFromToDeviceQueue(String transaction) async {
    for (final waiting in await getToDeviceEventQueue()) {
      if (waiting.txnId == transaction) {
        await deleteFromToDeviceQueue(waiting.id);
      }
    }
  }

  /// The keys of the device that was noted last. The next function does not say
  /// whose key it gets.
  String? _seenKeys;

  @override
  Future<void> addSeenDeviceId(
    UserId userId,
    DeviceId deviceId,
    String publicKeys,
  ) async {
    if (_refusesPerson(userId)) return;
    _seenKeys = publicKeys;
    await super.addSeenDeviceId(userId, deviceId, publicKeys);
  }

  @override
  Future<void> addSeenPublicKey(String publicKey, DeviceId deviceId) async {
    if (_limits != null && !(_seenKeys?.contains(publicKey) ?? false)) return;
    await super.addSeenPublicKey(publicKey, deviceId);
  }

  /// By person, and what they get. The SDK also answers people whom it does not
  /// know, such as when it could not open what they sent.
  @override
  Future<int> insertIntoToDeviceQueue(
    String type,
    String txnId,
    String content,
  ) async {
    if (_limits case final limits?) {
      final people = jsonDecode(content) as Map<String, Object?>
        ..removeWhere((user, _) => !limits.knows(user));
      if (people.isEmpty) return 0;
      content = jsonEncode(people);
    }
    return await super.insertIntoToDeviceQueue(type, txnId, content);
  }

  /// Would write into every table at once.
  @override
  Future<bool> importDump(String export) async =>
      _limits == null && await super.importDump(export);

  /// IDs of the messages that are not sent, by room and oldest first. Read
  /// past the SDK, which would load every chat for this.
  Future<Map<RoomId, List<EventId>>> unsentIds() async {
    final rows = await _db.query(
      'box_timeline_fragments',
      where: "k LIKE '%|SENDING'",
    );
    return {
      for (final row in rows)
        RoomId(TupleKey.fromString(row['k']! as String).parts.first): [
          for (final id in (jsonDecode(row['v']! as String) as List).reversed)
            EventId(id as String),
        ],
    };
  }

  /// The event that was sent as [transaction], also before the last start.
  Future<EventId?> sentIdOf(Room room, String transaction) async {
    for (final event in await _eventsWith(room, transaction)) {
      if (event.transactionId == transaction && event.status.isSent) {
        return event.eventId;
      }
    }
    return null;
  }

  /// The own message that was scheduled as [delayId], if it is here. Not one
  /// that was deleted: what the server said beside it went with that.
  Future<Event?> sentLater(Room room, String delayId) async {
    // As it is written within JSON.
    final text = jsonEncode(delayId);
    for (final event in await _eventsWith(
      room,
      text.substring(1, text.length - 1),
    )) {
      if (event.senderId == room.client.userID &&
          event.status.isSynced &&
          delayIdIn(event.unsigned) == delayId) {
        return event;
      }
    }
    return null;
  }

  /// Stored edits of each of [ids], whoever sent them.
  Future<Map<String, List<Event>>> editsOf(Room room, Set<String> ids) async {
    final result = <String, List<Event>>{};
    if (ids.isEmpty) return result;
    final needle = ids.length == 1 ? ids.single : RelationshipTypes.edit;
    for (final event in await _eventsWith(room, needle)) {
      final id = relatedTo(event, RelationshipTypes.edit);
      if (ids.contains(id)) (result[id!] ??= []).add(event);
    }
    return result;
  }

  /// The events of one chat, through the index of the table. Its size must not
  /// depend on how much there is in others.
  @visibleForTesting
  static const inChat = 'k >= ? AND k < ?';

  /// The values for [inChat].
  static (String, String) _bounds(Room room) {
    final first = TupleKey(room.id, '').toString();
    final end = first.length - 1;
    return (
      first,
      first.substring(0, end) + String.fromCharCode(first.codeUnitAt(end) + 1),
    );
  }

  /// Events of [room] that contain [text] anywhere. The SDK could only load
  /// all.
  Future<List<Event>> _eventsWith(Room room, String text) async {
    // Writes of the SDK that are not finished.
    await transaction(() async {});
    final (first, last) = _bounds(room);
    final rows = await _access.query(
      'box_events',
      columns: ['v'],
      where: '$inChat AND instr(v, ?) > 0',
      whereArgs: [first, last, text],
    );
    return [
      for (final row in rows)
        Event.fromJson(
          jsonDecode(row['v']! as String) as Map<String, Object?>,
          room,
        ),
    ];
  }

  /// The stored events of [room] with these [ids], by their IDs. With the
  /// threads of deleted ones.
  Future<Map<String, Event>> eventsNamed(Room room, List<String> ids) async {
    await transaction(() async {});
    final result = <String, Event>{};
    // SQLite takes only so many values at once.
    for (var i = 0; i < ids.length; i += 500) {
      final keys = [
        for (final id in ids.skip(i).take(500)) rowKey(room.id, id),
      ];
      final rows = await _access.query(
        'box_events',
        columns: ['v'],
        where: 'k IN (${List.filled(keys.length, '?').join(', ')})',
        whereArgs: keys,
      );
      for (final row in rows) {
        final event = Event.fromJson(
          jsonDecode(row['v']! as String) as Map<String, Object?>,
          room,
        );
        result[event.eventId] = event;
      }
    }
    await threads.recall([
      for (final event in result.values)
        if (event.redacted) rowKey(room.id, event.eventId),
    ]);
    return result;
  }

  static const _changesOne = r'''
CASE WHEN instr(v, 'm.replace') = 0 AND instr(v, 'm.annotation') = 0 THEN 0
WHEN json_valid(v) THEN json_extract(v, '$.content."m.relates_to".event_id')
IN (SELECT value FROM json_each(?))
ELSE 0 END''';

  /// The stored edits of [ids] and the reactions to them, whoever sent them.
  Future<List<Event>> changesOf(Room room, Set<String> ids) async {
    if (ids.isEmpty) return const [];
    await transaction(() async {});
    final (first, last) = _bounds(room);
    // Never raises for JSON that SQLite cannot read, see [ThreadNotes].
    final rows = await _access.query(
      'box_events',
      columns: ['v'],
      where: '$inChat AND $_changesOne',
      whereArgs: [
        first,
        last,
        jsonEncode([...ids]),
      ],
    );
    return [
      for (final row in rows)
        Event.fromJson(
          jsonDecode(row['v']! as String) as Map<String, Object?>,
          room,
        ),
    ];
  }

  /// Whether the user has written a message in [room] that is stored here.
  Future<bool> hasOwnMessage(Room room, String userId) async =>
      (await _eventsWith(room, userId)).any(
        (event) =>
            event.senderId == userId &&
            event.stateKey == null &&
            event.status.isSent &&
            const {
              EventTypes.Message,
              EventTypes.Encrypted,
            }.contains(event.type),
      );

  /// IDs of the stored events of [room] that the server has, newest first.
  Future<List<String>> eventIds(Room room) async {
    await transaction(() async {});
    final rows = await _access.query(
      'box_timeline_fragments',
      columns: ['v'],
      where: 'k = ?',
      whereArgs: [TupleKey(room.id, '').toString()],
    );
    return rows.isEmpty
        ? const []
        : [...(jsonDecode(rows.single['v']! as String) as List).cast<String>()];
  }

  /// The SDK calls this when [clear] fails, and would delete the file.
  @override
  Future<void> delete() => wipe(_db);

  /// The server of the session in [db], before a client opens it. Null if there
  /// is none.
  static Future<Uri?> serverIn(Database db) async {
    if (!(await _tables(db)).contains('box_client')) return null;
    final rows = await db.query('box_client', where: "k = 'homeserver_url'");
    return switch (rows.firstOrNull?['v']) {
      final String address => Uri.tryParse(address),
      _ => null,
    };
  }

  static Future<void> wipe(Database db, {bool keepMessages = false}) async {
    final tables = await _tables(db);
    await db.transaction((t) async {
      // First, or every message that goes would be noted for the search.
      await SearchNotes.remove(t);
      // What is kept keeps its threads, which nothing could tell again.
      if (!keepMessages) await ThreadNotes.remove(t);
      await KnownPeople.remove(t);
      for (final table in tables) {
        if (!keepMessages || !_messageTables.contains(table)) {
          await t.delete(table);
        }
      }
    });
    // Otherwise the old pages stay in the journal for a while.
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  static Future<Set<String>> _tables(Database db) async => {
    for (final row in await db.query(
      'sqlite_master',
      columns: ['name'],
      where: "type = 'table' AND name LIKE 'box_%'",
    ))
      row['name']! as String,
  };
}

/// The database as one session of the SDK sees it: the calls its tables use.
final class _Access implements Database {
  _Access(this._db);

  final Database _db;
  var isClosed = false;
  void Function()? onWritten;

  /// What the search has to look at.
  static const _watched = {'box_events', 'box_inbound_group_session'};

  Database require() =>
      isClosed ? throw const AccountException(AccountFailure.wrongState) : _db;

  /// The transaction of the SDK that is being filled now.
  _Batch? running;

  @override
  Batch batch() => running = _Batch(require().batch(), () {
    running = null;
  }, () => onWritten?.call());

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final result = await require().insert(
      table,
      values,
      nullColumnHack: nullColumnHack,
      conflictAlgorithm: conflictAlgorithm,
    );
    if (_watched.contains(table)) onWritten?.call();
    return result;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final result = await require().delete(
      table,
      where: where,
      whereArgs: whereArgs,
    );
    if (_watched.contains(table)) onWritten?.call();
    return result;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async => require().query(
    table,
    distinct: distinct,
    columns: columns,
    where: where,
    whereArgs: whereArgs,
    groupBy: groupBy,
    having: having,
    orderBy: orderBy,
    limit: limit,
    offset: offset,
  );

  // The SDK uses nothing else. A new call after an update fails in the tests.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Several writes of the SDK, which tells of them once they are done.
final class _Batch implements Batch {
  _Batch(this._batch, this._onCommit, this._onWritten);

  final Batch _batch;
  final void Function() _onCommit;
  final void Function() _onWritten;
  var _isWatched = false;

  @override
  void execute(String sql, [List<Object?>? arguments]) =>
      _batch.execute(sql, arguments);

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _isWatched |= _Access._watched.contains(table);
    _batch.insert(
      table,
      values,
      nullColumnHack: nullColumnHack,
      conflictAlgorithm: conflictAlgorithm,
    );
  }

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) {
    _isWatched |= _Access._watched.contains(table);
    _batch.delete(table, where: where, whereArgs: whereArgs);
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    _onCommit();
    final result = await _batch.commit(
      exclusive: exclusive,
      noResult: noResult,
      continueOnError: continueOnError,
    );
    if (_isWatched) _onWritten();
    return result;
  }

  // As above: the SDK uses nothing else.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
