// SPDX-License-Identifier: AGPL-3.0-or-later

/// How many chats the user can keep at the top. With more, a small phone would
/// show nothing below them in the list. Devices that were apart can end up with
/// more: all of them are shown then, and nothing is taken away.
const mostPins = 9;

/// The order of pinned chats, as devices share it.
///
/// Each chat has a number of its own, and equal numbers are ordered by the ID.
/// So every device gets the same order from the same records, whatever order
/// they arrive in. The numbers lie far apart, so that a chat finds room between
/// two others and moving it changes nothing but its own: two devices that move
/// different chats at the same time both get what they wanted.
final class PinOrder {
  /// [values] are what is stored for each chat, by its ID.
  PinOrder(Map<String, Map<String, Object?>> values)
    : _numbers = {
        for (final MapEntry(:key, :value) in values.entries)
          key: _numberIn(value),
      };

  static const _field = 'order';

  /// JSON keeps every number up to this one.
  static const _most = 9007199254740991;
  static const _apart = 1 << 20;

  final Map<String, int> _numbers;

  static Map<String, Object?> valueOf(int number) => {_field: number};

  /// What cannot be read, such as an order of a newer version of the app, comes
  /// last. The chat is pinned all the same.
  static int _numberIn(Map<String, Object?> value) => switch (value[_field]) {
    final num number when !number.isNaN => number.clamp(-_most, _most).round(),
    _ => _most,
  };

  /// The IDs of the chats, the first one first.
  late final List<String> ids = [..._numbers.keys]..sort(_compare);

  int _compare(String a, String b) =>
      switch (_numbers[a]!.compareTo(_numbers[b]!)) {
        0 => a.compareTo(b),
        final order => order,
      };

  /// The numbers to store so that [id] stands directly behind [after], or
  /// before all others if that is null. It does not have to be pinned yet.
  ///
  /// Empty if it stands there already. Otherwise it gets a new number, and of
  /// the others as few as possible do: none, unless there is no room.
  Map<String, int> place(String id, {required String? after}) {
    final wanted = [
      for (final other in ids)
        if (other != id) other,
    ];
    final at = after == null ? 0 : wanted.indexOf(after) + 1;
    if (after != null && at == 0) {
      throw ArgumentError.value(after, 'after', 'is not another pinned chat');
    }
    wanted.insert(at, id);
    if (_numbers.containsKey(id) && ids.indexOf(id) == at) return const {};

    final changes = <String, int>{};
    // Between two that keep their numbers, or before or behind all of them.
    void fill(int from, int to) {
      final count = to - from - 1;
      if (count == 0) return;
      final low = from < 0 ? null : _numbers[wanted[from]]!;
      final high = to == wanted.length ? null : _numbers[wanted[to]]!;
      final (first, step) = switch ((low, high)) {
        (null, null) => (0, _apart),
        (final low?, null) => switch (_atMost((_most - low) ~/ count)) {
          final step => (low + step, step),
        },
        (null, final high?) => switch (_atMost((high + _most) ~/ count)) {
          final step => (high - step * count, step),
        },
        (final low?, final high?) => switch ((high - low) ~/ (count + 1)) {
          final step => (low + step, step),
        },
      };
      for (var i = 0; i < count; i++) {
        changes[wanted[from + 1 + i]] = first + step * i;
      }
    }

    var from = -1;
    for (final to in [..._kept(wanted, but: at), wanted.length]) {
      fill(from, to);
      from = to;
    }
    return changes;
  }

  static int _atMost(int step) => step < _apart ? step : _apart;

  /// The places in [wanted] of the most chats that can keep their numbers, with
  /// room for the others between them.
  List<int> _kept(List<String> wanted, {required int but}) {
    int number(int i) => _numbers[wanted[i]]!;
    bool fits(int a, int b) =>
        number(b) - number(a) >= b - a ||
        b == a + 1 && _compare(wanted[a], wanted[b]) < 0;
    // For each place the longest row that ends there.
    final rows = <int, List<int>>{};
    var longest = const <int>[];
    for (var i = 0; i < wanted.length; i++) {
      if (i == but) continue;
      var before = const <int>[];
      for (final MapEntry(key: at, value: row) in rows.entries) {
        if (row.length > before.length && fits(at, i)) before = row;
      }
      if (before.isEmpty && number(i) + _most < i) continue;
      final row = rows[i] = [...before, i];
      if (row.length > longest.length &&
          _most - number(i) >= wanted.length - 1 - i) {
        longest = row;
      }
    }
    return longest;
  }
}
