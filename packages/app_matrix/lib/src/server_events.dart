// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_client.dart';
import 'untrusted.dart';

/// No event may be larger (specification, "Size limits").
const mostEventSize = 65536;

/// How long events are opened before others get their turn.
const _atOnce = Duration(milliseconds: 6);

/// About how large [json] is, at most one more than [most].
int sizeOf(Object? json, {int most = mostEventSize}) {
  var left = most;
  void weigh(Object? value) {
    if (left < 0) return;
    left--;
    switch (value) {
      case final String text:
        left -= text.length;
      case final Map<Object?, Object?> map:
        for (final MapEntry(:key, :value) in map.entries) {
          if (left < 0) return;
          weigh(key);
          weigh(value);
        }
      case final List<Object?> list:
        for (final item in list) {
          if (left < 0) return;
          weigh(item);
        }
    }
  }

  weigh(json);
  return left < 0 ? most + 1 : most - left;
}

/// Whether [json] is larger than any event can be. So many of them would fill
/// the memory.
bool isTooLarge(Object? json) => sizeOf(json) > mostEventSize;

/// An event that the server has named outside the timeline. Null if it cannot be
/// shown who wrote what, if it belongs to another chat, or if it was deleted.
/// Nor does a deletion come this way: it would take words out of the chat. What
/// the server adds of its own is left out.
Event? eventIn(Object? json, Room room) {
  if (json is! Map<String, Object?>) return null;
  if (json['room_id'] case final Object id when id != room.id) return null;
  if (json['type'] == EventTypes.Redaction) return null;
  if (json['unsigned'] case {'redacted_because': _?}) return null;
  if (!isEventId(json['event_id']) || !isUserId(json['sender'])) return null;
  try {
    return Event.fromMatrixEvent(
      MatrixEvent.fromJson({...json, 'room_id': room.id}..remove('unsigned')),
      room,
    );
  } catch (_) {
    return null; // not an event
  }
}

/// The same for a message that was deleted. Of its words nothing is left.
Event? deletedIn(Object? json, Room room) {
  if (json is! Map<String, Object?>) return null;
  final Object because;
  switch (json['unsigned']) {
    case {'redacted_because': final Object found}:
      because = found;
    default:
      return null;
  }
  final event = eventIn(
    {...json, 'content': const <String, Object?>{}}..remove('unsigned'),
    room,
  );
  return event
    ?..unsigned = {
      'redacted_because': switch (because) {
        {'sender': final String sender} => {
          'type': EventTypes.Redaction,
          'sender': sender,
          'content': {
            if (because case {'content': {'reason': final String reason}})
              'reason': cleanText(reason, maxReason),
          },
        },
        _ => {'type': EventTypes.Redaction, 'sender': ''},
      },
    };
}

/// The newest version of the message [event] that the server names beside it in
/// [json]. Others may look at whether it counts.
Event? editBeside(Object? json, Event event) {
  if (json case {
    'unsigned': {'m.relations': {'m.replace': final Object edit}},
  }) {
    final found = eventIn(edit, event.room);
    if (found != null &&
        found.senderId == event.senderId &&
        relatedTo(found, RelationshipTypes.edit) == event.eventId) {
      return found;
    }
  }
  return null;
}

/// [events] as far as the keys are here, and one for each key that is not.
Future<({List<Event> opened, Map<Object, Event> missing})> openHere(
  MatrixClient client,
  List<Event> events,
) async {
  final opened = <Event>[];
  final missing = <Object, Event>{};
  final watch = Stopwatch()..start();
  for (final event in events) {
    final session = event.content['session_id'];
    final isEncrypted = event.type == EventTypes.Encrypted;
    final read =
        isEncrypted && missing.containsKey(session) ||
            !isEncrypted && event.originalSource == null
        ? event
        // Also loads the key of one that was opened before, which tells who
        // wrote it.
        : await client.readHere(event);
    if (read.type == EventTypes.Encrypted && session is String) {
      missing[session] ??= event;
    }
    opened.add(read);
    if (watch.elapsed > _atOnce) {
      await Future<void>.delayed(Duration.zero);
      watch.reset();
    }
  }
  return (opened: opened, missing: missing);
}
