// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app/src/media/avatar_store.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/notices/system_notices.dart';
import 'package:app/src/people/avatar_viewer.dart';
import 'package:app/src/shared/avatars.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_pictures.dart';

const phone = Size(390, 800);

/// A few bytes that claim to be a PNG of 60000 x 60000 pixels.
final huge = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAA6mAAAOpgCAIAAAAPsOIVAAAAEUlEQVR42mNgGAWjYBQMdwAAA+'
  'gAAc5JTFgAAAAASUVORK5CYII=',
);

void testApp(String description, WidgetTesterCallback body) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.linux),
);

void main() {
  late Uint8List face;
  late Uint8List other;

  Future<void> paint(WidgetTester tester) => tester.runAsync(() async {
    face = await paintedPng(Scene.lake, 160, 160);
    other = await paintedPng(Scene.dunes, 160, 90);
  });

  Future<AppTester> open(
    WidgetTester tester, {
    List<Chat>? chats,
    void Function(FakeAccount account)? prepare,
    Size size = desktop,
  }) async {
    await paint(tester);
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats:
          chats ??
          [
            chat('b', name: 'Ben', contactId: ben, pictureId: 'ben'),
            chat(
              'g',
              name: 'Harz',
              people: ['Ben', 'Mira'],
              isDirect: false,
              pictureId: 'harz',
            ),
          ],
      messages: {
        'b': [message('hello')],
        'g': [message('hi all', sender: mira)],
      },
    );
    prepare?.call(app.account);
    await app.start(size: size);
    await app.unlock();
    return app;
  }

  Finder tile(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byType(AppConversationTile),
  );
  AppAvatar avatarIn(WidgetTester tester, Finder place) =>
      tester.widget<AppAvatar>(
        find.descendant(of: place, matching: find.byType(AppAvatar)).first,
      );

  testApp('letters stand there until the server has answered', (tester) async {
    final holding = Completer<void>();
    final app = await open(
      tester,
      prepare: (a) => a.pictures
        ..holding = holding
        ..server['ben'] = face,
    );
    expect(app.account.pictures.asked, containsAll(['ben', 'harz']));
    expect(avatarIn(tester, tile('Ben')).picture, isNull);
    expect(
      find.descendant(of: tile('Ben'), matching: find.text('B')),
      findsOneWidget,
    );
    final before = tester.getRect(tile('Ben'));
    holding.complete();
    await app.until(() => avatarIn(tester, tile('Ben')).picture != null);
    expect(avatarIn(tester, tile('Ben')).fadesIn, isTrue);
    expect(
      find.descendant(of: tile('Ben'), matching: find.text('B')),
      findsNothing,
    );
    expect(tester.getRect(tile('Ben')), before);
    // The server has none of the group.
    expect(avatarIn(tester, tile('Harz')).picture, isNull);
    expect(avatarIn(tester, tile('Harz')).icon, AppIcons.group);
  });

  testApp('what is stored is in the first frame of the list', (tester) async {
    await paint(tester);
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        for (var i = 0; i < 30; i++)
          chat('c$i', name: 'Chat $i', isDirect: false, pictureId: 'p$i'),
      ],
    );
    app.account.pictures.here.addAll({
      for (var i = 0; i < 30; i++) 'p$i': face,
    });
    await app.start(size: phone);
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Frame by frame, until the list is there for the first time.
    for (var i = 0; tile('Chat 0').evaluate().isEmpty; i++) {
      if (i > 2000) fail('waited too long');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 1));
    }
    for (var i = 0; tile('Chat $i').evaluate().isNotEmpty; i++) {
      if (tester.getTopLeft(tile('Chat $i')).dy >= phone.height) break;
      expect(
        avatarIn(tester, tile('Chat $i')).picture,
        isNotNull,
        reason: '$i',
      );
      expect(avatarIn(tester, tile('Chat $i')).fadesIn, isFalse);
    }
    expect(app.account.pictures.asked, isEmpty);
    await app.settle();
  });

  testApp('a lock takes all of them out of the memory', (tester) async {
    final app = await open(
      tester,
      prepare: (a) => a.pictures.here['ben'] = face,
    );
    await app.until(() => avatarIn(tester, tile('Ben')).picture != null);
    final phase = app.phase as Unlocked;
    final store = phase.content.read(avatarStoreProvider);
    expect(store.bytes, greaterThan(0));
    await app.lock();
    expect(store.bytes, 0);
    expect(find.byType(RawImage), findsNothing);
  });

  testApp('another picture takes the place of the old one, without letters', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (a) => a.pictures.server['ben'] = face,
    );
    await app.until(() => avatarIn(tester, tile('Ben')).picture != null);
    final holding = app.account.pictures.holding = Completer<void>();
    app.account.pictures.server['new'] = other;
    app.account.changeChat('b', pictureId: () => 'new');
    await app.settle();
    // The old one stays until the new one is here.
    final old = avatarIn(tester, tile('Ben')).picture!;
    expect(old.height, old.width);
    holding.complete();
    await app.until(
      () => !avatarIn(tester, tile('Ben')).picture!.isCloneOf(old),
    );
    expect(avatarIn(tester, tile('Ben')).fadesIn, isFalse);
    app.account.changeChat('b', pictureId: () => null);
    await app.settle();
    expect(avatarIn(tester, tile('Ben')).picture, isNull);
    expect(
      find.descendant(of: tile('Ben'), matching: find.text('B')),
      findsOneWidget,
    );
  });

  testApp('one that claims to be huge, or is none, is refused', (tester) async {
    final app = await open(
      tester,
      prepare: (a) => a.pictures
        ..here['ben'] = huge
        ..server['harz'] = Uint8List.fromList(utf8.encode('<svg/>')),
    );
    await app.until(() => app.account.pictures.refused.length == 2);
    expect(app.account.pictures.refused, unorderedEquals(['ben', 'harz']));
    // The letters are back.
    expect(
      find.descendant(of: tile('Ben'), matching: find.text('B')),
      findsOneWidget,
    );
    // And nobody tries again with every frame.
    app.account.changeChat('b', unread: 3);
    await app.settle();
    expect(app.account.pictures.refused, hasLength(2));
  });

  testApp('only what is seen is asked for, and not while the list flies', (
    tester,
  ) async {
    final app = await open(
      tester,
      size: phone,
      chats: [
        for (var i = 0; i < 500; i++)
          chat('c$i', name: 'Chat $i', isDirect: false, pictureId: 'p$i'),
      ],
      prepare: (a) => a.pictures.holding = Completer<void>(),
    );
    final pictures = app.account.pictures;
    expect(pictures.asked.length, lessThan(25));
    expect(pictures.asked, contains('p0'));
    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, -700),
      9000,
    );
    await tester.pump(const Duration(milliseconds: 16));
    final before = pictures.asked.length;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(pictures.asked, hasLength(before));
    // The first ones are out of sight, so nobody waits for them.
    expect(pictures.cancelled, contains('p0'));
    await tester.pumpAndSettle();
    final seen = [
      for (final element in find.byType(ChatAvatar).evaluate())
        (element.widget as ChatAvatar).chat!.pictureId!,
    ];
    expect(pictures.asked, containsAll(seen));
    expect(pictures.asked.length, lessThan(120));
  });

  testApp('a stored one further down is there without a fade', (tester) async {
    final app = await open(
      tester,
      size: phone,
      chats: [
        for (var i = 0; i < 60; i++)
          chat('c$i', name: 'Chat $i', isDirect: false, pictureId: 'p$i'),
      ],
      prepare: (a) =>
          a.pictures.here.addAll({for (var i = 0; i < 60; i++) 'p$i': face}),
    );
    await tester.dragUntilVisible(
      find.text('Chat 40'),
      find.byType(Scrollable).first,
      const Offset(0, -200),
    );
    await app.until(() => avatarIn(tester, tile('Chat 40')).picture != null);
    expect(avatarIn(tester, tile('Chat 40')).fadesIn, isFalse);
    expect(app.account.pictures.asked, isEmpty);
  });

  testApp('of many members only those in sight are asked for', (tester) async {
    final app = await open(tester);
    final settings = await app.account.openSettings('g') as FakeSettings;
    settings.show(
      ChatSettingsState(
        name: 'Harz',
        rights: settings.state.rights,
        hasAllMembers: true,
        memberCount: 40,
        members: [
          for (var i = 0; i < 40; i++)
            ChatMember(
              person: Person('@m$i:example.org', 'M$i', pictureId: 'm$i'),
              state: MemberState.joined,
              role: ChatRole.member,
            ),
        ],
      ),
    );
    await app.tap(tile('Harz'));
    await app.tap(find.byType(AppTitlePill));
    await app.tap(find.text('People'));
    Iterable<String> asked() =>
        app.account.pictures.asked.where((id) => id.startsWith('m'));
    expect(asked(), contains('m0'));
    expect(asked(), isNot(contains('m39')));
    await tester.scrollUntilVisible(
      find.text('M39'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(AppDialog),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    await app.settle();
    expect(asked(), contains('m39'));
  });

  testApp('a notice has it only where names are shown, and loads none', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (a) => a.pictures.here['ben'] = face,
    );
    final content = (app.phase as Unlocked).content;
    Future<NoticePicture?> Function()? offered() =>
        app.notices.pictures.values.lastOrNull;
    Future<void> tell(String id, String sender) async {
      app.account.tell(id, [message('news', sender: sender)]);
      await tester.pump(NoticeKeeper.pause);
      await app.settle();
    }

    await tell('b', ben);
    expect(app.notices.shown, isNotEmpty);
    expect(offered(), isNull);
    content.read(noticeLevelProvider.notifier).set(NoticeLevel.full);
    await tell('b', ben);
    final picture = (await tester.runAsync(offered()!))!;
    expect(picture.pixels, hasLength(picture.side * picture.side * 4));
    // Cut to a circle.
    expect(picture.pixels[3], 0);
    final asked = app.account.pictures.asked.length;
    await tell('g', mira);
    expect(await offered()!(), isNull);
    expect(app.account.pictures.asked, hasLength(asked));
  });

  testApp('a press in the details shows it large, and goes back', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (a) => a.pictures.server['ben'] = face,
    );
    await app.tap(tile('Ben'));
    await app.tap(find.byType(AppTitlePill));
    await app.until(() => find.byType(AvatarButton).evaluate().isNotEmpty);
    await app.tap(find.byType(AvatarButton));
    await app.until(
      () => find
          .descendant(
            of: find.byType(AvatarViewer),
            matching: find.byType(RawImage),
          )
          .evaluate()
          .isNotEmpty,
    );
    expect(
      find.descendant(of: find.byType(AppViewer), matching: find.text('Ben')),
      findsOneWidget,
    );
    await app.tap(find.bySemanticsLabel('Close').last);
    await app.settle();
    expect(find.byType(AvatarViewer), findsNothing);
    expect(find.byType(AvatarButton), findsOneWidget);
  });

  testApp('the own one is cut, sent with progress, and put back', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (a) => a.pictures
        ..server['old'] = face
        ..shares = const [0.25, 0.5],
    );
    final pictures = app.account.pictures;
    pictures.me = const Person(anna, 'Anna', pictureId: 'old');
    app.picked = other;
    await app.tap(find.bySemanticsLabel('Account').first);
    await app.tap(find.text('Change picture'));
    expect(find.textContaining('It is not encrypted'), findsOneWidget);
    await app.press('Choose picture');
    await app.until(() => find.byType(AppPictureCut).evaluate().isNotEmpty);
    await tester.drag(find.byType(AppPictureCut), const Offset(40, 0));
    await app.settle();
    final sending = Completer<void>();
    pictures.delay = sending.future;
    await tester.tap(find.widgetWithText(AppButton, 'Use picture'));
    await app.until(
      () => find.text('Sending the picture, 50 percent').evaluate().isNotEmpty,
    );
    sending.complete();
    await app.until(
      () => find.text('The picture is changed.').evaluate().isNotEmpty,
    );
    expect(pictures.me!.pictureId, isNot('old'));
    expect(pictures.server[pictures.me!.pictureId], isNot(other));
    await app.press('Undo');
    expect(pictures.calls.last, 'putMineBack old');
    expect(pictures.me!.pictureId, 'old');
    expect(find.text('The picture is changed.'), findsNothing);
    await app.press('Remove');
    expect(pictures.calls.last, 'setMine null');
  });

  testApp('the own one stands for the account at the head of the list', (
    tester,
  ) async {
    final app = await open(
      tester,
      size: phone,
      prepare: (a) => a.pictures.server['mine'] = face,
    );
    final button = find
        .ancestor(
          of: find.bySemanticsLabel('Account').first,
          matching: find.byType(AppIconButton),
        )
        .first;
    Finder symbol() => find.descendant(
      of: button,
      matching: find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == AppIcons.person,
      ),
    );
    final pictures = app.account.pictures;
    pictures.me = const Person(anna, 'Anna');
    await app.settle();
    expect(symbol(), findsOneWidget);
    final before = tester.getRect(button);

    pictures.me = const Person(anna, 'Anna', pictureId: 'mine');
    await app.until(
      () => find
          .descendant(of: button, matching: find.byType(RawImage))
          .evaluate()
          .isNotEmpty,
    );
    expect(symbol(), findsNothing);
    expect(tester.getRect(button), before);
    expect(find.bySemanticsLabel('Account'), findsOneWidget);
    await app.tap(button);
    expect(find.text('Change picture'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();

    pictures.me = const Person(anna, 'Anna');
    await app.settle();
    expect(symbol(), findsOneWidget);
  });

  testApp('the part can be chosen on a small phone with 200 % text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await open(tester, size: const Size(360, 640));
    app.picked = other;
    await app.tap(find.bySemanticsLabel('Account').first);
    await app.tap(find.text('Change picture'));
    await app.press('Choose picture');
    await app.until(() => find.byType(AppPictureCut).evaluate().isNotEmpty);
    expect(tester.takeException(), isNull);
    await app.press('Use picture');
    await app.until(
      () => find.text('The picture is changed.').evaluate().isNotEmpty,
    );
    await app.press('Undo');
    expect(app.account.pictures.calls.last, startsWith('putMineBack'));
    expect(tester.takeException(), isNull);
  });

  testApp('a file that is no picture is said, and nothing is sent', (
    tester,
  ) async {
    final app = await open(tester);
    app.picked = Uint8List.fromList(utf8.encode('no picture'));
    await app.tap(find.bySemanticsLabel('Account').first);
    await app.tap(find.text('Change picture'));
    await app.press('Choose picture');
    await app.until(
      () => find
          .text('This picture cannot be used here. Try another one.')
          .evaluate()
          .isNotEmpty,
    );
    expect(app.account.pictures.calls, isEmpty);
  });
}
