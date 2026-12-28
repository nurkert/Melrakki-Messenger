// SPDX-License-Identifier: AGPL-3.0-or-later
import 'recovery_key.dart';

/// A recovery key that exists only on the screen so far.
final class NewRecoveryKey {
  const NewRecoveryKey(this.text);

  /// To show, print or write down.
  final String text;

  /// A part of a key as [confirm] reads it, to compare it with a part of
  /// [text].
  static String read(String typed) => RecoveryKeyText.asWritten(typed);

  /// The proof that the key was written down, or null if [typed] is not it.
  /// Case, spaces and hyphens do not matter.
  ConfirmedRecoveryKey? confirm(String typed) {
    final key = RecoveryKeyText.tryDecode(typed);
    if (key == null) return null;
    final same = RecoveryKeyText.encode(key) == text;
    key.fillRange(0, key.length, 0);
    return same ? ConfirmedRecoveryKey._(text) : null;
  }

  /// How many groups somebody has to know, see [confirmGroups].
  static const enoughGroups = 3;

  /// The proof that somebody has the key, from some of its groups. [typed] has
  /// what was typed for each of them, by its place in [text], beginning with 0.
  /// Whoever asks chooses the places by chance and does not show the key
  /// meanwhile.
  ///
  /// Null if there are fewer than [enoughGroups] or one of them is wrong.
  ConfirmedRecoveryKey? confirmGroups(Map<int, String> typed) {
    final groups = text.split('-');
    final isRight =
        typed.length >= enoughGroups &&
        typed.entries.every(
          (entry) =>
              entry.key >= 0 &&
              entry.key < groups.length &&
              read(entry.value) == groups[entry.key],
        );
    return isRight ? ConfirmedRecoveryKey._(text) : null;
  }
}

/// Only [NewRecoveryKey.confirm] and [NewRecoveryKey.confirmGroups] create one,
/// from what somebody has typed. So no vault depends on a recovery key of which
/// nobody has shown anything.
final class ConfirmedRecoveryKey {
  const ConfirmedRecoveryKey._(this.text);

  final String text;
}
