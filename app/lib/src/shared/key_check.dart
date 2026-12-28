// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';

/// Asks whether somebody has kept a key that was just shown, without having
/// them type all of it: for three groups chosen by chance, or for the whole key
/// in one piece.
///
/// One group comes from each third of the key, so whoever has only the first
/// lines notices it. Nobody can know before which ones are asked for, and a
/// look back at the key brings others, see [again]. The groups on the page of
/// the key itself are out of sight by then, and a copy of it that the app put
/// on the clipboard is gone: see `SecretClipboard`.
@immutable
final class KeyCheck {
  const KeyCheck._(this._shown, this.places, this._read);

  /// [shown] are the groups of the key. [read] says what a typed group counts
  /// as, where letters can be mistaken for others.
  factory KeyCheck(
    List<String> shown, {
    String Function(String typed) read = _asTyped,
    Random? random,
  }) => KeyCheck._(shown, _choose(shown.length, random, const []), read);

  /// Other groups of the same key.
  KeyCheck again({Random? random}) =>
      KeyCheck._(_shown, _choose(_shown.length, random, places), _read);

  static const _count = 3;

  final List<String> _shown;
  final String Function(String typed) _read;

  /// Beginning with 0, in their order.
  final List<int> places;

  /// The same, as they are counted on the paper.
  List<int> get numbers => [for (final place in places) place + 1];

  static List<int> _choose(int length, Random? random, List<int> before) {
    // Not a secret, but nobody should be able to guess it either.
    final chance = random ?? Random.secure();
    if (length <= _count) return [for (var i = 0; i < length; i++) i];
    return [
      for (var part = 0; part < _count; part++)
        () {
          // The same thirds as the lines of the key where it has three.
          final from = (part * length / _count).round();
          final to = ((part + 1) * length / _count).round();
          final free = [
            for (var i = from; i < to; i++)
              if (!before.contains(i)) i,
          ];
          return free.isEmpty ? from : free[chance.nextInt(free.length)];
        }(),
    ];
  }

  /// Whether group number [place] of the key is [typed].
  bool isRight(int place, String typed) =>
      place < _shown.length && _read(typed) == _shown[place];

  List<String> _groups(String typed) =>
      AppKeyFormatter.groupsOf(typed.trim(), places.length);

  /// What was typed, by the place of each group in the key. For
  /// `NewRecoveryKey.confirmGroups`, which looks at it itself.
  Map<int, String> byPlace(String typed) {
    final groups = _groups(typed);
    final isWhole = groups.length > places.length;
    return {
      for (final (i, group) in groups.indexed)
        if (group.isNotEmpty) isWhole ? i : places[i]: group,
    };
  }

  /// Whether [typed] shows that somebody has the key.
  bool passes(String typed) => firstWrong(typed) == null;

  /// The first group that is not right, or null if all are. Its number is the
  /// one on the paper.
  ({int number, bool isMissing})? firstWrong(String typed) {
    final groups = _groups(typed);
    final isWhole = groups.length > places.length;
    if (groups.length > _shown.length) {
      return (number: _shown.length, isMissing: false);
    }
    final asked = isWhole
        ? [for (var i = 0; i < _shown.length; i++) i]
        : places;
    for (final (i, place) in asked.indexed) {
      final group = groups.elementAtOrNull(i) ?? '';
      if (isRight(place, group)) continue;
      return (
        number: place + 1,
        isMissing: group.length < _shown[place].length,
      );
    }
    return null;
  }
}

String _asTyped(String group) => group;
