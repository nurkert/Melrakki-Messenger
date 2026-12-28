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

  Iterable<Room> _waiting(MatrixClient client) sync* {
    for (final id in _order) {
      final room = client.getRoomById(RoomId(id));
      if (room != null &&
          room.membership == Membership.join &&
          LastEvent.isUnknown(room) &&
          !(_refused.containsKey(id) &&
              _refused[id] == room.lastEvent?.eventId) &&
          _isAsked(room)) {
        yield room;
      }
    }
  }

  void _look() {
    if (_isWorking || !_isOnline || _pause != null || _client == null) return;
    _isWorking = true;
    unawaited(_work(_client!).whenComplete(() => _isWorking = false));
  }

  Future<void> _work(MatrixClient client) async {
    while (_client == client && _isOnline && _pause == null) {
      final rooms = _waiting(client).take(_atOnce).toList();
      if (rooms.isEmpty) return;
      await Future.wait([for (final room in rooms) _find(client, room)]);
    }
  }

  Future<void> _find(MatrixClient client, Room room) async {
    final before = room.lastEvent?.eventId;
    try {
      await quietly(() => client.findLast(room));
      _failures = 0;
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
