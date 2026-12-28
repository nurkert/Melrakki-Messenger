// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// What somebody with Element sees of messages that went out later:
/// sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<void> hands(MatrixAccount account) async {
    await until(
      account.scheduled.updates,
      () => account.scheduled.all,
      (all) => all.every((m) => m.state == ScheduleState.scheduled),
    );
  }

  for (final signsOut in [false, true]) {
    test(
      'Element shows a text and a picture that were sent later, '
      '${signsOut ? 'after their device signed out' : 'with it closed'}',
      () async {
        final alice = await signedIn(await register('alice'));
        await alice.createIdentity();
        final bobName = await register('bob');
        final element = await ElementWeb.start();
        await element.signIn(bobName);
        final chat = await alice.createChat(['@$bobName:localhost']);
        final timeline = await alice.openTimeline(chat);
        await element.openChat(chat);
        await timeline.shows((state) => state.issues.isEmpty);
        await until(
          alice.scheduled.updates,
          () => alice.scheduled.all,
          (_) => alice.scheduled.limits != null,
        );
        await timeline.send('now');
        final usual = await element.message('now');
        expect(usual.warning, isNull);

        // Something that Element does warn of, or the test would prove nothing.
        await RawUser.of(alice.sdkClient!).call(
          'PUT',
          '/rooms/${Uri.encodeComponent(chat)}/send/m.room.message/plain',
          {'msgtype': 'm.text', 'body': 'readable for the server'},
        );
        final plain = await element.message('readable for the server');
        expect(plain.warning, isNotNull);

        // A whole minute, as people choose it: there is room for both.
        final soon = DateTime.now().toUtc().add(const Duration(seconds: 80));
        final due = DateTime.utc(
          soon.year,
          soon.month,
          soon.day,
          soon.hour,
          soon.minute,
        );
        await alice.scheduled.add(chat, due, 'later');
        await alice.scheduled.addFiles(chat, due, [
          NewAttachment(
            kind: AttachmentKind.picture,
            name: 'sea.png',
            bytes: Stream.value(base64Decode(pictureWithPlace)),
            caption: 'the sea',
            width: 24,
            height: 16,
          ),
        ]);
        await hands(alice);
        final sender = alice.identity!.userId;
        signsOut ? await alice.signOut(loseKeys: true) : await alice.close();
        expect(DateTime.now().toUtc().isBefore(due), isTrue);

        await Future<void>.delayed(due.difference(DateTime.now()));
        final text = await element.message('later');
        expect(text.sender, sender);
        final picture = await element.shows(
          'the picture',
          (message) => message.pictures.isNotEmpty,
        );
        expect(picture.text, contains('the sea'));
        expect(picture.pictures.single['width'], greaterThan(0));
        // ignore: avoid_print
        print(
          'signed out: $signsOut, Element says: '
          '${text.warning} and ${picture.warning}',
        );
        if (!signsOut) {
          expect(text.warning, isNull);
          expect(picture.warning, isNull);
        }
      },
    );
  }
}
