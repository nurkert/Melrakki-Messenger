// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

/// Which chats the user keeps at the end of the list: each has a tag of ours
/// with its place. Every device of the user gets it from the server, which can
/// read it, and other apps pass over it. The tags that they know are left
/// alone: bridges set the one for low priority by themselves.
final class EndPlaces {
  EndPlaces({required this._onChanged});

  static const tag = 'u.${PermanentIds.matrixTypePrefix}.end';

  final void Function() _onChanged;

  /// What the server was not told yet, by the chat. It holds here at once, or a
  /// tile that was let go would jump back for a moment.
  final _wanted = <String, _Wish>{};

  /// What the server has taken and no sync has told yet. An answer that was on
  /// its way meanwhile can still bring the tags from before, and the chat would
  /// leave its place for a moment. After a while the server is right.
  final _told = <String, ({_Wish wish, BasicEvent? noted, Stopwatch since})>{};
  static const _patience = Duration(seconds: 5);
  Future<void> _turn = Future.value();

  /// The number of [room] in the [PinOrder] of this place. Null if it is not
  /// kept there.
  int? orderOf(Room room) {
    if (_wanted[room.id] case final wish?) return wish.order;
    final now = switch (room.tags[tag]) {
      null => null,
      // One without a readable order comes last, as in every app.
      Tag(:final order) => order == null ? _most : numberOf(order),
    };
    if (_told[room.id] case (:final wish, :final noted, :final since)?) {
      final isOurs = identical(room.roomAccountData[_type], noted);
      if (isOurs || now != wish.order && since.elapsed < _patience) {
        return wish.order;
      }
      _told.remove(room.id);
    }
    return now;
  }

  static final _most = KeptPlace.end.most;

  /// Matrix orders by a number from 0 to 1. Both ways are exact: a double has
  /// room for one more bit than these numbers need.
  static double shareOf(int number) => 0.5 + number / (2 * _most);
  static int numberOf(double share) =>
      ((share.clamp(0.0, 1.0) - 0.5) * (2 * _most)).round();

  /// Tells the server the new place of each chat, or that it has none. One
  /// after the other, so that the last wish is what stays. If one fails, it and
  /// all behind it are as they were.
  Future<void> set(Map<Room, int?> orders) {
    final wishes = {
      for (final MapEntry(key: room, :value) in orders.entries)
        room: _wanted[room.id] = _Wish(value),
    };
    _onChanged();
    final done = _turn.then((_) async {
      try {
        for (final MapEntry(key: room, value: wish) in wishes.entries) {
          // Another one has come after it.
          if (_wanted[room.id] != wish) continue;
          final noted = await _tell(room, wish.order);
          _told[room.id] = (
            wish: wish,
            noted: noted,
            since: Stopwatch()..start(),
          );
        }
      } finally {
        for (final MapEntry(key: room, value: wish) in wishes.entries) {
          if (_wanted[room.id] == wish) _wanted.remove(room.id);
        }
        _onChanged();
      }
    });
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  /// Returns what was noted here, or null if a sync was faster.
  Future<BasicEvent?> _tell(Room room, int? order) async {
    final before = room.roomAccountData[_type];
    await (order == null
        ? room.removeTag(tag)
        : room.addTag(tag, order: shareOf(order)));
    // The sync tells it again. Until then it is known here.
    if (!identical(room.roomAccountData[_type], before)) return null;
    final tags = switch (before?.content['tags']) {
      final Map<Object?, Object?> tags => {...tags},
      _ => <Object?, Object?>{},
    }..remove(tag);
    return room.roomAccountData[_type] = BasicEvent(
      type: _type,
      content: {
        'tags': <String, Object?>{
          for (final MapEntry(:key, :value) in tags.entries)
            if (key is String) key: value,
          if (order != null) tag: <String, Object?>{'order': shareOf(order)},
        },
      },
    );
  }

  static const _type = 'm.tag';
}

/// Two of the same order are two.
final class _Wish {
  _Wish(this.order);

  final int? order;
}
