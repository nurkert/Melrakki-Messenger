// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import '../sharing/shared_fit.dart';
import '../sharing/shared_merge.dart';
import '../sharing/shared_record.dart';
import 'joined_people.dart';

/// What is to be stored of who is the same person, by the ID of a record. Null
/// for a record that goes.
typedef PeopleRecords = Map<String, Map<String, Object?>?>;

/// What the user has said about who is the same person, on all of their devices.
///
/// Devices that were apart know different records, and get them late and in any
/// order. So everything follows from the records alone: **for each two people
/// the newest word counts, whichever record says it.** With equal times they are
/// apart. A record is one of three:
///
/// - `contacts` are one person. The numbers behind a contact are when the user
///   has last said so of it and those before it, see [_Join]. A version of the
///   app that does not know these numbers reads over them, and leaves them out
///   where it writes. Then nothing tells when it was said, and it counts less
///   than every separation that is there: such a version deletes those it knows
///   when it joins somebody.
/// - `apart` is somebody else than each of `from`, said `at` a time.
/// - What was said at the time `undone` counts as never said. It is not enough
///   to change the record that said it: another device can have gone on with
///   that one. `of` are those who had become one. Or the records `said` had
///   taken somebody apart, and `back` is how they were joined before. The time
///   alone would not do there: two devices can say something at the same one,
///   and then the separation of the other would go too.
final class PeopleWords {
  PeopleWords._(this._values, this._joins, this._aparts, this._undone) {
    for (final join in [..._joins, for (final one in _undone) ?one.back]) {
      for (final contact in join.contacts) {
        (_joinsOf[contact] ??= []).add(join);
      }
    }
    for (final apart in _aparts) {
      if (_undone.any((one) => one.said.contains(apart.id))) continue;
      for (final other in apart.from) {
        final pair = _pair(apart.contact, other);
        _apartAt[pair] = math.max(apart.at, _apartAt[pair] ?? 0);
      }
    }
    _findPersons();
  }

  /// [savedAt] says when a record was written, for a separation that does not
  /// say it itself.
  factory PeopleWords(
    Map<String, Map<String, Object?>> values, {
    Map<String, int> savedAt = const {},
  }) {
    final joins = <_Join>[];
    final aparts = <_Apart>[];
    final undone = <_Undone>[];
    for (final id in [...values.keys]..sort()) {
      final value = values[id]!;
      if (value[_contactsField] case final List<Object?> list) {
        joins.add(_Join.read(id, list));
      }
      if (value case {
        _apartField: final String contact,
        _fromField: final List<Object?> from,
      }) {
        final at = value[_atField];
        aparts.add(
          _Apart(
            id,
            contact,
            {...from.whereType<String>()}..remove(contact),
            at is int && at > 0 ? math.min(at, Stamp.latest) : savedAt[id] ?? 0,
          ),
        );
      }
      if (value case {_undoneField: final int at}
          when value[_ofField] is List || value[_backField] is List) {
        final back = value[_backField];
        final of = value[_ofField];
        final said = value[_saidField];
        undone.add(
          _Undone(
            id,
            at,
            {if (of is List) ...of.whereType<String>()},
            {if (said is List) ...said.whereType<String>()},
            back is List<Object?> ? _Join.read(id, back) : null,
          ),
        );
      }
    }
    return PeopleWords._(values, joins, aparts, undone);
  }

  static const _contactsField = 'contacts';
  static const _apartField = 'apart';
  static const _fromField = 'from';
  static const _atField = 'at';
  static const _undoneField = 'undone';
  static const _ofField = 'of';
  static const _saidField = 'said';
  static const _backField = 'back';

  /// That [contacts] are one person. [saidAt] is when the user has last said so
  /// of two of them, or zero if that is not known.
  static Map<String, Object?> joinOf(
    Iterable<String> contacts,
    int Function(String a, String b) saidAt,
  ) => {_contactsField: _Join.written(contacts, saidAt)};

  static Map<String, Object?> apartOf(
    String contact,
    Iterable<String> from, {
    int? at,
  }) => {
    _apartField: contact,
    _fromField: [...from],
    _atField: ?at,
  };

  final Map<String, Map<String, Object?>> _values;

  /// By their IDs.
  final List<_Join> _joins;
  final List<_Apart> _aparts;
  final List<_Undone> _undone;
  final _joinsOf = <String, List<_Join>>{};
  final _apartAt = <(String, String), int>{};

  /// Everybody who is reached in several ways.
  List<JoinedPerson> get persons => [..._persons.values];

  /// By the ID of the record that they are from. If it holds several persons,
  /// the others have an ID of their own, and [_wholeOf] says which record it is.
  final _persons = <String, JoinedPerson>{};
  final _wholeOf = <String, String>{};
  final _personOf = <String, JoinedPerson>{};

  /// The undone separations that alone keep somebody joined.
  final _needed = <String>{};

  bool get isEmpty => _values.isEmpty;

  JoinedPerson? of(String? contact) => _personOf[contact];

  /// Whether the newest that the user has said of two is that they are not one
  /// person.
  bool areApart(String a, String b) => switch (_apartAt[_pair(a, b)]) {
    null => false,
    final at => at >= (_joinedAt(a, b) ?? 0),
  };

  static (String, String) _pair(String a, String b) =>
      a.compareTo(b) < 0 ? (a, b) : (b, a);

  bool _isUndone(int at, String a, String b) => _undone.any(
    (one) => one.saidAt(at) && one.of.contains(a) && one.of.contains(b),
  );

  /// Every time at which the user has said that two are one.
  Iterable<int> _timesOf(String a, String b) => (_joinsOf[a] ?? const <_Join>[])
      .map((join) => join.timeOf(a, b))
      .nonNulls;

  /// When the user has last said that two are one, null if that never was, or
  /// was undone.
  int? _joinedAt(String a, String b) => _timesOf(a, b)
      .where((at) => !_isUndone(at, a, b))
      .fold(null, (last, at) => math.max(last ?? 0, at));

  /// Whether two stay apart although one record has both.
  bool _mustPart(String a, String b) =>
      areApart(a, b) ||
      _undone.isNotEmpty &&
          _timesOf(a, b).isNotEmpty &&
          _joinedAt(a, b) == null;

  /// The first ID counts, and two records are never added up: nobody has said
  /// that. Where a record holds people who are apart, those leave whom the user
  /// has taken out, and the others stay.
  void _findPersons() {
    _joins.forEach(_findIn);
    for (final one in _undone) {
      final back = one.back;
      if (back == null) continue;
      final there = {for (final contact in back.contacts) ?of(contact)};
      if (there.isEmpty) {
        if (_findIn(back)) _needed.add(one.id);
      } else if (there.length == 1) {
        // Another device had gone on without them.
        final person = there.single;
        final all = [...person.contacts];
        for (final contact in back.contacts) {
          if (of(contact) == null &&
              !all.any((other) => _mustPart(contact, other))) {
            all.add(contact);
          }
        }
        if (all.length > person.contacts.length) {
          _needed.add(one.id);
          _add(person.id, all);
        }
      }
    }
  }

  bool _findIn(_Join join) {
    final free = [
      for (final contact in join.contacts)
        if (!_personOf.containsKey(contact)) contact,
    ];
    if (free.length < 2) return false;
    final places = {for (final (i, contact) in free.indexed) contact: i};
    final out = {
      for (final apart in _aparts)
        if (places.containsKey(apart.contact) &&
            apart.from.any(
              (other) =>
                  places.containsKey(other) && areApart(apart.contact, other),
            ))
          apart.contact,
    };
    final isWhole =
        out.isEmpty &&
        !_undone.any((one) => one.of.where(places.containsKey).length > 1);
    final groups = isWhole ? [free] : _split(free, out);
    var count = 0;
    for (final group in groups.where(_isSomebody)) {
      group.sort((a, b) => places[a]!.compareTo(places[b]!));
      final id = count++ == 0 ? join.id : '${join.id}/$count';
      if (id != join.id) _wholeOf[id] = join.id;
      _add(id, group);
    }
    return count > 0;
  }

  /// The parts of [free] in which nobody is apart. Who was joined last stays
  /// together first, and of those joined at one time the ones who are not [out].
  List<List<String>> _split(List<String> free, Set<String> out) {
    final pairs = [
      for (final (i, a) in free.indexed)
        for (final b in free.skip(i + 1))
          (
            a: a,
            b: b,
            at: _joinedAt(a, b) ?? 0,
            out: (out.contains(a) ? 1 : 0) + (out.contains(b) ? 1 : 0),
          ),
    ];
    final order = [...pairs.indexed]
      ..sort((one, other) {
        final byTime = other.$2.at.compareTo(one.$2.at);
        if (byTime != 0) return byTime;
        final byOut = one.$2.out.compareTo(other.$2.out);
        return byOut != 0 ? byOut : one.$1.compareTo(other.$1);
      });
    final groupOf = {
      for (final contact in free) contact: [contact],
    };
    for (final (_, pair) in order) {
      final (one, other) = (groupOf[pair.a]!, groupOf[pair.b]!);
      if (identical(one, other)) continue;
      if (one.any((a) => other.any((b) => _mustPart(a, b)))) continue;
      one.addAll(other);
      for (final contact in other) {
        groupOf[contact] = one;
      }
    }
    return [
      ...{for (final contact in free) groupOf[contact]!},
    ];
  }

  void _add(String id, List<String> contacts) {
    final person = _persons[id] = JoinedPerson(id, contacts);
    for (final contact in contacts) {
      _personOf[contact] = person;
    }
  }

  /// Mail addresses alone are joined in the vault, and not here.
  static bool _isSomebody(Iterable<String> contacts) =>
      contacts.length > 1 && !contacts.every(isMailContact);

  /// All of [contacts] are one person, with everybody they were joined with.
  PeopleStep join(
    List<String> contacts, {
    required int now,
    required String Function() newId,
  }) {
    final said = {...contacts};
    final all = {
      for (final contact in said) ...of(contact)?.contacts ?? [contact],
    };
    final at = math.min(_after(all, now), Stamp.latest - 1) + 1;
    bool areNamed(String a, String b) => said.contains(a) && said.contains(b);
    // Those who were one before are so by what was said then. It can still be
    // undone somewhere, and then an older separation counts again.
    bool isSaid(String a, String b) =>
        areNamed(a, b) || of(a) == null || !identical(of(a), of(b));
    return _step(
      {
        ..._gathered(
          [all],
          // Whom the user has named are one before all who only came along: if
          // those turn out to be apart, the named ones stay together.
          (a, b) => areNamed(a, b)
              ? at
              : isSaid(a, b)
              ? at - 1
              : _joinedAt(a, b) ?? 0,
          newId: newId,
        ),
        ..._notBack(all),
        ..._withoutPairs(
          (a, b) => all.contains(a) && all.contains(b) && isSaid(a, b),
        ),
      },
      at: at,
      now: now,
      undone: {
        _undoneField: at,
        _ofField: [...all],
      },
    );
  }

  /// [contact] and those [along] are somebody else than all others they were
  /// joined with. Null if they were joined with nobody.
  PeopleStep? separate(
    String contact, {
    Iterable<String> along = const [],
    required int now,
    required String Function() newId,
  }) {
    final person = of(contact);
    if (person == null) return null;
    final gone = {contact, ...along.where(person.contacts.contains)};
    final rest = person.contacts.toSet().difference(gone);
    final at = _after({...person.contacts}, now);
    final said = {
      if (rest.isNotEmpty)
        for (final one in gone) newId(): apartOf(one, rest, at: at),
    };
    return _step(
      {
        // Also out of what another device has said, or that would join them.
        ..._cut(gone),
        ..._notBack(gone),
        ..._withoutPairs(
          (a, b) =>
              gone.contains(a) && rest.contains(b) ||
              gone.contains(b) && rest.contains(a),
        ),
        ...said,
      },
      at: at,
      now: now,
      undone: {
        _undoneField: at,
        _saidField: [...said.keys],
        _backField: _Join.written(
          person.contacts,
          (a, b) => _joinedAt(a, b) ?? 0,
        ),
      },
    );
  }

  PeopleStep _step(
    PeopleRecords next, {
    required int at,
    required int now,
    required Map<String, Object?> undone,
  }) {
    final all = {
      ...next,
      ..._with(next)._forgotten(now, {...next.keys}),
    };
    return PeopleStep._(
      {for (final id in all.keys) id: _stored(id)},
      all,
      at,
      undone,
    );
  }

  /// The record [id] as it can be stored again: with the time of its own, as
  /// writing it gives it a new one.
  Map<String, Object?>? _stored(String id) => switch (_values[id]) {
    final value? when value.containsKey(_apartField) => {
      ...value,
      _atField: ?_aparts.where((apart) => apart.id == id).firstOrNull?.at,
    },
    final value => value,
  };

  /// What has to be stored so that it is as if [step] had never been said, here
  /// and on every device that has heard of it. What was said since then stays.
  PeopleRecords undo(
    PeopleStep step, {
    required int now,
    required String Function() newId,
  }) {
    String nameOf(Map<String, Object?>? undone) => jsonEncode([
      undone?[_undoneField],
      undone?[_saidField] ?? undone?[_ofField],
    ]);
    final said = nameOf(step._undone);
    if (_undone.any((one) => nameOf(_values[one.id]) == said)) return const {};
    final undone = {newId(): step._undone};
    if (step.next.entries.every(
      (entry) => jsonEncode(_values[entry.key]) == jsonEncode(entry.value),
    )) {
      final next = {...step._before, ...undone};
      return {
        ...next,
        ..._with(next)._forgotten(now, {...next.keys}),
      };
    }

    final next = <String, Map<String, Object?>?>{
      ...undone,
      for (final MapEntry(key: id, :value) in step._before.entries)
        if (value == null)
          // The separation itself.
          if (_aparts.any((apart) => apart.id == id)) id: null else ...const {}
        else if (value case {
          _apartField: final String contact,
          _fromField: final List<Object?> from,
          _atField: final int at,
        })
          id: apartOf(contact, {
            ...from.whereType<String>(),
            ...?_aparts.where((apart) => apart.id == id).firstOrNull?.from,
          }, at: at),
    };
    // So that versions which do not know of this see it too.
    final words = _with(next);
    final touched = _Join.read('', [
      ...?(step._undone[_ofField] ?? step._undone[_backField]) as List?,
    ]).contacts.toSet();
    final clean = {
      ...next,
      ...words._cut(touched),
      ...words._gathered(
        [
          for (final person in words._persons.values)
            if (person.contacts.any(touched.contains)) {...person.contacts},
        ],
        (a, b) => words._joinedAt(a, b) ?? 0,
        newId: newId,
      ),
    };
    return {
      ...clean,
      ..._with(clean)._forgotten(now, {...clean.keys}),
    };
  }

  /// A bridge has given the people [former] the user that each leads to. What
  /// was said of them holds for that one. Nobody is moved into a person while
  /// the user has joined the new one with somebody else.
  PeopleRecords moved(Map<String, String> former) {
    var words = this;
    final next = <String, Map<String, Object?>?>{};
    void take(PeopleRecords change) {
      if (change.isEmpty) return;
      next.addAll(change);
      words = words._with(change);
    }

    for (final MapEntry(key: old, value: contact) in former.entries) {
      bool areOne(String a, String b) =>
          words.of(a) != null && identical(words.of(a), words.of(b));
      String renamed(String one) => one == old ? contact : one;
      if (words.of(old) != null && words.of(contact) == null) {
        take({
          for (final join in words._joins)
            if (join.contacts.contains(old))
              join.id: join.contacts.contains(contact)
                  ? join.without({old})
                  : {_contactsField: join.renamed(renamed)},
        });
      }
      take({
        for (final apart in words._aparts)
          if (apart.contact == old && !apart.from.contains(contact) ||
              apart.from.contains(old) && apart.contact != contact)
            // The user has joined the new one with them.
            if (!(apart.contact == old ? apart.from : {apart.contact}).any(
              (other) => areOne(other, contact),
            ))
              apart.id: apartOf(renamed(apart.contact), {
                ...apart.from.map(renamed),
              }, at: apart.at),
        for (final one in words._undone)
          if (one.names(old) && !one.names(contact))
            one.id: {
              _undoneField: one.at,
              if (one.back case final back?) ...{
                _saidField: [...one.said],
                _backField: back.renamed(renamed),
              } else
                _ofField: [...one.of.map(renamed)],
            },
      });
    }
    return next;
  }

  PeopleWords _with(PeopleRecords next) => PeopleWords({
    for (final id in {..._values.keys, ...next.keys})
      id: ?(next.containsKey(id) ? next[id] : _stored(id)),
  });

  /// Later than everything that was said of [contacts], also where a clock is
  /// wrong. Only a forged record gets to [Stamp.latest]. There everything has
  /// the same time, and then two people are apart.
  int _after(Set<String> contacts, int now) {
    var last = math.max(now, 1) - 1;
    for (final contact in contacts) {
      for (final join in _joinsOf[contact] ?? const <_Join>[]) {
        last = math.max(last, join.latest);
      }
    }
    for (final apart in _aparts) {
      if (contacts.contains(apart.contact)) last = math.max(last, apart.at);
    }
    for (final one in _undone) {
      if (contacts.any(one.names)) last = math.max(last, one.at);
    }
    return math.min(last, Stamp.latest - 1) + 1;
  }

  /// What goes so that separations and what was undone do not grow without end:
  /// the oldest first, but none of [fresh]. Nothing goes that a record here
  /// speaks against, so nobody is joined because of it. Only a device that has
  /// not been heard of since then can still bring what it was there for.
  PeopleRecords _forgotten(int now, Set<String> fresh) {
    int sizeOf(String id) =>
        utf8.encode(jsonEncode(_values[id])).length + _sizeAround;
    final old = now - deletionsKept.inMilliseconds;
    final all = [
      for (final one in _aparts)
        (
          id: one.id,
          at: one.at,
          isOver: false,
          isNeeded: one.from.any(
            (other) => _timesOf(one.contact, other).isNotEmpty,
          ),
        ),
      for (final one in _undone)
        (
          id: one.id,
          at: one.at,
          isOver: one.at < old,
          isNeeded: _needed.contains(one.id) || _isStillSaid(one),
        ),
    ]..sort((a, b) => a.at.compareTo(b.at));
    var size = all.fold(0, (sum, one) => sum + sizeOf(one.id));
    final gone = <String>{};
    for (final one in all) {
      if (one.isNeeded || fresh.contains(one.id)) continue;
      if (!one.isOver && size <= maxShared ~/ 2) continue;
      gone.add(one.id);
      size -= sizeOf(one.id);
    }
    return {for (final id in gone) id: null};
  }

  /// About what a record has besides its value: its key, time and device.
  static const _sizeAround = 100;

  /// Whether a record here still says what [one] takes back.
  bool _isStillSaid(_Undone one) =>
      _joins.any(
        (join) =>
            join.latest >= one.at - 1 &&
            join.contacts.any(
              (a) =>
                  one.of.contains(a) &&
                  join.contacts.any(
                    (b) =>
                        one.of.contains(b) &&
                        one.saidAt(join.timeOf(a, b) ?? 0),
                  ),
            ),
      ) ||
      _aparts.any((apart) => one.said.contains(apart.id));

  /// Every record without [contacts].
  PeopleRecords _cut(Set<String> contacts) => {
    for (final join in _joins)
      if (join.contacts.any(contacts.contains)) join.id: join.without(contacts),
  };

  /// What was undone does not bring [contacts] back any more: something newer
  /// says where they are.
  PeopleRecords _notBack(Set<String> contacts) => {
    for (final one in _undone)
      if (one.back case final back? when back.contacts.any(contacts.contains))
        one.id: {
          ...?_values[one.id],
          _backField: [...?back.without(contacts)?[_contactsField] as List?],
        },
  };

  /// Each of [groups] in one record, and in no other. It is the one where they
  /// were, if there is one.
  PeopleRecords _gathered(
    List<Set<String>> groups,
    int Function(String a, String b) saidAt, {
    required String Function() newId,
  }) {
    final records = {for (final join in _joins) join.id};
    final byId = <String, Set<String>>{};
    for (final group in groups) {
      final id = group
          .map((contact) => of(contact)?.id)
          .nonNulls
          .where((id) => records.contains(id) && !byId.containsKey(id))
          .firstOrNull;
      byId[id ?? newId()] = group;
    }
    // Who was the rest of such a record needs one of their own now.
    for (final MapEntry(key: id, value: person) in _persons.entries) {
      if (id.split('/') case [final record, _] when byId.containsKey(record)) {
        if (!byId.values.any((all) => all.any(person.contacts.contains))) {
          byId[newId()] = {...person.contacts};
        }
      }
    }
    return {
      ..._cut({for (final group in byId.values) ...group}),
      for (final MapEntry(key: id, value: group) in byId.entries)
        id: joinOf(group, saidAt),
    };
  }

  /// What is left of the separations without those that are said anew.
  PeopleRecords _withoutPairs(bool Function(String a, String b) isSaid) => {
    for (final apart in _aparts)
      if ({
            for (final other in apart.from)
              if (!isSaid(apart.contact, other)) other,
          }
          case final from when from.length < apart.from.length)
        apart.id: from.isEmpty
            ? null
            : apartOf(apart.contact, from, at: apart.at),
  };
}

/// One thing that the user has said, and what has to be known to take it back,
/// see [PeopleWords.undo].
final class PeopleStep {
  PeopleStep._(this._before, this.next, this.at, this._undone);

  final PeopleRecords _before;

  /// What has to be stored.
  final PeopleRecords next;

  /// When it was said. Later than everything that was known of these people.
  final int at;

  /// The record that takes it back.
  final Map<String, Object?> _undone;
}

/// Contacts that are one person, in the order in which they were joined.
///
/// Behind each stand the times at which the user has last said that it is one
/// with those before it. Mostly that is one time for all. Otherwise it is a
/// time, for how many it holds, the next time, and so on; the last one holds for
/// the rest. Nothing stands there where no time is known.
final class _Join {
  _Join._(this.id, this._times);

  factory _Join.read(String id, List<Object?> list) {
    final times = <String, List<int>>{};
    List<int>? last;
    for (final one in list) {
      if (one is String) {
        last = times.containsKey(one) ? null : times[one] = [];
      } else if (one is int) {
        last?.add(one > 0 && one <= Stamp.latest ? one : 0);
      }
    }
    return _Join._(id, times);
  }

  static List<Object?> written(
    Iterable<String> contacts,
    int Function(String a, String b) saidAt,
  ) {
    final list = <Object?>[];
    final before = <String>[];
    for (final contact in {...contacts}) {
      list.add(contact);
      final runs = <(int, int)>[];
      for (final other in before) {
        final at = saidAt(other, contact);
        runs.isNotEmpty && runs.last.$1 == at
            ? runs.last = (at, runs.last.$2 + 1)
            : runs.add((at, 1));
      }
      if (runs.length > 1 || runs.length == 1 && runs.single.$1 > 0) {
        for (final (i, (at, count)) in runs.indexed) {
          list.add(at);
          if (i + 1 < runs.length) list.add(count);
        }
      }
      before.add(contact);
    }
    return list;
  }

  final String id;
  final Map<String, List<int>> _times;

  Iterable<String> get contacts => _times.keys;

  late final _places = {
    for (final (i, contact) in _times.keys.indexed) contact: i,
  };

  /// The last time in it. How many a time is for is never more than that.
  late final int latest = _times.values
      .expand((times) => times)
      .fold(0, math.max);

  /// When the user has said that two are one, zero if that is not known. Null if
  /// they are not both in it.
  int? timeOf(String a, String b) {
    final (one, other) = (_places[a], _places[b]);
    if (one == null || other == null || one == other) return null;
    final times = _times[one < other ? b : a]!;
    var place = math.min(one, other);
    for (var i = 0; i < times.length; i += 2) {
      if (i + 1 == times.length || place < times[i + 1]) return times[i];
      place -= times[i + 1];
    }
    return 0;
  }

  /// Null if nobody is left who is reached in several ways.
  Map<String, Object?>? without(Set<String> gone) {
    final rest = [
      for (final contact in contacts)
        if (!gone.contains(contact)) contact,
    ];
    return PeopleWords._isSomebody(rest)
        ? PeopleWords.joinOf(rest, (a, b) => timeOf(a, b)!)
        : null;
  }

  List<Object?> renamed(String Function(String contact) nameOf) => [
    for (final MapEntry(key: contact, value: times) in _times.entries) ...[
      nameOf(contact),
      ...times,
    ],
  ];
}

final class _Apart {
  _Apart(this.id, this.contact, this.from, this.at);

  final String id;
  final String contact;
  final Set<String> from;
  final int at;
}

final class _Undone {
  _Undone(this.id, this.at, this.of, this.said, this.back);

  final String id;
  final int at;
  final Set<String> of;
  final Set<String> said;
  final _Join? back;

  /// Whether a join of this time is the one that was undone: those who only came
  /// along have a time right before that of the others.
  bool saidAt(int time) => time > 0 && (time == at || time == at - 1);

  bool names(String contact) =>
      of.contains(contact) || (back?._places.containsKey(contact) ?? false);
}
