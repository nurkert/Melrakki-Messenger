// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/encryption/utils/session_key.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';
import 'message_index.dart' show newsTypes;
import 'whose_name.dart';
import 'whose_picture.dart';

/// Whom the messages of an encrypted chat reach.
///
/// Everything here follows from who gets the keys. A bridge that the user has
/// not confirmed changes the words and never the facts: anybody who may change
/// a chat can call themselves its bridge.
extension BridgeReach on MatrixClient {
  /// The bot of the bridge that made [room]. One that is not [_Bot.isConfirmed]
  /// says so itself: it has written the mark, lives on the user's own server
  /// and is in the chat, together with somebody who has no device, as everybody
  /// has whom a bridge makes. Whoever pretends that has no more to win by it
  /// than that their unsigned device is called a bridge.
  _Bot? _botOf(Room room) {
    if (bridged?.madeBy(room.id) case final bridge?) {
      return (
        id: bridge.bot,
        service: bridged!.serviceOf(bridge),
        isConfirmed: true,
      );
    }
    for (final type in BridgeMark.types) {
      for (final event
          in room.states[type]?.values ?? const <StrippedStateEvent>[]) {
        final sender = event.senderId;
        // One that came with an invitation can name any sender.
        if (event is! Event || sender == userID) continue;
        final mark = BridgeMark.read(sender, event.content);
        if (mark?.bot == sender &&
            sender.domain == userID!.domain &&
            _isIn(room, sender) &&
            (room.states[EventTypes.RoomMember]?.keys ?? const <String>[]).any(
              (id) => id != sender && _isIn(room, id) && _hasNoDevice(id),
            )) {
          return (id: sender, service: null, isConfirmed: false);
        }
      }
    }
    return null;
  }

  /// The ID of the bot in [room], also of one that is not confirmed.
  String? bridgeBotIn(Room room) => _botOf(room)?.id;

  static bool _isIn(Room room, String user) => const {
    'join',
    'invite',
  }.contains(room.getState(EventTypes.RoomMember, user)?.content['membership']);

  Iterable<String> _othersIn(Room room) => room
      .getParticipants([Membership.join, Membership.invite])
      .map((user) => user.id as String)
      .where((id) => id != userID);

  bool _hasNoDevice(String user) =>
      user != userID && (_devicesOf(user)?.isEmpty ?? false);

  /// Null while they are not known.
  Iterable<DeviceKeys>? _devicesOf(String user) {
    final list = userDeviceKeys[user];
    return list == null || list.outdated && list.deviceKeys.isEmpty
        ? null
        : list.deviceKeys.values;
  }

  /// What is to be seen of how the bridge of [room] encrypts. [events] are the
  /// newest of the chat, newest first.
  BridgeCheck? checkBridge(Room room, List<Event> events) {
    final bot = _botOf(room);
    if (bot == null) return null;
    final isHere = _isIn(room, bot.id);
    final devices = isHere ? _devicesOf(bot.id) : const <DeviceKeys>[];
    final starter = room.getState(EventTypes.Encryption)?.senderId;
    bool isGhost(String user) => bot.isConfirmed
        ? bridged!.isGhostIn(room.id, user)
        : _hasNoDevice(user);
    final last = events
        .where(
          (event) =>
              (event.originalSource != null ||
                  newsTypes.contains(event.type) ||
                  event.type == EventTypes.Encrypted) &&
              isGhost(event.senderId),
        )
        .firstOrNull;
    return BridgeCheck(
      bot: personIn(room, bot.id),
      service: bot.service,
      trust:
          !isEncrypted(room) ||
              devices == null ||
              !isHere && !room.participantListComplete
          ? null
          : devices.any(isConfirmed)
          ? BridgeTrust.signed
          : devices.any(getsRoomKeys)
          ? BridgeTrust.compared
          : devices.isEmpty
          ? BridgeTrust.noDevice
          : BridgeTrust.unsigned,
      unsigned: [
        // A workplace device does not write to bots and compares none.
        for (final device
            in limits != null || devices == null
                ? const <DeviceKeys>[]
                : devices)
          if (device.isValid && !getsRoomKeys(device))
            BridgeDevice(device.deviceId!, device.ed25519Key!),
      ],
      encrypts: last == null
          ? null
          : last.originalSource != null || last.type == EventTypes.Encrypted,
      startsEncryption:
          starter != null && (starter == bot.id || isGhost(starter)),
      refusesOldKeys: bot.isConfirmed && oldKeys.isRefusedBy(bot.id),
    );
  }

  /// Whom a message would not reach that is written in [room] now, whose bridge
  /// is [bridge]. Null if that is not known.
  Unreached? unreachedIn(Room room, BridgeCheck? bridge) {
    if (!isEncrypted(room) || !room.participantListComplete) return null;
    final others = _othersIn(room).map(_devicesOf).toList();
    if (others.isEmpty || others.contains(null)) return null;
    if (!others.any((devices) => devices!.any(getsRoomKeys))) {
      return Unreached.everybody;
    }
    return bridge?.isDeaf ?? false ? Unreached.service : null;
  }

  /// Whom the own message [event] has not reached: whose devices did not get
  /// its key, or got it only from a later message on. What the server says does
  /// not count here.
  Unreached? unreachedOf(Event event) {
    final Event(:room, :originalSource) = event;
    if (event.senderId != userID || !event.status.isSent) return null;
    if (originalSource == null) {
      // Our own copy, until the server sends it back.
      return event.status.isSynced
          ? null
          : unreachedIn(room, checkBridge(room, const []));
    }
    final id = originalSource.content['session_id'];
    final session = id is String
        ? encryption?.keyManager.getInboundGroupSession(room.id, id)
        : null;
    // Another device of the user has written it, or the key is from the backup.
    // A workplace device takes none from there, and has shortened some itself.
    if (session == null ||
        session.senderKey != encryption?.identityKey ||
        session.forwardingCurve25519KeyChain.isNotEmpty ||
        limits == null &&
            !'${session.content['session_key']}'.startsWith('Ag')) {
      return null;
    }
    final RoomSummary(:mJoinedMemberCount, :mInvitedMemberCount) = room.summary;
    if ((mJoinedMemberCount ?? 0) + (mInvitedMemberCount ?? 0) < 2) return null;
    final from = <String, int>{
      for (final MapEntry(key: user, value: devices)
          in session.allowedAtIndex.entries)
        if (user != userID && devices.isNotEmpty)
          user: devices.values.reduce((a, b) => a < b ? a : b),
    };
    if (from.values.any((index) => index > 0)) {
      final place = _placeIn(session, event);
      if (place == null) return null;
      from.removeWhere((_, index) => index > place);
    }
    if (from.isEmpty) return Unreached.everybody;
    final bot = _botOf(room);
    return bot == null || from.containsKey(bot.id) ? null : Unreached.service;
  }

  /// Which message of [session] the [event] is.
  static int? _placeIn(SessionKey session, Event event) {
    for (final MapEntry(:key, :value) in session.indexes.entries) {
      if (value.startsWith('${event.eventId}|')) {
        return int.tryParse(key.replaceFirst('key-', ''));
      }
    }
    return null;
  }

  /// Everybody in [room] who cannot read along or has a new identity. Left out
  /// is only what [bridge] says itself, and whoever a confirmed bridge has made
  /// for a person at the service: they never have a device.
  List<RecipientIssue> issuesIn(Room room, BridgeCheck? bridge) => [
    if (changedIdentityOf(userID!) case final key?)
      RecipientIssue(userID!, RecipientProblem.identityChanged, identity: key),
    for (final user in _othersIn(room)) ?_issueWith(room, user, bridge),
  ];

  RecipientIssue? _issueWith(Room room, String user, BridgeCheck? bridge) {
    final person = personIn(room, user);
    RecipientIssue issue(RecipientProblem problem, {String? identity}) =>
        RecipientIssue(
          user,
          problem,
          name: person.name,
          mark: person.mark,
          pictureId: pictureIn(room, user),
          identity: identity,
        );
    if (changedIdentityOf(user) case final key?) {
      return issue(RecipientProblem.identityChanged, identity: key);
    }
    final devices = _devicesOf(user);
    if (devices == null) return null;
    if (user == bridge?.bot.id) {
      // An old device beside the one that reads is no news about a bridge that
      // the user knows.
      if (bridge!.isDeaf || bridge.service != null) return null;
    }
    if (devices.isEmpty) {
      return bridged?.isGhostIn(room.id, user) ?? false
          ? null
          : issue(RecipientProblem.noKeys);
    }
    return devices.every(getsRoomKeys)
        ? null
        : issue(
            devices.any(getsRoomKeys)
                ? RecipientProblem.someDevices
                : RecipientProblem.unconfirmedDevices,
          );
  }
}

typedef _Bot = ({String id, String? service, bool isConfirmed});
