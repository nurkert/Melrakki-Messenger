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

  static final _time = DateTime(2026).millisecondsSinceEpoch;

  String _newId() => '${_made++}';

  Future<void> Function() _say(
    PeopleStep step, [
    Map<String, GivenName>? names,
  ]) {
    Map<String, Map<String, Object?>> after(PeopleRecords next) => {
      for (final id in {..._values.keys, ...next.keys})
        id: ?(next.containsKey(id) ? next[id] : _values[id]),
    };
    final called = _named;
    _set(after(step.next), names);
    return () async => _set(
      after(now.words.undo(step, now: _time, newId: _newId)),
      names == null ? null : called,
    );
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
    final name = nameOfJoined(now, contacts);
    final named = {
      for (final contact in contacts)
        for (final one in now.of(contact)?.contacts ?? [contact])
          if (!isMailContact(one)) one,
    };
    return _say(
      now.words.join(contacts, now: _time, newId: _newId),
      name == null ? null : _renamed(named, name),
    );
  }

  @override
  Future<Future<void> Function()> separate(
    String contact, {
    Iterable<String> along = const [],
  }) async => switch (now.words.separate(
    contact,
    along: along,
    now: _time,
    newId: _newId,
  )) {
    null => () async {},
    final step => _say(step),
  };
}
