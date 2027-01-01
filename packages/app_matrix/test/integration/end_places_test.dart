// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/homeserver.dart';
import '../support/pinning.dart';
import '../support/test_accounts.dart';

/// The chats at the end of the list, on two devices of one person:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  final accounts = TestAccounts();

  test('both devices have one order, and the quiet mark stays alone', () async {
    final user = await register('end');
    final phone = await accounts.signIn(user);
    await phone.createIdentity();
    final ids = [
      for (final name in ['a', 'b', 'c'])
        await phone.createChat(const [], name: name),
    ];
    final mac = await accounts.signIn(user);

    String order(MatrixAccount account) {
      final kept = [
        for (final chat in account.chats)
          if (chat.isAtEnd) chat,
      ]..sort((x, y) => compareKept((x.endOrder!, x.id), (y.endOrder!, y.id)));
      return [for (final chat in kept) chat.name].join();
    }

    Future<void> shows(String expected) => eventually(
      '"$expected" on both',
      () async =>
          order(phone) == expected && order(mac) == expected ? true : null,
    );

    await phone.putAtEnd(ids[0], after: null);
    await phone.putAtEnd(ids[1], after: ids[0]);
    await phone.putAtEnd(ids[2], after: ids[0]);
    expect(order(phone), 'acb');
    await shows('acb');
    // The numbers came back exactly, so a move finds its place.
    expect(
      mac.orderAt(KeptPlace.end).numbers,
      phone.orderAt(KeptPlace.end).numbers,
    );
    await mac.putAtEnd(ids[1], after: null);
    await shows('bac');
    await mac.setQuiet(ids[0], isQuiet: true);
    await shows('bac');
    await phone.letGo(ids[0]);
    await shows('bc');
    await eventually(
      'that it is quiet',
      () async => phone.chats.firstWhere((chat) => chat.name == 'a').isFolded
          ? true
          : null,
    );
  });
}
