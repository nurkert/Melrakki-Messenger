// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// What the user has said on a device, and what reaches it from others.
final class _Device {
  _Device(this.name);

  final String name;
  var now = 1000;
  final rows = <String, LocalRecord>{};
  var _made = 0;

  String _newId() => '$name${(_made++).toString().padLeft(4, '0')}';

  JoinedPeople get people => JoinedPeople(
    {
      for (final MapEntry(:key, value: row) in rows.entries)
        key: ?row.record.value,
    },
    savedAt: {
      for (final MapEntry(:key, value: row) in rows.entries)
        key: row.record.stamp.time,
    },
  );

  List<List<String>> get all => [for (final one in people.all) one.contacts];

  void _store(PeopleRecords next) {
    final time = DateTime.fromMillisecondsSinceEpoch(now);
    for (final MapEntry(:key, :value) in next.entries) {
      final row = rows[key];
      if (row == null && value == null) continue;
      rows[key] =
          row?.changed(value, device: name, now: time) ??
          LocalRecord.first(key, value!, device: name, now: time);
    }
  }

  void Function() _say(PeopleStep step) {
    _store(step.next);
    return () => _store(people.words.undo(step, now: now, newId: _newId));
  }

  void Function() join(List<String> contacts) {
    now++;
    return _say(people.words.join(contacts, now: now, newId: _newId));
  }

  void Function() separate(String contact) {
    now++;
    return _say(people.words.separate(contact, now: now, newId: _newId)!);
  }

  /// As a version of the app that knows nothing of times.
  void joinAsBefore(String id, List<String> contacts) {
    now++;
    _store({
      id: {'contacts': contacts},
    });
  }

  void hear(_Device other) {
    for (final MapEntry(:key, :value) in other.rows.entries) {
      final own = rows[key];
      if (own == null || own.record.compareTo(value.record) < 0) {
        rows[key] = LocalRecord(
          SharedRecord.fromJson(jsonDecode(jsonEncode(value.record.toJson()))),
        );
      }
    }
  }

  int get size => utf8
      .encode(
        jsonEncode([
          for (final row in rows.values)
            if (!row.record.isDeleted) row.record.toJson(),
        ]),
      )
      .length;
}

void _meet(_Device a, _Device b) {
  a.hear(b);
  b.hear(a);
}

void main() {
  late _Device phone, mac;
  setUp(() {
    phone = _Device('p');
    mac = _Device('m');
  });
  void both(Object? matcher) {
    _meet(phone, mac);
    expect(phone.all, matcher);
    expect(mac.all, matcher);
  }

  for (final (first, second) in [('p', 'm'), ('m', 'p')]) {
    test('joined on both, separated on one: nobody joins them ($first)', () {
      phone = _Device(first);
      mac = _Device(second);
      phone.join(['lena', 'ben']);
      mac.join(['lena', 'ben']);
      _meet(phone, mac);
      phone.separate('ben');
      expect(phone.all, isEmpty);
      both(isEmpty);
    });

    test('a record that comes only after the separation ($first)', () {
      phone = _Device(first);
      mac = _Device(second);
      phone.join(['lena', 'ben']);
      mac.join(['lena', 'ben', 'work']);
      phone.now = 2000;
      phone.separate('ben');
      both([
        ['lena', 'work'],
      ]);
    });
  }

  test('a device that was away joins somebody else with them', () {
    phone.join(['lena', 'ben']);
    _meet(phone, mac);
    phone.separate('ben');
    mac.now = 5000;
    // It still shows Ben with Lena, and nobody has said it again.
    mac.join(['lena', 'work']);
    both([
      ['lena', 'work'],
    ]);
  });

  test('who is joined again is joined, whatever comes late', () {
    phone.join(['lena', 'ben']);
    _meet(phone, mac);
    mac.now = 2000;
    mac.separate('ben');
    phone
      ..now = 3000
      ..separate('ben')
      ..join(['lena', 'ben']);
    both([
      ['lena', 'ben'],
    ]);
  });

  test('joining with one leaves the others apart', () {
    phone
      ..join(['a', 'b', 'c'])
      ..separate('a')
      ..join(['a', 'b']);
    // Ben and the third were one, so all of them are again.
    expect(phone.all.single, unorderedEquals(['a', 'b', 'c']));
    phone
      ..separate('c')
      ..separate('a')
      ..join(['a', 'x']);
    expect(phone.people.areApart('a', 'b'), isTrue);
    mac.joinAsBefore('0', ['a', 'c']);
    _meet(phone, mac);
    expect(phone.people.of('c'), isNull);
  });

  test('joining a third leaves the separation under a join of the others', () {
    phone
      ..join(['a', 'b'])
      ..separate('a');
    mac.now = 2000;
    final undo = mac.join(['a', 'b']);
    _meet(phone, mac);
    expect(phone.all, hasLength(1));
    // That says nothing of Ada and Ben, so the separation is still there.
    phone
      ..now = 3000
      ..join(['a', 'c']);
    undo();
    both([
      ['a', 'c'],
    ]);
    expect(phone.people.areApart('a', 'b'), isTrue);
  });

  test('what is left of a separation keeps its time', () {
    // As a version before this one writes it: without a time.
    phone._store({
      'x': JoinedPeople.apartOf('a', ['b', 'c']),
    });
    _meet(phone, mac);
    mac.now = 2000;
    mac.join(['a', 'c']);
    phone
      ..now = 3000
      ..join(['a', 'b']);
    _meet(phone, mac);
    expect(mac.people.areApart('a', 'c'), isFalse);
    expect(phone.people.areApart('a', 'c'), isFalse);
  });

  test('whom the user has named stay together, not who came along', () {
    phone.join(['a', 'b']);
    _meet(phone, mac);
    mac.separate('a');
    phone
      ..now = 3000
      ..join(['a', 'c']);
    both([
      ['a', 'c'],
    ]);
  });

  test('joining a third forgets nothing that was said of two before', () {
    phone
      ..join(['a', 'b'])
      ..separate('a');
    _meet(phone, mac);
    mac.now = 2000;
    final undo = mac.join(['a', 'b']);
    _meet(phone, mac);
    // They are one now, and this is not about the two.
    phone
      ..now = 3000
      ..join(['a', 'c']);
    undo();
    _meet(phone, mac);
    expect(phone.people.areApart('a', 'b'), isTrue);
    expect(phone.people.of('a'), isNot(same(phone.people.of('b'))));
    both([
      ['a', 'c'],
    ]);
  });

  test('a slow clock does not make the newest word an old one', () {
    phone
      ..now = 9000000
      ..join(['lena', 'ben']);
    _meet(phone, mac);
    mac.separate('ben');
    both(isEmpty);
    phone.now = 5;
    phone.join(['lena', 'ben']);
    both(hasLength(1));
  });

  test('a time at the end of all times can still be followed', () {
    for (final end in [Stamp.latest, Stamp.latest - 1]) {
      phone = _Device('p');
      mac = _Device('m');
      phone
        .._store({
          '0': JoinedPeople.valueOf(['lena', 'ben'], at: end),
        })
        ..separate('ben');
      void inTime() => expect([
        for (final row in phone.rows.values)
          ...[
            ?row.record.value?['at'],
            ...?row.record.value?['contacts'] as List?,
          ].whereType<int>(),
      ], allOf(isNotEmpty, everyElement(lessThanOrEqualTo(Stamp.latest))));
      both(isEmpty);
      inTime();
      mac.join(['lena', 'ben']);
      both(hasLength(1));
      inTime();
      phone.separate('lena');
      both(isEmpty);
      inTime();
    }
    // What no device writes.
    expect(
      JoinedPeople({
        '0': {
          'contacts': ['a', 'b', Stamp.latest + 5],
        },
        '1': JoinedPeople.apartOf('a', ['b'], at: 7),
      }).all,
      isEmpty,
    );
  });

  group('undo', () {
    test('brings back what was', () {
      phone
        ..join(['a', 'b'])
        ..join(['c', 'd']);
      final before = phone.all;
      final undo = phone.join(['b', 'c']);
      expect(phone.all, [
        ['a', 'b', 'c', 'd'],
      ]);
      undo();
      expect(phone.all, before);
      phone.separate('a')();
      expect(phone.all, before);
      expect(phone.people.areApart('a', 'b'), isFalse);
    });

    test('of joining leaves apart who was', () {
      phone
        ..join(['a', 'b'])
        ..separate('a')
        ..join(['a', 'b'])();
      expect(phone.all, isEmpty);
      expect(phone.people.areApart('a', 'b'), isTrue);
    });

    test('of joining reaches a device that has gone on with it', () {
      final undo = phone.join(['a', 'b']);
      _meet(phone, mac);
      mac.now = 5000;
      mac.join(['a', 'c']);
      undo();
      both([
        ['a', 'c'],
      ]);
      expect(phone.people.areApart('a', 'b'), isFalse);
      // In any order, and where both had heard of everything.
      phone.join(['b', 'c'])();
      both([
        ['a', 'c'],
      ]);
    });

    test('of separating reaches a device that has gone on with it', () {
      phone.join(['a', 'b', 'c']);
      final undo = phone.separate('b');
      _meet(phone, mac);
      mac.now = 5000;
      mac.join(['a', 'd']);
      undo();
      both([
        unorderedEquals(['a', 'b', 'c', 'd']),
      ]);
      expect(mac.people.areApart('a', 'b'), isFalse);
      // And it can be said again.
      mac.separate('b');
      both([
        unorderedEquals(['a', 'c', 'd']),
      ]);
    });

    test('leaves together who was so for longer', () {
      phone.join(['b', 'c', 'd']);
      final apart = phone.separate('c');
      final join = phone.join(['a', 'b']);
      apart();
      expect(phone.all.single, unorderedEquals(['a', 'b', 'c', 'd']));
      join();
      both([
        unorderedEquals(['b', 'c', 'd']),
      ]);
    });

    test('of two things in the wrong order', () {
      final first = phone.join(['a', 'b']);
      final second = phone.join(['a', 'c']);
      first();
      expect(phone.all, [
        ['a', 'c'],
      ]);
      second();
      expect(phone.all, isEmpty);
      // Twice is once.
      second();
      first();
      both(isEmpty);
    });

    test('leaves the separation of another device', () {
      phone.join(['a', 'b']);
      _meet(phone, mac);
      mac.separate('b');
      phone.separate('b')();
      expect(phone.all, hasLength(1));
      both(isEmpty);
    });
  });

  group('a version before this one', () {
    test('reads who is joined, and nobody else', () {
      phone
        ..join(['a', 'b'])
        ..join(['c', 'd'])
        ..join(['a', 'c']);
      // That is all it does with the list.
      List<String> read(Object? list) => [
        ...(list! as List<Object?>).whereType<String>(),
      ];
      final list = phone.rows.values
          .map((row) => row.record.value?['contacts'])
          .nonNulls;
      expect(list.map(read), [
        ['a', 'b', 'c', 'd'],
      ]);
      final undo = phone.separate('a');
      expect(
        read(
          phone.rows.values
              .map((row) => row.record.value?['contacts'])
              .nonNulls
              .single,
        ),
        ['b', 'c', 'd'],
      );
      undo();
      expect(
        phone.rows.values.where(
          (row) => row.record.value?.containsKey('contacts') ?? false,
        ),
        hasLength(1),
      );
    });

    test('joins nobody against a separation that it did not know', () {
      phone.join(['a', 'b']);
      _meet(phone, mac);
      final id = phone.people.all.single.id;
      phone.separate('b');
      mac
        ..now = 9000
        ..joinAsBefore(id, ['a', 'b', 'c']);
      both([
        ['a', 'c'],
      ]);
    });

    test('has said when with the record itself', () {
      phone
        ..joinAsBefore('0', ['a', 'b'])
        .._store({
          '1': JoinedPeople.apartOf('a', ['b']),
        });
      expect(phone.all, isEmpty);
      phone.join(['a', 'b']);
      both(hasLength(1));
      // Brought back later, it is not newer.
      phone
        ..separate('a')
        ..join(['a', 'b']);
      both(hasLength(1));
    });
  });

  group('the room', () {
    void fill(int count) {
      for (var i = 0; i < count; i++) {
        phone
          ..join(['@whatsapp_49155501$i:example.org', '@signal_$i:example.org'])
          ..separate('@signal_$i:example.org');
      }
    }

    test('of separations has an end, and forgetting joins nobody', () {
      phone.join(['lena', 'ben']);
      mac.join(['lena', 'ben']);
      _meet(phone, mac);
      phone.separate('ben');
      // This record is still there, and speaks against it.
      phone._store({
        '0': JoinedPeople.valueOf(['lena', 'ben'], at: 1),
      });
      fill(300);
      expect(phone.size, lessThan(maxShared * 2 ~/ 3));
      expect(phone.people.areApart('lena', 'ben'), isTrue);
      expect(phone.all, isEmpty);
      // The newest are there, the oldest are not.
      bool isKept(int i) => phone.people.areApart(
        '@whatsapp_49155501$i:example.org',
        '@signal_$i:example.org',
      );
      expect((isKept(299), isKept(0)), (true, false));
    });

    test('joining and separating the same two needs no more each time', () {
      phone
        ..join(['a', 'b'])
        ..separate('b');
      final size = phone.size;
      for (var i = 0; i < 50; i++) {
        phone
          ..join(['a', 'b'])
          ..separate('b');
      }
      expect(phone.size, lessThan(size + 20));
    });

    test('what was undone goes after a time, unless it is still needed', () {
      for (var i = 0; i < 100; i++) {
        phone.join(['@a$i:example.org', '@b$i:example.org'])();
      }
      expect(phone.size, lessThan(maxShared * 2 ~/ 3));
      final undo = phone.join(['a', 'b']);
      // A record that nobody has cleaned.
      phone._store({
        'z': {
          ...phone.people.words
              .join(['a', 'b'], now: 1, newId: () => 'z')
              .next
              .values
              .first!,
        },
      });
      undo();
      phone
        ..now += deletionsKept.inMilliseconds + 10
        ..join(['x', 'y']);
      expect(
        phone.rows.values.where(
          (row) => row.record.value?.containsKey('undone') ?? false,
        ),
        hasLength(lessThan(2)),
      );
    });
  });

  test('what was said goes along when a bridge replaces somebody', () {
    phone
      ..join(['lena', 'old'])
      ..separate('old');
    phone._store(phone.people.words.moved({'old': 'new'}));
    expect(phone.people.areApart('lena', 'new'), isTrue);
    mac.joinAsBefore('0', ['lena', 'new']);
    both(isEmpty);
    expect(phone.people.words.moved({'old': 'new'}), isEmpty);

    phone.join(['lena', 'new', 'work']);
    phone._store(phone.people.words.moved({'new': 'newer'}));
    both([
      ['lena', 'newer', 'work'],
    ]);
  });
}
