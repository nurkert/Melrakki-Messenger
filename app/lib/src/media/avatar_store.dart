// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../address_book/book_pictures.dart';
import '../chats/session_providers.dart';

/// How large the picture of a chat is in a row of the list.
double listedAvatar({required bool isNarrow}) => isNarrow ? 52 : 40;

/// Which picture it is, and how many pixels of the screen it covers.
typedef _Name = (String pictureId, int side);

/// Somebody who waits for a picture, see [AvatarStore.open].
final class AvatarRequest {
  AvatarRequest._();

  bool _isOver = false;
  ProfileWish? _wish;

  /// Nobody waits any more, for example because it left the screen.
  void cancel() {
    _isOver = true;
    _wish?.cancel();
  }
}

/// Opens the pictures of people and chats and keeps those that were seen last.
/// Everything goes with the lock.
final class AvatarStore {
  AvatarStore(this._pictures, {this.room = 24 * 1024 * 1024});

  /// Bytes of opened pictures. A phone shows a row of the list with a hundred
  /// thousand, so these are the last 200 chats.
  final int room;
  final ProfilePictures _pictures;

  /// The one that was used last at the end.
  final _kept = <_Name, ui.Image>{};
  int _bytes = 0;
  bool _isClosed = false;

  /// Those that turned out to be none.
  final _none = <String>{};

  static const _steps = [48, 72, 96, 128, 160, 192, 256, 320, 512];

  /// The number of pixels that a place of [size] is opened with, so that not
  /// every size is another picture.
  static int sideFor(double size, double ratio) => _steps.firstWhere(
    (step) => step >= (size * ratio).round(),
    orElse: () => _steps.last,
  );

  static ProfileSize _sizeOf(int side) =>
      ProfileSize.forPixels(side.toDouble());

  @visibleForTesting
  int get bytes => _bytes;

  /// The picture if it is open: then it is drawn at once. Whoever gets it
  /// disposes it.
  ui.Image? find(String pictureId, int side) {
    final name = (pictureId, side);
    final kept = _kept.remove(name);
    if (kept == null) return null;
    _kept[name] = kept;
    return kept.clone();
  }

  /// Whether it is on this device and comes in a moment.
  bool isNear(String pictureId, int side) =>
      !_none.contains(pictureId) && _pictures.has(pictureId, _sizeOf(side));

  /// Calls [onDone] once the picture is open, or with null once it is clear that
  /// it does not come in a moment. [isNew] says that it came from the server
  /// just now. Whoever gets it disposes it.
  AvatarRequest open(
    String pictureId,
    int side, {
    required String? chatId,
    required void Function(ui.Image? picture, {required bool isNew}) onDone,
  }) {
    final request = AvatarRequest._();
    unawaited(_open(request, pictureId, side, chatId, onDone));
    return request;
  }

  Future<void> _open(
    AvatarRequest request,
    String pictureId,
    int side,
    String? chatId,
    void Function(ui.Image? picture, {required bool isNew}) onDone,
  ) async {
    if (_none.contains(pictureId)) return;
    final size = _sizeOf(side);
    final wasNear = isNear(pictureId, side);
    var bytes = await _read(pictureId, size, chatId);
    if (request._isOver || _isClosed) return;
    final isNew = bytes == null;
    if (bytes == null) {
      if (wasNear) onDone(null, isNew: false);
      final wish = request._wish = _pictures.load(
        pictureId,
        size,
        chatId: chatId,
      );
      bytes = await wish.picture;
      if (request._isOver || _isClosed) return;
    }
    final picture =
        find(pictureId, side) ?? await _decode(pictureId, side, bytes);
    if (request._isOver || _isClosed) return picture?.dispose();
    onDone(picture, isNew: isNew);
  }

  Future<Uint8List?> _read(
    String pictureId,
    ProfileSize size,
    String? chatId,
  ) async {
    if (!_pictures.has(pictureId, size)) return null;
    try {
      return await _pictures.read(pictureId, size, chatId: chatId);
    } on AccountException {
      return null; // the server has it too
    }
  }

  Future<ui.Image?> _decode(String pictureId, int side, Uint8List bytes) async {
    final ui.Image picture;
    try {
      picture = await profilePicture(bytes, side: side);
    } on AccountException {
      if (_isClosed) return null;
      _none.add(pictureId);
      unawaited(_pictures.refuse(pictureId).onError((_, _) {}));
      return null;
    }
    if (!_isClosed) _keep((pictureId, side), picture.clone());
    return picture;
  }

  static int _bytesOf(ui.Image picture) => picture.width * picture.height * 4;

  void _keep(_Name name, ui.Image picture) {
    if (_kept.remove(name) case final old?) {
      _bytes -= _bytesOf(old);
      old.dispose();
    }
    _kept[name] = picture;
    _bytes += _bytesOf(picture);
    while (_bytes > room && _kept.length > 1) {
      final gone = _kept.remove(_kept.keys.first)!;
      _bytes -= _bytesOf(gone);
      gone.dispose();
    }
  }

  /// Opens those of [chats] that the list shows before anybody scrolls, if they
  /// are on this device, so that the first frame has them. Ends after [within]
  /// whatever happens.
  Future<void> prepareFirst(
    List<Chat> chats, {
    Duration within = AppDurations.look,
  }) async {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null) return;
    final ratio = view.devicePixelRatio;
    final isNarrow = view.physicalSize.width / ratio < AppSplit.breakpoint;
    int sideOf(Chat chat) => sideFor(
      chat.isPinned
          ? AppPinnedGrid.avatarSize(touch: isNarrow)
          : listedAvatar(isNarrow: isNarrow),
      ratio,
    );
    final work = [
      for (final chat in [
        ...chats.where((chat) => chat.isPinned).take(9),
        ...chats.where((chat) => !chat.isPinned).take(14),
      ])
        if (chat.pictureId case final id? when isNear(id, sideOf(chat)))
          Future(() async {
            final side = sideOf(chat);
            final bytes = await _read(id, _sizeOf(side), chat.id);
            if (bytes == null || _isClosed) return;
            (await _decode(id, side, bytes))?.dispose();
          }),
    ];
    if (work.isEmpty) return;
    await Future.any([work.wait, Future<void>.delayed(within)]);
  }

  /// The system needs memory: what is on the screen stays.
  void shrink() {
    for (final picture in _kept.values) {
      picture.dispose();
    }
    _kept.clear();
    _bytes = 0;
  }

  void close() {
    _isClosed = true;
    shrink();
  }
}

final class _MemoryPressure with WidgetsBindingObserver {
  _MemoryPressure(this._onPressure) {
    WidgetsBinding.instance.addObserver(this);
  }

  final VoidCallback _onPressure;

  @override
  void didHaveMemoryPressure() => _onPressure();

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}

/// Lives as long as the vault is open and somebody is signed in.
final avatarStoreProvider = Provider<AvatarStore>((ref) {
  ref.watch(userIdProvider);
  final store = AvatarStore(ref.watch(shownPicturesProvider));
  final pressure = _MemoryPressure(store.shrink);
  ref.onDispose(() {
    pressure.dispose();
    store.close();
  });
  return store;
});

/// The user, with the name and picture that others see.
final meProvider = NotifierProvider<_Me, Person?>(_Me.new);

final class _Me extends Notifier<Person?> {
  @override
  Person? build() {
    final pictures = ref.watch(accountProvider).pictures;
    final updates = pictures.meUpdates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return pictures.me;
  }
}
