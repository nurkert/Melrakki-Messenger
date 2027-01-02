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

  static const _kinds = {SharedKind.people, SharedKind.names};

  void attach() {
    _others = _shared.changes
        .where((place) => _kinds.contains(place.kind))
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
    Map<String, Map<String, Object?>> read(SharedKind kind) => {
      for (final MapEntry(:key, value: row)
          in _shared.of(_account(), kind).entries)
        key: ?row.record.value,
    };
    now = JoinedPeople(
      read(SharedKind.people),
      names: GivenNames(read(SharedKind.names)),
    );
    if (!_changes.isClosed) _changes.add(now);
  }

  SharedPlace _placeOf(_Key key) =>
      (accountId: _account(), kind: key.$1, key: key.$2);

  /// Stores what [next] says by ID, null for nobody, in one step. Returns what
  /// brings back what was there.
  Future<Future<void> Function()> _write(
    Map<_Key, Map<String, Object?>?> next,
  ) async {
    final before = {
      for (final id in next.keys) id: _shared[_placeOf(id)]?.record.value,
    };
    for (final MapEntry(:key, :value) in next.entries) {
      final place = _placeOf(key);
      final row = _shared[place];
      if (row == null && value == null) continue;
      _shared
          .put(
            place,
            row?.changed(value, device: _shared.device, now: _now()) ??
                LocalRecord.first(
                  key.$2,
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
  /// one, nor where the user has joined the new one with somebody. The name that
  /// the user gave goes along in the same way.
  void follow(Iterable<Chat> chats) {
    if (now.all.isEmpty && now.names.isEmpty) return;
    final here = {for (final chat in chats) ?chat.contactId};
    final next = <String, List<String>>{};
    final named = <_Key, Map<String, Object?>?>{};
    for (final chat in chats) {
      final contact = chat.contactId;
      if (contact == null) continue;
      if (now.names[contact] == null) {
        for (final former in chat.formerIds) {
          if (now.names[former] case final name? when !here.contains(former)) {
            // It moves. Left with the former one it would come back once the
            // user has taken it away.
            named
              ..addAll(_named({former}, null))
              ..addAll(_named({contact}, name));
            break;
          }
        }
      }
      if (now.of(contact) != null) continue;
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
    if (next.isEmpty && named.isEmpty) return;
    unawaited(
      _write({
        for (final MapEntry(:key, :value) in next.entries)
          (SharedKind.people, key): JoinedPeople.valueOf(value),
        ...named,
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
    final name = nameOfJoined(now, contacts);
    return _write({
      for (final person in persons.skip(1))
        (SharedKind.people, person.id): null,
      (SharedKind.people, persons.firstOrNull?.id ?? _newId()):
          JoinedPeople.valueOf(all),
      for (final MapEntry(:key, value: row)
          in _shared.of(_account(), SharedKind.people).entries)
        if (row.record.value case final value?
            when JoinedPeople.isOver(value, all))
          (SharedKind.people, key): null,
      if (name != null)
        ..._named({
          for (final contact in all)
            if (!isMailContact(contact)) contact,
        }, name),
    });
  }

  @override
  Future<Future<void> Function()> separate(
    String contact, {
    Iterable<String> along = const [],
  }) {
    final person = now.of(contact);
    if (person == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final gone = {contact, ...along.where(person.contacts.contains)};
    final rest = [
      for (final other in person.contacts)
        if (!gone.contains(other)) other,
    ];
    return _write({
      // Mail addresses alone are joined in the vault, and not here.
      (
        SharedKind.people,
        person.id,
      ): rest.length < 2 || rest.every(isMailContact)
          ? null
          : JoinedPeople.valueOf(rest),
      if (rest.isNotEmpty)
        for (final one in gone)
          (SharedKind.people, _newId()): JoinedPeople.apartOf(one, rest),
    });
  }

  Map<_Key, Map<String, Object?>?> _named(Set<String> ids, String? name) => {
    for (final MapEntry(:key, :value)
        in now.names.changed(ids, name, newId: _newId).entries)
      (SharedKind.names, key): value == null ? null : GivenNames.valueOf(value),
  };

  @override
  Future<Future<void> Function()> rename(Set<String> ids, String? name) =>
      _write(_named(ids, name));

  /// A bridge can replace the chat of a group, which has another ID then.
  void carryNames(List<Chat> chats) {
    for (final MapEntry(key: id, value: name) in now.carriedIn(chats).entries) {
      rename({id}, name).ignore();
    }
  }
}

/// A record of what is shared.
typedef _Key = (SharedKind, String);
