// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The list of chats while a finger pulls it down, as a film: one picture for
// each moment. screens_test.dart says how to see them.
import 'dart:async';

import 'package:app/src/home/chat_list.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';

FakeAccount _account() {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  const names = [
    'Lena Brandt', 'Harz in January', 'Jonas Weber', 'Mira', 'Choir', //
    'Oskar', 'Helena Krüger', 'Neighbours', 'Tom', 'Book club', 'Anton',
  ];
  return FakeAccount(
    chats: [
      for (final (i, name) in names.indexed)
        chat(
          'c$i',
          name: name,
          people: [name],
          pinOrder: i < 5 ? i : null,
          unread: i == 1 || i == 6 ? 2 : 0,
          last: message(
            'See you at the station',
            sender: ben,
            time: noon.subtract(Duration(days: i ~/ 3)),
          ),
        ),
    ],
  );
}

const _tablet = Size(834, 1112);

typedef _Film = ({
  String name,
  Size size,
  double scale,
  Brightness brightness,
  bool isStill,
  bool isPlain,
  Locale locale,
});

_Film _film(
  String name,
  Brightness brightness, {
  Size size = phone,
  double scale = 1,
  bool isStill = false,
  bool isPlain = false,
  Locale locale = const Locale('en'),
}) => (
  name: '$name-${brightness.name}',
  size: size,
  scale: scale,
  brightness: brightness,
  isStill: isStill,
  isPlain: isPlain,
  locale: locale,
);

void main() {
  setUpAll(loadPictureFont);

  for (final brightness in Brightness.values) {
    for (final film in [
      _film('phone', brightness),
      _film('tablet', brightness, size: _tablet, locale: const Locale('de')),
      _film('large', brightness, size: const Size(360, 740), scale: 2),
      _film('still', brightness, isStill: true),
      _film('plain', brightness, isPlain: true, scale: 1.3),
    ]) {
      testWidgets('a pull, ${film.name}', (tester) async {
        final app = await AppTester.create(tester);
        await app.createVault();
        app.account = _account();
        final desk = app.mail = FakeMailDesk();
        await app.start(
          size: film.size,
          textScale: film.scale,
          brightness: film.brightness,
          locale: film.locale,
          safe: const EdgeInsets.only(top: 47, bottom: 34),
        );
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(
              disableAnimations: film.isStill,
              highContrast: film.isPlain,
            );
        await app.unlock();
        await app.settle();
        var number = 0;
        Future<void> shoot(String moment) => app.picture(
          '${film.name}-${'${number++}'.padLeft(2, '0')}-$moment',
          isCut: true,
        );
        final list = tester.getRect(find.byType(ChatList));
        final from = Offset(list.center.dx, list.top + 360);
        Future<void> wait(int ms) async {
          for (var left = ms; left > 0; left -= 16) {
            await tester.pump(Duration(milliseconds: left < 16 ? left : 16));
          }
        }

        // Slowly, as far as it goes, and back.
        var finger = await tester.startGesture(from);
        await finger.moveBy(const Offset(0, 20));
        Future<void> move(double by, {int frames = 6}) async {
          for (var i = 0; i < frames; i++) {
            await finger.moveBy(Offset(0, by / frames));
            await wait(16);
          }
        }

        for (final (by, name) in [
          (16.0, '016'),
          (24.0, '040'),
          (24.0, '064'),
          (24.0, '088'),
          (28.0, '116'),
        ]) {
          await move(by);
          await shoot('slow-$name');
        }
        await move(20, frames: 2);
        await shoot('armed-a');
        await wait(96);
        await shoot('armed-b');
        await wait(160);
        await shoot('armed-c');
        await wait(700);
        await move(140, frames: 10);
        await shoot('stretched');
        await move(-190, frames: 10);
        await wait(400);
        await shoot('back');
        await finger.up();
        await app.settle();
        expect(desk.said, isNot(contains('refresh')));

        // A flick springs back.
        finger = await tester.startGesture(from);
        await finger.moveBy(const Offset(0, 20));
        await move(70, frames: 3);
        await finger.up();
        await wait(64);
        await shoot('flick-064');
        await wait(160);
        await shoot('flick-224');
        await app.settle();
        expect(desk.said, isNot(contains('refresh')));

        // Let go, a long look, and something new.
        desk.looks = Completer();
        Future<void> pull() async {
          finger = await tester.startGesture(from);
          await finger.moveBy(const Offset(0, 20));
          await move(190, frames: 14);
          await finger.up();
          await wait(32);
        }

        await pull();
        expect(desk.said, contains('refresh'));
        await wait(600);
        await shoot('looks-0.6');
        await wait(1400);
        await shoot('looks-2');
        await wait(2000);
        await shoot('looks-4');
        desk.looks!.complete();
        await wait(32);
        for (final (ms, name) in [
          (80, '080'),
          (120, '200'),
          (160, '360'),
          (240, '600'),
          (300, '900'),
        ]) {
          await wait(ms);
          await shoot('done-$name');
        }
        await wait(700);
        await shoot('closes');
        await app.settle();
        await app.settle();
        await shoot('rests');

        // Nobody answers.
        desk.accounts = const [
          OwnMailAccount(
            id: 'one',
            address: ownMail,
            name: 'Anna',
            state: MailAccountState.offline,
          ),
        ];
        desk.looks = null;
        await pull();
        await wait(1500);
        await shoot('failed');
        await app.settle();
        await wait(3000);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }
}
