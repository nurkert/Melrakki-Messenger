// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// The picture of a person that is set in one app shows in the other.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('Element shows our picture, and we show the one set there', () async {
    final alice = await signedIn(
      await register('alice'),
      preparePicture: redrawnProfile,
    );
    await alice.createIdentity();
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final chat = await alice.createChat(['@$dan:localhost']);
    await element.openChat(chat);

    await alice.pictures.setMine(base64Decode(pictureWithPlace));
    final mine = alice.pictures.me!.pictureId!.split('/').last;
    await eventually(
      'our picture in Element',
      () async => (await element.faces())
          .where((src) => src.contains(mine))
          .firstOrNull,
    );
    await element.look('face');

    final folder = await Directory.systemTemp.createTemp('face-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/face.png');
    await file.writeAsBytes(base64Decode(pictureWithPlace));
    await element.setFace(file.path);
    final seen = await until<List<Chat>>(
      alice.chatUpdates,
      () => alice.chats,
      (all) => all.any((c) => c.id == chat && c.pictureId != null),
    );
    final id = seen.firstWhere((c) => c.id == chat).pictureId!;
    expect(id, startsWith('mxc://localhost/'));
    final bytes = await alice.pictures
        .load(id, ProfileSize.small, chatId: chat)
        .picture
        .timeout(const Duration(seconds: 30));
    (await profilePicture(bytes, side: 40)).dispose();
  });
}
