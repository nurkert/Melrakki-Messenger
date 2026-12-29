// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart'
    show AccountException, AccountFailure, Protection;
import 'package:http/http.dart' show AbortableRequest;
import 'package:matrix/matrix.dart';

import 'bot_chat_sweep.dart';
import 'matrix_client.dart';
import 'quiet.dart';

/// Who is in a chat, as the server says it. Null in place of anything odd.
typedef BotChatPeople = ({Set<String> joined, Set<String> invited});

Future<BotChatPeople?> peopleIn(MatrixClient client, String chatId) async {
  final events = await client
      .getMembersByRoom(RoomId(chatId))
      .timeout(MatrixBotRoom.askLimit);
  if (events == null) return null;
  final people = (joined: <String>{}, invited: <String>{});
  for (final event in events) {
    final (user, membership) = (event.stateKey, event.content['membership']);
    if (user == null || membership is! String) return null;
    if (membership == 'join') people.joined.add(user);
    if (membership == 'invite') people.invited.add(user);
  }
  return people;
}

/// How a line fared. Exceptions of this package would lose their kind on the
/// way out of the quiet zone.
sealed class _Sent {
  const _Sent();
}

final class _Named extends _Sent {
  const _Named(this.id);
  final String id;
}

final class _NotWanted extends _Sent {
  const _NotWanted();
}

final class _Unknown extends _Sent {
  const _Unknown();
}

final class _Failed extends _Sent {
  const _Failed(this.reason);
  final FailReason reason;
}

/// One message of the bot, in the place where the chat has it.
typedef _Heard = ({int place, Event event});

/// The chat with one bot, past the queues of the SDK and our own: a line goes
/// out now or never.
final class MatrixBotRoom implements BotRoom {
  MatrixBotRoom(
    this._client,
    this._room,
    this._sweep, {
    required this._isComplaint,
    this.people = const {},
    this._onLeaving,
  });

  final MatrixClient _client;
  final Room _room;
  final BotChatSweep _sweep;

  /// Whether a message says that the bot cannot read or does not trust what
  /// was sent. Those come unencrypted, since the bot has no other way. Anything
  /// else that comes so into an encrypted chat could be from anybody who runs
  /// a server on the way.
  final bool Function(BotMessage message) _isComplaint;

  /// How long the server may take to say who is in the chat.
  static const askLimit = Duration(seconds: 10);

  /// How long it may take to confirm a line. A talk waits a little longer.
  static const _sendLimit = Duration(seconds: 20);

  /// How often a line is encrypted anew because something has changed.
  static const _mostTries = 4;

  String get chatId => _room.id;
  String get bot => _sweep.bot;

  /// Who has to be there beside the user and the bot, in the room of a group.
  /// Exactly they are taken into it, so a line leaves only then. What happens
  /// after that is the work of the bridge.
  final Set<String> people;

  /// Told before a line can leave.
  final Future<void> Function()? _onLeaving;
  var _hasLeft = false;

  /// A chat with a bot has no such end: there a stranger always ends the talk.
  bool get _isDone => people.isNotEmpty && _hasLeft;

  /// The lines of the user and the answers of the bot in the room of a group.
  final talk = <String>{};

  late final _events = StreamController<BotRoomEvent>(
    sync: true,
    onCancel: close,
  );
  final _ended = Completer<void>();

  /// Why nothing goes out any more.
  FailReason? _reason;
  bool get isOver => _reason != null;
  bool get isUnsafe => _reason == FailReason.chatNotSafe;

  /// Somebody else who is in the chat or was invited.
  final strangers = <String>{};

  // What the bot says

  final _waiting = <_Heard>[];

  /// The places of messages whose key has not come yet.
  final _locked = <String, int>{};
  int _places = 0;
  int _lastPlace = 0;

  /// Whether the devices of the bot are known as of the last message.
  bool _isRead = true;
  final _spoken = Completer<BotMessage?>();

  /// Whether a readable message was left out, see [BotChatOpened].
  bool hasReadable = false;

  /// Completes once the bot has said anything, with it if it could be read.
  Future<BotMessage?> get firstMessage => _spoken.future;

  @override
  Stream<BotRoomEvent> get events => _events.stream;

  @override
  SecretTrail get secretTrail => _client.isEncrypted(_room)
      ? SecretTrail.encryptedChat
      : SecretTrail.readableChat;

  /// Something new in the chat, in its order. [isOld] is what a sync has left
  /// out and stands above what is known.
  void onEvent(Event event, {bool isOld = false}) {
    if (isOver) return;
    if (event.type == EventTypes.RoomMember) return _onMember(event);
    if (event.stateKey == '' && isOpen(event.type, event.content)) {
      return _end(FailReason.chatNotSafe);
    }
    if (event.senderId != bot || event.stateKey != null) return;
    if (event.type == EventTypes.Encrypted) {
      _locked[event.eventId] = isOld ? 0 : ++_places;
      _sweep.onUnreadable(event.eventId);
      if (!_spoken.isCompleted) _spoken.complete(null);
      return;
    }
    _waiting.add((place: isOld ? 0 : ++_places, event: event));
    if (event.originalSource != null) _isRead = false;
    _handOut();
  }

  /// The key of a message has come.
  void onOpened(Event event) {
    final place = _locked.remove(event.eventId);
    if (place == null || isOver) return;
    _waiting.add((place: place, event: event));
    _isRead = false;
    _handOut();
  }

  /// A sync is read as a whole: the devices of the bot are known now.
  void onRead() {
    _isRead = true;
    _handOut();
  }

  void _handOut() {
    while (_waiting.isNotEmpty) {
      final (:place, :event) = _waiting.first;
      final isCertain = _isFromBot(event);
      if (!isCertain && !_isRead && event.originalSource != null) return;
      _waiting.removeAt(0);
      if (event.type == EventTypes.Redaction) {
        final id = event.redacts;
        if (id != null) _tell(BotDeleted(id));
        continue;
      }
      final message = BotMessage.fromContent(event.content);
      if (!isCertain &&
          (event.originalSource != null || !_isComplaint(message))) {
        // Whoever it is from, nobody will look at it. Reactions are never
        // encrypted, so they say nothing about the bot.
        if (event.type == EventTypes.Message) hasReadable = true;
        _sweep.onUnreadable(event.eventId);
        continue;
      }
      _sweep.onReadable(event.eventId);
      if (!_spoken.isCompleted) _spoken.complete(isCertain ? message : null);
      if (!_events.hasListener) continue;
      final isLate = place < _lastPlace;
      if (!isLate) _lastPlace = place;
      if (people.isNotEmpty) talk.add(event.eventId);
      _tell(
        BotSaid(
          event.eventId,
          message,
          isOutOfOrder: isLate,
          isUnproven: !isCertain,
        ),
      );
    }
  }

  void _tell(BotRoomEvent event) {
    if (_events.hasListener && !isOver) _events.add(event);
  }

  /// Whether a device that is known as the bot's has encrypted [event]. In a
  /// readable chat the word of the server is all there is.
  bool _isFromBot(Event event) {
    // The server checks who may delete.
    if (event.type == EventTypes.Redaction) return true;
    final source = event.originalSource;
    if (source == null) return !_client.isEncrypted(_room);
    if (_client.protectionOf(event) == Protection.confirmed) return true;
    final session = source.content['session_id'];
    if (session is! String) return false;
    final sender = _client.encryption?.keyManager
        .getInboundGroupSession(RoomId(_room.id), session)
        ?.senderKey;
    return _client.userDeviceKeys[bot]?.deviceKeys.values.any(
          (device) =>
              device.curve25519Key == sender &&
              _client.isCheckedByHand(device, bot),
        ) ??
        false;
  }

  // Who is there

  void _onMember(Event event) {
    final user = event.stateKey;
    final isThere = const {
      'join',
      'invite',
    }.contains(event.content['membership']);
    if (user == null || user == _client.userID) return;
    if (user == bot) {
      if (event.content['membership'] != 'join' && _hasBot) {
        _end(FailReason.unreachable);
      }
      if (event.content['membership'] == 'join') _hasBot = true;
    } else if (isThere && !people.contains(user) && !_isDone) {
      strangers.add(user);
      _end(FailReason.chatNotSafe);
    }
  }

  bool _hasBot = false;

  /// Whether this state of a chat lets others in or read along who were not
  /// invited.
  static bool isOpen(String type, Map<String, Object?> content) =>
      switch (type) {
        EventTypes.RoomJoinRules => content['join_rule'] != 'invite',
        EventTypes.HistoryVisibility =>
          content['history_visibility'] == 'world_readable',
        _ => false,
      };

  /// Whether [found] are the user, the bot and [people], and nobody else is
  /// invited.
  bool isSafe(BotChatPeople? found) {
    if (found == null) return false;
    final (:joined, :invited) = found;
    final others = {...joined, ...invited}..removeAll({bot, _client.userID});
    strangers.addAll(others.difference(people));
    if (joined.contains(bot)) _hasBot = true;
    return others.length == people.length &&
        others.containsAll(people) &&
        invited.every(people.contains) &&
        joined.containsAll({bot, _client.userID});
  }

  /// Nothing goes out any more and nothing is handed out. What the bot says
  /// from now on is deleted if it can hold a secret.
  void _end(FailReason reason) {
    if (isOver) return;
    _reason = reason;
    _ended.complete();
    if (!_spoken.isCompleted) _spoken.complete(null);
    _waiting.clear();
    _locked.clear();
    // Later, so that a line that is refused for this says why.
    Timer.run(() {
      // Whoever listens says first what of it has to go.
      unawaited(_events.close());
      _sweep.takeOver();
    });
  }

  void close() => _end(FailReason.unreachable);

  // Sending

  Future<void> _turn = Future.value();

  @override
  Future<String?> send(
    Secret line, {
    required bool mustVanish,
    required bool mayBeReadable,
    required bool Function() isWanted,
  }) async {
    // What it does belongs to whoever asks, not to the quiet zone.
    final ask = Zone.current.bindCallback(isWanted);
    final result = _turn.then(
      (_) => quietly<_Sent>(
        () => _send(
          line,
          mustVanish: mustVanish,
          mayBeReadable: mayBeReadable,
          isWanted: ask,
        ),
      ),
    );
    _turn = result.then<void>((_) {}, onError: (_) {});
    final _Sent sent;
    try {
      sent = await result;
    } on AccountException {
      // Everything after the line has left has an answer of its own.
      throw const BridgeFailure(FailReason.unreachable);
    }
    return switch (sent) {
      _Named(:final id) => _said(id),
      _NotWanted() => null,
      _Unknown() => throw const SendingUnknown(),
      _Failed(:final reason) => throw BridgeFailure(reason),
    };
  }

  String _said(String id) {
    if (people.isNotEmpty) talk.add(id);
    return id;
  }

  bool _isAllowed({required bool mustVanish, required bool mayBeReadable}) =>
      !mustVanish || mayBeReadable || _client.isEncrypted(_room);

  Future<_Sent> _send(
    Secret line, {
    required bool mustVanish,
    required bool mayBeReadable,
    required bool Function() isWanted,
  }) async {
    for (var i = 0; i < _mostTries; i++) {
      if (_reason case final reason?) return _Failed(reason);
      if (!_isAllowed(mustVanish: mustVanish, mayBeReadable: mayBeReadable)) {
        return const _Failed(FailReason.chatNotSafe);
      }
      final isEncrypted = _client.isEncrypted(_room);
      final readers = _readers();
      if (isEncrypted && !readers.any((key) => key.startsWith('$bot '))) {
        await _client.updateUserDeviceKeys(additionalUsers: {bot});
        if (!_readers().any((key) => key.startsWith('$bot '))) {
          return const _Failed(FailReason.notReadable);
        }
        continue;
      }
      final content = {'msgtype': 'm.text', 'body': line.use((text) => text)};
      final SealedMessage message = isEncrypted
          ? (
              type: EventTypes.Encrypted,
              content: await _encrypted(content, readers),
            )
          : (type: EventTypes.Message, content: content);
      _client.requireSealed(_room, message);
      final transaction = _client.generateUniqueTransactionId();
      final note = mustVanish
          ? _sweep.noteLine(
              transaction,
              BotChatSweep.sealOf(message.content['ciphertext']),
            )
          : null;
      _Sent? result;
      try {
        // The guard as well: a kill after the line would lose both. It counts
        // for every line, since the answer to a mere command can be a code.
        await _sweep.written;
        await _onLeaving?.call();
        // It must not have to be renewed with the line already on its way.
        final soon = DateTime.now().add(_sendLimit * 2);
        if (_client.accessTokenExpiresAt?.isBefore(soon) ?? false) {
          await _client.refreshAccessToken();
        }
        final people = await peopleIn(_client, chatId);
        final ended = Completer<void>();
        final request = AbortableRequest(
          'PUT',
          _client.baseUri!.resolve(
            '_matrix/client/v3/rooms/${Uri.encodeComponent(chatId)}/send/'
            '${message.type}/${Uri.encodeComponent(transaction)}',
          ),
          abortTrigger: ended.future,
        );
        request
          ..headers['authorization'] = 'Bearer ${_client.bearerToken!}'
          ..headers['content-type'] = 'application/json'
          ..bodyBytes = utf8.encode(jsonEncode(message.content));
        await _everythingRead();

        // From here to the request there is no wait.
        _isRead = true;
        _handOut(); // 1
        if (!isSafe(people)) _end(FailReason.chatNotSafe); // 2
        if (_reason case final reason?) return result = _Failed(reason);
        if (!_isAllowed(mustVanish: mustVanish, mayBeReadable: mayBeReadable)) {
          return result = const _Failed(FailReason.chatNotSafe); // 3
        }
        if (_client.hasChangedIdentity(_room)) {
          return result = const _Failed(FailReason.notConfirmed);
        }
        if (isEncrypted != _client.isEncrypted(_room) ||
            isEncrypted && !_isSame(readers, _readers())) {
          continue; // somebody has the key who may not have it any more
        }
        if (!isWanted()) return result = const _NotWanted(); // 4
        _hasLeft = true;
        return result = await _put(request, ended);
      } finally {
        if (note != null) {
          switch (result) {
            case _Named(:final id):
              _sweep.lineSent(note, id);
            case _Unknown():
              _sweep.lineUnknown(note);
            case _NotWanted() || _Failed() || null:
              _sweep.lineNotSent(note);
          }
        }
      }
    }
    return const _Failed(FailReason.unreachable);
  }

  /// Sends now. Knows of every end whether the server can have the line.
  Future<_Sent> _put(AbortableRequest request, Completer<void> ended) async {
    Future<_Sent> put() async {
      final response = await _client.sendAtOnce(request);
      final body = await response.stream.toBytes();
      final status = response.statusCode;
      if (status == 200) {
        final json = jsonDecode(utf8.decode(body));
        if (json case {'event_id': final String id}
            when BotChatSweep.isServerId(id)) {
          return _Named(id);
        }
        return const _Unknown();
      }
      // Only what the homeserver says itself is a refusal.
      final json = jsonDecode(utf8.decode(body));
      final isRefusal =
          status >= 400 &&
          status < 500 &&
          json is Map &&
          json['errcode'] != null;
      return isRefusal
          ? const _Failed(FailReason.unreachable)
          : const _Unknown();
    }

    try {
      return await Future.any([
        put(),
        // Whatever is below may not know how to give up.
        Future.any([Future<void>.delayed(_sendLimit), _ended.future])
            .then((_) => const _Unknown()),
      ]);
    } catch (problem) {
      return _canHaveLeft(problem)
          ? const _Unknown()
          : const _Failed(FailReason.unreachable);
    } finally {
      if (!ended.isCompleted) ended.complete();
    }
  }

  /// Only what certainly happened before the first byte counts as not sent.
  /// That a host cannot be reached is said of an open connection as well.
  static bool _canHaveLeft(Object problem) => switch (problem) {
    AccountException() || HandshakeException() => false,
    SocketException(:final osError, :final message) =>
      !message.startsWith('Failed host lookup') &&
          osError?.errorCode != _refused,
    _ => true,
  };

  static final _refused = switch (Platform.operatingSystem) {
    'macos' || 'ios' => 61,
    'windows' => 10061,
    _ => 111,
  };

  /// Waits until everything that the server has told until now was handed on.
  /// Fails if that takes too long.
  Future<void> _everythingRead() async {
    final watch = Stopwatch()..start();
    // A new turn of the event loop: what was on its way in this one is there.
    await Future<void>.delayed(Duration.zero);
    while (_client.hasUnreadNews && !isOver) {
      if (watch.elapsed > askLimit) throw TimeoutException(null);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  // Keys

  /// The devices that the key of our lines belongs to had last, and which key
  /// that was.
  Set<String>? _keyedFor;
  String? _sharedByHand;

  static bool _isSame(Set<String> one, Set<String> other) =>
      one.length == other.length && one.containsAll(other);

  Iterable<DeviceKeys> get _devices => [
    for (final user in [_client.userID, bot])
      ...?_client.userDeviceKeys[user]?.deviceKeys.values,
  ];

  /// Who may read our lines now, each with its key.
  Set<String> _readers() => {
    for (final device in _devices)
      if (_client.mayReadBotChat(device, bot))
        '${device.userId} ${device.deviceId} ${device.ed25519Key} '
            '${device.curve25519Key}',
  };

  /// Encrypts [content] with a key that [readers] have and nobody else. The SDK
  /// makes and shares it, see [MatrixClient.sendToDeviceEncrypted].
  Future<Map<String, Object?>> _encrypted(
    Map<String, Object?> content,
    Set<String> readers,
  ) async {
    final id = RoomId(_room.id);
    final keys = _client.encryption!.keyManager;
    final had = _keyedFor;
    if (had == null || !_isSame(had, readers)) {
      // One from before can be with others.
      _keyedFor = null;
      await dropWritingKey(_client, id);
    }
    for (var i = 0; i < _mostTries; i++) {
      await keys.prepareOutboundGroupSession(id);
      final key = keys.getOutboundGroupSession(id)!.outboundGroupSession!;
      if (_sharedByHand != key.sessionId) {
        // The SDK leaves out devices that are not signed.
        final byHand = [
          for (final device in _devices)
            if (device.userId == bot &&
                !device.encryptToDevice &&
                _client.mayReadBotChat(device, bot))
              device,
        ];
        if (byHand.isNotEmpty) {
          await _client.sendToDeviceEncrypted(byHand, EventTypes.RoomKey, {
            'algorithm': AlgorithmTypes.megolmV1AesSha2,
            'room_id': _room.id,
            'session_id': key.sessionId,
            'session_key': key.sessionKey,
          });
        }
        _sharedByHand = key.sessionId;
      }
      final sealed = await _client.encryption!.encryptGroupMessagePayload(id, {
        ...content,
      });
      // The key can have been changed meanwhile.
      if (sealed['session_id'] == _sharedByHand) {
        _keyedFor = readers;
        return sealed;
      }
    }
    throw const AccountException(AccountFailure.unexpected);
  }

  // What has to go

  @override
  void guard() => _sweep.guard();

  @override
  void release() => _sweep.release();

  @override
  void noteForDeletion(String id) => _sweep.noteForDeletion(id);

  @override
  void delete(String id) => _sweep.delete(id);

  @override
  Stream<Leftovers> get leftovers => _sweep.leftovers;
}

/// The next message in the chat gets a new key.
Future<void> dropWritingKey(MatrixClient client, RoomId id) async {
  final keys = client.encryption!.keyManager;
  await keys.loadOutboundGroupSession(id);
  await keys.clearOrUseOutboundGroupSession(id, wipe: true);
}
