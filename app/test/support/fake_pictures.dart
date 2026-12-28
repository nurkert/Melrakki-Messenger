// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';

/// Pictures of people and chats without a server and a vault.
final class FakePictures with FakeCalls implements ProfilePictures {
  FakePictures(this._account);

  final FakeAccount _account;

  /// By their ID, for all sizes.
  final here = <String, Uint8List>{};
  final server = <String, Uint8List>{};

  /// Set while the server does not answer yet.
  Completer<void>? holding;

  /// The IDs that were asked of the server, in this order, and those whose
  /// wish was cancelled before it came true.
  final asked = <String>[];
  final cancelled = <String>[];
  final refused = <String>[];

  /// How much of the way [setMine] tells before it goes on.
  List<double> shares = const [1];

  Person? _me;
  final _updates = StreamController<Person?>.broadcast();

  @override
  Person? get me => _me ?? person(_account.userId);
  set me(Person? value) => _updates.add(_me = value);

  @override
  Stream<Person?> get meUpdates => _updates.stream;

  @override
  bool has(String pictureId, ProfileSize size) => here.containsKey(pictureId);

  @override
  Future<Uint8List?> read(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) async => here[pictureId];

  @override
  ProfileWish load(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) {
    asked.add(pictureId);
    final wish = _Wish(() => cancelled.add(pictureId));
    unawaited(_answer(pictureId, wish));
    return wish;
  }

  Future<void> _answer(String pictureId, _Wish wish) async {
    await holding?.future;
    final file = server[pictureId];
    if (file == null || wish.isOver) return;
    here[pictureId] = file;
    wish.isOver = true;
    wish.done.complete(file);
  }

  @override
  Future<void> refuse(String pictureId) async {
    refused.add(pictureId);
    here.remove(pictureId);
  }

  @override
  Future<void> setMine(
    Uint8List? file, {
    void Function(double share)? onProgress,
  }) async {
    if (file != null) shares.forEach(onProgress ?? (_) {});
    await call('setMine ${file == null ? null : 'file'}');
    final id = file == null ? null : newId('picture');
    if (file != null) server[id!] = file;
    me = Person(me!.id, me!.name, pictureId: id);
  }

  @override
  Future<void> putMineBack(String? pictureId) async {
    await call('putMineBack $pictureId');
    me = Person(me!.id, me!.name, pictureId: pictureId);
  }
}

final class _Wish implements ProfileWish {
  _Wish(this._onCancel);

  final void Function() _onCancel;
  final done = Completer<Uint8List>();
  bool isOver = false;

  @override
  Future<Uint8List> get picture => done.future;

  @override
  void cancel() {
    if (isOver) return;
    isOver = true;
    _onCancel();
  }
}
