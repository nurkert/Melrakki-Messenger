// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// Pictures of people and chats between two of our clients over a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<Chat> shows(
    MatrixAccount account,
    String chat,
    bool Function(Chat chat) fits,
  ) async => (await until<List<Chat>>(
    account.chatUpdates,
    () => account.chats,
    (all) => all.any((c) => c.id == chat && fits(c)),
  )).firstWhere((c) => c.id == chat);

  Future<Uint8List> load(
    MatrixAccount account,
    String id,
    String chat, [
    ProfileSize size = ProfileSize.small,
  ]) => account.pictures
      .load(id, size, chatId: chat)
      .picture
      .timeout(const Duration(seconds: 30));

  test('one that is set shows at the other, and goes when removed', () async {
    final alice = await signedIn(
      await register('alice'),
      preparePicture: redrawnProfile,
    );
    await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await until<Entries>(
      bob.directory.entryUpdates,
      () => bob.directory.entries,
      (e) => e.invitations.isNotEmpty,
    );
    await bob.directory.accept(chat);
    await shows(bob, chat, (c) => c.isDirect && c.pictureId == null);

    final heard = <double>[];
    final file = await cutPicture(
      base64Decode(pictureWithPlace),
      const Rect.fromLTRB(0, 0, 2 / 3, 1),
    );
    await alice.pictures.setMine(file, onProgress: heard.add);
    expect(heard.last, 1);
    final id = alice.pictures.me!.pictureId!;
    final seen = await shows(bob, chat, (c) => c.pictureId == id);
    expect(seen.isDirect, isTrue);

    for (final size in ProfileSize.values) {
      final bytes = await load(bob, id, chat, size);
      expect(latin1.decode(bytes), isNot(contains(hiddenPlace)));
      final image = await profilePicture(bytes, side: 64);
      // Cut square, whatever the file was.
      expect((image.width, image.height), (64, 64), reason: size.name);
      image.dispose();
    }
    // The search for people has it as well.
    final found = await bob.directory.findPeople(alice.identity!.userId);
    expect(found.single.person.pictureId, id);

    await alice.pictures.setMine(null);
    await shows(bob, chat, (c) => c.pictureId == null);
    await alice.pictures.putMineBack(id);
    await shows(bob, chat, (c) => c.pictureId == id);
  });

  test('that of a group is for whoever may, and is no person', () async {
    final alice = await signedIn(
      await register('alice'),
      preparePicture: redrawnProfile,
    );
    await alice.createIdentity();
    final bob = await signedIn(
      await register('bob'),
      preparePicture: redrawnProfile,
    );
    await bob.createIdentity();
    await bob.pictures.setMine(base64Decode(pictureWithPlace));
    final group = await alice.directory.createGroup(
      NewGroup(name: 'Garden', people: [bob.identity!.userId]),
    );
    final chat = group.chatId;
    await enter(bob.sdkClient!, RoomId(chat));
    await shows(alice, chat, (c) => c.pictureId == null && !c.isDirect);
    final settings = await alice.openSettings(chat);
    await settings.setPicture(base64Decode(pictureWithPlace));
    final id = settings.state.pictureId!;
    await shows(bob, chat, (c) => c.pictureId == id);
    await load(bob, id, chat);
    final atBob = await bob.openSettings(chat);
    expect(atBob.state.rights.canSetPicture, isFalse);
    await settings.setPicture(null);
    await shows(bob, chat, (c) => c.pictureId == null);
    await settings.putPictureBack(id);
    await shows(bob, chat, (c) => c.pictureId == id);
  });
}
