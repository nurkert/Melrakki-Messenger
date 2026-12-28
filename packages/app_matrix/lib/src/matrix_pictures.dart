// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_client.dart';
import 'matrix_settings.dart' show PreparePicture;
import 'media_types.dart';
import 'message_index.dart' show nameFrom;
import 'picture_shelf.dart';
import 'quiet.dart';

typedef _Key = (String pictureId, ProfileSize size);

/// The pictures of people and chats of one account, see [ProfilePictures].
final class MatrixPictures implements ProfilePictures {
  MatrixPictures(
    this._shelf,
    this._drawAgain, {
    this._patience = const Duration(seconds: 30),
    this._pauses = standardPauses,
  });

  /// So few at once, that messages and files do not wait for faces.
  static const _atOnce = 4;

  /// A small picture of an honest server has some ten KB.
  static const _most = 2 * 1000 * 1000;

  /// Of one that somebody looks at in large.
  static const _mostLarge = 10 * 1000 * 1000;

  /// What is remembered of failures. Addresses come from strangers, and there
  /// can be any number.
  static const _mostFailed = 2000;

  static const standardPauses = [
    Duration(seconds: 20),
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(hours: 1),
    Duration(hours: 6),
  ];

  final PictureShelf _shelf;
  final PreparePicture? _drawAgain;
  final Duration _patience;
  final List<Duration> _pauses;

  MatrixClient? _client;
  final _wishes = <_Key, _Wish>{};

  /// Those that wait for their turn. The last wish is where somebody looks.
  final _waiting = <_Wish>[];
  final _failed = <_Key, _Failure>{};
  var _running = 0;

  /// The server has asked for a pause.
  Timer? _pause;

  Person? _me;

  /// Counts the changes of the picture that were begun or done here.
  var _changes = 0;

  /// When a chat has last said something about [me].
  DateTime? _meSince;
  final _meUpdates = StreamController<Person?>.broadcast();
  StreamSubscription<void>? _syncs;

  @override
  Person? get me => _me;

  @override
  Stream<Person?> get meUpdates => _meUpdates.stream;

  void attach(MatrixClient client) {
    _client = client;
    _syncs = client.onSync.stream.listen(_onSync);
    final own = client.userID!;
    MatrixEvent? newest;
    for (final room in client.rooms) {
      final event = room.getState(EventTypes.RoomMember, own);
      if (room.membership == Membership.join &&
          event is MatrixEvent &&
          (newest?.originServerTs.isBefore(event.originServerTs) ?? true)) {
        newest = event;
      }
    }
    _meSince = newest?.originServerTs;
    _setMe(
      Person(
        own,
        nameFrom(newest?.content['displayname'], own),
        pictureId: mediaAddress(newest?.content['avatar_url'])?.toString(),
      ),
    );
    for (final wish in _wishes.values) {
      _enqueue(wish);
    }
  }

  void detach() {
    _client = null;
    unawaited(_syncs?.cancel());
    _pause?.cancel();
    _pause = null;
    for (final wish in _wishes.values) {
      wish.stop();
    }
    _waiting.clear();
    _wishes.clear();
    _failed.clear();
    _meSince = null;
    _setMe(null);
  }

  void close() {
    detach();
    unawaited(_meUpdates.close());
  }

  void _setMe(Person? me) {
    if (me == _me || _meUpdates.isClosed) return;
    _me = me;
    _meUpdates.add(me);
  }

  /// The user can have changed it with another app. A server tells it in every
  /// chat, one after the other and late, so news can be older than what was set
  /// here. In a single chat the user can also be called something else. So the
  /// profile is asked whenever a chat says something else than what is known.
  void _onSync(SyncUpdate update) {
    final own = _client?.userID;
    if (own == null) return;
    Person? other;
    for (final room
        in update.rooms?.join?.values ?? const <JoinedRoomUpdate>[]) {
      for (final event in [...?room.state, ...?room.timeline?.events]) {
        if (event.type != EventTypes.RoomMember ||
            event.stateKey != own ||
            event.content['membership'] != 'join' ||
            // From an old page of a chat that was just joined.
            (_meSince?.isAfter(event.originServerTs) ?? false)) {
          continue;
        }
        _meSince = event.originServerTs;
        final said = Person(
          own,
          nameFrom(event.content['displayname'], own),
          pictureId: mediaAddress(event.content['avatar_url'])?.toString(),
        );
        other = said == _me ? null : said;
      }
    }
    if (other == null) return;
    final changes = _changes;
    unawaited(
      quietly(_askForMe).onError((_, _) {
        // Some servers do not tell it. Then a chat is all there is.
        if (_client != null && changes == _changes) _setMe(other);
      }),
    );
  }

  /// The server answers again. What could not be reached is asked for at once,
  /// and the own profile once, because a chat may be missing that names it.
  void onOnline() {
    for (final MapEntry(:key, :value) in _failed.entries.toList()) {
      if (!value.wasUnreachable) continue;
      _failed.remove(key);
      if (_wishes[key] case final wish?) _enqueue(wish);
    }
    unawaited(quietly(_askForMe).onError((_, _) {}));
  }

  Future<void> _askForMe() async {
    final client = _client;
    if (client == null) return;
    final own = client.userID!;
    final changes = _changes;
    final profile = await client.ask('v3/profile/${Uri.encodeComponent(own)}');
    // Set here meanwhile: the answer can be from before.
    if (_client != client || changes != _changes) return;
    _setMe(
      Person(
        own,
        nameFrom(profile['displayname'], own),
        pictureId: mediaAddress(profile['avatar_url'])?.toString(),
      ),
    );
  }

  @override
  bool has(String pictureId, ProfileSize size) =>
      _shelf.has(pictureId, size.pixels);

  @override
  Future<Uint8List?> read(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) =>
      quietly(() => _shelf.read(pictureId, size.pixels, chatId: chatId ?? ''));

  @override
  ProfileWish load(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) {
    final key = (pictureId, size);
    final wish = _wishes[key] ??= _Wish(key);
    final result = _Waiting(this, wish, chatId ?? '');
    wish.waiting.add(result);
    if (_waiting.remove(wish)) {
      _waiting.add(wish);
    } else if (!wish.isRunning && wish.timer == null) {
      _enqueue(wish);
    }
    return result;
  }

  void _enqueue(_Wish wish) {
    wish.timer?.cancel();
    wish.timer = null;
    if (_client == null || wish.isRunning || _waiting.contains(wish)) return;
    final rest = _failed[wish.key]?.until.difference(DateTime.now());
    if (rest != null && rest > Duration.zero) {
      wish.timer = Timer(rest, () => _enqueue(wish));
      return;
    }
    _waiting.add(wish);
    // What is asked for in the same moment belongs to the same screen.
    scheduleMicrotask(_work);
  }

  void _work() {
    while (_running < _atOnce && _pause == null && _waiting.isNotEmpty) {
      _running++;
      final wish = _waiting.removeLast()..isRunning = true;
      unawaited(
        quietly(() => _get(wish)).onError((_, _) {}).whenComplete(() {
          _running--;
          _work();
        }),
      );
    }
  }

  void _cancel(_Wish wish, _Waiting waiting) {
    wish.waiting.remove(waiting);
    if (wish.waiting.isNotEmpty) return;
    wish.stop();
    _waiting.remove(wish);
    if (identical(_wishes[wish.key], wish)) _wishes.remove(wish.key);
  }

  Future<void> _get(_Wish wish) async {
    final client = _client;
    final (id, size) = wish.key;
    try {
      final bytes = await _fetch(client!, mediaAddress(id)!, size, wish);
      if (typeOf(bytes, AttachmentKind.picture).kind !=
          AttachmentKind.picture) {
        throw const AccountException.refused(RefusalReason.invalidInput);
      }
      _failed.remove(wish.key);
      final chats = {for (final waiting in wish.waiting) waiting.chatId};
      for (final waiting in [...wish.waiting]) {
        waiting.done.complete(bytes);
      }
      if (identical(_wishes[wish.key], wish)) _wishes.remove(wish.key);
      // The one that is looked at in large is not worth its room.
      if (size == ProfileSize.large) return;
      for (final chat in chats) {
        if (_client != client) return;
        // Whoever waited has it already. Not being kept is no reason to ask
        // again.
        await _shelf
            .add(id, size.pixels, bytes, chatId: chat)
            .onError((_, _) {});
      }
    } catch (error) {
      if (wish.isStopped || _client != client) return;
      _fail(wish, error);
    } finally {
      wish.isRunning = false;
    }
  }

  void _fail(_Wish wish, Object error) {
    if (limitOf(error) case final limit?) {
      // It holds for all of them, and is no fault of this one.
      _pause ??= Timer(limit, () {
        _pause = null;
        _work();
      });
      _waiting.add(wish);
      return;
    }
    final wasUnreachable = failureOf(error) == AccountFailure.unreachable;
    final before = _failed.remove(wish.key)?.count ?? 0;
    if (_failed.length >= _mostFailed) _failed.remove(_failed.keys.first);
    _failed[wish.key] = _Failure(
      before + 1,
      DateTime.now().add(_pauses[min(before, _pauses.length - 1)]),
      wasUnreachable: wasUnreachable,
    );
    wish.isRunning = false;
    _enqueue(wish);
  }

  /// A small version from the server, and the picture itself if it has none:
  /// some servers make them only of some pictures.
  Future<Uint8List> _fetch(
    MatrixClient client,
    Uri address,
    ProfileSize size,
    _Wish wish,
  ) async {
    Future<Uint8List> small() async => _download(
      client,
      await address.getThumbnailUri(
        client,
        // More than that no server makes. Around a cut one of 96 there is
        // nothing between it and a whole one of 320 on most servers.
        width: min(size.pixels, 800),
        height: min(size.pixels, 800),
        method: size == ProfileSize.small
            ? ThumbnailMethod.crop
            : ThumbnailMethod.scale,
      ),
      wish,
      _most,
    );
    Future<Uint8List> whole(int most) async =>
        _download(client, await address.getDownloadUri(client), wish, most);
    if (size == ProfileSize.large) {
      try {
        return await whole(_mostLarge);
      } on Exception catch (e) {
        if (limitOf(e) != null || wish.isStopped) rethrow;
        return small();
      }
    }
    try {
      return await small();
    } on MatrixException catch (e) {
      if (limitOf(e) != null || wish.isStopped) rethrow;
      return whole(_most);
    }
  }

  /// At most [most] bytes, whatever the server says, and only from the own
  /// server: redirects are not followed.
  Future<Uint8List> _download(
    MatrixClient client,
    Uri url,
    _Wish wish,
    int most,
  ) {
    // Also ends a request that takes too long.
    final ended = Completer<void>();
    return _read(
      client,
      http.AbortableRequest(
        'GET',
        url,
        abortTrigger: Future.any([wish.stopped.future, ended.future]),
      )..headers['authorization'] = 'Bearer ${client.bearerToken!}',
      most,
    ).timeout(_patience).whenComplete(ended.complete);
  }

  static Future<Uint8List> _read(
    MatrixClient client,
    http.BaseRequest request,
    int most,
  ) async {
    final response = await client.files.line.send(request);
    final bytes = BytesBuilder(copy: false);
    final isFine = response.statusCode == 200;
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > (isFine ? most : 64 * 1024)) {
        throw const AccountException.refused(RefusalReason.tooLong);
      }
    }
    if (!isFine) client.unexpectedResponse(response, bytes.takeBytes());
    return bytes.takeBytes();
  }

  @override
  Future<void> refuse(String pictureId) => quietly(() async {
    for (final size in ProfileSize.values) {
      if (_failed.length >= _mostFailed) _failed.remove(_failed.keys.first);
      _failed[(pictureId, size)] = _Failure(
        _pauses.length,
        DateTime.now().add(_pauses.last),
        wasUnreachable: false,
      );
    }
    await _shelf.refuse(pictureId);
  });

  @override
  Future<void> setMine(
    Uint8List? file, {
    void Function(double share)? onProgress,
  }) => quietly(() async {
    final client = _signedIn;
    String? address;
    if (file != null) {
      final draw =
          _drawAgain ??
          (throw const AccountException.refused(RefusalReason.notSupported));
      address = await client.files.uploadProfile(
        await draw(file),
        onProgress: onProgress,
      );
    }
    await _tell(client, address);
  });

  @override
  Future<void> putMineBack(String? pictureId) => quietly(() async {
    if (pictureId != null && mediaAddress(pictureId) == null) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    await _tell(_signedIn, pictureId);
  });

  MatrixClient get _signedIn =>
      _client ?? (throw const AccountException(AccountFailure.wrongState));

  /// The server puts it into every chat of the user by itself.
  Future<void> _tell(MatrixClient client, String? address) async {
    _changes++;
    await client
        .setProfileField(UserId(client.userID!), 'avatar_url', {
          'avatar_url': address ?? '',
        })
        .timeout(const Duration(seconds: 35));
    final me = _me;
    if (_client != client || me == null) return;
    _changes++;
    _setMe(Person(me.id, me.name, pictureId: address));
  }
}

final class _Wish {
  _Wish(this.key);

  final _Key key;
  final waiting = <_Waiting>{};
  final stopped = Completer<void>();
  Timer? timer;
  var isRunning = false;

  bool get isStopped => stopped.isCompleted;

  void stop() {
    timer?.cancel();
    if (!isStopped) stopped.complete();
  }
}

final class _Waiting implements ProfileWish {
  _Waiting(this._pictures, this._wish, this.chatId);

  final MatrixPictures _pictures;
  final _Wish _wish;
  final String chatId;
  final done = Completer<Uint8List>();

  @override
  Future<Uint8List> get picture => done.future;

  @override
  void cancel() {
    if (!done.isCompleted) _pictures._cancel(_wish, this);
  }
}

final class _Failure {
  const _Failure(this.count, this.until, {required this.wasUnreachable});

  final int count;
  final DateTime until;
  final bool wasUnreachable;
}
