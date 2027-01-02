// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The chats at the top of the list, in the looks of screens_test.dart, which
// also says how to see the pictures.
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

FakeAccount _account({int pinned = 5}) {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int days) => noon.subtract(Duration(days: days));
  const names = [
    'Lena Brandt', 'Harz in January', 'Jonas Weber', 'Mira', //
    'Community garden on the hill', 'Oskar', 'Choir', 'Helena Krüger',
    'Neighbours', 'Tom', 'Book club', 'Anton', 'Football', 'Ida', 'Paul',
  ];
  const groups = {1, 4, 6, 8, 10, 12};
  return FakeAccount(
    chats: [
      for (final (i, name) in names.indexed)
        chat(
          'c$i',
          name: name,
          people: [name],
          isDirect: !groups.contains(i),
          contactId: groups.contains(i) ? null : '@p$i:example.org',
          pinOrder: i < pinned ? i : null,
          unread: switch (i) {
            1 => 2,
            4 => 1200,
            6 => 3,
            _ => 0,
          },
          notices: i == 4 ? ChatNotices.none : ChatNotices.all,
          isMarkedUnread: i == 3,
          last: message(
            'See you at the station',
            sender: ben,
            time: at(i ~/ 3),
          ),
        ),
    ],
    messages: {
      'c0': [message('See you at the station', time: at(0))],
    },
  )..storedDrafts[anna] = {'c2': const Draft('I bring the big pan')};
}

void main() {
  setUpAll(loadPictureFont);

  Future<AppTester> open(
    WidgetTester tester,
    Look look, {
    int pinned = 5,
    void Function(FakeAccount account)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = _account(pinned: pinned);
    prepare?.call(app.account);
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    return app;
  }

  for (final look in looks) {
    final german = look.locale.languageCode == 'de';
    String t(String en, String de) => german ? de : en;
    final isDesktop = look.size == desktop;
    final platform = TargetPlatformVariant.only(
      isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    );
    testWidgets('top ${look.name}', (tester) async {
      final app = await open(tester, look);
      if (isDesktop) {
        await tester.tap(find.text('Lena Brandt'));
        await app.settle();
      }
      await app.picture('top-1-${look.name}');
      final tile = find.widgetWithText(AppPinnedTile, 'Harz in January');
      final to = tester.getCenter(find.widgetWithText(AppPinnedTile, 'Mira'));

      final pointer = await tester.startGesture(
        tester.getCenter(tile),
        kind: isDesktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
      );
      if (!isDesktop) await tester.pump(const Duration(milliseconds: 600));
      for (var i = 1; i <= 6; i++) {
        await pointer.moveTo(
          Offset.lerp(tester.getCenter(tile), to, i / 6)! + const Offset(8, 10),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      await app.picture('top-2-${look.name}');
      await app.settle();
      await pointer.up();
      await app.settle();
      await app.picture('top-3-${look.name}');

      await tester.ensureVisible(tile);
      await app.settle();
      if (isDesktop) {
        await tester.tap(tile, buttons: kSecondaryButton);
      } else {
        await tester.longPress(tile);
      }
      await app.settle();
      await app.picture('top-4-${look.name}');
      await app.tap(find.text(t('About this chat', 'Über diese Unterhaltung')));
      await app.tester.ensureVisible(
        find.text(t('Remove from the top', 'Nicht mehr oben halten')),
      );
      await app.settle();
      await app.picture('top-5-${look.name}', isCut: true);
    }, variant: platform);

    testWidgets('end ${look.name}', (tester) async {
      final app = await open(
        tester,
        look,
        prepare: (account) {
          for (var i = 5; i < 11; i++) {
            account.kept[KeptPlace.end]!['c$i'] = i << 20;
          }
          account.chats = account.chats;
        },
      );
      final list = tester
          .widget<CustomScrollView>(
            find.byWidgetPredicate((w) => w is CustomScrollView).first,
          )
          .controller!;
      list.jumpTo(list.position.maxScrollExtent);
      await app.settle();
      final tile = find.widgetWithText(AppPinnedTile, 'Oskar');
      expect(tile, findsOneWidget);
      await app.picture('end-1-${look.name}');
      if (isDesktop) {
        await tester.tap(tile, buttons: kSecondaryButton);
      } else {
        await tester.longPress(tile);
      }
      await app.settle();
      await app.picture('end-2-${look.name}');
    }, variant: platform);

    testWidgets('top full ${look.name}', (tester) async {
      final app = await open(tester, look, pinned: mostPins);
      await app.picture('full-1-${look.name}');
      final row = find.widgetWithText(AppConversationTile, 'Tom');
      await tester.ensureVisible(row);
      await app.settle();
      if (isDesktop) {
        await tester.tap(row, buttons: kSecondaryButton);
        await app.settle();
        await app.tap(find.text(t('Keep at the top', 'Oben halten')));
      } else {
        final finger = await tester.startGesture(
          tester.getCenter(row) - const Offset(80, 0),
        );
        for (var i = 0; i < 20; i++) {
          await finger.moveBy(const Offset(10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await app.picture('full-2-${look.name}', isCut: true);
        await finger.up();
        await app.settle();
      }
      await app.picture('full-3-${look.name}', isCut: true);
    }, variant: platform);
  }

  testWidgets('top with twice the size, from right to left, and wider', (
    tester,
  ) async {
    Look look(double width, double scale) => (
      name: '',
      locale: const Locale('en'),
      size: Size(width, 740),
      scale: scale,
      brightness: Brightness.light,
    );
    void sameNames(FakeAccount account) =>
        account.changeChat('c2', name: () => 'Lena Brandt');
    final app = await open(
      tester,
      look(360, 2),
      prepare: (account) {
        sameNames(account);
        for (var i = 5; i < 14; i++) {
          account.kept[KeptPlace.end]!['c$i'] = i;
        }
        account.chats = account.chats;
      },
    );
    await app.picture('odd-1-twice', isCut: true);
    Future<void> toEnd() async {
      final list = tester
          .widget<CustomScrollView>(
            find.byWidgetPredicate((w) => w is CustomScrollView).first,
          )
          .controller!;
      list.jumpTo(list.position.maxScrollExtent);
      await app.settle();
    }

    await toEnd();
    await app.picture('odd-1-twice-end', isCut: true);
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final container = (app.phase as Unlocked).content;
    await app.showMirrored(
      UncontrolledProviderScope(
        container: container,
        child: ActionScope(
          registry: ActionRegistry(),
          keymap: Keymap.defaults,
          child: ChatList(searchFocus: focus),
        ),
      ),
    );
    await app.picture('odd-2-mirrored', isCut: true);
    await toEnd();
    await app.picture('odd-2-mirrored-end', isCut: true);
    tester.view.physicalSize = const Size(740, 740) * 2;
    await app.settle();
    await app.picture('odd-3-tablet', isCut: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
