// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart' show Delivery;
import 'package:matrix/matrix.dart';

import 'message_index.dart';

/// What stands in the place of the last event of a chat while no message of it
/// is known. It is stored there, so that after a start the app knows what it
/// still has to ask, and does not ask again what it knows.
abstract final class LastEvent {
  /// The server has said that there is no message. Not a type that a server
  /// could put there: only messages get to that place.
  static const _none = 'none.message';

  /// Left out by a sync. The SDK calls it so, and puts another one in the place
  /// of one with this type.
  static const _unknown = EventTypes.refreshingLastEvent;
  static const _former = 'former';
  static const _isBrought = 'is_brought';

  /// Whether nobody has looked yet what the last message of [room] is.
  static bool isUnknown(Room room) =>
      room.lastEvent == null || room.lastEvent!.type == _unknown;

  static bool isNone(Room room) => room.lastEvent?.type == _none;

  /// Whether [event] is none at all, but only stands for one.
  static bool isPlaceholder(Event? event) =>
      event != null && const {_none, _unknown}.contains(event.type);

  /// Whether [event] was made here, and not by the SDK with a time that says
  /// nothing.
  static bool isOurs(Event? event) =>
      isPlaceholder(event) && event!.content.containsKey(_isBrought);

  /// The last message that was known before the gap.
  static Event? formerIn(Room room) =>
      switch (room.lastEvent?.content[_former]) {
        final Map<Object?, Object?> json when isUnknown(room) => Event.fromJson(
          json.cast(),
          room,
        ),
        _ => null,
      };

  /// Whether a bridge has brought the chat, and not the user themself, as it was
  /// noted there: also before the bridge is recognized in it. Null if that was
  /// not known.
  static bool? isBrought(Room room) => isPlaceholder(room.lastEvent)
      ? room.lastEvent!.content[_isBrought] as bool?
      : null;

  static Event unknown(
    Room room, {
    required bool? isBrought,
    Event? former,
    DateTime? time,
    String? id,
  }) => _placeholder(
    room,
    _unknown,
    isBrought,
    id,
    former,
    former?.originServerTs ?? time,
  );

  static Event none(Room room, {required bool? isBrought}) =>
      _placeholder(room, _none, isBrought, null, null, null);

  /// Its time is that of the message before, or none that could be mistaken for
  /// one.
  static Event _placeholder(
    Room room,
    String type,
    bool? isBrought,
    String? id,
    Event? former,
    DateTime? time,
  ) => Event(
    type: type,
    eventId: EventId(id ?? room.client.generateUniqueTransactionId()),
    senderId: room.client.userID!,
    originServerTs: time ?? DateTime.fromMillisecondsSinceEpoch(0),
    content: {_isBrought: isBrought, _former: ?former?.toJson()},
    room: room,
  );

  /// The one among [events], newest first, that stands for the last message as
  /// the SDK would have chosen it: that message, or its newest edit. Null if
  /// none of them is a message that anybody would want to hear of.
  static ({Event message, Event? edit})? among(
    List<Event> events,
    MessageIndex index,
  ) {
    index.update(events);
    final newest = index.messages
        .where(
          (m) =>
              m.content.isNews &&
              (m.delivery ?? Delivery.sent) == Delivery.sent,
        )
        .firstOrNull;
    if (newest == null) return null;
    final message = index.messageEvent(newest.id)!;
    return (
      message: message,
      edit: newest.edit == null
          ? null
          : events
                .where(
                  (e) =>
                      isEdit(e) &&
                      e.senderId == message.senderId &&
                      e.relationshipEventId == newest.id,
                )
                .firstOrNull,
    );
  }
}
