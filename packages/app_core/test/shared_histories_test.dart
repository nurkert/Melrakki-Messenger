// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// Random histories of several devices that share drafts through a server which
/// loses writes and brings back old states. What must hold is noted down apart
/// from the code: which texts a person has let go of, and which fields of a
/// newer version belong to which text. No version comes back to a device on
/// which it was let go of.
void main() {
  const count = 16000;
  const parts = 16;
  for (var part = 0; part < parts; part++) {
    final from = part * count ~/ parts;
    final to = (part + 1) * count ~/ parts;
    test('Histories $from to ${to - 1} end equal and lose no text', () {
      for (var seed = from; seed < to; seed++) {
        final history = _History(seed, isTight: seed >= 10000)..run();
        history.end();
        for (final MapEntry(:key, :value) in history.happened.entries) {
          _happened.update(key, (n) => n + value, ifAbsent: () => value);
        }
      }
    });
  }

  // Otherwise the histories above would prove less than they say.
  tearDownAll(() {
    for (final name in [
      'write lost',
      'write over a write',
      'old state read',
      'clock set',
      'deletion dropped',
      'text offered',
      'other taken',
      'other deleted',
      'typed over news',
      'arrived',
      'edit by an older version',
      'kept over news',
      'left out',
    ]) {
      expect(_happened[name] ?? 0, greaterThan(1000), reason: name);
    }
    expect(_happened['room made'] ?? 0, greaterThan(200));
  });
}

final _happened = <String, int>{};

final class _Device {
  _Device(this.name, this.isNewer, this.skew);

  final String name;

  /// Whether its version of the app writes fields the others do not know.
  final bool isNewer;

  /// How wrong its clock is.
  int skew;
  final rows = <String, LocalRecord>{};

  /// The versions a person let go of here, by sending, editing, taking or
  /// deleting them.
  final gone = <(String, Stamp)>{};

  /// Read and merged, but not written yet. Others may write in between.
  ({String text, int basedOn})? pending;
}

final class _History {
  _History(this.seed, {required this._isTight}) : _random = Random(seed) {
    for (var i = 0; i < 2 + _random.nextInt(4); i++) {
      devices.add(_Device('DEVICE$i', _random.nextInt(3) == 0, _skew()));
    }
  }

  static const _day = Duration.millisecondsPerDay;
  static const _chats = ['!a:example.org', '!b:example.org', '!c:example.org'];

  final int seed;
  final Random _random;

  /// Whether there is hardly ever room for deletions and new texts, until the
  /// end.
  final bool _isTight;
  final devices = <_Device>[];
  final happened = <String, int>{};
  var _now = DateTime.utc(2027).millisecondsSinceEpoch;
  var _texts = 0;

  /// Every state the server ever had, the current one last.
  final server = [
    jsonEncode({...const SharedState().toJson(), 'later': 'kept'}),
  ];

  /// What nobody has let go of, and the fields that belong to it: one in the
  /// value and one beside it.
  final wanted = <String, (Object?, Object?)>{};

  bool _chance(int percent) => _random.nextInt(100) < percent;

  void _count(String name) =>
      happened.update(name, (n) => n + 1, ifAbsent: () => 1);

  /// Right, some seconds off, or up to thirty years.
  int _skew() => switch (_random.nextInt(4)) {
    0 => 0,
    1 => _random.nextInt(20000) - 10000,
    2 => (_random.nextInt(400) - 200) * _day,
    _ => (_random.nextInt(60 * 365) - 30 * 365) * _day,
  };

  DateTime _clock(_Device device) =>
      DateTime.fromMillisecondsSinceEpoch(_now + device.skew);

  void run() {
    final steps = 10 + _random.nextInt(50);
    for (var i = 0; i < steps; i++) {
      // Mostly seconds, so that devices meet; sometimes longer than deletions
      // are kept.
      _now += _chance(_isTight ? 30 : 5)
          ? _random.nextInt(_isTight ? 6 : 120) * _day
          : _random.nextInt(_chance(50) ? 2 : 60000);
      final device = devices[_random.nextInt(devices.length)];
      switch (_random.nextInt(100)) {
        case < 40:
          _edit(device);
        case < 45:
          device.skew = _skew();
          _count('clock set');
        case < 75:
          _read(device);
        default:
          _write(device);
      }
    }
  }

  void _edit(_Device device) {
    final chat = _chats[_random.nextInt(_chats.length)];
    final row = device.rows[chat];
    final now = _clock(device);
    final field = row?.record.value?['text'] as String?;
    final other = row == null || row.others.isEmpty
        ? null
        : row.others[_random.nextInt(row.others.length)];

    void letGo(SharedRecord record) => device.gone.add((chat, record.stamp));

    if (other != null && _chance(20)) {
      letGo(other);
      _count('other deleted');
      wanted.remove(other.value!['text']);
      device.rows[chat] = row!.without(other);
    } else if (other != null && _chance(30)) {
      _count('other taken');
      letGo(other);
      device.rows[chat] = row!.swapped(other, device: device.name, now: now);
    } else if (field != null && _chance(_isTight ? 60 : 35)) {
      // Sent or deleted: the same for the record.
      wanted.remove(field);
      letGo(row!.record);
      device.rows[chat] = row.changed(null, device: device.name, now: now);
    } else {
      final text = 'text ${_texts++}';
      final isOverNews = field != null && _chance(15);
      var later = isOverNews ? null : row?.record.value?['later'];
      var beside = isOverNews ? null : row?.record.unknown['later'];
      if (device.isNewer) {
        later = 'in $text';
        beside = 'beside $text';
      } else if (later != null) {
        _count('edit by an older version');
      }
      wanted[text] = (later, beside);
      if (isOverNews) {
        _count('typed over news');
      } else {
        wanted.remove(field);
        if (field != null) letGo(row!.record);
      }
      final value = {'text': text, if (device.isNewer) 'later': later};
      final changed = row == null
          ? LocalRecord.first(chat, value, device: device.name, now: now)
          : row.changed(
              value,
              device: device.name,
              now: now,
              keepsOld: isOverNews,
            );
      final record = changed.record;
      device.rows[chat] = !device.isNewer
          ? changed
          : LocalRecord(
              SharedRecord(
                record.key,
                record.stamp,
                record.value,
                seen: record.seen,
                unknown: {'later': beside},
              ),
              shared: changed.shared,
              others: changed.others,
            );
    }
  }

  /// Merges, twice, and returns what is to be written.
  SharedState? _merge(_Device device, String text, {bool isEnd = false}) {
    final remote = SharedState.fromJson(jsonDecode(text));
    if (!isEnd) _typeOn(device, remote);
    ({List<LocalRecord> rows, SharedState? toWrite}) merge() => mergeShared(
      device.rows.values.toList()..shuffle(_random),
      remote,
      device: device.name,
      now: _clock(device),
      keeps: (value) => value['text'] != '',
    );
    void store(List<LocalRecord> rows) {
      for (final row in rows) {
        device.rows[row.record.key] = row;
      }
    }

    final offered = _offered(device);
    final shown = _shown(device);
    final merged = merge();
    store(merged.rows);
    if (_offered(device) > offered) _count('text offered');

    expect(
      _shown(device).difference(shown).intersection(device.gone),
      isEmpty,
      reason: 'let go of and back, $seed',
    );

    final rows = {...device.rows};
    final again = merge();
    expect(again.rows, hasLength(rows.length));
    for (final row in again.rows) {
      expect(row, same(rows[row.record.key]), reason: 'merged twice, $seed');
    }
    expect(
      _sorted(again.toWrite),
      _sorted(merged.toWrite),
      reason: 'written twice, $seed',
    );
    if (merged.toWrite case final state? when state.horizon > remote.horizon) {
      _count('deletion dropped');
    }
    final toWrite = merged.toWrite;
    if (toWrite == null || !_isTight || isEnd) return toWrite;
    final (:state, :leftOut, :isNew) = fitShared(
      toWrite,
      remote,
      now: _clock(device),
      most: sizeOfShared(toWrite) - _random.nextInt(120),
    );
    if (leftOut.isNotEmpty) _count('left out');
    if (state.horizon > toWrite.horizon) _count('room made');
    return isNew ? state : null;
  }

  /// Somebody writes in an open field while news come.
  void _typeOn(_Device device, SharedState remote) {
    for (final row in device.rows.values.toList()) {
      final theirs = remote.records[row.record.key];
      if (theirs == null ||
          row.record.isDeleted ||
          theirs.compareTo(row.record) <= 0 ||
          theirs.knew(row.record.stamp) ||
          theirs.hasValueOf(row.record) ||
          !_chance(30)) {
        continue;
      }
      _count('kept over news');
      final next = row.keptOver(
        theirs,
        device: device.name,
        now: _clock(device),
      );
      expect(next.record.compareTo(theirs), greaterThan(0));
      expect(next.record.value, row.record.value);
      expect(
        next.others.where(theirs.hasValueOf),
        hasLength(theirs.isDeleted ? 0 : 1),
      );
      device.rows[row.record.key] = next;
    }
  }

  Set<(String, Stamp)> _shown(_Device device) => {
    for (final row in device.rows.values)
      for (final record in [row.record, ...row.others])
        if (!record.isDeleted) (record.key, record.stamp),
  };

  int _offered(_Device device) =>
      device.rows.values.fold(0, (n, row) => n + row.others.length);

  void _read(_Device device) {
    var from = server.length - 1;
    if (from > 0 && _chance(15)) {
      from = _random.nextInt(from);
      _count('old state read');
    }
    final toWrite = _merge(device, server[from]);
    device.pending = toWrite == null
        ? null
        : (text: jsonEncode(toWrite), basedOn: from);
    if (_chance(50)) _write(device);
  }

  void _write(_Device device) {
    final pending = device.pending;
    if (pending == null) return;
    device.pending = null;
    if (_chance(15)) {
      _count('write lost');
      return;
    }
    if (pending.basedOn != server.length - 1) _count('write over a write');
    server.add(pending.text);
    // Hears of its own write only sometimes.
    switch (_random.nextInt(3)) {
      case 0:
        _merge(device, pending.text);
      case 1:
        _count('arrived');
        final written = SharedState.fromJson(jsonDecode(pending.text)).records;
        device.rows.updateAll(
          (key, row) => switch (written[key]) {
            final record? => row.arrived(record),
            null => row,
          },
        );
    }
  }

  /// The server and the network are well again, only the clocks stay wrong.
  /// What waited to be written may still arrive.
  void end() {
    devices.forEach(_write);
    var rounds = 0;
    for (var isQuiet = false; !isQuiet; rounds++) {
      expect(rounds, lessThan(8), reason: 'never quiet, $seed');
      isQuiet = true;
      for (final device in devices) {
        final toWrite = _merge(device, server.last, isEnd: true);
        if (toWrite == null) continue;
        isQuiet = false;
        server.add(jsonEncode(toWrite));
      }
    }

    final state = SharedState.fromJson(jsonDecode(server.last));
    expect(state.unknown, {'later': 'kept'}, reason: '$seed');
    final shared = _alive(state.records.values);
    for (final device in devices) {
      expect(
        _alive(device.rows.values.map((row) => row.record)),
        shared,
        reason: '${device.name}, $seed',
      );
    }

    final found = {
      for (final device in devices)
        for (final row in device.rows.values)
          for (final record in [row.record, ...row.others])
            if (record.value case final value?)
              value['text']: (value['later'], record.unknown['later']),
    };
    for (final MapEntry(key: text, value: fields) in wanted.entries) {
      expect(found, contains(text), reason: 'lost, $seed');
      expect(found[text], fields, reason: 'fields of $text, $seed');
    }
  }

  static Map<String, Object?>? _sorted(SharedState? state) => state == null
      ? null
      : {
          'horizon': state.horizon,
          'later': state.unknown,
          for (final MapEntry(:key, :value) in state.records.entries)
            key: jsonEncode(value.toJson()),
        };

  static Map<String, String> _alive(Iterable<SharedRecord> records) => {
    for (final record in records)
      if (!record.isDeleted) record.key: jsonEncode(record.toJson()),
  };
}
