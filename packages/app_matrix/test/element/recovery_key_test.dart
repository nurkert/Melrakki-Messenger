// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Whether Element can use a recovery key that this app has made for an identity
/// that stays, and the other way:
/// sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }
  setUpAll(loadLibrary);

  Future<String> renew(MatrixAccount account, String old) async {
    await account.ownIdentity.shows((s) => s.canRenewKey);
    final setup = await account.ownIdentity.renewKey(old);
    final key = setup.recoveryKey;
    await setup.finish(key, approve: byPassword);
    await account.ownIdentity.forgetShownKey();
    return key;
  }

  test('a new recovery key of ours opens the account in Element', () async {
    final name = await register('alice');
    final alice = await signedIn(name);
    final first = await alice.createIdentity();
    final identity = alice.identityKey;
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await bob.createChat([alice.identity!.userId]);
    await enter(alice.sdkClient!, RoomId(chat));
    final atAlice = await alice.openTimeline(chat);
    final atBob = await bob.openTimeline(chat);
    await atBob.shows((state) => state.issues.isEmpty);
    await atBob.send('before the new key');
    await atAlice.message('before the new key');
    await eventually(
      'the backup',
      () async => (await alice.sdkClient!.getRoomKeysVersionCurrent()).count > 0
          ? true
          : null,
    );

    final second = await renew(alice, first);
    expect(alice.identityKey, identity);
    final element = await ElementWeb.start();
    expect(await element.signIn(name), isTrue);
    await element.confirmWithKey(second);
    // The old message comes from the backup.
    await element.openChat(chat);
    await element.message('before the new key');
    await atBob.send('after it');
    await element.message('after it');
    await element.sendText('from Element');
    for (final message in [
      await atAlice.message('from Element', Delivery.sent),
      await atBob.message('from Element'),
    ]) {
      expect(message.protection, Protection.confirmed);
    }

    // Element makes one, and this app takes it for the next.
    // It offers that only once it was loaded again, also with a first key.
    await element.reload();
    final third = await element.changeRecoveryKey();
    await alice.ownIdentity.shows((s) => s.canRenewKey);
    await expectLater(
      alice.ownIdentity.renewKey(second),
      failsWith(AccountFailure.wrongRecoveryKey),
    );
    final fourth = await renew(alice, third);
    expect(alice.identityKey, identity);

    // The session of Element that was there all the time goes on.
    await element.openChat(chat);
    await atBob.send('after all keys');
    await element.message('after all keys');
    await element.sendText('still confirmed');
    expect(
      (await atBob.message('still confirmed')).protection,
      Protection.confirmed,
    );
    await element.look('recovery-key');
    // What docs/THREAT_MODEL.md and the screens rely on.
    // ignore: avoid_print
    print('hints: ${await element.putAwayHints()}');
    // ignore: avoid_print
    print(await element.encryptionPage());

    final next = await ElementWeb.start();
    expect(await next.signIn(name), isTrue);
    await next.confirmWithKey(fourth);
    await next.openChat(chat);
    await next.message('before the new key');
  });
}
