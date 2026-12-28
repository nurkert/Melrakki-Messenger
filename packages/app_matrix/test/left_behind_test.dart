// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';

const other = '!other:example.test';

/// What a newer version of the app, or a program that was ended, leaves in the
/// databases.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<void> close() async {
    await account!.close();
    account = null;
  }

  Future<MatrixAccount> signedIn() async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(server, [text('here')]);
    return account!;
  }

  Future<List<Map<String, Object?>>> rows(String file, String table) =>
      storage.inspect(file, (db) => db.query(table));

  Map<String, Object?> ending(String chat, String kind) => {
    'chat_id': chat,
    'kind': kind,
    'by_id': '@bob:example.test',
    'by_name': 'Bob',
    'time': 1000,
  };

  test('kinds of a newer version do not keep the account away', () async {
    await signedIn();
    await close();
    await storage.inspect('matrix_work', (db) async {
      for (final (kind, chat) in [
        ('invented', roomId),
        ('markUnread', roomId),
        ('invented', other),
      ]) {
        await db.insert('actions', {
          'id': '$kind $chat',
          'chat_id': chat,
          'kind': kind,
          'target': '',
          'has_failed': 0,
        });
      }
      await db.insert('ended_chats', ending(roomId, 'invented'));
      await db.insert('ended_chats', ending(other, 'invented'));
      await db.insert('ended_chats', ending('!banned:example.test', 'banned'));
    });

    account = await storage.openAccount(httpClient: server);
    expect(account!.chats.single.isMarkedUnread, isTrue);
    await until(
      account!.directory.entryUpdates,
      () => account!.directory.entries,
      (e) => e.endings.isNotEmpty,
    );
    expect(
      account!.directory.entries.endings.single.chatId,
      '!banned:example.test',
    );
    await account!.reaches(AccountState.online);
    // In this chat the user is again, so its ending is over.
    server.pushRoom(timeline: [text('back')]);
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (c) => c.single.lastMessage?.content == const TextContent('back'),
    );
    await close();
    // What is not understood waits for the version that wrote it.
    expect([
      for (final row in await rows('matrix_work', 'actions')) row['id'],
    ], containsAll(['invented $roomId', 'invented $other']));
    expect([
      for (final row in await rows('matrix_work', 'ended_chats'))
        row['chat_id'],
    ], unorderedEquals([other, '!banned:example.test']));
  });

  test('an ending of a newer kind grows old on a workplace device', () async {
    final now = DateTime.utc(2027, 3);
    await storage.openAccount(httpClient: server).then((a) => a.close());
    await storage.inspect(
      'matrix_work',
      (db) => db.insert('ended_chats', ending(other, 'invented')),
    );
    final db = await storage.open('matrix_work');
    addTearDown(db.close);
    final store = await WorkStore.open(db, now: () => now);
    await store.saveDraft(userId, other, const Draft('unsent'), isUrgent: true);
    await store.keepOnly(const {});
    expect(store.draftOf(userId, other), isNotNull);
    await store.dropOld(DateTime.fromMillisecondsSinceEpoch(1000), now: now);
    expect(await db.query('ended_chats'), hasLength(1));
    await store.dropOld(DateTime.fromMillisecondsSinceEpoch(1001), now: now);
    expect(await db.query('ended_chats'), isEmpty);
    // Without the ending nothing holds the draft any more.
    await store.keepOnly(const {});
    expect(store.draftOf(userId, other), isNull);
  });

  test('a sign-out that was cut off is finished at the next start', () async {
    await signedIn();
    await close();
    await storage.inspect('matrix_files', (db) async {
      await db.insert('files', {
        'account_id': userId,
        'chat_id': roomId,
        'message_id': r'$file',
        'part': 'file',
        'size': 3,
        'used_at': 1,
        'is_unsent': 0,
      });
      await db.insert('pieces', {
        'file_id': 1,
        'position': 0,
        'data': Uint8List.fromList([1, 2, 3]),
      });
      await db.insert('written_chats', {
        'account_id': userId,
        'chat_id': other,
      });
    });
    await storage.inspect('matrix_trust', (db) async {
      await db.insert('own_identity', {'name': 'sharing', 'value': 'secret'});
      await db.insert('own_identity', {'name': 'signUp', 'value': 'odd'});
    });
    expect(await rows('matrix_files', 'files'), hasLength(1));

    // The program ended once the messages were deleted, and the session.
    await storage.inspect('matrix', (Database db) async {
      final tables = await db.query(
        'sqlite_master',
        where: "type = 'table' AND name LIKE 'box_%'",
      );
      for (final table in tables) {
        await db.delete('${table['name']}');
      }
    });
    account = await storage.openAccount(httpClient: server);
    expect(account!.state, AccountState.signedOut);
    await close();
    for (final table in ['files', 'pieces', 'written_chats', 'unfinished']) {
      expect(await rows('matrix_files', table), isEmpty, reason: table);
    }
    expect(await rows('matrix_trust', 'own_identity'), isEmpty);
    expect(await rows('matrix_trust', 'identities'), isEmpty);
  });
}
