// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' show AccountException, AccountFailure;
import 'package:matrix/matrix.dart';

import 'bridged_chats.dart';
import 'matrix_client.dart';
import 'quiet.dart';

/// Joins the chats into which the bots of confirmed bridges invite the user,
/// one after the other and as fast as the server allows. The invitations wait
/// at the server, so this goes on after a restart by itself.
///
/// What may be joined is decided by [BridgeInvitation], anew right before each
/// request. What a chat then looks like is decided as for every other one.
final class BridgeInvitations {
  BridgeInvitations(
    this._bridged, {
    required this._join,
    required this._onChanged,
  });

  final BridgedChats _bridged;

  /// Joins and waits a little until the chat is there.
  final Future<void> Function(MatrixClient client, String chatId) _join;

  /// Other invitations are requests now, or fewer wait here.
  final void Function() _onChanged;

  /// How often a chat is tried that the server refuses, before it becomes a
  /// request like others.
  static const _mostTries = 2;

  /// For a server that wants to be left alone and does not say how long.
  static const _usualWait = Duration(seconds: 5);

  MatrixClient? _client;
  var _isWorking = false;
  var _failures = 0;
  Timer? _pause;
  final _refusals = <String, int>{};

  /// Joined, but the sync has not shown it yet.
  final _joined = <String>{};

  /// Those that were added here since the start.
  final _brought = <String>{};

  /// Those that the user has joined themself since the start.
  final _byHand = <String>{};

  /// When the user came into a chat since the start, by the clock of the
  /// server.
  final _entries = <String, DateTime>{};

  void attach(MatrixClient client) {
    _client = client;
    look();
  }

  void detach() {
    _client = null;
    _pause?.cancel();
    _pause = null;
    _failures = 0;
    _refusals.clear();
    _joined.clear();
    _brought.clear();
    _byHand.clear();
    _entries.clear();
  }

  static String? _inviterOf(MatrixClient client, Room room) =>
      switch (room.getState(EventTypes.RoomMember, client.userID!)) {
        final own? when own.content['membership'] == 'invite' => own.senderId,
        _ => null,
      };

  InvitationWay _wayOf(MatrixClient client, Room room) =>
      BridgeInvitation.wayOf(
        _bridged.openRegistry,
        inviter: _inviterOf(client, room),
        isSpace: room.isSpace,
      );

  /// Whether the user is asked about the invitation into [room].
  bool isAsked(MatrixClient client, Room room) =>
      switch (_wayOf(client, room)) {
        InvitationWay.ask => true,
        InvitationWay.join => (_refusals[room.id] ?? 0) >= _mostTries,
        // Whoever wants to see bots has them all in sight.
        InvitationWay.leaveOut => !_bridged.hides,
      };

  /// The same the other way round. What is joined without a question begins with
  /// that, since after a start an invitation says only late who has written it.
  bool takes(MatrixClient client, Room room) {
    if (isAsked(client, room)) return false;
    look();
    return true;
  }

  /// Whether a bridge has brought [chatId], and not the user themself.
  bool hasBrought(String chatId) =>
      _brought.contains(chatId) || _bridged[chatId] != null;

  /// Whether the time at which the user came into [chatId] says nothing, because
  /// a bridge has brought it. Null if neither that nor the opposite is known.
  bool? isBrought(String chatId) => _byHand.contains(chatId)
      ? false
      : hasBrought(chatId)
      ? true
      : null;

  /// The user joins [chatId] themself. Said before, as the sync can be faster.
  void onByHand(String chatId) => _byHand.add(chatId);

  /// When the user came into [chatId], if a bridge has brought it: it fills
  /// such a chat with messages from before, also long after a start of the app.
  /// Null if that is not known.
  DateTime? addedAt(String chatId) =>
      hasBrought(chatId) ? _entries[chatId] ?? _storedEntry(chatId) : null;

  DateTime? _storedEntry(String chatId) {
    final client = _client;
    final own = client
        ?.getRoomById(RoomId(chatId))
        ?.getState(EventTypes.RoomMember, client.userID!);
    return own is Event && own.content['membership'] == 'join' && !_wasIn(own)
        ? own.originServerTs
        : null;
  }

  Iterable<Room> _waiting(MatrixClient client) => client.rooms.where(
    (room) =>
        room.membership == Membership.invite &&
        !_joined.contains(room.id) &&
        (_refusals[room.id] ?? 0) < _mostTries &&
        _wayOf(client, room) == InvitationWay.join,
  );

  /// How many chats are still to be joined.
  int get waiting => switch (_client) {
    null => 0,
    final client => _waiting(client).length,
  };

  void onSync(SyncUpdate update) {
    final rooms = update.rooms;
    if (rooms == null) return;
    for (final id in {...?rooms.join?.keys, ...?rooms.leave?.keys}) {
      _joined.remove(id);
      _refusals.remove(id);
    }
    for (final MapEntry(key: id, value: room)
        in (rooms.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      for (final event in [...?room.state, ...?room.timeline?.events]) {
        if (event.type == EventTypes.RoomMember &&
            event.stateKey == _client?.userID &&
            event.content['membership'] == 'join' &&
            !_wasIn(event)) {
          _entries[id] = event.originServerTs;
        }
      }
    }
    // Invited anew: that is another invitation.
    for (final id in rooms.invite?.keys ?? const <String>[]) {
      _joined.remove(id);
    }
  }

  /// Then it only says that something else about the user is different.
  static bool _wasIn(MatrixEvent event) =>
      switch (event.unsigned?['prev_content']) {
        final Map<Object?, Object?> before => before['membership'] == 'join',
        _ => false,
      };

  /// The server has answered, [again] if it could not be reached before.
  void onOnline({required bool again}) {
    if (again) {
      _pause?.cancel();
      _pause = null;
    }
    look();
  }

  /// Something about the invitations or the bridges can have changed.
  void look() {
    if (_isWorking || _pause != null || _client == null) return;
    _isWorking = true;
    unawaited(_work(_client!).whenComplete(() => _isWorking = false));
  }

  Future<void> _work(MatrixClient client) async {
    while (_client == client) {
      final room = _waiting(client).firstOrNull;
      if (room == null) return;
      final id = room.id as String;
      try {
        // Before the answer, because the sync can be faster.
        _brought.add(id);
        _bridged.expect(id);
        await quietly(() => _join(client, id));
        _bridged.arrived(id);
        if (_client != client) return;
        _failures = 0;
        if (client.getRoomById(RoomId(id))?.membership == Membership.invite) {
          _joined.add(id);
        }
      } on AccountException catch (problem) {
        _bridged.arrived(id, isHere: false);
        if (_client != client) return;
        if (problem.failure == AccountFailure.refused) {
          final tries = _refusals[id] = (_refusals[id] ?? 0) + 1;
          if (tries == _mostTries) _brought.remove(id);
        } else {
          final isLimit = problem.failure == AccountFailure.tooManyAttempts;
          _pause = Timer(
            problem.wait ?? (isLimit ? _usualWait : waitAfter(++_failures + 2)),
            () {
              _pause = null;
              look();
            },
          );
          return _onChanged();
        }
      }
      _onChanged();
    }
  }
}
