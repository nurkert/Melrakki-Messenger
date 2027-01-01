// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/home/chat_tile.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Whoever has bridges has a thousand chats. Only those near the screen may
/// cost anything.
void main() {
  testWidgets(
    'only the rows near the screen are built, however many chats there are',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = FakeAccount();
      app.account.chats = [
        for (var i = 0; i < 3000; i++) chat('c$i', name: 'Chat number $i'),
      ];
      await app.start(size: const Size(390, 844));
      await app.unlock();
      int rows() =>
          find.byType(ChatTile, skipOffstage: false).evaluate().length;
      expect(rows(), inInclusiveRange(8, 30));
      // While a bridge brings more of them.
      for (var i = 0; i < 20; i++) {
        app.account.addChat(chat('new$i', name: 'New chat $i'));
        await tester.pump(const Duration(milliseconds: 16));
        expect(rows(), lessThan(40));
      }
      await app.settle();
      await tester.fling(
        find.byType(ChatTile).at(3),
        const Offset(0, -600),
        6000,
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(rows(), lessThan(40));
      }
      await app.settle();
    },
  );
}
