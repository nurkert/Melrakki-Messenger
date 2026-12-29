// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/bridged_chats.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/storage.dart';

const _chat = '!chat:example.test';

/// How long a chat that a bridge has just brought is kept out of the list.
void main() {
  setUpAll(loadLibrary);

  test('once for a moment, and never again', () async {
    final storage = await Storage.temporary();
    final account = await storage.openAccount();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final work = await WorkStore.open(db);
    final shown = <Set<String>>[];
    final chats = BridgedChats(
      account.bridges,
      work.botChats,
      null,
      onChanged: (ids, {required isAll}) => shown.add(ids),
      onBridges: () {},
    );
    // Joining has failed: nothing is held back, and somebody is told.
    chats.expect(_chat);
    expect(chats.isComing(_chat), isTrue);
    chats.arrived(_chat, isHere: false);
    expect(chats.isComing(_chat), isFalse);
    expect(shown, [
      {_chat},
    ]);

    chats
      ..expect(_chat)
      ..arrived(_chat);
    expect(chats.isComing(_chat), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 5200));
    expect(chats.isComing(_chat), isFalse);
    expect(shown, hasLength(2));

    // Thrown out and invited once more.
    chats.expect(_chat);
    expect(chats.isComing(_chat), isFalse);
    chats.arrived(_chat);
    expect(chats.isComing(_chat), isFalse);

    chats.detach();
    await db.close();
    await account.close();
    storage.delete();
  });
}
