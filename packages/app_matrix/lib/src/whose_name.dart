// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';

/// The one place that says how somebody is called. For people at the service of
/// a confirmed bridge `PersonNames` in `app_bridges` decides, for everybody else
/// `nameFrom` in `app_core`. Nothing here ever makes a name of an ID that a
/// person cannot read: then the name is empty, and [Person.mark] stands there.
extension WhoseName on MatrixClient {
  /// Somebody as [room] knows them, or as [said] where that is given. [tails]
  /// are those of the people beside whom they are shown.
  Person personIn(
    Room room,
    String userId, {
    Object? said,
    PersonTails? tails,
    String? pictureId,
  }) => _person(
    userId,
    [
      said ??
          room.getState(EventTypes.RoomMember, userId)?.content['displayname'],
      // After a start only few people are in the memory of the SDK.
      bridged?.nameIn(room.id, userId),
      if (bridged?[room.id] case final look?
          when (look.contact ?? look.likely) == userId && isNamedByBridge(room))
        room.name,
    ],
    chatId: room.id,
    tails: tails,
    pictureId: pictureId,
  );

  /// Somebody outside of all chats. [said] is what the server calls them.
  Person personFound(String userId, Object? said, {String? pictureId}) =>
      _person(userId, [said], pictureId: pictureId);

  /// The same with several places that say it, the best first.
  Person personSaid(String userId, List<Object?> said) => _person(userId, said);

  Person _person(
    String userId,
    List<Object?> said, {
    String? chatId,
    PersonTails? tails,
    String? pictureId,
  }) {
    final atService = bridged?.nameOf(userId, said, chatId: chatId);
    // In a big chat the same names are asked for with every message.
    if (namesOfOthers.length > 5000) namesOfOthers.clear();
    final other = atService != null
        ? null
        : namesOfOthers[(userId, said.whereType<String>().firstOrNull)] ??= (
            nameFrom(said.whereType<String>().firstOrNull, userId),
            isReadable: isReadableId(userId),
          );
    return Person(
      userId,
      atService?.name ?? other!.$1,
      pictureId: pictureId,
      mark: other?.isReadable ?? false
          ? null
          : PersonMark(
              tails?.of(userId) ?? PersonTails.shortOf(userId),
              service: atService?.service,
            ),
    );
  }

  /// [text] of somebody else with the people that it names in [mentions] called
  /// as everywhere. A bridge writes its own name for them into the text, and
  /// other apps an ID. Everything else stays as it was written.
  String withNames(Room room, String text, Object? mentions) {
    final ids = mentions is Map ? mentions['user_ids'] : null;
    if (ids is! List) return text;
    var result = text;
    for (final id in ids.whereType<String>().toSet().take(_mostNamed)) {
      final person = personIn(room, id);
      final mark = person.mark;
      if (mark == null) continue;
      final name = person.shownName.isEmpty
          ? '@…${mark.tail}'
          : person.shownName;
      final said = mark.service == null
          ? null
          : room.getState(EventTypes.RoomMember, id)?.content['displayname'] ??
                bridged?.nameIn(room.id, id);
      for (final written in [id, said]) {
        if (written is String && written.trim().length > 1 && written != name) {
          // Not in the middle of a link.
          result = result.replaceAll(
            RegExp('(?<![/=])${RegExp.escape(written)}'),
            name,
          );
        }
      }
    }
    return result;
  }

  static const _mostNamed = 50;

  /// Whether the bridge of the private chat [room] has given it its name. That
  /// is the name of the person then, with whatever the bridge puts behind it.
  bool isNamedByBridge(Room room) =>
      switch (room.getState(EventTypes.RoomName)?.senderId) {
        null => false,
        final by =>
          (bridged?.isBot(by) ?? false) ||
              (bridged?.isGhostIn(room.id, by) ?? false),
      };
}
