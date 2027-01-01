// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

typedef Values = Map<String, Map<String, Object?>>;

const most = 9007199254740991;

Values numbered(Map<String, int> numbers) => {
  for (final MapEntry(:key, :value) in numbers.entries)
    key: PinOrder.valueOf(value),
};

/// Stores what [PinOrder.place] says.
int move(Values values, String id, {String? after}) {
  final changes = PinOrder(values).place(id, after: after);
  values.addAll(numbered(changes));
  return changes.length;
}

void main() {
  test('a new one goes where it is wanted and touches no other', () {
    final values = Values();
    expect(move(values, 'b'), 1);
    expect(move(values, 'c', after: 'b'), 1);
    expect(move(values, 'a'), 1);
    expect(move(values, 'bb', after: 'b'), 1);
    expect(PinOrder(values).ids, ['a', 'b', 'bb', 'c']);
  });

  test('to where it stands already changes nothing', () {
    final values = numbered({'a': 5, 'b': 5, 'c': 6});
    expect(move(values, 'a'), 0);
    expect(move(values, 'b', after: 'a'), 0);
    expect(move(values, 'c', after: 'b'), 0);
  });

  test('behind one that is not pinned is refused', () {
    final order = PinOrder(numbered({'a': 1}));
    expect(() => order.place('a', after: 'x'), throwsArgumentError);
    expect(() => order.place('a', after: 'a'), throwsArgumentError);
  });

  test('odd values keep the chat, and order it the same everywhere', () {
    final values = <String, Map<String, Object?>>{
      'whole': {'order': 3},
      'part': {'order': 2.4},
      'low': {'order': -1e300},
      'high': {'order': 1e300},
      'none': {},
      'odd': {'order': double.nan},
      'text': {'order': '1'},
      'list': {
        'order': [1],
      },
      'empty': {'order': null},
      'newer': {'order': 1, 'group': 'work'},
    };
    const wanted = [
      'low', 'newer', 'part', 'whole', //
      'empty', 'high', 'list', 'none', 'odd', 'text',
    ];
    final random = math.Random(1);
    for (var i = 0; i < 50; i++) {
      final shuffled = [...values.entries]..shuffle(random);
      expect(PinOrder(Map.fromEntries(shuffled)).ids, wanted);
    }
    // And each can be moved everywhere.
    for (final id in wanted) {
      for (final after in [null, ...wanted.where((other) => other != id)]) {
        final moved = {...values};
        move(moved, id, after: after);
        final others = [...wanted]..remove(id);
        expect(
          PinOrder(moved).ids,
          others..insert(after == null ? 0 : others.indexOf(after) + 1, id),
        );
      }
    }
  });

  test('always the wanted order, with as few changes as possible', () {
    final random = math.Random(7);
    for (var run = 0; run < 4000; run++) {
      // Crowded, and also at the ends of what is possible.
      final base = [0, -most, most - 6][random.nextInt(3)];
      final numbers = {
        for (var i = 0; i < 1 + random.nextInt(6); i++)
          'c$i': base + random.nextInt(7),
      };
      final values = numbered(numbers);
      final before = PinOrder(values).ids;
      final id = 'c${random.nextInt(7)}';
      final others = [...before]..remove(id);
      final at = random.nextInt(others.length + 1);
      final wanted = [...others]..insert(at, id);
      final changes = move(values, id, after: at == 0 ? null : wanted[at - 1]);
      expect(PinOrder(values).ids, wanted, reason: '$numbers $id to $at');
      if ('$wanted' == '$before') {
        expect(changes, 0);
        continue;
      }

      // Any set of the others that could stay as it is.
      bool canStay(List<int> places) {
        int number(int i) => i < 0
            ? -most - 1
            : i == wanted.length
            ? most + 1
            : numbers[wanted[i]]!;
        final all = [-1, ...places, wanted.length];
        for (var i = 1; i < all.length; i++) {
          final (a, b) = (all[i - 1], all[i]);
          final isTie =
              b == a + 1 &&
              a >= 0 &&
              b < wanted.length &&
              number(a) == number(b) &&
              wanted[a].compareTo(wanted[b]) < 0;
          if (number(b) - number(a) < b - a && !isTie) return false;
        }
        return true;
      }

      var stay = 0;
      for (var set = 0; set < 1 << wanted.length; set++) {
        final places = [
          for (var i = 0; i < wanted.length; i++)
            if (set & 1 << i != 0) i,
        ];
        if (!places.contains(at) && canStay(places)) {
          stay = math.max(stay, places.length);
        }
      }
      expect(changes, wanted.length - stay, reason: '$numbers $id to $at');
    }
  });

  test('a million moves to the front, or a thousand into one gap', () {
    final values = numbered({'a': 0, 'b': 1 << 20, 'c': 2 << 20});
    var changes = 0;
    for (var i = 0; i < 1000; i++) {
      // The last one comes between the first two.
      final ids = PinOrder(values).ids;
      changes += move(values, ids.last, after: ids.first);
      expect(PinOrder(values).ids, [ids[0], ids[2], ids[1]]);
    }
    expect(changes, lessThan(1100));
    expect(-most + 1000000 * (1 << 20), isNegative);
  });

  test('at the end the numbers stay within what Matrix can order', () {
    final random = math.Random(4);
    final most = KeptPlace.end.most;
    for (var run = 0; run < 1000; run++) {
      final base = [0, -most, most - 6][random.nextInt(3)];
      final numbers = {
        for (var i = 0; i < 2 + random.nextInt(5); i++)
          'c$i': base + random.nextInt(7),
      };
      final order = PinOrder.of(numbers, place: KeptPlace.end);
      final id = 'c${random.nextInt(numbers.length + 1)}';
      final others = [...order.ids]..remove(id);
      final at = random.nextInt(others.length + 1);
      final changes = order.place(id, after: at == 0 ? null : others[at - 1]);
      expect(changes.values, everyElement(inInclusiveRange(-most, most)));
      expect(
        PinOrder.of({...numbers, ...changes}, place: KeptPlace.end).ids,
        others..insert(at, id),
        reason: '$numbers $id to $at',
      );
    }
  });

  group('two devices that were apart', () {
    const anna = 'PHONE';
    const mac = 'MAC';

    Map<String, LocalRecord> pinned(List<String> ids) => {
      for (final (i, id) in ids.indexed)
        id: LocalRecord(
          SharedRecord(id, const Stamp(1, anna), PinOrder.valueOf(i << 20)),
          shared: const Stamp(1, anna),
        ),
    };

    List<String> idsIn(Map<String, LocalRecord> rows) => PinOrder({
      for (final MapEntry(:key, :value) in rows.entries)
        key: ?value.record.value,
    }).ids;

    void place(
      Map<String, LocalRecord> rows,
      String id, {
      required String? after,
      required String device,
      required int time,
    }) {
      final order = PinOrder({
        for (final MapEntry(:key, :value) in rows.entries)
          key: ?value.record.value,
      });
      final now = DateTime.fromMillisecondsSinceEpoch(time);
      for (final MapEntry(key: id, value: number)
          in order.place(id, after: after).entries) {
        final value = PinOrder.valueOf(number);
        rows[id] =
            rows[id]?.changed(value, device: device, now: now) ??
            LocalRecord.first(id, value, device: device, now: now);
      }
    }

    /// What both have after they have met.
    List<String> met(
      Map<String, LocalRecord> a,
      Map<String, LocalRecord> b,
      math.Random random,
    ) {
      SharedState stateOf(Map<String, LocalRecord> rows) => SharedState(
        records: {
          for (final row in [...rows.values]..shuffle(random))
            row.record.key: row.record,
        },
      );
      List<String> merged(Map<String, LocalRecord> rows, SharedState remote) =>
          idsIn({
            for (final row in mergeShared(
              rows.values,
              remote,
              device: 'ANY',
              now: DateTime.fromMillisecondsSinceEpoch(9),
            ).rows)
              row.record.key: row,
          });
      final onA = merged(a, stateOf(b));
      expect(merged(b, stateOf(a)), onA);
      return onA;
    }

    test('both get the chat where they moved it', () {
      final random = math.Random(3);
      final a = pinned(['a', 'b', 'c', 'd', 'e']);
      final b = {...a};
      place(a, 'e', after: null, device: anna, time: 5);
      place(b, 'b', after: 'd', device: mac, time: 6);
      expect(met(a, b, random), ['e', 'a', 'c', 'd', 'b']);
    });

    test('into the same gap: one order for both', () {
      final random = math.Random(3);
      final a = pinned(['a', 'b', 'c', 'd', 'e']);
      final b = {...a};
      place(a, 'e', after: 'a', device: anna, time: 5);
      place(b, 'd', after: 'a', device: mac, time: 5);
      expect(met(a, b, random), ['a', 'd', 'e', 'b', 'c']);
    });

    test('whatever they do, the order is one, and nobody is lost', () {
      final random = math.Random(11);
      for (var run = 0; run < 500; run++) {
        final a = pinned(['a', 'b', 'c', 'd']);
        final b = {...a};
        for (final (rows, device) in [(a, anna), (b, mac)]) {
          for (var i = 0; i < random.nextInt(5); i++) {
            final id = 'abcdef'[random.nextInt(6)];
            final others = [null, ...idsIn(rows).where((other) => other != id)];
            place(
              rows,
              id,
              after: others[random.nextInt(others.length)],
              device: device,
              time: 2 + random.nextInt(4),
            );
          }
        }
        expect(met(a, b, random).toSet(), {
          ...idsIn(a),
          ...idsIn(b),
        }, reason: jsonEncode([idsIn(a), idsIn(b)]));
      }
    });
  });
}
