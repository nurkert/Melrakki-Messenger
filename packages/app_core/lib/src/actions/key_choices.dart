// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import '../sharing/shared_record.dart';
import 'app_action.dart';
import 'key_rules.dart';
import 'keymap.dart';

/// What was said last about the keys of one command, on one family of systems.
final class KeyChoice {
  const KeyChoice(this.action, this.stamp, {this.combo, this.isFirst = false});

  /// From what the devices share. What this version cannot read has the combo
  /// [unreadable].
  factory KeyChoice.ofRecord(String action, SharedRecord record) {
    final value = record.value;
    final combo = value?['combo'];
    return KeyChoice(
      action,
      record.stamp,
      combo: value == null || value.containsKey('combo') && combo == null
          ? null
          : combo is String
          ? combo
          : unreadable,
      isFirst: value == null,
    );
  }

  /// Something that only a newer version of the app understands. The first keys
  /// hold in its place, and it is never handed on: that would lose it.
  static const unreadable = '';

  /// The name of the command. This version may not know it.
  final String action;

  /// When and where. Without a device as long as nobody was told of it.
  final Stamp stamp;

  /// Null for no keys. Kept as it was written, also if it cannot be used here.
  final String? combo;

  /// The keys that the command had at first hold again.
  final bool isFirst;

  /// What is shared, or null for a deletion.
  Map<String, Object?>? get value => isFirst ? null : {'combo': combo};
}

/// All choices for one [system]. Immutable.
///
/// Devices that know the same choices have the same [keymap], in whatever order
/// they heard of them.
final class KeyChoices {
  KeyChoices(KeySystem system, [Iterable<KeyChoice> choices = const []])
    : this._(system, {for (final choice in choices) choice.action: choice});

  KeyChoices._(this.system, this._all);

  final KeySystem system;
  final Map<String, KeyChoice> _all;

  late final keymap = Keymap.of(_all.values, system);

  Iterable<KeyChoice> get all => _all.values;

  KeyChoice? operator [](String action) => _all[action];

  /// What is new so that [next] holds, for [and]. All of it has one time, later
  /// than everything it takes the place of. A choice that lost its keys to
  /// another one is settled with it: it must not come back by itself later.
  List<KeyChoice> toward(Keymap next, DateTime now) {
    final changed = [
      for (final action in AppAction.values)
        if (_differs(action, next)) action,
    ];
    var time = math.max(now.millisecondsSinceEpoch, 1);
    for (final action in changed) {
      final before = _all[action.name]?.stamp.time ?? 0;
      if (before < Stamp.latest) time = math.max(time, before + 1);
    }
    return [
      for (final action in changed)
        KeyChoice(
          action.name,
          Stamp(time, ''),
          combo: next.comboFor(action)?.toString(),
          isFirst:
              next.comboFor(action) ==
              action.defaultCombo(isApple: system.isApple),
        ),
    ];
  }

  bool _differs(AppAction action, Keymap next) {
    final wanted = next.comboFor(action);
    final choice = _all[action.name];
    final wish = choice == null
        ? (combo: action.defaultCombo(isApple: system.isApple))
        : wishOf(action, choice, system);
    // What cannot be used here stays as it is until somebody changes it.
    return wish == null
        ? wanted != keymap.comboFor(action)
        : wanted != wish.combo;
  }

  /// With [news] in the place of what they are about.
  KeyChoices and(Iterable<KeyChoice> news) =>
      KeyChoices._(system, {..._all, for (final one in news) one.action: one});

  /// The name under which the choice for [action] is shared. The system is a
  /// part of it, so the keys of a Mac never meet those of Linux.
  String keyOf(String action) => '$_prefix$action';

  String get _prefix => '${system.name}/';

  /// The last one that a [DateTime] knows.
  static const _lastMoment = 8640000000000000;

  /// Compares with what the devices share: what is new for this one, and what
  /// others have not heard of. Of two the later one counts.
  ///
  /// Tell others only once it is known what the server has. A choice that came
  /// from there would else go back without the fields that only a newer version
  /// of the app knows.
  ({List<KeyChoice> news, List<KeyChoice> toTell}) meet(
    Map<String, SharedRecord> shared,
  ) {
    final news = <KeyChoice>[];
    for (final MapEntry(:key, value: record) in shared.entries) {
      if (!key.startsWith(_prefix)) continue;
      final action = key.substring(_prefix.length);
      final mine = _all[action];
      if (mine == null ||
          (mine.stamp == record.stamp
              // A deletion that is no longer listed is only supposed, with the
              // time of what was deleted, see [SharedRecord.compareTo].
              ? mine.isFirst != record.isDeleted
              // Only a sign that something was there, which has gone.
              : mine.combo == KeyChoice.unreadable ||
                    record.stamp.time >= mine.stamp.time)) {
        news.add(KeyChoice.ofRecord(action, record));
      }
    }
    return (
      news: news,
      toTell: [
        for (final choice in all)
          if (choice.combo != KeyChoice.unreadable &&
              // Only a damaged one is later than every clock.
              choice.stamp.time <= _lastMoment &&
              choice.stamp.time >
                  (shared[keyOf(choice.action)]?.stamp.time ?? 0))
            choice,
      ],
    );
  }
}
