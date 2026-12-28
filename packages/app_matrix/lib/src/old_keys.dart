// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:matrix/encryption/key_manager.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';
import 'quiet.dart';

/// Looks for the keys of old messages that cannot be read here.
///
/// The SDK asks the backup once for each key, and never learns that another
/// device has added it since. So the backup is asked again now and then. After
/// it the bridge of a chat is asked, if the user has confirmed it: it still has
/// the keys of what it brought, and gives them to whom its settings allow it.
///
/// One question at a time, and the first "no" ends them for a while. A key that
/// comes this way was passed on, so it never shows who wrote a message.
final class OldKeys {
  OldKeys(
    this._client, {
    this.pause = const Duration(seconds: 1),
    this.answerWithin = const Duration(seconds: 30),
    this.backupAgain = const Duration(minutes: 10),
  });

  final MatrixClient _client;

  /// Between two questions to a bridge.
  final Duration pause;
  final Duration answerWithin;

  /// Before the backup is asked again for a chat that stays open. For one that
  /// somebody has just opened it is a tenth of that.
  final Duration backupAgain;

  /// For a bridge that has said no. Somebody may change its settings.
  static const _afterNo = Duration(hours: 1);

  /// A server may tell the SDK to wait for years.
  static const _longest = Duration(minutes: 2);

  /// Messages have many keys, but a bridge uses one for up to a hundred.
  static const _mostAtOnce = 20;

  /// So many for each bridge until the app starts again.
  static const mostAsked = 60;

  static const _withheld = {
    'm.room_key.withheld',
    'org.matrix.room_key.withheld',
  };

  final _clock = Stopwatch()..start();
  final _looked = <String, Duration>{};

  /// When the backup was last asked for a key, by its ID.
  final _backedUp = <String, Duration>{};
  final _bots = <String, _Bot>{};
  Completer<void>? _running;

  /// Whether [bot] gives old keys only to people with more rights at the bridge.
  bool isRefusedBy(String bot) => _bots[bot]?.isRefused ?? false;

  /// Looks for what opens the locked ones of [events], the newest first. Ends
  /// once [isWanted] is false. Completes with whether anything was asked.
  Future<bool> look(
    Room room,
    List<Event> events, {
    required bool Function() isWanted,
    bool isOpening = false,
  }) async {
    // A workplace device takes no old keys. Before the user has confirmed this
    // one, there is no backup for it, and a bridge would refuse.
    if (_client.limits != null || !_client.isOwnProven) return false;
    // A chat that somebody opens has its turn after the one before.
    while (isOpening && _running != null) {
      await _running!.future;
    }
    if (_running != null || !isWanted()) return false;
    final last = _looked[room.id];
    final isDue =
        last == null ||
        _clock.elapsed - last > (isOpening ? backupAgain ~/ 10 : backupAgain);
    final bridge = _bridgeOf(room);
    if (!isDue && bridge == null) return false;
    final locked = _lockedIn(events);
    if (locked.isEmpty) return false;
    final running = _running = Completer<void>();
    var hasAsked = false;
    final found = <String>{};
    final keys = room.onSessionKeyReceived.stream.listen(found.add);
    try {
      if (isDue) {
        hasAsked = true;
        _looked[room.id] = _clock.elapsed;
        try {
          await _askBackup(room, locked, isWanted).timeout(_longest);
        } on MatrixException {
          // There is none, or the server wants to be left alone.
        }
      }
      if (bridge != null) {
        hasAsked =
            await _askBridge(room, bridge.bot, locked, found, isWanted) ||
            hasAsked;
      }
    } catch (_) {
      // Offline, closed meanwhile, or the server lets everybody wait.
    } finally {
      _running = null;
      running.complete();
      unawaited(keys.cancel());
    }
    return hasAsked;
  }

  static List<_Locked> _lockedIn(List<Event> events) {
    final known = <String>{};
    return [
      for (final event in events)
        if (event.type == EventTypes.Encrypted && !event.redacted)
          if (event.content['session_id'] case final String id
              when known.add(id))
            (
              id: id,
              sender: event.senderId,
              senderKey: event.content.tryGet<String>('sender_key'),
            ),
    ];
  }

  /// The SDK asks for a key once more only if it knows that the backup has
  /// changed, and it does not look for that by itself. Each has its turn: those
  /// that are not there would otherwise stand before all others for ever.
  Future<void> _askBackup(
    Room room,
    List<_Locked> locked,
    bool Function() isWanted,
  ) async {
    final keys = _client.encryption!.keyManager;
    if (!await keys.isCached()) return;
    await keys.getRoomKeysBackupInfo(false);
    final next =
        [
          for (final (i, one) in locked.indexed)
            (one: one, i: i, last: _backedUp[one.id] ?? Duration.zero),
        ]..sort(
          (a, b) => switch (a.last.compareTo(b.last)) {
            0 => a.i - b.i,
            final order => order,
          },
        );
    for (final (:one, i: _, last: _) in next.take(_mostAtOnce)) {
      if (!isWanted()) return;
      _backedUp[one.id] = _clock.elapsed;
      await keys.maybeAutoRequest(
        room,
        one.id,
        one.senderKey,
        awaitRequest: true,
      );
    }
  }

  /// The bot that may be asked now, with its devices that are signed or were
  /// compared. No other could be told from one that the server has added.
  ({String bot, List<DeviceKeys> devices})? _bridgeOf(Room room) {
    final bot = _client.bridged?.madeBy(room.id)?.bot;
    if (bot == null || !_client.isOwnProven) return null;
    final now = _bots[bot] ??= _Bot();
    if (_clock.elapsed < now.restsUntil || now.asked.length >= mostAsked) {
      return null;
    }
    final devices = [
      ...?_client.userDeviceKeys[bot]?.deviceKeys.values.where(
        _client.getsRoomKeys,
      ),
    ];
    return devices.isEmpty ? null : (bot: bot, devices: devices);
  }

  /// Completes with whether it was asked anything.
  Future<bool> _askBridge(
    Room room,
    String bot,
    List<_Locked> locked,
    Set<String> found,
    bool Function() isWanted,
  ) async {
    final now = _bots[bot]!;
    var asked = 0;
    for (final (:id, :sender, :senderKey) in locked) {
      if (found.contains(id)) continue;
      // What a stranger in the chat has written is not the bridge's to give.
      if (sender != bot &&
          sender != _client.userID &&
          !_client.bridged!.isGhostIn(room.id, sender)) {
        continue;
      }
      // It opens the later messages of this key, and shows who wrote them. One
      // that was passed on would take its place and shows that no more.
      if (_isStraight(room, id)) continue;
      if (now.asked.contains('${room.id}|$id')) continue;
      if (asked == _mostAtOnce) break;
      if (asked > 0) await Future<void>.delayed(pause);
      // Meanwhile the user may have stopped it, or its device has changed.
      final bridge = isWanted() ? _bridgeOf(room) : null;
      if (bridge?.bot != bot) break;
      final devices = bridge!.devices;
      asked++;
      now.asked.add('${room.id}|$id');
      switch (await _ask(room, id, senderKey, bot, devices)) {
        case _Answer.key:
          now
            ..failures = 0
            ..isRefused = false;
        case _Answer.unknown:
          break;
        case final answer:
          now
            ..asked.remove('${room.id}|$id')
            ..isRefused = answer == _Answer.refused
            ..restsUntil =
                _clock.elapsed +
                (answer == _Answer.refused
                    ? _afterNo
                    : waitAfter(++now.failures + 4));
          return true;
      }
    }
    return asked > 0;
  }

  bool _isStraight(Room room, String id) =>
      '${_client.encryption?.keyManager.getInboundGroupSession(room.id, id)?.content['session_key']}'
          .startsWith('Ag');

  /// The SDK can only ask everybody in a chat. So the question is sent here, and
  /// noted there as its own: it checks who answers, and opens the key.
  Future<_Answer> _ask(
    Room room,
    String id,
    String? senderKey,
    String bot,
    List<DeviceKeys> devices,
  ) async {
    final requests = _client.encryption!.keyManager.outgoingShareRequests;
    final request = _client.generateUniqueTransactionId();
    final answer = Completer<_Answer>();
    void end(_Answer how) => answer.isCompleted ? null : answer.complete(how);
    final keys = room.onSessionKeyReceived.stream
        .where((session) => session == id)
        .listen((_) => end(_Answer.key));
    final words = _client.onToDeviceEvent.stream
        .where(
          (event) =>
              _withheld.contains(event.type) &&
              event.senderId == bot &&
              event.content['room_id'] == room.id &&
              event.content['session_id'] == id,
        )
        .listen(
          (event) => end(switch (event.content['code']) {
            'm.unavailable' => _Answer.unknown,
            'm.unauthorised' => _Answer.refused,
            // Such as that it does not know yet that this device is confirmed.
            _ => _Answer.later,
          }),
        );
    requests[request] = KeyManagerKeyShareRequest(
      requestId: request,
      devices: [...devices],
      room: room,
      sessionId: id,
    );
    try {
      await _client.sendToDevice(EventTypes.RoomKeyRequest, request, {
        bot: {
          for (final device in devices)
            device.deviceId!: {
              'action': 'request',
              'request_id': request,
              'requesting_device_id': _client.deviceID,
              'body': {
                'algorithm': AlgorithmTypes.megolmV1AesSha2,
                'room_id': room.id,
                'session_id': id,
                'sender_key': ?senderKey,
              },
            },
        },
      });
      return await answer.future.timeout(
        answerWithin,
        onTimeout: () => _Answer.later,
      );
    } catch (_) {
      return _Answer.later;
    } finally {
      unawaited(keys.cancel());
      unawaited(words.cancel());
      // Whoever answers later is not listened to: by then the bridge may be
      // stopped. It is asked again.
      requests.remove(request);
    }
  }
}

typedef _Locked = ({String id, String sender, String? senderKey});

enum _Answer {
  key,

  /// The bridge does not have it. It may have others.
  unknown,
  refused,

  /// No answer, or none that says anything about the next question.
  later,
}

final class _Bot {
  /// Chats and keys that nobody has to ask for again.
  final asked = <String>{};
  var restsUntil = Duration.zero;
  var failures = 0;
  var isRefused = false;
}
