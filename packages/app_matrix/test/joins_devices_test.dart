// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/matrix_joins.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/storage.dart';

const _anna = '@anna:example.org';

/// A device with its vault. What it shares goes through [mergeShared], as on the
/// way to the server.
final class _Device {
  _Device(this.name, this._storage, this._db, this.store, this._clock) {
    store.shared.device = name;
    joins = MatrixJoins(
      store.shared,
      account: () => account,
      newId: () => '$name${_made++}',
      now: _clock,
    )..attach();
  }

  static Future<_Device> open(String name, DateTime Function() clock) async {
    final storage = await Storage.temporary();
    final db = await storage.open('work');
    return _Device(
      name,
      storage,
      db,
      await WorkStore.open(db, now: clock),
      clock,
    );
  }

  final String name;
  final Storage _storage;
  final Database _db;
  final WorkStore store;
  final DateTime Function() _clock;
  late final MatrixJoins joins;
  var _made = 0;
  var account = _anna;

  List<List<String>> get all => [
    for (final person in joins.now.all) person.contacts,
  ];

  Future<void> close() async {
    joins.detach();
    await joins.close();
    await store.close();
    await _db.close();
    _storage.delete();
  }
}

final class _Server {
  final _states = <SharedKind, SharedState>{};

  Future<void> sync(_Device device) async {
    final shared = device.store.shared;
    for (final kind in [SharedKind.people, SharedKind.names]) {
      final merged = mergeShared(
        shared.of(_anna, kind).values,
        _states[kind] ?? const SharedState(),
        device: device.name,
        now: device._clock(),
      );
      final written = merged.toWrite;
      if (written != null) _states[kind] = written;
      for (final row in merged.rows) {
        final place = (accountId: _anna, kind: kind, key: row.record.key);
        final sent = written?.records[row.record.key];
        if (sent == null && identical(shared[place], row)) continue;
        shared
            .put(
              place,
              sent == null ? row : row.arrived(sent),
              tells: true,
              isEdit: false,
            )
            .ignore();
      }
    }
    await shared.flush();
    await pumpEventQueue();
  }
}

/// Who is the same person, on several devices that share it.
void main() {
  late _Device phone, mac;
  late _Server server;
  var time = DateTime.utc(2026, 3, 3, 12);

  setUp(() async {
    time = DateTime.utc(2026, 3, 3, 12);
    server = _Server();
    phone = await _Device.open('PHONE', () => time);
    mac = await _Device.open('MAC', () => time);
  });
  tearDown(() async {
    await phone.close();
    await mac.close();
  });

  void pass() => time = time.add(const Duration(minutes: 1));

  Future<void> both(Object? matcher) async {
    for (final device in [phone, mac, phone, mac]) {
      await server.sync(device);
    }
    expect(phone.all, matcher);
    expect(mac.all, matcher);
  }

  for (final isOther in [false, true]) {
    test('the same two joined on two devices, separated once '
        '(${isOther ? 'by the other' : 'by the first'})', () async {
      await phone.joins.join(['lena', 'ben']);
      pass();
      await mac.joins.join(['lena', 'ben']);
      await both([
        ['lena', 'ben'],
      ]);
      pass();
      final device = isOther ? mac : phone;
      final undo = await device.joins.separate('ben');
      expect(device.all, isEmpty);
      await both(isEmpty);
      expect(phone.joins.now.areApart('lena', 'ben'), isTrue);
      await undo();
      await both([
        ['lena', 'ben'],
      ]);
    });

    test('who was separated does not come back by another separation '
        '(${isOther ? 'by the other' : 'by the first'})', () async {
      await phone.joins.join(['lena', 'work', 'ben']);
      await mac.joins.join(['lena', 'ben']);
      await both(hasLength(1));
      final device = isOther ? mac : phone;
      pass();
      await device.joins.separate('ben');
      expect(device.joins.now.of('ben'), isNull);
      pass();
      if (device.joins.now.of('work') != null) {
        await device.joins.separate('work');
      }
      await both(isEmpty);
    });
  }

  test('a device that was away joins nobody with its old record', () async {
    await phone.joins.join(['lena', 'ben']);
    await mac.joins.join(['lena', 'ben']);
    pass();
    await phone.joins.separate('ben');
    await server.sync(phone);
    pass();
    expect(mac.all, hasLength(1));
    await both(isEmpty);
    await mac.joins.join(['lena', 'ben']);
    await both(hasLength(1));
  });

  test('undo reaches a device that has gone on with the word', () async {
    final undo = await phone.joins.join(['lena', 'ben']);
    await both(hasLength(1));
    pass();
    await mac.joins.join(['lena', 'work']);
    // The later version of a record is kept, and here that is the one of the Mac.
    time = time.subtract(const Duration(seconds: 30));
    await undo();
    await both([
      ['lena', 'work'],
    ]);
    expect(phone.joins.now.areApart('lena', 'ben'), isFalse);
  });

  test('a new user from the bridge is apart as the former one was', () async {
    await phone.joins.join(['lena', 'old']);
    await mac.joins.join(['lena', 'new']);
    pass();
    await phone.joins.separate('old');
    phone.joins.follow([
      Chat(
        id: '!1',
        name: 'Ben',
        people: ['Ben'],
        isDirect: true,
        contactId: 'new',
        formerIds: ['old'],
        isEncrypted: true,
        unread: 0,
        lastMessage: null,
      ),
    ]);
    expect(phone.joins.now.areApart('lena', 'new'), isTrue);
    await both(isEmpty);
  });

  test('a separation without a time has that of its record', () async {
    await phone.joins.join(['lena', 'ben']);
    pass();
    phone.store.shared
        .put(
          (accountId: _anna, kind: SharedKind.people, key: 'before'),
          LocalRecord.first(
            'before',
            // As a version of the app before this one writes it.
            const {
              'apart': 'ben',
              'from': ['lena'],
            },
            device: 'OLD',
            now: time,
          ),
          tells: true,
        )
        .ignore();
    await pumpEventQueue();
    await both(isEmpty);
    pass();
    await phone.joins.join(['lena', 'ben']);
    await both(hasLength(1));
  });

  test('undo of a name leaves the one that came after it', () async {
    final undo = await phone.joins.rename({'lena'}, 'Lena');
    pass();
    await phone.joins.rename({'lena'}, 'Lenchen');
    await undo();
    expect(phone.joins.now.names['lena'], 'Lenchen');
  });

  test('undo of a name takes it back where it still holds', () async {
    // IDs decide between two names of somebody, so several are tried.
    for (var i = 0; i < 12; i++) {
      await phone.joins.rename({'a$i', 'b$i'}, 'First');
      final second = await phone.joins.rename({'a$i', 'b$i'}, 'Second');
      await phone.joins.rename({'a$i'}, 'Third');
      await second();
      expect(phone.joins.now.names['a$i'], 'Third');
      expect(phone.joins.now.names['b$i'], 'First');
    }
  });

  test('undo never writes into another account', () async {
    final undo = await phone.joins.join(['lena', 'ben']);
    phone.account = '@ben:example.org';
    await expectLater(undo(), throwsA(isA<AccountException>()));
    expect(
      phone.store.shared.of('@ben:example.org', SharedKind.people),
      isEmpty,
    );
  });

  test('random days of two devices end equal, and as was said last', () async {
    const people = ['a', 'b', 'c', 'd'];
    for (var seed = 0; seed < 20; seed++) {
      final random = Random(seed);
      // Each day has people of its own.
      final names = [for (final one in people) '$one$seed'];
      final undo = <Future<void> Function()>[];

      /// Those whom the phone has taken apart at the end of the day.
      final apart = <Set<String>>[];
      for (var i = 0; i < 12; i++) {
        pass();
        final device = random.nextBool() ? phone : mac;
        final one = names[random.nextInt(names.length)];
        final other = names[random.nextInt(names.length)];
        switch (random.nextInt(6)) {
          case < 2 when one != other:
            undo.add(await device.joins.join([one, other]));
          case 2 when device.joins.now.of(one) != null:
            undo.add(await device.joins.separate(one));
          case 3:
            undo.add(await device.joins.rename({one}, 'Name $i'));
          case 4 when undo.isNotEmpty:
            await undo.removeAt(random.nextInt(undo.length))();
          default:
            await server.sync(device);
        }
      }
      for (final device in [phone, mac, phone, mac]) {
        await server.sync(device);
      }
      // Everybody is taken apart by one of them, and stays so.
      expect(mac.all, phone.all, reason: 'seed $seed');
      for (final one in names) {
        expect(mac.joins.now.names[one], phone.joins.now.names[one]);
        pass();
        if (phone.joins.now.of(one) case final person?) {
          apart.addAll([
            for (final other in person.contacts)
              if (other != one) {one, other},
          ]);
          await phone.joins.separate(one);
        }
      }
      for (final device in [phone, mac]) {
        await server.sync(device);
      }
      for (final device in [phone, mac]) {
        for (final pair in apart) {
          expect(
            device.joins.now.areApart(pair.first, pair.last),
            isTrue,
            reason: 'seed $seed: $pair',
          );
        }
        for (final one in names) {
          expect(device.joins.now.of(one), isNull, reason: 'seed $seed: $one');
        }
      }
    }
  });
}
