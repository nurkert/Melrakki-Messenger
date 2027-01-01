// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

/// Who is the same person, as the vault keeps it.
void main() {
  late FakeServer server;
  late Storage storage;
  late MatrixAccount account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  List<List<String>> all() => [
    for (final person in account.joins.now.all) person.contacts,
  ];

  test('it holds at once, after a start, and can be taken back', () async {
    final told = <int>[];
    final changes = account.joins.changes.listen((p) => told.add(p.all.length));
    addTearDown(changes.cancel);
    final undo = await account.joins.join(['a', 'b']);
    expect(all(), [
      ['a', 'b'],
    ]);
    await pumpEventQueue();
    expect(told, [1]);

    await account.close();
    account = await storage.openAccount(httpClient: server);
    expect(all(), [
      ['a', 'b'],
    ]);
    // What takes it back belongs to the session before.
    await expectLater(undo(), throwsA(anything));

    final apart = await account.joins.separate('a');
    expect(all(), isEmpty);
    await apart();
    expect(all(), [
      ['a', 'b'],
    ]);
  });

  test('two persons become one, and two again', () async {
    await account.joins.join(['a', 'b']);
    await account.joins.join(['c', 'd']);
    final undo = await account.joins.join(['b', 'c']);
    expect(all(), [
      ['a', 'b', 'c', 'd'],
    ]);
    await undo();
    expect(
      all(),
      unorderedEquals([
        ['a', 'b'],
        ['c', 'd'],
      ]),
    );
  });

  test('one leaves, and the others stay together', () async {
    await account.joins.join(['a', 'b']);
    await account.joins.join(['a', 'c']);
    await account.joins.separate('b');
    expect(all(), [
      ['a', 'c'],
    ]);
  });

  test('nobody is joined with themselves', () async {
    await expectLater(
      () => account.joins.join(['a', 'a']),
      failsWith(AccountFailure.wrongState),
    );
    await expectLater(
      () => account.joins.separate('a'),
      failsWith(AccountFailure.wrongState),
    );
  });

  test('signing out forgets it', () async {
    await account.joins.join(['a', 'b']);
    await account.signOut();
    expect(all(), isEmpty);
    final rows = await storage.opened['matrix_work']!.query('shared');
    expect(rows, isEmpty);
  });
}
