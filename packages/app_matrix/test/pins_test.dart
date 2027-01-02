// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/pinning.dart';
import 'support/storage.dart';

const dan = '@dan:example.test';

String room(String name) => '!$name:example.test';

/// The chats that the user keeps at the top of the list.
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

  Future<MatrixAccount> open() async =>
      account = await storage.openAccount(httpClient: server);

  Future<void> eventually(bool Function() test) => until<void>(
    Stream<void>.periodic(const Duration(milliseconds: 5)),
    () {},
    (_) => test(),
  );

  void join(String name, {List<Map<String, Object?>> state = const []}) =>
      server.pushOther('join', room(name), {
        'state': {
          'events': [
            event('m.room.create', {}, stateKey: ''),
            member(userId, name: 'Alice'),
            event('m.room.name', {'name': name}, stateKey: ''),
            ...state,
          ],
        },
        'timeline': {
          'events': [text('hello from $name')],
        },
      });

  bool has(String name) => account!.chats.any((c) => c.id == room(name));

  Future<void> signIn(List<String> names) async {
    await (await open()).signInTo(server);
    names.forEach(join);
    await eventually(() => names.every(has));
  }

  /// The names of the pinned chats of the list, in their order.
  List<String> shown() {
    final pinned = [
      for (final chat in account!.chats)
        if (chat.isPinned) chat,
    ]..sort((a, b) => a.pinOrder!.compareTo(b.pinOrder!));
    return [for (final chat in pinned) chat.name!];
  }

  Future<List<Map<String, Object?>>> rows() => storage.opened['matrix_work']!
      .query('shared', where: "kind = 'pins'", orderBy: 'key');

  /// Stores what another device could have written.
  Future<void> writeRaw(Map<String, Object?> values) async {
    await account!.close();
    final db = await storage.open('matrix_work');
    for (final MapEntry(key: id, :value) in values.entries) {
      await db.insert('shared', {
        'account_id': userId,
        'kind': 'pins',
        'key': id,
        'value': jsonEncode(value),
        'version': 1,
        'changed_at': 1,
        'device_id': 'OTHER',
        'is_deleted': 0,
      });
    }
    await db.close();
    await open();
  }

  test(
    'hold at once, in the order of the user, also after a restart',
    () async {
      await signIn(['a', 'b', 'c']);
      expect(shown(), isEmpty);
      final first = account!.pin(room('a'), after: null);
      expect(shown(), ['a'], reason: 'before it is stored');
      await first;
      await account!.pin(room('b'), after: room('a'));
      await account!.pin(room('c'), after: null);
      expect(shown(), ['c', 'a', 'b']);
      // What happens in a chat moves nothing.
      server.pushOther('join', room('b'), {
        'timeline': {
          'events': [text('new')],
        },
      });
      await eventually(
        () => account!.chats.any(
          (c) => c.lastMessage?.content == const TextContent('new'),
        ),
      );
      expect(shown(), ['c', 'a', 'b']);

      await account!.close();
      await open();
      expect(shown(), ['c', 'a', 'b'], reason: 'before any answer');
      await account!.pin(room('b'), after: room('c'));
      // Not closed: as if the program had been killed.
      final copy = await WorkStore.open(await storage.open('matrix_work'));
      expect(copy.pinsOf(userId).ids, [room('c'), room('b'), room('a')]);
    },
  );

  test('moving one writes one row, and none if it stands there', () async {
    await signIn(['a', 'b', 'c', 'd']);
    String? last;
    for (final name in ['a', 'b', 'c', 'd']) {
      await account!.pin(room(name), after: last);
      last = room(name);
    }
    final before = await rows();
    await account!.pin(room('d'), after: room('a'));
    final after = await rows();
    expect(shown(), ['a', 'd', 'b', 'c']);
    expect(after.take(3), before.take(3));
    expect(after.last['version'], 2);
    await account!.pin(room('d'), after: room('a'));
    expect(await rows(), after);
  });

  test('go, and leave only that they are gone', () async {
    await signIn(['a', 'b']);
    await account!.pin(room('a'), after: null);
    await account!.pin(room('b'), after: room('a'));
    final gone = account!.unpin(room('a'));
    expect(shown(), ['b']);
    await gone;
    await account!.unpin(room('a'));
    expect(
      [
        for (final row in await rows())
          (row['is_deleted'], row['value'] == null),
      ],
      [(1, true), (0, false)],
    );
    expect((await rows()).first['version'], 2);
    await account!.pin(room('a'), after: null);
    expect(shown(), ['a', 'b']);
  });

  test('only chats the user is in, and behind one that is pinned', () async {
    await signIn(['a', 'b']);
    server.pushOther('invite', room('invited'), {
      'invite_state': {
        'events': [
          event(
            'm.room.member',
            {'membership': 'invite'},
            sender: dan,
            stateKey: userId,
          ),
        ],
      },
    });
    await eventually(() => account!.directory.entries.invitations.isNotEmpty);
    for (final id in [room('invited'), room('unknown'), '']) {
      await expectLater(
        account!.pin(id, after: null),
        failsWith(AccountFailure.refused),
      );
    }
    for (final after in ['a', 'b']) {
      await expectLater(
        Future(() => account!.pin(room('a'), after: room(after))),
        throwsArgumentError,
      );
    }
    expect(await rows(), isEmpty);
  });

  test('a chat that comes later takes its place', () async {
    await signIn(['a', 'c']);
    await writeRaw({
      room('a'): {'order': 1},
      room('b'): {'order': 2},
      room('c'): {'order': 3},
      room('invited'): {'order': 0},
      'nonsense': {'order': 2},
    });
    expect(shown(), ['a', 'c']);
    // One that nobody sees yet keeps its place too.
    await account!.pin(room('c'), after: null);
    await account!.pin(room('c'), after: room('a'));
    join('b');
    await eventually(() => has('b'));
    expect(shown(), ['a', 'c', 'b']);
  });

  test('odd rows take no chat away, and fields of others stay', () async {
    await signIn(['a', 'b', 'c', 'd']);
    await writeRaw({
      room('a'): {'order': 'first'},
      room('b'): {'order': 7, 'group': 'work'},
      room('c'): {'order': 7.0},
      room('d'): ['nothing to read'],
    });
    expect(shown(), ['b', 'c', 'a']);
    await account!.pin(room('b'), after: room('a'));
    expect(shown(), ['c', 'a', 'b']);
    final row = (await rows()).firstWhere((row) => row['key'] == room('b'));
    expect(jsonDecode(row['value']! as String), containsPair('group', 'work'));
    // In the place of one that could not be read.
    await account!.pin(room('d'), after: null);
    expect(shown(), ['d', 'c', 'a', 'b']);
  });

  test('what another device does is shown, once for many', () async {
    await signIn(['a', 'b', 'c']);
    await account!.pin(room('a'), after: null);
    // As the sharing puts it there.
    final store = account!.sharedStore;
    var lists = 0;
    final counting = account!.chatUpdates.listen((_) => lists++);
    // Nothing of signing in may come later and stand in for what is meant.
    for (var before = -1; before != lists;) {
      before = lists;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    lists = 0;
    for (final (i, name) in ['b', 'c'].indexed) {
      store
          .put(
            (accountId: userId, kind: SharedKind.pins, key: room(name)),
            LocalRecord(
              SharedRecord(room(name), const Stamp(5, 'OTHER'), {
                'order': -9 - i,
              }),
            ),
            tells: true,
          )
          .ignore();
    }
    expect(lists, 0);
    // Without going on to anything that waits for the server.
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(shown(), ['c', 'b', 'a']);
    expect(lists, 1);
    await counting.cancel();
  });

  group('are gone', () {
    Map<String, Object?> left(String sender) => {
      'timeline': {
        'events': [
          event(
            'm.room.member',
            {'membership': 'leave'},
            sender: sender,
            stateKey: userId,
          ),
        ],
      },
    };

    for (final (name, sender) in [
      ('after leaving elsewhere', userId),
      ('if others put the user out', dan),
    ]) {
      test(name, () async {
        await signIn(['a', 'b']);
        await account!.pin(room('a'), after: null);
        await account!.pin(room('b'), after: room('a'));
        server.pushOther('leave', room('a'), left(sender));
        await eventually(() => !has('a'));
        expect(shown(), ['b']);
        // Whoever comes back finds the chat like any other.
        join('a');
        await eventually(() => has('a'));
        expect(shown(), ['b']);
      });
    }

    test('after signing out, with everything that says so', () async {
      await signIn(['a']);
      await account!.pin(room('a'), after: null);
      await account!.signOut(loseKeys: true);
      expect(account!.chats, isEmpty);
      expect(await rows(), isEmpty);
      await account!.signInTo(server);
      join('a');
      await eventually(() => has('a'));
      expect(shown(), isEmpty);
    });
  });

  test('a workplace device keeps those of its chats only', () async {
    account = await storage.openAccount(
      httpClient: server,
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {room('a'), room('b')},
    );
    await account!.signInTo(server);
    ['a', 'b'].forEach(join);
    await eventually(() => has('a') && has('b'));
    await account!.pin(room('a'), after: null);
    await account!.pin(room('b'), after: room('a'));
    await expectLater(
      account!.pin(room('never'), after: null),
      throwsA(isA<AccountException>()),
    );
    await account!.keptChats!.remove(room('a'), loseUnsent: true);
    expect(shown(), ['b']);
    expect([for (final row in await rows()) row['key']], [room('b')]);
    // Others end it: only the note about that stays.
    server.pushOther('leave', room('b'), {
      'timeline': {
        'events': [
          event(
            'm.room.member',
            {'membership': 'leave'},
            sender: dan,
            stateKey: userId,
          ),
        ],
      },
    });
    await eventually(() => !has('b'));
    expect(account!.directory.entries.endings, hasLength(1));
    await account!.close();
    account = await storage.openAccount(
      httpClient: server,
      profile: const WorkplaceProfile(KeptDays.seven),
    );
    expect(await rows(), isEmpty);
  });
}
