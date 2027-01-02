// SPDX-License-Identifier: AGPL-3.0-or-later
import 'chat.dart';
import 'names.dart';

/// What the user calls people and chats, for themself alone. It is never the
/// name of a room, and nobody else learns of it.
///
/// A name hangs on a person, by [Chat.personId], and not on the chat, so it
/// holds when a bridge replaces that. Only a group has it by the ID of its chat.
final class GivenNames {
  const GivenNames._(this._byId, this._records);

  /// From what is stored for each name, by an ID that says nothing. Two devices
  /// that were apart can have named somebody twice. Then the first ID counts on
  /// every device.
  factory GivenNames(Map<String, Map<String, Object?>> values) {
    final byId = <String, String>{};
    final records = <String, GivenName>{};
    for (final id in [...values.keys]..sort()) {
      if (values[id] case {
        _nameField: final String said,
        _ofField: final List<Object?> list,
      }) {
        final name = cleanName(said);
        final of = {...list.whereType<String>()};
        if (name.isEmpty || of.isEmpty) continue;
        records[id] = (name: name, of: of);
        for (final one in of) {
          byId.putIfAbsent(one, () => name);
        }
      }
    }
    return GivenNames._(byId, records);
  }

  static const none = GivenNames._({}, {});

  /// As [name] is stored. Null if that is no name.
  static String? cleaned(String? name) => switch (cleanName(name ?? '')) {
    '' => null,
    final clean => clean,
  };
  static const _nameField = 'name';
  static const _ofField = 'of';

  static Map<String, Object?> valueOf(GivenName name) => {
    _nameField: name.name,
    _ofField: [...name.of],
  };

  final Map<String, String> _byId;

  /// As they are stored, by their ID.
  final Map<String, GivenName> _records;

  bool get isEmpty => _byId.isEmpty;

  /// How the user calls the person or group [id].
  String? operator [](String? id) => _byId[id];

  /// The name of somebody with several IDs: that of the first that has one.
  String? ofAny(Iterable<String> ids) =>
      ids.map((id) => _byId[id]).nonNulls.firstOrNull;

  /// What has to be stored so that exactly [ids] are called [name], or with null
  /// nothing, by the ID of a record. Null for one that goes. Whoever else had a
  /// name together with one of them keeps it.
  Map<String, GivenName?> changed(
    Set<String> ids,
    String? name, {
    required String Function() newId,
  }) {
    final clean = cleaned(name) ?? '';
    final touched = {
      for (final MapEntry(:key, :value) in _records.entries)
        if (value.of.any(ids.contains)) key: value,
    };
    return {
      for (final MapEntry(:key, :value) in touched.entries)
        key: switch (value.of.difference(ids)) {
          final rest when rest.isEmpty => null,
          final rest => (name: value.name, of: rest),
        },
      if (clean.isNotEmpty && ids.isNotEmpty) newId(): (name: clean, of: ids),
    };
  }
}

typedef GivenName = ({String name, Set<String> of});
