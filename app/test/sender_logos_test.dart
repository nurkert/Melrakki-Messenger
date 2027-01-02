// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The logos of those who write mails: drawn, shown and switched off.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_avatar.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/mail/sender_logos.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/sample_logos.dart';

const _shop = 'mail:one:1', _bank = 'mail:one:2', _lea = 'mail:one:3';

FakeMailTalk _talk(
  String id,
  String name, {
  String? domain,
  Uint8List? logo,
  ConversationKind kind = ConversationKind.person,
}) => FakeMailTalk(
  id,
  'post@${name.toLowerCase()}.example',
  name: name,
  kind: kind,
  logoDomain: domain,
  logo: logo,
  mails: [FakeMailItem('Hello', time: DateTime.now())],
);

Future<AppTester> _open(WidgetTester tester, FakeMailDesk desk) async {
  final app = await AppTester.create(tester);
  app.mail = desk;
  await app.createVault();
  await app.start();
  await app.unlock();
  await app.settle();
  return app;
}

Finder _row(String id) =>
    find.byWidgetPredicate((w) => w is MailTile && w.talk.id == id);

AppAvatar _avatar(WidgetTester tester, String id) => tester.widget(
  find.descendant(of: _row(id), matching: find.byType(AppAvatar)),
);

/// Red, green and blue of a colour that covers all.
List<int> _rgb(Color color) => [
  for (final part in [color.r, color.g, color.b]) (part * 255).round(),
];

/// The colours in the middle and at the edge of the circle.
Future<(List<int>, List<int>)> _points(Uint8List png) async {
  final image = await profilePicture(png, side: 160);
  expect((image.width, image.height), (160, 160));
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  List<int> at(int x, int y) {
    final i = (y * 160 + x) * 4;
    expect(data!.getUint8(i + 3), 255, reason: 'no holes');
    return [for (var k = 0; k < 3; k++) data.getUint8(i + k)];
  }

  final result = (at(80, 80), at(80, 3));
  image.dispose();
  return result;
}

void main() {
  final ink = AppColors.light.linkedin, pale = AppColors.light.pane;

  testWidgets('an icon is drawn anew on a calm ground', (tester) async {
    await tester.runAsync(() async {
      // With holes: on light, or on dark if it is light itself.
      final sign = await drawnLogo(await sampleIcon(ink));
      final (middle, edge) = await _points(sign!);
      expect(middle, _rgb(ink));
      expect(edge, _rgb(AppColors.light.window));
      final light = await drawnLogo(await sampleIcon(pale));
      expect((await _points(light!)).$2, _rgb(AppColors.light.onLight));
      // One that fills its square stays as it is, also with round corners.
      final full = await drawnLogo(await sampleIcon(pale, ground: ink));
      expect((await _points(full!)).$2, _rgb(ink));
      final round = await drawnLogo(
        await sampleIcon(pale, ground: ink, hasRoundCorners: true),
      );
      expect((await _points(round!)).$2, _rgb(ink));
    });
  });

  testWidgets('what cannot stand for somebody is none', (tester) async {
    await tester.runAsync(() async {
      expect(await drawnLogo(await sampleIcon(ink, side: 31)), isNull);
      // As large as the old icon of a website.
      expect(await drawnLogo(await sampleIcon(ink, side: 32)), isNotNull);
      expect(await drawnLogo(await sampleIcon(ink, height: 60)), isNull);
      expect(await drawnLogo(await sampleIcon(ink, ground: ink)), isNull);
      expect(await drawnLogo(Uint8List(0)), isNull);
      expect(
        await drawnLogo(Uint8List.fromList('<svg></svg>'.codeUnits)),
        isNull,
      );
      // A file that only begins like an old icon, and one that ends too early.
      expect(
        await drawnLogo(Uint8List.fromList([0, 0, 1, 0, 1, 0, 48, 48])),
        isNull,
      );
      final whole = await sampleIcon(ink);
      expect(
        await drawnLogo(Uint8List.sublistView(whole, 0, whole.length ~/ 3)),
        isNull,
      );
      // It claims more pixels than any icon has.
      final huge = await sampleIcon(ink, side: 2049);
      expect(await drawnLogo(huge), isNull);
    });
  });

  testApp('stand in the list and in the title', (tester) async {
    final logo = (await tester.runAsync(
      () async => drawnLogo(await sampleIcon(ink)),
    ))!;
    final desk = FakeMailDesk(
      talks: [
        _talk(_shop, 'Lantern', domain: 'lantern.example', logo: logo),
        _talk(_bank, 'Harbour', domain: 'harbour.example'),
        _talk(_lea, 'Lea'),
      ],
    );
    final app = await _open(tester, desk);
    await app.until(() => _avatar(tester, _shop).picture != null);
    expect(_avatar(tester, _shop).isLogo, isTrue);
    expect(_avatar(tester, _shop).service, ServiceLook.mail);
    expect(_avatar(tester, _bank).picture, isNull);
    expect(_avatar(tester, _lea).picture, isNull);

    // Only whoever is seen for a while is asked for, and never a person.
    await tester.pump(AppDurations.joined);
    expect(desk.wantedLogos.toSet(), {_shop, _bank});
    desk.wantedLogos.clear();
    await app.tap(_row(_shop));
    await tester.pump(AppDurations.joined);
    final title = find.descendant(
      of: find.byType(AppTitlePill),
      matching: find.byType(MailAvatar),
    );
    expect(tester.widget<MailAvatar>(title).isInList, isFalse);
    expect(desk.wantedLogos, isEmpty, reason: 'nobody learns what is read');

    // One that comes later takes the place of the letters.
    desk.stored[1].logo = logo;
    desk.tell();
    await app.until(() => _avatar(tester, _bank).picture != null);
    expect(_avatar(tester, _bank).fadesIn, isTrue);
  });

  testApp('go with their switch, and nobody is asked any more', (tester) async {
    final logo = (await tester.runAsync(
      () async => drawnLogo(await sampleIcon(ink)),
    ))!;
    final desk = FakeMailDesk(
      talks: [_talk(_shop, 'Lantern', domain: 'lantern.example', logo: logo)],
    );
    final app = await _open(tester, desk);
    await app.until(() => _avatar(tester, _shop).picture != null);
    await app.run(AppAction.openAccount);
    await app.tap(find.text('Mail accounts'));
    final row = find.descendant(
      of: find.byType(MailAccountsDialog),
      matching: find.widgetWithText(AppSwitchRow, 'Logos of senders'),
    );
    expect(tester.widget<AppSwitchRow>(row).value, isTrue);
    await app.tap(row);
    expect(tester.widget<AppSwitchRow>(row).value, isFalse);
    expect(_avatar(tester, _shop).picture, isNull);

    await app.lock();
    desk.wantedLogos.clear();
    await app.unlock();
    await app.settle();
    await tester.pump(AppDurations.joined);
    expect(_avatar(tester, _shop).picture, isNull);
    expect(_avatar(tester, _shop).isComing, isFalse);
    expect(desk.wantedLogos, isEmpty);
  });
}
