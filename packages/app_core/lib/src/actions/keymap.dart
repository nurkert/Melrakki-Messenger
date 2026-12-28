// SPDX-License-Identifier: AGPL-3.0-or-later
import '../sharing/shared_record.dart';
import 'app_action.dart';
import 'key_choices.dart';
import 'key_combo.dart';
import 'key_rules.dart';

/// The keys that [choice] asks for, or none. Null if it cannot be used for
/// [action] on [system].
({KeyCombo? combo})? wishOf(
  AppAction action,
  KeyChoice choice,
  KeySystem system,
) {
  if (choice.isFirst) {
    return (combo: action.defaultCombo(isApple: system.isApple));
  }
  final text = choice.combo;
  if (text == null) return (combo: null);
  final combo = KeyCombo.tryParse(text);
  return combo == null || problemOf(action, combo, system) != null
      ? null
      : (combo: combo);
}

/// The result of assigning a combination.
final class KeymapChange {
  const KeymapChange(this.keymap, {this.swappedWith});

  final Keymap keymap;

  /// The action that held the combination before. It has the old one now, or
  /// none if there was no old one or it cannot be used for this action.
  final AppAction? swappedWith;
}

/// Which combination runs which action. Immutable; two actions never share one.
final class Keymap {
  const Keymap._(this._overrides, {required this.isApple});

  /// The default binding of every action.
  static const defaults = Keymap._({}, isApple: false);

  /// The same on the systems of Apple, see [AppAction.defaultCombo].
  static const appleDefaults = Keymap._({}, isApple: true);

  /// What holds after all [choices] for a [system], in whatever order they
  /// come. If two commands want the same keys, the later choice has them. The
  /// other one goes back to its first keys, or has none if they are taken too.
  ///
  /// Choices that are unknown here or that [problemOf] refuses are passed over,
  /// so neither a damaged file nor another device can take a key that is needed
  /// to type.
  factory Keymap.of(Iterable<KeyChoice> choices, KeySystem system) {
    final isApple = system.isApple;
    final actions = AppAction.values.asNameMap();
    final sorted = [...choices]
      ..sort((a, b) {
        final order = b.stamp.compareTo(a.stamp);
        return order != 0 ? order : a.action.compareTo(b.action);
      });
    final result = <AppAction, KeyCombo?>{};
    final used = <KeyCombo>{};
    for (final choice in sorted) {
      final action = actions[choice.action];
      if (action == null) continue;
      final wish = wishOf(action, choice, system);
      if (wish == null) continue;
      final combo = wish.combo;
      if (combo == null || used.add(combo)) result[action] = combo;
    }
    for (final action in AppAction.values) {
      if (result.containsKey(action)) continue;
      final first = action.defaultCombo(isApple: isApple);
      result[action] = first != null && used.add(first) ? first : null;
    }
    return Keymap._({}, isApple: isApple)._normalized(result);
  }

  final Map<AppAction, KeyCombo?> _overrides;

  /// Whose defaults hold where nothing was changed.
  final bool isApple;

  KeyCombo? comboFor(AppAction action) => _overrides.containsKey(action)
      ? _overrides[action]
      : action.defaultCombo(isApple: isApple);

  AppAction? actionFor(KeyCombo combo) {
    for (final action in AppAction.values) {
      if (comboFor(action) == combo) return action;
    }
    return null;
  }

  /// Whether [action] has another combination than at first.
  bool isChanged(AppAction action) => _overrides.containsKey(action);

  /// Gives [action] the [combo]. If another action holds it, the two swap,
  /// unless that one could not use the old combination on this [system].
  /// Throws [ArgumentError] unless [KeyCombo.isAssignable].
  KeymapChange assign(AppAction action, KeyCombo combo, {KeySystem? system}) {
    if (!combo.isAssignable) {
      throw ArgumentError.value(combo, 'combo', 'would collide with typing');
    }
    final holder = actionFor(combo);
    if (holder == action) return KeymapChange(this);
    final next = {..._overrides, action: combo};
    if (holder != null) {
      final old = comboFor(action);
      final isUsable =
          old != null &&
          (system == null || problemOf(holder, old, system) == null);
      next[holder] = isUsable ? old : null;
    }
    return KeymapChange(_normalized(next), swappedWith: holder);
  }

  /// Gives [action] what it had at first. Swaps like [assign].
  KeymapChange restore(AppAction action, {KeySystem? system}) =>
      switch (action.defaultCombo(isApple: isApple)) {
        null => KeymapChange(clear(action)),
        final combo => assign(action, combo, system: system),
      };

  /// With [combos], also if other commands have them now: those go back to their
  /// first keys, or have none.
  Keymap withAll(Map<AppAction, KeyCombo?> combos, KeySystem system) =>
      Keymap.of([
        for (final action in AppAction.values)
          KeyChoice(
            action.name,
            Stamp(combos.containsKey(action) ? 2 : 1, ''),
            combo:
                (combos.containsKey(action) ? combos[action] : comboFor(action))
                    ?.toString(),
          ),
      ], system);

  /// Whether every action has the same combination.
  @override
  bool operator ==(Object other) =>
      other is Keymap &&
      other.isApple == isApple &&
      AppAction.values.every((a) => other.comboFor(a) == comboFor(a));

  @override
  int get hashCode =>
      Object.hashAll([isApple, for (final a in AppAction.values) comboFor(a)]);

  Keymap clear(AppAction action) => _normalized({..._overrides, action: null});

  Keymap _normalized(Map<AppAction, KeyCombo?> overrides) => Keymap._(
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in overrides.entries)
        if (value != key.defaultCombo(isApple: isApple)) key: value,
    }),
    isApple: isApple,
  );
}
