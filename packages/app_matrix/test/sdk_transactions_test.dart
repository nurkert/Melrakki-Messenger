// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Transactions of the corrected SDK copy in every order: whatever way one ends,
// the place of the sync, the content and the cache agree. See
// sdk_cache_test.dart.

// The class is not exported, but every timeline depends on it.
// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/src/database/sqflite_box.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/counted_database.dart';

void main() {
  late BoxCollection collection;
  late Box<List<dynamic>> lists;
  late Box<String> texts;
  late CountedDatabase database;

  /// What is in the database, past the cache.
  Future<Map<String, Object?>> stored() async => {
    for (final row in await database.query('lists'))
      row['k']! as String: jsonDecode(row['v']! as String),
    for (final row in await database.query('texts'))
      row['k']! as String: row['v'],
  };

  setUp(() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    database = CountedDatabase(db);
    collection = await BoxCollection.open('test', {
      'lists',
      'texts',
    }, sqfliteDatabase: database);
    lists = collection.openBox('lists');
    texts = collection.openBox('texts');
    await lists.put('room', ['old']);
  });

  test(
    'one that is begun while the outer one is written stays whole',
    () async {
      final late = Completer<void>();
      late Future<void> inner;
      database.beforeCommit = () async {
        database.beforeCommit = null;
        late.complete();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      };
      await collection.transaction(() async {
        // As work of the store that nobody waits for.
        inner = late.future.then(
          (_) => collection.transaction(() async {
            await lists.put('late', ['a']);
            await Future<void>.delayed(const Duration(milliseconds: 20));
            expect((await stored()).keys, isNot(contains('late')));
            await texts.put('late too', 'b');
          }),
        );
        await lists.put('room', ['new', 'old']);
        await texts.put('place', '1');
      });
      // Another one follows at once, and must not get into that.
      final next = collection.transaction(() async {
        await texts.put('place', '2');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect((await stored())['place'], '1');
        await lists.put('room', ['newer', 'new', 'old']);
      });
      await Future.wait([inner, next]);
      expect(await stored(), {
        'room': ['newer', 'new', 'old'],
        'place': '2',
        'late': ['a'],
        'late too': 'b',
      });
    },
  );

  test('one that nobody waits for is stored with the outer one', () async {
    late Future<void> inner;
    await collection.transaction(() async {
      inner = collection.transaction(() async {
        await texts.put('first', 'a');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await lists.put('second', ['b']);
      });
      await texts.put('place', '1');
    });
    expect(await stored(), {
      'room': ['old'],
      'first': 'a',
      'second': ['b'],
      'place': '1',
    });
    await inner;
  });

  test('one that nobody waits for goes with an outer one that fails', () async {
    late Future<void> inner;
    await expectLater(
      collection.transaction(() async {
        inner = collection.transaction(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await lists.put('room', ['lost', 'old']);
        });
        throw StateError('invented');
      }),
      throwsStateError,
    );
    await inner;
    expect(await lists.get('room'), ['old']);
    expect(await stored(), {
      'room': ['old'],
    });
  });

  test('one that fails does not end the outer one', () async {
    await collection.transaction(() async {
      await texts.put('place', '1');
      await expectLater(
        collection.transaction(() async {
          await texts.put('part', 'a');
          throw StateError('invented');
        }),
        throwsStateError,
      );
      expect(await stored(), {
        'room': ['old'],
      });
      await lists.put('room', ['new', 'old']);
    });
    // There is no way back for a part, but memory and disk say the same.
    expect(await texts.get('part'), 'a');
    expect(await stored(), {
      'room': ['new', 'old'],
      'part': 'a',
      'place': '1',
    });
  });

  test('a write from outside does not bring back an older list', () async {
    // It has begun, and only then a sync adds something.
    final outside = lists.put('room', ['mine', 'old']);
    await collection.transaction(() async {
      await lists.put('room', ['new', ...(await lists.get('room'))!]);
    });
    await outside;
    expect(await lists.get('room'), ['new', 'mine', 'old']);
    expect((await stored())['room'], ['new', 'mine', 'old']);
  });

  test('a deletion from outside does not hide a newer list', () async {
    final outside = lists.delete('room');
    await collection.transaction(() async {
      await lists.put('room', ['new', ...?await lists.get('room')]);
    });
    await outside;
    expect(await lists.get('room'), ['new']);
    expect((await stored())['room'], ['new']);
  });

  test('a write from outside that fails is not in the cache', () async {
    await database.execute(
      'CREATE TRIGGER full BEFORE INSERT ON lists '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    await expectLater(lists.put('room', ['lost']), throwsA(anything));
    await expectLater(lists.put('other', ['lost']), throwsA(anything));
    await database.execute(
      'CREATE TRIGGER busy BEFORE DELETE ON lists '
      "BEGIN SELECT RAISE(ABORT, 'busy'); END",
    );
    await expectLater(lists.delete('room'), throwsA(anything));
    expect(await lists.get('room'), ['old']);
    expect(await lists.getAllKeys(), ['room']);
  });

  test('after a full disk everything goes on', () async {
    await database.execute(
      'CREATE TRIGGER full BEFORE INSERT ON texts '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    Future<void> sync() => collection.transaction(() async {
      await lists.put('room', ['new', ...(await lists.get('room'))!]);
      await lists.put('second', ['a']);
      await texts.put('place', '1');
    });
    expect(await lists.getAllKeys(), ['room']);
    await expectLater(sync(), throwsA(anything));
    expect(await lists.get('room'), ['old']);
    expect(await lists.getAllKeys(), ['room']);
    expect(await texts.get('place'), isNull);
    await database.execute('DROP TRIGGER full');
    await sync();
    expect(await stored(), {
      'room': ['new', 'old'],
      'second': ['a'],
      'place': '1',
    });
  });

  test('all values are those that were written in the transaction', () async {
    await lists.put('gone', ['a']);
    await collection.transaction(() async {
      await lists.put('room', ['new', 'old']);
      await lists.put('second', ['b']);
      await lists.delete('gone');
      expect(await lists.getAllValues(), {
        'room': ['new', 'old'],
        'second': ['b'],
      });
    });
  });

  test('what was cleared does not come back', () async {
    await texts.put('gone', 'a');
    texts.clearQuickAccessCache();
    await collection.transaction(() async {
      await texts.clear();
      expect(await texts.get('gone'), isNull);
      expect(await texts.getAll(['gone', 'new']), [null, null]);
      expect(await texts.getAllKeys(), isEmpty);
      await texts.put('new', 'b');
      expect(await texts.getAllValues(), {'new': 'b'});
    });
    expect(await texts.get('gone'), isNull);
    expect(await texts.getAllKeys(), ['new']);
    // And back if that was not stored.
    await expectLater(
      collection.transaction(() async {
        await texts.clear();
        expect(await texts.get('new'), isNull);
        throw StateError('invented');
      }),
      throwsStateError,
    );
    expect(await texts.get('new'), 'b');
    expect(await texts.getAllKeys(), ['new']);
  });

  /// Syncs that are stored next to work of all kinds. Each one adds its number to
  /// two lists and notes it as the place. The model is that the lists hold
  /// exactly the numbers of the syncs that were stored.
  for (var seed = 0; seed < 60; seed++) {
    test('whole or not at all, in the random order $seed', () async {
      final random = Random(seed);
      var fails = false;
      database.beforeCommit = () async {
        await Future<void>.delayed(Duration(microseconds: random.nextInt(300)));
        if (fails) throw StateError('the disk is full');
      };
      Future<void> pause() => random.nextBool()
          ? Future<void>.value()
          : Future<void>.delayed(Duration(microseconds: random.nextInt(300)));
      Future<void> add(String key, String id) async {
        await pause();
        final before = await lists.get(key) ?? const [];
        await lists.put(key, [id, ...before]);
      }

      /// The place and the lists as the database has them.
      Future<void> agree() async {
        final now = await stored();
        final a = [...?now['a'] as List?];
        final b = [...?now['b'] as List?];
        expect(a, b);
        expect(now['place'] ?? '', a.firstOrNull ?? '');
        expect(a.toSet(), hasLength(a.length));
      }

      final wanted = <String>[];
      final loose = <Future<void>>[];
      final parts = <String>{};
      for (var i = 0; i < 25; i++) {
        final id = '$i';
        final throwsAtEnd = random.nextInt(6) == 0;
        fails = random.nextInt(6) == 0;
        // Of others at the same time, with a list of its own.
        for (var n = random.nextInt(3); n > 0; n--) {
          loose.add(
            collection
                .transaction(() async {
                  await add('other a', '$i $n');
                  await add('other b', '$i $n');
                })
                .onError((_, _) {}),
          );
        }
        final sync = collection.transaction(() async {
          await add('a', id);
          if (random.nextBool()) {
            // Nobody waits for it, and it begins now or later.
            loose.add(
              pause().then((_) async {
                await pause();
                await collection
                    .transaction(() async {
                      await add('part a', id);
                      await add('part b', id);
                    })
                    .onError((_, _) {});
              }),
            );
          }
          if (random.nextBool()) {
            await collection.transaction(pause);
          }
          if (random.nextInt(4) == 0) {
            await collection
                .transaction(() async => throw StateError('inner'))
                .onError((_, _) {});
          }
          await add('b', id);
          await texts.put('place', id);
          if (throwsAtEnd) throw StateError('invented');
        });
        await sync.then((_) => wanted.insert(0, id), onError: (_) {});
        parts.add(id);
        await agree();
      }
      fails = false;
      await Future.wait(loose);
      await agree();
      final now = await stored();
      expect(now['a'] ?? <Object?>[], wanted);
      expect(now['part a'], now['part b']);
      expect(now['other a'], now['other b']);
      // And the cache says the same.
      for (final MapEntry(:key, :value) in now.entries) {
        expect(
          value is List ? await lists.get(key) : await texts.get(key),
          value,
        );
      }
      expect(
        (await lists.getAllKeys()).toSet(),
        {...now.keys}..remove('place'),
      );
    });
  }
}
