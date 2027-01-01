// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

/// Joins as the real one does, without storing it.
final class FakeJoins implements PeopleJoins {
  final _changes = StreamController<JoinedPeople>.broadcast();
  var _values = <String, Map<String, Object?>>{};
  var _named = <String, GivenName>{};
  var _made = 0;

  @override
  JoinedPeople get now => JoinedPeople(
    _values,
    names: GivenNames({
      for (final MapEntry(:key, :value) in _named.entries)
        key: GivenNames.valueOf(value),
    }),
  );

  @override
  Stream<JoinedPeople> get changes => _changes.stream;

  Future<void> Function() _set(
    Map<String, Map<String, Object?>> next, [
    Map<String, GivenName>? names,
  ]) {
    final (before, called) = (_values, _named);
    _values = next;
    _named = names ?? _named;
    _changes.add(now);
    return () async => _set(before, called);
  }

  Map<String, GivenName> _renamed(Set<String> ids, String? name) {
    final next = {..._named};
    for (final MapEntry(:key, :value)
        in now.names.changed(ids, name, newId: () => 'n${_made++}').entries) {
      value == null ? next.remove(key) : next[key] = value;
    }
    return next;
  }

  @override
  Future<Future<void> Function()> rename(Set<String> ids, String? name) async =>
      _set(_values, _renamed(ids, name));

  @override
  Future<Future<void> Function()> join(List<String> contacts) async {
    final persons = {for (final contact in contacts) ?now.of(contact)};
    final name = nameOfJoined(now, contacts);
    final all = {for (final person in persons) ...person.contacts, ...contacts};
    return _set({
      for (final MapEntry(:key, :value) in _values.entries)
        if (!persons.any((person) => person.id == key) &&
            !JoinedPeople.isOver(value, all))
          key: value,
      '${_made++}': JoinedPeople.valueOf([
        for (final person in persons) ...person.contacts,
        ...contacts,
      ]),
    }, name == null ? null : _renamed(all, name));
  }

  @override
  Future<Future<void> Function()> separate(String contact) async => _set({
    ..._values,
    for (final person in now.all)
      person.id: JoinedPeople.valueOf([
        for (final other in person.contacts)
          if (other != contact) other,
      ]),
    if (now.of(contact) case final person?)
      '${_made++}': JoinedPeople.apartOf(
        contact,
        person.contacts.where((other) => other != contact),
      ),
  });
}
