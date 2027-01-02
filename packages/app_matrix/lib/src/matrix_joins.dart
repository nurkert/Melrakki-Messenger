// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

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
      savedAt: {
        for (final MapEntry(:key, value: row)
            in _shared.of(_account(), SharedKind.people).entries)
          key: row.record.stamp.time,
      },
    );
    if (!_changes.isClosed) _changes.add(now);
  }

  SharedPlace _placeOf(_Key key) =>
      (accountId: _account(), kind: key.$1, key: key.$2);

  /// Stores what [next] says by ID, null for nobody, in one step.
  Future<void> _write(Map<_Key, Map<String, Object?>?> next) async {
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
  }

  /// Stores [step], and that all of [ids] are called [name] from then on.
  /// Returns what takes both back.
  Future<Future<void> Function()> _say(
    PeopleStep? step, {
    Set<String> ids = const {},
    String? name,
  }) async {
    final account = _account();
    final called = now.names;
    final names = ids.isEmpty
        ? const <_Key, Map<String, Object?>?>{}
        : _named(ids, name);
    Map<String, Object?>? stored(_Key key) =>
        _shared[_placeOf(key)]?.record.value;
    final before = {for (final key in names.keys) key: stored(key)};
    await _write({...?_people(step?.next), ...names});
    return () async {
      if (_account() != account) {
        throw const AccountException(AccountFailure.wrongState);
      }
      final isSame = names.keys.every(
        (key) => jsonEncode(stored(key)) == jsonEncode(names[key]),
      );
      await _write({
        if (step != null)
          ...?_people(now.words.undo(step, now: _time, newId: _newId)),
        if (isSame) ...before,
      });
      if (isSame) return;
      // Whoever was called otherwise since then keeps that name.
      final given = GivenNames.cleaned(name);
      final back = <String?, Set<String>>{};
      for (final id in ids) {
        if (now.names[id] == given) (back[called[id]] ??= {}).add(id);
      }
      for (final MapEntry(key: name, value: some) in back.entries) {
        await _write(_named(some, name));
      }
    };
  }

  int get _time => _now().millisecondsSinceEpoch;

  static Map<_Key, Map<String, Object?>?>? _people(PeopleRecords? records) =>
      records?.map((id, value) => MapEntry((SharedKind.people, id), value));

  /// In the private chats [chats] the bridge has given some people another user.
  /// Whoever was joined by the former one is so by the new one: the same bridge
  /// says it in the same chat. Not while another chat still goes by the former
  /// one, nor where the user has joined the new one with somebody. The name that
  /// the user gave goes along in the same way.
  void follow(Iterable<Chat> chats) {
    if (now.words.isEmpty && now.names.isEmpty) return;
    final here = {for (final chat in chats) ?chat.contactId};
    final moved = <String, String>{};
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
      for (final former in chat.formerIds) {
        if (!here.contains(former)) moved.putIfAbsent(former, () => contact);
      }
    }
    final next = {...?_people(now.words.moved(moved)), ...named};
    if (next.isNotEmpty) unawaited(_write(next).onError((_, _) {}));
  }

  @override
  Future<Future<void> Function()> join(List<String> contacts) {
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
    return _say(
      now.words.join(contacts, now: _time, newId: _newId),
      ids: {
        if (name != null)
          for (final contact in all)
            if (!isMailContact(contact)) contact,
      },
      name: name,
    );
  }

  @override
  Future<Future<void> Function()> separate(
    String contact, {
    Iterable<String> along = const [],
  }) {
    final step = now.words.separate(
      contact,
      along: along,
      now: _time,
      newId: _newId,
    );
    if (step == null) throw const AccountException(AccountFailure.wrongState);
    return _say(step);
  }

  Map<_Key, Map<String, Object?>?> _named(Set<String> ids, String? name) => {
    for (final MapEntry(:key, :value)
        in now.names.changed(ids, name, newId: _newId).entries)
      (SharedKind.names, key): value == null ? null : GivenNames.valueOf(value),
  };

  @override
  Future<Future<void> Function()> rename(Set<String> ids, String? name) =>
      _say(null, ids: ids, name: name);

  /// A bridge can replace the chat of a group, which has another ID then.
  void carryNames(List<Chat> chats) {
    for (final MapEntry(key: id, value: name) in now.carriedIn(chats).entries) {
      rename({id}, name).ignore();
    }
  }
}

/// A record of what is shared.
typedef _Key = (SharedKind, String);
