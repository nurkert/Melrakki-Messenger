// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
// Not exported, but the source of the SDK's own random values.
// ignore: implementation_imports
import 'package:matrix/src/utils/crypto/crypto.dart' show secureRandomBytes;

import 'bridge_store.dart';
import 'links.dart' show isUserId;
import 'matrix_client.dart';
import 'quiet.dart';

/// What this account can learn about bots, and the encrypted place for those
/// that the user confirms. Knows no service, and writes to nobody: whatever it
/// sends to the server is a question.
final class MatrixBridges implements BridgeSources, BridgeRecords {
  MatrixBridges(this._signedIn, this._store);

  /// Fails while nobody is signed in.
  final MatrixClient Function() _signedIn;
  final BridgeStore _store;

  StreamController<BridgeNews>? _news;
  final _subscriptions = <StreamSubscription<void>>[];
  var _marks = <BridgeMark>[];

  /// The identities that the server has named of people of whom the SDK keeps
  /// no devices.
  final _named = <String, String>{};

  void attach(MatrixClient client) {
    detach();
    _news = StreamController.broadcast();
    _subscriptions
      ..add(client.onSync.stream.listen(_collect))
      ..add(
        client.onSyncStatus.stream
            // By then it knows the new identities as well.
            .where((update) => update.status == SyncStatus.finished)
            .listen((_) => _tell()),
      );
  }

  void detach() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _marks = [];
    _named.clear();
    unawaited(_news?.close());
    _news = null;
  }

  void _collect(SyncUpdate update) {
    for (final room in update.rooms?.join?.values ?? <JoinedRoomUpdate>[]) {
      for (final event in [...?room.state, ...?room.timeline?.events]) {
        if (event.stateKey != null && BridgeMark.types.contains(event.type)) {
          if (BridgeMark.read(event.senderId, event.content) case final mark?) {
            _marks.add(mark);
          }
        }
      }
    }
  }

  void _tell() {
    final marks = _marks;
    _marks = [];
    _news?.add(BridgeNews(marks));
  }

  @override
  Stream<BridgeNews> get news => _news?.stream ?? const Stream.empty();

  @override
  String get account => _signedIn().userID!;

  @override
  Future<List<MarkedRoom>> markedRooms() => quietly(() async {
    final client = _signedIn();
    final marks = await client.store.bridgeMarks.read();
    final others = await _othersIn(client, [
      for (final id in marks.keys)
        if (client.getRoomById(RoomId(id)) case final room?
            when room.membership == Membership.join)
          room,
    ]);
    return [
      for (final MapEntry(key: id, value: others) in others.entries)
        MarkedRoom(
          id: id,
          marks: marks[id]!,
          others: others,
          spaceName: switch (client.getRoomById(RoomId(id))) {
            final room? when room.isSpace => (
              room.getState(EventTypes.RoomName)?.senderId ?? '',
              room.name,
            ),
            _ => null,
          },
        ),
    ];
  });

  @override
  Future<Set<String>> privateContacts() => quietly(() async {
    final client = _signedIn();
    final others = await _othersIn(client, [
      for (final room in client.rooms)
        if (room.membership == Membership.join &&
            !room.isSpace &&
            room.summary.mJoinedMemberCount == 2)
          room,
    ]);
    return {
      for (final others in others.values)
        if (others?.length == 1) others!.single,
    };
  });

  /// In larger rooms hardly ever everybody is known.
  static const _fewPeople = 20;

  /// Everybody else in each of [rooms]. Null where those who are known here are
  /// not as many as the server counts.
  static Future<Map<String, Set<String>?>> _othersIn(
    MatrixClient client,
    List<Room> rooms,
  ) async {
    int? count(Room room) => switch (room.summary) {
      RoomSummary(:final mJoinedMemberCount?, :final mInvitedMemberCount) =>
        mJoinedMemberCount + (mInvitedMemberCount ?? 0) - 1,
      _ => null,
    };
    final known = await client.store.bridgeMarks.people([
      for (final room in rooms)
        if ((count(room) ?? _fewPeople) < _fewPeople) room.id,
    ]);
    return {
      for (final room in rooms)
        room.id: switch ({
          // A room without a name is called after up to five of them.
          ...?room.summary.mHeroes,
          ...?known[room.id],
        }..remove(client.userID)) {
          final others when others.length == count(room) => others,
          _ => null,
        },
    };
  }

  @override
  Future<BotProfileAnswer> profileOf(String user) => quietly(() async {
    final client = _signedIn();
    if (!isUserId(user)) return const BotProfileAnswer(Existence.unknown);
    try {
      final profile = await client.ask(
        'v3/profile/${Uri.encodeComponent(user)}',
      );
      return BotProfileAnswer(
        Existence.there,
        name: switch (profile['displayname']) {
          final String name => name,
          _ => null,
        },
      );
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) {
        return BotProfileAnswer(Existence.limited, wait: waitOf(e));
      }
      // Another server may say no more than that it does not want to.
      final isOwn = UserId(user).domain == client.userID!.domain;
      return BotProfileAnswer(
        isOwn && reasonOf(e) == RefusalReason.notFound
            ? Existence.missing
            : Existence.unknown,
      );
    }
  });

  @override
  Future<NameState> nameState(String name) => quietly(() async {
    try {
      final answer = await _signedIn().ask(
        'v3/register/available',
        query: {'username': name},
      );
      return answer['available'] == true ? NameState.free : NameState.unknown;
    } on MatrixException catch (e) {
      return switch (e.errcode) {
        'M_EXCLUSIVE' => NameState.reserved,
        'M_USER_IN_USE' => NameState.ordinary,
        'M_FORBIDDEN' || 'M_UNRECOGNIZED' => NameState.refused,
        'M_LIMIT_EXCEEDED' => NameState.limited,
        _ => NameState.unknown,
      };
    }
  });

  @override
  Future<Map<String, BotIdentity>> askIdentities(Set<String> users) =>
      quietly(() async {
        final client = _signedIn();
        final asked = users.where(isUserId).toSet();
        if (asked.isEmpty) return const {};
        final answer = await client.queryKeys({
          for (final user in asked) user: [],
        }, timeout: 8000);
        final result = <String, BotIdentity>{};
        for (final user in asked) {
          // Without this it says nothing about them.
          if (answer.deviceKeys?[user] == null) continue;
          final key = answer.masterKeys?[user]?.publicKey;
          result[user] = _identity(client, user, key);
          if (key == null) {
            _named.remove(user);
          } else {
            _named[user] = key;
          }
        }
        // What the SDK knows would contradict it until the next sync.
        final old = {
          for (final MapEntry(key: user, value: now) in result.entries)
            if (client.userDeviceKeys[user] case final list?
                when list.masterKey?.publicKey != now.key)
              user,
        };
        if (old.isNotEmpty) {
          for (final user in old) {
            client.userDeviceKeys[user]?.outdated = true;
          }
          await client.updateUserDeviceKeys();
        }
        return result;
      });

  static BotIdentity _identity(MatrixClient client, String user, String? key) {
    final known = client.trust.identityOf(user);
    return BotIdentity(key, isChanged: known != null && known != key);
  }

  @override
  BotIdentity? identityOf(String user) {
    final client = _signedIn();
    final now = client.userDeviceKeys[user]?.masterKey?.publicKey;
    return now == null ? null : _identity(client, user, now);
  }

  @override
  Future<void> acceptIdentity(String user, String identity) =>
      quietly(() async {
        final client = _signedIn();
        final now =
            client.userDeviceKeys[user]?.masterKey?.publicKey ?? _named[user];
        // The own one needs a proof, which a click is not.
        if (user == client.userID) {
          throw const AccountException(AccountFailure.wrongState);
        }
        if (now != identity) {
          throw const AccountException(AccountFailure.identityChanged);
        }
        if (client.trust.identityOf(user) == identity) return;
        await client.renewKeysWith(user);
        await client.trust.confirm(user, identity);
      });

  @override
  String newBridgeId() => base64UrlEncodeNoPadding(secureRandomBytes(16));

  @override
  Future<List<StoredBridge>> readBridges() =>
      quietly(() => _store.of(_signedIn().userID!));

  @override
  Future<void> writeBridges(List<StoredBridge> saved, {String? removed}) =>
      quietly(() {
        final client = _signedIn();
        return _store.write(
          client.userID!,
          client.deviceID!,
          saved,
          removed: removed,
          isForGood: client.limits != null,
        );
      });
}
