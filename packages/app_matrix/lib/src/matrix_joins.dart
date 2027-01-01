// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'shared_store.dart';

/// Who is the same person, among what the devices of an account share.
final class MatrixJoins implements PeopleJoins {
  MatrixJoins(
    this._shared, {
    required this._account,
    required this._newId,
    required this._now,
  });

  final SharedStore _shared;

  /// Whose they are. Throws while nobody is signed in.
  final String Function() _account;
  final String Function() _newId;
  final DateTime Function() _now;
  final _changes = StreamController<JoinedPeople>.broadcast();
  StreamSubscription<void>? _others;

  @override
  JoinedPeople now = JoinedPeople.none;

  @override
  Stream<JoinedPeople> get changes => _changes.stream;

  void attach() {
    _others = _shared.changes
        .where((place) => place.kind == SharedKind.people)
        .listen((_) => _read());
    _read();
  }

  void detach() {
    unawaited(_others?.cancel());
    _others = null;
    now = JoinedPeople.none;
  }

  Future<void> close() => _changes.close();

  void _read() {
    now = JoinedPeople({
      for (final MapEntry(:key, value: row)
          in _shared.of(_account(), SharedKind.people).entries)
        key: ?row.record.value,
    });
    if (!_changes.isClosed) _changes.add(now);
  }

  SharedPlace _placeOf(String id) =>
      (accountId: _account(), kind: SharedKind.people, key: id);

  /// Stores what [next] says by ID, null for nobody, in one step. Returns what
  /// brings back what was there.
  Future<Future<void> Function()> _write(
    Map<String, Map<String, Object?>?> next,
  ) async {
    final before = {
      for (final id in next.keys) id: _shared[_placeOf(id)]?.record.value,
    };
    for (final MapEntry(key: id, :value) in next.entries) {
      final place = _placeOf(id);
      final row = _shared[place];
      if (row == null && value == null) continue;
      _shared
          .put(
            place,
            row?.changed(value, device: _shared.device, now: _now()) ??
                LocalRecord.first(
                  id,
                  value!,
                  device: _shared.device,
                  now: _now(),
                ),
          )
          .ignore();
    }
    _read();
    await _shared.flush();
    return () async {
      await _write(before);
    };
  }

  /// In the private chats [chats] the bridge has given some people another user.
  /// Whoever was joined by the former one is so by the new one: the same bridge
  /// says it in the same chat. Not while another chat still goes by the former
  /// one, nor where the user has joined the new one with somebody.
  void follow(Iterable<Chat> chats) {
    if (now.all.isEmpty) return;
    final here = {for (final chat in chats) ?chat.contactId};
    final next = <String, List<String>>{};
    for (final chat in chats) {
      final contact = chat.contactId;
      if (contact == null || now.of(contact) != null) continue;
      for (final former in chat.formerIds) {
        final person = now.of(former);
        if (person == null || here.contains(former)) continue;
        final contacts = next[person.id] ?? person.contacts;
        if (!contacts.contains(former)) continue;
        next[person.id] = [
          for (final one in contacts) one == former ? contact : one,
        ];
        break;
      }
    }
    if (next.isEmpty) return;
    unawaited(
      _write({
        for (final MapEntry(:key, :value) in next.entries)
          key: JoinedPeople.valueOf(value),
      }).then((_) {}).onError((_, _) {}),
    );
  }

  @override
  Future<Future<void> Function()> join(List<String> contacts) {
    final persons = {for (final contact in contacts) ?now.of(contact)};
    final all = {
      for (final contact in contacts) ...[
        ...?now.of(contact)?.contacts,
        contact,
      ],
    };
    if (all.length < 2) {
      throw const AccountException(AccountFailure.wrongState);
    }
    return _write({
      for (final person in persons.skip(1)) person.id: null,
      persons.firstOrNull?.id ?? _newId(): JoinedPeople.valueOf(all),
    });
  }

  @override
  Future<Future<void> Function()> separate(String contact) {
    final person = now.of(contact);
    if (person == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final rest = [
      for (final other in person.contacts)
        if (other != contact) other,
    ];
    return _write({
      person.id: rest.length < 2 ? null : JoinedPeople.valueOf(rest),
    });
  }
}
