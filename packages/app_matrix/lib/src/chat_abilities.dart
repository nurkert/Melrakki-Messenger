// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';

/// What can be done in one open chat. It only brings the events to the
/// [RoomReader], which knows what they mean.
final class RoomAbilities {
  RoomAbilities(this._client, this._room);

  final MatrixClient _client;

  /// Its state is loaded.
  final Room _room;

  List<StrippedStateEvent>? _events;
  ResolvedRoom? _look;
  var _last = ChatAbilities.all;

  /// Asked for with every change of the chat, so what is the same is not read
  /// again.
  ChatAbilities get now {
    final events = [
      for (final type in RoomReader.stateTypes)
        ...?_room.states[type]?.values.cast<StrippedStateEvent>(),
    ];
    final look = _client.bridged?.connectionOf(_room.id);
    if (_events case final before?
        when identical(look, _look) &&
            before.length == events.length &&
            before.indexed.every((e) => identical(e.$2, events[e.$1]))) {
      return _last;
    }
    _events = events;
    _look = look;
    return _last = _read(events, look);
  }

  ChatAbilities _read(List<StrippedStateEvent> events, ResolvedRoom? look) {
    RoomWord word(StrippedStateEvent event) => RoomWord(
      type: event.type,
      sender: event.senderId,
      content: event.content,
      stateKey: event.stateKey,
    );
    return (look == null
            ? RoomReader.unconfirmedIn(events.map(word))
            : _client.bridged!.reader?.abilitiesIn(
                look.bridge,
                // The server of whoever invites can put any sender into what
                // comes with an invitation.
                events.whereType<Event>().map(word),
                isDirect: look.contact != null,
              )) ??
        ChatAbilities.all;
  }
}

const _kinds = {
  FileUse.picture: AttachmentKind.picture,
  FileUse.video: AttachmentKind.video,
  FileUse.sound: AttachmentKind.sound,
  FileUse.voice: AttachmentKind.voice,
  FileUse.file: AttachmentKind.file,
};

/// Of a [FilePlan] that is not about a sticker.
AttachmentKind kindOf(FileUse use) => _kinds[use]!;

/// What leaves in place of [poll], where nobody can vote in one. Without words
/// of ours, whose language the others need not read.
String pollAsText(NewPoll poll) => [
  poll.question,
  for (final (i, option) in poll.options.indexed) '${i + 1}. $option',
].join('\n');

/// What leaves in place of a place, where nobody knows those: a link that opens
/// in every browser. As exact as the place, and nothing is asked of that page
/// from here.
String placeAsText(GeoPoint point) {
  final [north, east] = point.coordinates.split(', ');
  final near = (point.accuracy ?? 0) < 1000 ? 16 : 13;
  return 'https://www.openstreetmap.org/?mlat=$north&mlon=$east'
      '#map=$near/$north/$east';
}
