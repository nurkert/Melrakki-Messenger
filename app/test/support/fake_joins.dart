// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

/// Joins as the real one does, without storing it.
final class FakeJoins implements PeopleJoins {
  final _changes = StreamController<JoinedPeople>.broadcast();
  var _values = <String, Map<String, Object?>>{};
  var _made = 0;

  @override
  JoinedPeople get now => JoinedPeople(_values);

  @override
  Stream<JoinedPeople> get changes => _changes.stream;

  Future<void> Function() _set(Map<String, Map<String, Object?>> next) {
    final before = _values;
    _values = next;
    _changes.add(now);
    return () async => _set(before);
  }

  @override
  Future<Future<void> Function()> join(List<String> contacts) async {
    final persons = {for (final contact in contacts) ?now.of(contact)};
    return _set({
      for (final MapEntry(:key, :value) in _values.entries)
        if (!persons.any((person) => person.id == key)) key: value,
      '${_made++}': JoinedPeople.valueOf([
        for (final person in persons) ...person.contacts,
        ...contacts,
      ]),
    });
  }

  @override
  Future<Future<void> Function()> separate(String contact) async => _set({
    for (final person in now.all)
      person.id: JoinedPeople.valueOf([
        for (final other in person.contacts)
          if (other != contact) other,
      ]),
  });
}
