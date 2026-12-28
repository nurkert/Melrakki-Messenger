// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

KeyCombo combo(String text) => KeyCombo.tryParse(text)!;

SharedRecord record(
  String key,
  int time,
  Map<String, Object?>? value, {
  String device = 'B',
}) => SharedRecord(key, Stamp(time, device), value);

/// Choices with the keys of [combos], each by its time.
KeyChoices choices(
  Map<String, (int, String?)> combos, [
  KeySystem system = KeySystem.linux,
]) => KeyChoices(system, [
  for (final MapEntry(:key, value: (time, combo)) in combos.entries)
    KeyChoice(key, Stamp(time, ''), combo: combo),
]);

void main() {
  test('two commands with the same keys: the later one has them', () {
    for (final (reply, react, holder, other) in [
      (1, 2, AppAction.react, AppAction.reply),
      (2, 1, AppAction.reply, AppAction.react),
    ]) {
      final all = choices({
        'reply': (reply, 'alt+Y'),
        'react': (react, 'alt+Y'),
      });
      expect(all.keymap.actionFor(combo('alt+Y')), holder);
      expect(all.keymap.comboFor(other), other.defaultCombo(isApple: false));
    }
  });

  test('a command loses its keys to a later one that went back to them', () {
    final all = KeyChoices(KeySystem.linux, const [
      KeyChoice('reply', Stamp(1, ''), combo: 'alt+R'),
      KeyChoice('react', Stamp(2, ''), isFirst: true),
    ]);
    expect(all.keymap.comboFor(AppAction.react), combo('alt+R'));
    expect(all.keymap.comboFor(AppAction.reply), combo('alt+A'));
  });

  test('keys that are reserved or needed to type are never taken', () {
    for (final (system, keys) in [
      (KeySystem.linux, ['A', 'primary+V', 'primary+alt+Q', 'alt+F4']),
      (KeySystem.apple, ['shift+A', 'primary+V', 'alt+L', 'primary+Q']),
      (KeySystem.windows, ['primary+alt+E', 'primary+Escape', 'F12']),
    ]) {
      for (final key in keys) {
        final met = KeyChoices(system).meet({
          '${system.name}/muteChat': record('', 5, {'combo': key}),
        });
        final all = KeyChoices(system).and(met.news);
        expect(
          all.keymap.comboFor(AppAction.muteChat),
          AppAction.muteChat.defaultCombo(isApple: system.isApple),
          reason: '$system $key',
        );
        expect(all.all.single.combo, key, reason: 'kept as it was');
      }
    }
  });

  test('a loser is settled with the next change and does not come back', () {
    var all = choices({'reply': (1, 'alt+Y'), 'react': (2, 'alt+Y')});
    final next = all.keymap.clear(AppAction.react);
    all = all.and(all.toward(next, DateTime(2027)));
    expect(all.keymap.comboFor(AppAction.react), isNull);
    expect(all.keymap.comboFor(AppAction.reply), combo('alt+A'));
  });

  test('a change is later than what it changes, whatever the clock says', () {
    final far = DateTime(2040).millisecondsSinceEpoch;
    final all = choices({'reply': (far, 'alt+Y')});
    final next = all.keymap.clear(AppAction.reply);
    expect(all.toward(next, DateTime(2027)).single.stamp.time, far + 1);
  });

  test('what cannot be read is neither changed nor handed on', () {
    final shared = {
      'linux/reply': record('', 5, {
        'chord': ['alt+X', 'alt+Y'],
      }),
      'linux/fromTheFuture': record('', 6, {'combo': 'alt+Y'}),
      'apple/reply': record('', 7, {'combo': 'primary+J'}),
      'reply': record('', 8, {'combo': 'primary+J'}),
    };
    var all = KeyChoices(KeySystem.linux);
    all = all.and(all.meet(shared).news);
    expect(all.keymap.comboFor(AppAction.reply), combo('alt+A'));
    expect(all.all.map((c) => c.action), ['reply', 'fromTheFuture']);
    final next = all.keymap.clear(AppAction.lock);
    final said = all.toward(next, DateTime(2027));
    expect(said.map((c) => c.action), ['lock']);
    expect(all.and(said).meet(shared).toTell.map((c) => c.action), ['lock']);
    // Another account gets what can be handed on.
    expect(all.meet(const {}).toTell.map((c) => c.action), ['fromTheFuture']);
  });

  test('those from before take their keys back', () {
    final keymap = Keymap.defaults
        .assign(AppAction.muteChat, combo('alt+R'))
        .keymap;
    final back = keymap.withAll({
      AppAction.react: combo('alt+R'),
      AppAction.reply: null,
    }, KeySystem.linux);
    expect(back.comboFor(AppAction.react), combo('alt+R'));
    expect(back.comboFor(AppAction.reply), isNull);
    expect(back.comboFor(AppAction.lock), combo('primary+shift+L'));
  });

  test('a device that was away for long learns of a deletion', () {
    const there = Stamp(10, 'AWAY');
    const chosen = SharedRecord('linux/reply', there, {'combo': 'F6'});
    final before = KeyChoices(KeySystem.linux);
    final away = before.and(before.meet(const {'linux/reply': chosen}).news);
    expect(away.keymap.comboFor(AppAction.reply), combo('F6'));
    // The server no longer lists the deletion, only that there was one.
    final (:rows, toWrite: _) = mergeShared(
      [const LocalRecord(chosen, shared: there)],
      const SharedState(horizon: 20),
      device: 'AWAY',
      now: DateTime(2027),
    );
    final records = {for (final row in rows) row.record.key: row.record};
    expect(records['linux/reply']!.isDeleted, isTrue);
    final (:news, :toTell) = away.meet(records);
    final after = away.and(news);
    expect(after.keymap, Keymap.defaults);
    expect(toTell, isEmpty);
    expect(after.meet(records).news, isEmpty, reason: 'only once');
  });

  test('a damaged time does not keep the others from being told', () {
    final all = choices({'reply': (Stamp.latest, 'F6'), 'react': (5, 'F7')});
    expect(all.meet(const {}).toTell.map((c) => c.action), ['react']);
  });

  test('random histories of several devices end equal', () {
    for (var seed = 0; seed < 1500; seed++) {
      _History(seed).run();
    }
    // Otherwise they would prove less than they say.
    for (final name in [
      'chosen',
      'same keys twice',
      'refused here',
      'signed out',
      'killed',
      'from the future',
      'two systems',
    ]) {
      expect(_happened[name] ?? 0, greaterThan(100), reason: name);
    }
    expect(_happened['kept beside a change'] ?? 0, greaterThan(30));
  });
}

final _happened = <String, int>{};
void _count(String name) =>
    _happened.update(name, (n) => n + 1, ifAbsent: () => 1);

final class _Device {
  _Device(this.name, KeySystem system, this.skew, {required this.isNewer})
    : choices = KeyChoices(system);

  final String name;

  /// How wrong its clock is, in milliseconds.
  final int skew;

  /// Its app knows more commands and more forms of keys.
  final bool isNewer;

  /// In the vault: it stays over a sign-out.
  KeyChoices choices;

  /// What it shares.
  Map<String, LocalRecord> rows = {};

  /// Whether it has seen what the server has since it signed in. Only then it
  /// says what others have not heard of.
  var hasRead = false;
}

final class _History {
  _History(this.seed) : _random = Random(seed) {
    final systems = [
      for (var i = 0; i < 2; i++) KeySystem.values[_random.nextInt(4)],
    ];
    for (var i = 0; i < 2 + _random.nextInt(3); i++) {
      devices.add(
        _Device(
          'DEVICE$i',
          systems[_random.nextInt(2)],
          _random.nextBool() ? 0 : _random.nextInt(200000) - 100000,
          isNewer: _random.nextBool(),
        ),
      );
    }
    if (devices.map((d) => d.choices.system).toSet().length > 1) {
      _count('two systems');
    }
  }

  // Few, so that they often meet.
  static const _actions = [
    AppAction.reply,
    AppAction.react,
    AppAction.muteChat,
    AppAction.lock,
  ];
  static const _keys = ['alt+R', 'alt+Y', 'alt+A', 'primary+J', 'F6'];

  final int seed;
  final Random _random;
  final devices = <_Device>[];
  var server = const SharedState();
  var _now = DateTime.utc(2027).millisecondsSinceEpoch;

  /// What somebody really changed, by its key and time.
  final meant = <(String, int)>{};

  /// Where somebody went back to the first keys.
  final wentBack = <String>{};

  DateTime _clock(_Device device) =>
      DateTime.fromMillisecondsSinceEpoch(_now + device.skew);

  void run() {
    for (var i = 0; i < 40; i++) {
      _now += _random.nextInt(3) == 0 ? 0 : _random.nextInt(60000);
      final device = devices[_random.nextInt(devices.length)];
      final before = (device.choices, {...device.rows});
      switch (_random.nextInt(20)) {
        case < 9:
          _choose(device);
          _meet(device);
          // Two files: the program can end after either was written.
          if (_random.nextInt(8) == 0) {
            _count('killed');
            _random.nextBool()
                ? device.choices = before.$1
                : device.rows = before.$2;
            _meet(device);
          }
        case 9 when device.isNewer:
          _writeNewer(device);
          _meet(device);
        case 10:
          _count('signed out');
          device
            ..rows = {}
            ..hasRead = false;
          _meet(device);
        default:
          _sync(device);
      }
    }
    // One can bring something that another one knows better, who tells it.
    for (var i = 0; i < 5; i++) {
      devices.forEach(_sync);
    }
    _check();
  }

  /// As the editor does it.
  void _choose(_Device device) {
    final system = device.choices.system;
    final keymap = device.choices.keymap;
    final action = _actions[_random.nextInt(_actions.length)];
    final keys = combo(_keys[_random.nextInt(_keys.length)]);
    final next = switch (_random.nextInt(8)) {
      0 => keymap.clear(action),
      1 => keymap.restore(action, system: system).keymap,
      2 => system.isApple ? Keymap.appleDefaults : Keymap.defaults,
      _ when problemOf(action, keys, system) != null => keymap,
      _ => keymap.assign(action, keys, system: system).keymap,
    };
    final said = device.choices.toward(next, _clock(device));
    for (final choice in said) {
      _count('chosen');
      final key = device.choices.keyOf(choice.action);
      meant.add((key, choice.stamp.time));
      if (choice.isFirst) wentBack.add(key);
    }
    device.choices = device.choices.and(said);
    expect(
      [
        for (final action in AppAction.values)
          if (device.choices.keymap.comboFor(action) case final now
              when now != next.comboFor(action) &&
                  // Its keys are free again, and nobody can read what it has.
                  now != action.defaultCombo(isApple: system.isApple))
            action,
      ],
      isEmpty,
      reason: '$seed: what was chosen holds',
    );
  }

  void _writeNewer(_Device device) {
    final (action, value) = switch (_random.nextInt(4)) {
      // Allowed there, and needed to edit text here.
      3 => ('muteChat', {'combo': 'primary+V'}),
      0 => ('fromTheFuture', {'combo': 'alt+Y', 'later': _now}),
      1 => ('reply', {'combo': null, 'later': _now}..remove('combo')),
      _ => ('react', {'combo': 'hyper+$_now'}),
    };
    final key = device.choices.keyOf(action);
    _put(device, key, value, _clock(device));
    meant.add((key, device.rows[key]!.record.stamp.time));
  }

  /// As `MatrixSharing.setValue`.
  void _put(
    _Device device,
    String key,
    Map<String, Object?>? value,
    DateTime at,
  ) {
    final row = device.rows[key];
    if (row == null && value == null) return;
    device.rows[key] = row == null
        ? LocalRecord.first(key, value!, device: device.name, now: at)
        : row.changed(value, device: device.name, now: at);
  }

  void _meet(_Device device) {
    final (:news, :toTell) = device.choices.meet({
      for (final row in device.rows.values) row.record.key: row.record,
    });
    device.choices = device.choices.and(news);
    if (!device.hasRead) return;
    for (final choice in toTell) {
      _put(
        device,
        device.choices.keyOf(choice.action),
        choice.value,
        DateTime.fromMillisecondsSinceEpoch(choice.stamp.time),
      );
    }
  }

  void _sync(_Device device) {
    final (:rows, :toWrite) = mergeShared(
      device.rows.values,
      server,
      device: device.name,
      now: _clock(device),
    );
    device
      ..rows = {for (final row in rows) row.record.key: row}
      ..hasRead = true;
    if (toWrite != null) {
      for (final MapEntry(:key, value: record) in toWrite.records.entries) {
        final before = server.records[key];
        if (before?.stamp == record.stamp) {
          expect(record.toJson(), before!.toJson());
          continue;
        }
        if (_isForeign(before)) {
          _count('from the future');
          expect(
            meant,
            contains((key, record.stamp.time)),
            reason: '$seed: $key of a newer version was written over',
          );
          // Whoever did not know it, or went back to the first keys, has
          // begun anew.
          if (before!.value!['later'] case final kept?
              when record.knew(before.stamp) && !wentBack.contains(key)) {
            _count('kept beside a change');
            expect(record.value, contains('later'), reason: '$seed $kept');
          }
        }
        expect(
          key,
          startsWith('${device.choices.system.name}/'),
          reason: '$seed: nobody writes for another system',
        );
      }
      server = SharedState.fromJson(toWrite.toJson());
      device.rows.updateAll(
        (key, row) => switch (server.records[key]) {
          final record? => row.arrived(record),
          null => row,
        },
      );
    }
    _meet(device);
  }

  static bool _isForeign(SharedRecord? record) =>
      record?.value?['later'] != null ||
      '${record?.value?['combo']}'.startsWith('hyper');

  void _check() {
    for (final system in KeySystem.values) {
      final same = devices.where((d) => d.choices.system == system).toList();
      if (same.isEmpty) continue;
      final keymaps = [for (final device in same) device.choices.keymap];
      for (final action in AppAction.values) {
        expect(
          {for (final keymap in keymaps) '${keymap.comboFor(action)}'},
          hasLength(1),
          reason: '$seed: $system ${action.name}',
        );
        final keys = keymaps.first.comboFor(action);
        if (keys == null) continue;
        expect(problemOf(action, keys, system), isNull);
        expect(keymaps.first.actionFor(keys), action, reason: '$seed: twice');
      }
      // Worked out in another way: of all who want some keys, the last one.
      final wishes = <String, List<(SharedRecord, AppAction)>>{};
      for (final record in server.records.values) {
        final [family, name] = record.key.split('/');
        final action = AppAction.values.asNameMap()[name];
        if (family != system.name || action == null) continue;
        final keys = record.isDeleted
            ? action.defaultCombo(isApple: system.isApple)
            : switch (record.value!['combo']) {
                final String text => KeyCombo.tryParse(text),
                _ => null,
              };
        if (keys == null) continue;
        if (problemOf(action, keys, system) != null) {
          _count('refused here');
          continue;
        }
        (wishes['$keys'] ??= []).add((record, action));
      }
      for (final MapEntry(:key, :value) in wishes.entries) {
        if (value.length > 1) _count('same keys twice');
        final last = value.reduce(
          (a, b) => switch (a.$1.stamp.compareTo(b.$1.stamp)) {
            > 0 => a,
            < 0 => b,
            _ => a.$2.name.compareTo(b.$2.name) < 0 ? a : b,
          },
        );
        expect(
          keymaps.first.actionFor(combo(key)),
          last.$2,
          reason: '$seed: $system $key',
        );
      }
    }
  }
}
