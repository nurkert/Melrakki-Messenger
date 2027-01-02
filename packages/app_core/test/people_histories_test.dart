// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// Random histories of two or three devices that join, separate, rename and undo
/// while they hear of each other late, twice and in any order, some of them with
/// wrong clocks. What the user has said is noted down apart from the code, and
/// at the end nobody may be joined against their last word on two people.
void main() {
  const count = 12000;
  const parts = 6;
  for (var part = 0; part < parts; part++) {
    final from = part * count ~/ parts;
    final to = (part + 1) * count ~/ parts;
    test('histories $from to ${to - 1} end equal, and as was said', () {
      for (var seed = from; seed < to; seed++) {
        _History(seed).run();
      }
    });
  }

  // Otherwise the histories above would prove less than they say.
  tearDownAll(() {
    for (final name in [
      'join',
      'separate',
      'rename',
      'late undo',
      'record twice',
      'old record',
      'apart at the end',
      'undone at the end',
      'joined at the end',
      'joined again at the end',
    ]) {
      expect(_happened[name] ?? 0, greaterThan(500), reason: name);
    }
    expect(_happened['undo'], greaterThan(200));
    expect(
      _happened['join lost'] ?? 0,
      lessThan(_happened['joined again at the end']! ~/ 20),
    );
  });
}

final _happened = <String, int>{};
void _count(String name) =>
    _happened.update(name, (n) => n + 1, ifAbsent: () => 1);

typedef _Key = (SharedKind, String);

/// What the user has said of pairs, and when.
final class _Word {
  _Word(this._at, this.pairs, {required this.isJoin, this.named = const {}});
  final int _at;

  /// Those whom the user has named. Whoever only came along was joined right
  /// before them.
  final Set<String> named;
  int atOf(String a, String b) =>
      !isJoin || named.contains(a) && named.contains(b) ? _at : _at - 1;
  final Set<(String, String)> pairs;
  final bool isJoin;
  var isUndone = false;
}

final class _Device {
  _Device(this.name, this.skew);
  final String name;
  final int skew;
  final rows = <_Key, LocalRecord>{};
  final undo = <void Function()>[];
}

final class _History {
  _History(this.seed) : _random = Random(seed) {
    for (var i = 0; i < 2 + _random.nextInt(2); i++) {
      _devices.add(
        _Device(
          'D$i',
          _random.nextInt(3) == 0 ? _random.nextInt(400) - 200 : 0,
        ),
      );
    }
  }

  final int seed;
  final Random _random;
  final _devices = <_Device>[];
  final _words = <_Word>[];
  var _now = 1000;
  var _made = 0;

  static const _people = ['a', 'b', 'c', 'd', 'e', 'mailto:f@example.org'];

  /// In no order, as IDs are.
  String _newId() => '${_random.nextInt(1 << 30).toRadixString(36)}-${_made++}';

  JoinedPeople _peopleOf(_Device device) {
    Map<String, Map<String, Object?>> read(SharedKind kind) => {
      for (final MapEntry(key: (of, id), value: row) in device.rows.entries)
        if (of == kind) id: ?row.record.value,
    };
    return JoinedPeople(
      read(SharedKind.people),
      names: GivenNames(read(SharedKind.names)),
      savedAt: {
        for (final MapEntry(key: (of, id), value: row) in device.rows.entries)
          if (of == SharedKind.people) id: row.record.stamp.time,
      },
    );
  }

  int _clock(_Device device) => _now + device.skew;

  void _store(
    _Device device,
    SharedKind kind,
    Map<String, Map<String, Object?>?> next,
  ) {
    final now = DateTime.fromMillisecondsSinceEpoch(_clock(device));
    for (final MapEntry(key: id, :value) in next.entries) {
      final row = device.rows[(kind, id)];
      if (row == null && value == null) continue;
      device.rows[(kind, id)] =
          row?.changed(value, device: device.name, now: now) ??
          LocalRecord.first(id, value!, device: device.name, now: now);
    }
  }

  static (String, String) _pair(String a, String b) =>
      a.compareTo(b) < 0 ? (a, b) : (b, a);

  void _say(_Device device, PeopleStep step, _Word word) {
    _store(device, SharedKind.people, step.next);
    _words.add(word);
    device.undo.add(() {
      _store(
        device,
        SharedKind.people,
        _peopleOf(device).words.undo(step, now: _clock(device), newId: _newId),
      );
      word.isUndone = true;
    });
  }

  String get _somebody => _people[_random.nextInt(_people.length)];

  void _join(_Device device) {
    final contacts = {
      for (var i = 0; i < 2 + _random.nextInt(2); i++) _somebody,
    }.toList();
    if (contacts.length < 2) return;
    _count('join');
    final people = _peopleOf(device);
    final step = people.words.join(
      contacts,
      now: _clock(device),
      newId: _newId,
    );
    final all = {
      for (final one in contacts) ...people.of(one)?.contacts ?? [one],
    };
    _say(
      device,
      step,
      _Word(
        step.at,
        {
          for (final a in all)
            for (final b in all)
              if (a != b &&
                  (contacts.contains(a) && contacts.contains(b) ||
                      people.of(a) == null ||
                      !identical(people.of(a), people.of(b))))
                _pair(a, b),
        },
        isJoin: true,
        named: {...contacts},
      ),
    );
    if (!all.every(isMailContact)) {
      expect(
        _peopleOf(device).of(contacts.first)?.contacts.toSet(),
        all,
        reason: 'seed $seed: what was just joined',
      );
    }
  }

  void _separate(_Device device) {
    final people = _peopleOf(device);
    if (people.all.isEmpty) return;
    _count('separate');
    final person = people.all[_random.nextInt(people.all.length)];
    final one = person.contacts[_random.nextInt(person.contacts.length)];
    final step = people.words.separate(
      one,
      now: _clock(device),
      newId: _newId,
    )!;
    _say(
      device,
      step,
      _Word(step.at, {
        for (final other in person.contacts)
          if (other != one) _pair(one, other),
      }, isJoin: false),
    );
    expect(
      _peopleOf(device).of(one),
      isNull,
      reason: 'seed $seed: who was just separated',
    );
  }

  /// [to] gets some of what [from] has, or had.
  void _hear(_Device to, _Device from, {bool all = false}) {
    final entries = [...from.rows.entries]..shuffle(_random);
    for (final MapEntry(:key, :value) in entries) {
      if (!all && _random.nextInt(4) == 0) continue;
      _take(to, key, value.record);
    }
  }

  final _sent = <(_Key, SharedRecord)>[];

  void _take(_Device to, _Key key, SharedRecord record) {
    _sent.add((key, record));
    final own = to.rows[key];
    if (own != null && own.record.compareTo(record) == 0) {
      _count('record twice');
    }
    if (own == null || own.record.compareTo(record) < 0) {
      to.rows[key] = LocalRecord(
        SharedRecord.fromJson(jsonDecode(jsonEncode(record.toJson()))),
      );
    }
  }

  String _shown(_Device device) {
    final people = _peopleOf(device);
    return jsonEncode([
      for (final one in people.all) [one.id, one.contacts],
      for (final one in _people) people.names[one],
      for (final a in _people)
        for (final b in _people) people.areApart(a, b),
    ]);
  }

  /// Whether joins that hold, each of two people, lead from one to the other.
  /// Somebody between them can have been taken out since then, which leaves the
  /// others together.
  bool _areLinked(String a, String b) {
    final reached = {a};
    for (final _ in _people) {
      for (final word in _words) {
        if (!word.isJoin || word.isUndone) continue;
        for (final (one, other) in word.pairs) {
          if (reached.contains(one) || reached.contains(other)) {
            reached.addAll([one, other]);
          }
        }
      }
    }
    return reached.contains(b);
  }

  /// What was said of two and not undone, the newest last.
  List<_Word> _leftOf(String a, String b) =>
      [
        for (final word in _words)
          if (!word.isUndone && word.pairs.contains(_pair(a, b))) word,
      ]..sort((one, other) {
        final order = one.atOf(a, b).compareTo(other.atOf(a, b));
        // At one time, a separation counts.
        return order != 0
            ? order
            : (one.isJoin ? 0 : 1) - (other.isJoin ? 0 : 1);
      });

  void run() {
    for (var i = 0; i < 6 + _random.nextInt(20); i++) {
      _now += 1 + _random.nextInt(60);
      final device = _devices[_random.nextInt(_devices.length)];
      switch (_random.nextInt(12)) {
        case < 4:
          _join(device);
        case < 7:
          _separate(device);
        case 7:
          _count('rename');
          _store(device, SharedKind.names, {
            for (final MapEntry(:key, :value)
                in _peopleOf(device).names
                    .changed(
                      {_somebody, _somebody},
                      _random.nextInt(4) == 0 ? null : 'Name $i',
                      newId: _newId,
                    )
                    .entries)
              key: value == null ? null : GivenNames.valueOf(value),
          });
        case 8 when device.undo.isNotEmpty:
          final at = _random.nextInt(device.undo.length);
          _count(at == device.undo.length - 1 ? 'undo' : 'late undo');
          device.undo.removeAt(at)();
        case 9 when _sent.isNotEmpty:
          _count('old record');
          final (key, record) = _sent[_random.nextInt(_sent.length)];
          _take(device, key, record);
        default:
          _hear(device, _devices[_random.nextInt(_devices.length)]);
      }
    }
    for (final _ in _devices) {
      for (final to in _devices) {
        for (final from in _devices) {
          _hear(to, from, all: true);
        }
      }
    }
    final shown = {for (final device in _devices) _shown(device)};
    expect(shown, hasLength(1), reason: 'seed $seed');

    final people = _peopleOf(_devices.first);
    for (final a in _people) {
      for (final b in _people) {
        if (a.compareTo(b) >= 0) continue;
        final said = [
          for (final word in _words)
            if (word.pairs.contains((a, b))) word,
        ];
        final left = _leftOf(a, b);
        final isOne =
            people.of(a) != null && identical(people.of(a), people.of(b));
        final last = left.lastOrNull;
        if (last != null && !last.isJoin) {
          _count('apart at the end');
          expect(isOne, isFalse, reason: 'seed $seed: $a and $b are apart');
          expect(people.areApart(a, b), isTrue, reason: 'seed $seed: $a $b');
        } else if (last == null) {
          if (said.isNotEmpty) _count('undone at the end');
          // Only if what was said of others leads from one to the other.
          expect(
            !isOne || _areLinked(a, b),
            isTrue,
            reason: 'seed $seed: nobody has said that $a is $b',
          );
        } else if (isOne) {
          _count('joined at the end');
          if (left.any((word) => !word.isJoin)) {
            _count('joined again at the end');
          }
        }
        if (last != null && last.isJoin && people.areApart(a, b)) {
          // Two devices wrote the same record, and only the later one is kept.
          // Then a join can be lost, but never a separation.
          _count('join lost');
          expect(
            _devices.first.rows.values.any(
              (row) => switch (row.record.value?['contacts']) {
                final List<Object?> list =>
                  list.contains(a) &&
                      list.contains(b) &&
                      list.contains(last.atOf(a, b)),
                _ => false,
              },
            ),
            isFalse,
            reason: 'seed $seed: $a, $b were joined last',
          );
        }
      }
    }
  }
}
