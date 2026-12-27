// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  testWidgets('what is shared goes out when the user looks away', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final sharing = app.account.sharing = FakeSharing();
    await app.start();
    await app.unlock();
    expect(sharing.hurries, 0);
    void look(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    look(AppLifecycleState.inactive);
    expect(sharing.hurries, 1);
    look(AppLifecycleState.resumed);
    look(AppLifecycleState.inactive);
    expect(sharing.hurries, 2);
    look(AppLifecycleState.resumed);
    // Nobody is told any more once it is locked.
    await app.lock();
    look(AppLifecycleState.inactive);
    look(AppLifecycleState.resumed);
    expect(sharing.hurries, 2);
  });

  test('the account of the tests shares like a real one', () async {
    final account = FakeAccount()..otherDrafts['a'] = const Draft('there');
    await account.saveDraft('a', const Draft('here'));
    final told = <String>[];
    account.draftChanges.listen(told.add);
    await account.swapDraft('a');
    expect(account.draftOf('a'), const Draft('there'));
    expect(account.otherDraftOf('a'), const Draft('here'));
    await account.swapDraft('a');
    expect(account.draftOf('a'), const Draft('here'));
    await account.dropOtherDraft('a');
    expect(account.otherDraftOf('a'), isNull);
    await pumpEventQueue();
    expect(told, ['a', 'a', 'a']);

    final sharing = FakeSharing();
    await sharing.turnOff(everywhere: true);
    expect(sharing.status.state, SharingState.offEverywhere);
    await expectLater(
      sharing.turnOn(recoveryKey: 'wrong'),
      throwsA(isA<AccountException>()),
    );
    await sharing.turnOn(recoveryKey: sharing.recoveryKey);
    expect(sharing.status.state, SharingState.active);
    sharing.receive(SharedKind.pins, 'a', {'order': 1});
    expect(sharing.valuesOf(SharedKind.pins), {
      'a': {'order': 1},
    });
  });
}
