// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_client.dart';
import 'message_index.dart' show nameOf;

/// The one place that says which picture belongs to whom.
///
/// An address counts only if it is one on a Matrix server. It is always asked
/// of the user's own server, whatever is in it.
extension WhosePicture on MatrixClient {
  /// The picture that stands for [room] in every list and title.
  ///
  /// With one person, [contactId], [choosePicture] decides. Today a chat is one
  /// person at one service, so theirs counts, and that of the room only if they
  /// have none here: some bridges set the one, some the other, and a server may
  /// not have named the person yet. Whoever finds out who is behind a chat, such
  /// as behind the bot of a bridge, passes that person. Whoever knows more
  /// pictures of somebody adds them as candidates here.
  String? pictureOfChat(Room room, {required String? contactId}) {
    if (contactId == null) return pictureOfRoom(room);
    // Neither the one of the room, which the same person can have set.
    if (ignored.contains(contactId)) return null;
    return choosePicture([
      PictureCandidate(
        PictureSource.service,
        pictureIn(room, contactId),
        service: 'matrix',
        uses: 1,
      ),
      PictureCandidate(PictureSource.other, pictureOfRoom(room)),
    ]).pictureId;
  }

  /// The picture that was given to the room itself.
  String? pictureOfRoom(Room room) =>
      mediaAddress(room.getState(EventTypes.RoomAvatar)?.content['url'])
          ?.toString();

  /// The picture of a person as [room] has it, where nothing is asked of a
  /// stranger: not in an invitation. An ignored person shows none, or they could
  /// go on showing something.
  String? pictureIn(Room room, String userId) =>
      room.membership != Membership.join || ignored.contains(userId)
      ? null
      : _chosen(room.getState(EventTypes.RoomMember, userId));

  /// The picture of somebody from a chat that the user is in with them.
  String? pictureOfKnown(String userId) {
    for (final room in rooms) {
      if (pictureIn(room, userId) case final id?) return id;
    }
    return null;
  }

  /// The [address] in an answer of the server about a person whom the user has
  /// looked for.
  String? pictureOfFound(String userId, Object? address) =>
      ignored.contains(userId) ? null : mediaAddress(address)?.toString();

  Person personIn(Room room, String userId) =>
      Person(userId, nameOf(room, userId), pictureId: pictureIn(room, userId));

  String? _chosen(StrippedStateEvent? member) =>
      mediaAddress(member?.content['avatar_url'])?.toString();
}
