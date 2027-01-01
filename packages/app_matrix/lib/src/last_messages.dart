// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'last_event.dart';
import 'matrix_client.dart';
import 'quiet.dart';

/// Finds the last message of chats of which none is known: those into which a
/// bridge has brought the user, and those of which a sync has left out all but
/// names and marks. A few at a time, the first in the list first, and each only
/// once until something new is left out.
final class LastMessages {
  LastMessages({required this._isAsked});

  /// Whether the list shows a last message for a chat.
  final bool Function(Room room) _isAsked;

  static const _atOnce = 3;

  /// For a server that wants to be left alone and does not say how long.
  static const _usualWait = Duration(seconds: 5);

  MatrixClient? _client;
  var _isOnline = false;
  var _isWorking = false;
  var _failures = 0;
  Timer? _pause;

  /// The IDs of the chats, in the order of the list.
  List<String> _order = const [];

  /// What stood in the place of the message when the server refused.
  final _refused = <String, String?>{};

  void attach(MatrixClient client) => _client = client;

  void detach() {
    _client = null;
    _isOnline = false;
    _pause?.cancel();
    _pause = null;
    _failures = 0;
    _refused.clear();
    _order = const [];
  }

  /// The server has answered, [again] if it could not be reached before.
  void onOnline({required bool again}) {
    _isOnline = true;
    if (again) {
      _pause?.cancel();
      _pause = null;
    }
    _look();
  }

  void onOffline() => _isOnline = false;

  /// The list has changed.
  void onList(List<Chat> chats) {
    _order = [for (final chat in chats) chat.id];
    _look();
  }

  /// The first few to ask about. Looked for after each change of the list, so
  /// mostly there are none, and that has to be quick.
  List<Room> _next(MatrixClient client) {
    final unknown = {
      for (final room in client.rooms)
        if (room.membership == Membership.join &&
            LastEvent.isUnknown(room) &&
            !(_refused.containsKey(room.id) &&
                _refused[room.id] == room.lastEvent?.eventId))
          room.id as String: room,
    };
    if (unknown.isEmpty) return const [];
    return _order
        .map((id) => unknown[id])
        .nonNulls
        .where(_isAsked)
        .take(_atOnce)
        .toList();
  }

  void _look() {
    if (_isWorking || !_isOnline || _pause != null || _client == null) return;
    _isWorking = true;
    unawaited(_work(_client!).whenComplete(() => _isWorking = false));
  }

  Future<void> _work(MatrixClient client) async {
    while (_client == client && _isOnline && _pause == null) {
      final rooms = _next(client);
      if (rooms.isEmpty) return;
      await Future.wait([for (final room in rooms) _find(client, room)]);
    }
  }

  Future<void> _find(MatrixClient client, Room room) async {
    var before = room.lastEvent?.eventId;
    try {
      // While the SDK stores something of the chat, it puts another event in the
      // place of the unknown one. The answer would be for the former, and be
      // thrown away. So whatever is being stored ends first.
      await quietly(() => client.store.transaction(() async {}));
      if (_client != client || !LastEvent.isUnknown(room)) return;
      before = room.lastEvent?.eventId;
      final isFound = await quietly(() => client.findLast(room));
      _failures = 0;
      // Not again and again. If something else has come in between, that has
      // another ID.
      if (!isFound && _client == client) _refused[room.id] = before;
    } on AccountException catch (problem) {
      if (_client != client) return;
      final isLimit = problem.failure == AccountFailure.tooManyAttempts;
      if (!isLimit && problem.failure != AccountFailure.unreachable) {
        _refused[room.id] = before;
        return;
      }
      _pause ??= Timer(
        problem.wait ?? (isLimit ? _usualWait : waitAfter(++_failures + 2)),
        () {
          _pause = null;
          _look();
        },
      );
    }
  }
}
