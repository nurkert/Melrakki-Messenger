// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import 'address_book.dart';
import 'book_shelf.dart';

/// Every picture that the app shows of people and chats. Those of the address
/// book lie in the vault in small, see [BookShelf], and come from the system of
/// this device in large. No server is ever asked for one.
final shownPicturesProvider = Provider<ProfilePictures>(
  (ref) => _ShownPictures(
    ref.watch(accountProvider).pictures,
    (id, {required isLarge}) =>
        ref.read(addressBookProvider.notifier).pictureOf(id, isLarge: isLarge),
  ),
);

final class _ShownPictures implements ProfilePictures {
  _ShownPictures(this._account, this._ofEntry);

  final ProfilePictures _account;
  final Future<Uint8List?> Function(String entryId, {required bool isLarge})
  _ofEntry;

  /// A small picture is far below that.
  static const _mostBytes = 4 * 1024 * 1024;

  @override
  bool has(String pictureId, ProfileSize size) =>
      BookEntry.isPicture(pictureId) || _account.has(pictureId, size);

  @override
  Future<Uint8List?> read(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) async {
    if (!BookEntry.isPicture(pictureId)) {
      return _account.read(pictureId, size, chatId: chatId);
    }
    return _ofBook(pictureId, isLarge: false);
  }

  Future<Uint8List?> _ofBook(String pictureId, {required bool isLarge}) async {
    final entry = BookEntry.entryOfPicture(pictureId);
    final bytes = entry == null
        ? null
        : await _ofEntry(entry, isLarge: isLarge);
    return bytes == null || bytes.length > _mostBytes ? null : bytes;
  }

  @override
  ProfileWish load(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) => BookEntry.isPicture(pictureId)
      ? _BookWish(_ofBook(pictureId, isLarge: true))
      : _account.load(pictureId, size, chatId: chatId);

  @override
  Future<void> refuse(String pictureId) async {
    if (!BookEntry.isPicture(pictureId)) await _account.refuse(pictureId);
  }

  @override
  Person? get me => _account.me;

  @override
  Stream<Person?> get meUpdates => _account.meUpdates;

  @override
  Future<void> setMine(
    Uint8List? file, {
    void Function(double share)? onProgress,
  }) => _account.setMine(file, onProgress: onProgress);

  @override
  Future<void> putMineBack(String? pictureId) =>
      _account.putMineBack(pictureId);
}

final class _BookWish implements ProfileWish {
  _BookWish(Future<Uint8List?> bytes) {
    unawaited(
      bytes.then((bytes) {
        if (bytes != null) _picture.complete(bytes);
      }),
    );
  }

  final _picture = Completer<Uint8List>();

  @override
  Future<Uint8List> get picture => _picture.future;

  @override
  void cancel() {}
}
