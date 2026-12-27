// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2027);
int _ago(Duration time) => _now.subtract(time).millisecondsSinceEpoch;

SharedRecord _draft(String key, int time, String text) =>
    SharedRecord(key, Stamp(time, 'PHONE'), {'text': text});
SharedRecord _gone(String key, int time) =>
    SharedRecord(key, Stamp(time, 'PHONE'), null);
SharedState _state(Iterable<SharedRecord> records, {int horizon = 0}) =>
    SharedState(
      horizon: horizon,
      records: {for (final record in records) record.key: record},
    );

void main() {
  final text = 'ü' * 200; // 400 bytes

  test('what has room goes as it is', () {
    final (:state, :leftOut, :isNew) = fitShared(
      _state([_draft('a', 5, text)]),
      const SharedState(),
      now: _now,
    );
    expect(state.records.keys, ['a']);
    expect(leftOut, isEmpty);
    expect(isNew, isTrue);
    expect(fitShared(state, state, now: _now).isNew, isFalse);
  });

  test('old deletions make room, the oldest first, and none of today', () {
    final old = [
      for (var i = 0; i < 20; i++) _gone('old$i', _ago(Duration(days: 40 - i))),
    ];
    final today = [
      for (var i = 0; i < 5; i++) _gone('new$i', _ago(Duration(hours: 5 - i))),
    ];
    final remote = _state([...old, ...today], horizon: 7);
    final draft = _draft('draft', _now.millisecondsSinceEpoch, text);
    final all = _state([...old, ...today, draft], horizon: 7);
    final most = sizeOfShared(all) - 130;
    final (:state, :leftOut, :isNew) = fitShared(
      all,
      remote,
      now: _now,
      most: most,
    );
    expect(sizeOfShared(state), lessThanOrEqualTo(most));
    expect(leftOut, isEmpty);
    expect(isNew, isTrue);
    final dropped = old.where((r) => !state.records.containsKey(r.key));
    expect(dropped, isNotEmpty);
    expect(dropped, old.take(dropped.length));
    expect(state.horizon, dropped.last.stamp.time);

    final tight = fitShared(all, remote, now: _now, most: 100);
    expect(tight.state.records.keys, unorderedEquals(today.map((r) => r.key)));
    expect(tight.leftOut, {'draft'});
    expect(tight.isNew, isFalse);
  });

  test('a deletion that nobody has seen, or a horizon over something new, '
      'does not make room', () {
    final deletion = _gone('x', _ago(const Duration(days: 9)));
    final old = _draft('draft', _ago(const Duration(days: 10)), text);
    // Unseen.
    expect(
      fitShared(
        _state([deletion]),
        const SharedState(),
        now: _now,
        most: 10,
      ).state.records.keys,
      ['x'],
    );
    // Written offline before that deletion: if the write got lost, the draft
    // would count as deleted.
    final fitting = fitShared(
      _state([deletion, old]),
      _state([deletion]),
      now: _now,
      most: 300,
    );
    expect(fitting.state.horizon, 0);
    expect(fitting.leftOut, {'draft'});
  });

  test('nothing that is shared is pushed out, and a deletion gets through', () {
    final shared = [
      for (var i = 0; i < 5; i++) _draft('$i', _ago(Duration(hours: i)), text),
    ];
    final remote = _state(shared);
    final time = _now.millisecondsSinceEpoch;
    final fitting = fitShared(
      _state([
        _gone('0', time),
        _draft('1', time, '$text$text$text$text'),
        _draft('2', time + 1, 'short'),
        ...shared.skip(3),
        _draft('new', time - 1, 'little'),
        _draft('large', time + 2, text * 30),
      ]),
      remote,
      now: _now,
      most: sizeOfShared(remote),
    );
    final records = fitting.state.records;
    expect(records['0']!.isDeleted, isTrue);
    expect(records['1'], same(shared[1]), reason: 'as it was shared before');
    expect(records['2']!.value, {'text': 'short'});
    expect(records['new']!.value, {'text': 'little'});
    expect(fitting.leftOut, {'1', 'large'});
    expect(fitting.isNew, isTrue);
  });

  test('random states: small enough or nothing but what was there', () {
    for (var seed = 0; seed < 5000; seed++) {
      final random = Random(seed);
      SharedRecord any(int key) {
        final time = _ago(Duration(minutes: random.nextInt(60 * 24 * 100)));
        return random.nextInt(3) == 0
            ? _gone('$key', time)
            : _draft('$key', time, 'ß' * random.nextInt(300));
      }

      final remote = _state([
        for (var i = 0; i < 12; i++)
          if (random.nextBool()) any(i),
      ]);
      final all = {...remote.records};
      for (var i = 0; i < 12; i++) {
        final next = any(i);
        if (random.nextInt(3) != 0) continue;
        if ((all['$i']?.compareTo(next) ?? -1) < 0) all['$i'] = next;
      }
      final most = 200 + random.nextInt(4000);
      final toWrite = SharedState(records: all);
      final (:state, :leftOut, :isNew) = fitShared(
        toWrite,
        remote,
        now: _now,
        most: most,
      );
      // Only a deletion may go beyond what was there or has room.
      final deletions = all.values.where(
        (r) => r.isDeleted && remote.records[r.key]?.stamp != r.stamp,
      );
      final allowed =
          max(most, sizeOfShared(remote)) +
          deletions.length * 90 +
          2 * all.length;
      expect(sizeOfShared(state), lessThanOrEqualTo(allowed), reason: '$seed');
      for (final MapEntry(:key, value: record) in all.entries) {
        final written = state.records[key];
        final before = remote.records[key];
        if (leftOut.contains(key)) {
          expect(written, before, reason: '$seed');
        } else if (written == null) {
          expect(record.isDeleted, isTrue, reason: '$seed');
          expect(record.stamp.time, lessThanOrEqualTo(state.horizon));
        } else {
          expect(written, same(record), reason: '$seed');
        }
      }
      expect(
        isNew,
        state.records.values.any((r) => !identical(r, remote.records[r.key])),
        reason: '$seed',
      );
    }
  });
}
