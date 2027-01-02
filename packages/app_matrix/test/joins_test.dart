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

  test('who was taken apart is known, until they are one again', () async {
    bool areApart() => account.joins.now.areApart('a', 'b');
    await account.joins.join(['a', 'b']);
    final undo = await account.joins.separate('a');
    expect(areApart(), isTrue);
    await undo();
    expect(areApart(), isFalse);
    await account.joins.separate('a');
    await account.joins.join(['a', 'c']);
    expect(areApart(), isTrue);
    await account.joins.join(['b', 'a']);
    expect(areApart(), isFalse);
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

  test('mail addresses are kept by whoever knows nothing of them', () async {
    // Everything here is what a version before mail does: it reads and writes
    // the contacts as texts.
    const mail = 'mailto:lena@example.net';
    await account.joins.join(['a', mail]);
    expect(all(), [
      ['a', mail],
    ]);
    await account.joins.join(['a', 'b']);
    expect(all().single, unorderedEquals(['a', 'b', mail]));
    await account.joins.rename({'a', 'b'}, 'Lena');
    expect(all().single, hasLength(3));
    await account.close();
    account = await storage.openAccount(httpClient: server);
    expect(all().single, unorderedEquals(['a', 'b', mail]));
    final undo = await account.joins.separate('a');
    expect(all().single, unorderedEquals(['b', mail]));
    await undo();
    expect(all().single, unorderedEquals(['a', 'b', mail]));
  });

  test('a conversation by mail leaves with all of its addresses', () async {
    const mails = ['mailto:l@example.net', 'mailto:l@example.org'];
    await account.joins.join(['a', ...mails]);
    final undo = await account.joins.separate(mails.first, along: mails);
    expect(all(), isEmpty);
    for (final one in mails) {
      expect(account.joins.now.areApart('a', one), isTrue);
    }
    await undo();
    expect(all(), [
      ['a', ...mails],
    ]);
    // Mails alone are nobody here.
    await account.joins.separate('a');
    expect(all(), isEmpty);
  });

  test('a name by hand is never stored with a mail address', () async {
    await account.joins.rename({'a'}, 'Lena');
    await account.joins.join(['a', 'mailto:l@example.net', 'b']);
    expect(account.joins.now.names['b'], 'Lena');
    expect(account.joins.now.names['mailto:l@example.net'], isNull);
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

  group('a name by hand', () {
    String? nameOf(String contact) => account.joins.now.names[contact];

    test('holds after a start, and can be taken back', () async {
      final undo = await account.joins.rename({'a'}, 'Lena');
      expect(nameOf('a'), 'Lena');
      await undo();
      expect(nameOf('a'), isNull);
      await account.joins.rename({'a'}, 'Lena');
      await account.close();
      account = await storage.openAccount(httpClient: server);
      expect(nameOf('a'), 'Lena');
      await account.joins.rename({'a'}, null);
      expect(nameOf('a'), isNull);
    });

    test('goes along when somebody is joined, and stays with both', () async {
      await account.joins.rename({'b'}, 'Lena');
      final undo = await account.joins.join(['a', 'b']);
      expect((nameOf('a'), nameOf('b')), ('Lena', 'Lena'));
      await undo();
      expect((nameOf('a'), nameOf('b')), (null, 'Lena'));
      await account.joins.join(['a', 'b']);
      await account.joins.separate('a');
      expect((nameOf('a'), nameOf('b')), ('Lena', 'Lena'));
      // From now on each has one of its own.
      await account.joins.rename({'a'}, 'Mira');
      expect((nameOf('a'), nameOf('b')), ('Mira', 'Lena'));
    });

    test('of whom the user started from comes first', () async {
      await account.joins.rename({'a'}, 'Lena');
      await account.joins.rename({'b'}, 'Lenchen');
      await account.joins.join(['b', 'a']);
      expect((nameOf('a'), nameOf('b')), ('Lenchen', 'Lenchen'));
    });

    test('goes when the user signs out', () async {
      await account.joins.rename({'a'}, 'Lena');
      await account.signOut();
      expect(nameOf('a'), isNull);
    });
  });
}
