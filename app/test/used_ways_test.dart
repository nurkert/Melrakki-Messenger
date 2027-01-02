// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Which way to somebody is used most: its sign lies on top, and the
// conversation begins with it.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/used_ways.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  final line = find.byType(AppConversationTile);
  var now = DateTime(2026, 1, 8, 12);
  setUp(() {
    now = DateTime(2026, 1, 8, 12);
    otherClock = () => now;
  });
  tearDown(() => otherClock = null);

  String contact(String id) => '@$id:example.test';
  Chat way(String id, {int unread = 0}) => chat(
    id,
    name: 'Lena',
    contactId: contact(id),
    bridge: ChatBridge(
      service: id,
      name: id,
      bot: const Person('@bot:example.test', 'Bot'),
    ),
    unread: unread,
    last: message('from $id', sender: contact(id)),
  );

  /// [ids] as the list has them, the newest first.
  Future<AppTester> open(
    WidgetTester tester,
    List<String> ids, {
    required Map<String, int> use,
    String? unread,
  }) async {
    final app = await AppTester.create(tester);
    app.hasLaneTabs = true;
    await app.createVault();
    app.account = FakeAccount(
      chats: [for (final id in ids) way(id, unread: id == unread ? 1 : 0)],
      messages: {
        for (final id in ids) id: [message('from $id', sender: contact(id))],
      },
    )..use.addAll(use);
    await app.account.joins.join([...(ids.toList()..sort()).map(contact)]);
    await app.start();
    await app.unlock();
    await app.settle();
    return app;
  }

  ProviderContainer inside(AppTester app) => (app.phase as Unlocked).content;
  List<ServiceLook> signs(WidgetTester tester) {
    final avatar = tester.widget<AppAvatar>(
      find.descendant(of: line.first, matching: find.byType(AppAvatar)),
    );
    return [avatar.service!, ...avatar.others];
  }

  testWidgets(
    'its part of the ring comes first, in the list and in the title',
    (tester) async {
      final app = await open(
        tester,
        ['signal', 'whatsapp', 'telegram'],
        use: {'whatsapp': 90, 'telegram': 40, 'signal': 3},
      );
      const order = [
        ServiceLook.whatsapp, ServiceLook.telegram, ServiceLook.signal, //
      ];
      expect(signs(tester), order);
      // Nothing lies on the face: a ring has a part for each.
      expect(
        find.descendant(of: line.first, matching: find.byType(AppServiceBadge)),
        findsNothing,
      );
      final ring = find.byType(AppServiceRing);
      List<ServiceLook> partsIn(Finder place) => tester
          .widget<AppServiceRing>(find.descendant(of: place, matching: ring))
          .services;
      expect(partsIn(line.first), order);
      await app.tap(line.first);
      final title = tester.widget<AppAvatar>(
        find.descendant(
          of: find.byType(AppTitlePill),
          matching: find.byType(AppAvatar),
        ),
      );
      expect([title.service, ...title.others], order);
      expect(partsIn(find.byType(AppTitlePill)), order);
      // The tabs keep the order of joining.
      expect(
        tester
            .widget<AppLaneTabs>(find.byType(AppLaneTabs))
            .tabs
            .map((t) => t.id),
        ['signal', 'telegram', 'whatsapp'],
      );
    },
  );

  testWidgets('it stays for the day, and then only if another is clearly '
      'ahead', (tester) async {
    final app = await open(
      tester,
      ['signal', 'whatsapp'],
      use: {'whatsapp': 30, 'signal': 10},
    );
    expect(signs(tester).first, ServiceLook.whatsapp);
    expect(app.account.usesAsked, 1);
    app.account.use['signal'] = 500;
    app.account.chats = [...app.account.chats];
    await app.settle();
    expect(app.account.usesAsked, 1);
    expect(signs(tester).first, ServiceLook.whatsapp);
    // The next day, with only a little more.
    now = now.add(const Duration(days: 1));
    app.account.use['signal'] = 39;
    app.account.chats = [...app.account.chats];
    await app.settle();
    expect(app.account.usesAsked, 2);
    expect(signs(tester).first, ServiceLook.whatsapp);
    now = now.add(const Duration(days: 1));
    app.account.use['signal'] = 45;
    app.account.chats = [...app.account.chats];
    await app.settle();
    expect(signs(tester).first, ServiceLook.signal);
  });

  testWidgets('a way that is added is looked at at once', (tester) async {
    final app = await open(
      tester,
      ['signal', 'whatsapp'],
      use: {'signal': 9, 'telegram': 60},
    );
    expect(app.account.usesAsked, 1);
    app.account.chats = [...app.account.chats, way('telegram')];
    await app.account.joins.join([contact('signal'), contact('telegram')]);
    await app.settle();
    expect(app.account.usesAsked, 2);
    expect(signs(tester), [
      ServiceLook.telegram, ServiceLook.signal, ServiceLook.whatsapp, //
    ]);
  });

  group('the conversation begins', () {
    testWidgets('with the way that is used most', (tester) async {
      final app = await open(
        tester,
        ['signal', 'whatsapp'],
        use: {'whatsapp': 30},
      );
      await app.tap(line.first);
      expect(inside(app).read(openChatProvider), 'whatsapp');
    });

    testWidgets('with that of the newest message, if it is unread', (
      tester,
    ) async {
      final app = await open(
        tester,
        ['signal', 'whatsapp'],
        use: {'whatsapp': 30},
        unread: 'signal',
      );
      await app.tap(line.first);
      expect(inside(app).read(openChatProvider), 'signal');
    });

    testWidgets('with the one in which something was begun', (tester) async {
      final app = await open(
        tester,
        ['signal', 'whatsapp', 'telegram'],
        use: {'whatsapp': 30},
        unread: 'signal',
      );
      inside(app).read(draftsProvider).keep('telegram', 'Dear');
      await app.tap(line.first);
      expect(inside(app).read(openChatProvider), 'telegram');
      // Once it is open nothing chooses for the user.
      inside(app).read(openChatProvider.notifier).open('signal');
      await app.settle();
      await app.tap(line.first);
      expect(inside(app).read(openChatProvider), 'signal');
    });
  });

  testWidgets('with nobody joined nothing is asked', (tester) async {
    final app = await AppTester.create(tester);
    app.hasLaneTabs = true;
    await app.createVault();
    app.account = FakeAccount(chats: [way('signal')]);
    await app.start();
    await app.unlock();
    await app.settle();
    expect(app.account.usesAsked, 0);
    expect(inside(app).read(usedWaysProvider), isEmpty);
  });
}
