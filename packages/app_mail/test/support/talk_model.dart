// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';

typedef Place = (ConversationKind, String);

/// A mail as the model sees it. The texts are those of the header.
final class ModelLetter {
  ModelLetter(this.id, this.mail, this.author);

  final int id;
  final NewMail mail;

  /// The whole address, or null if there is none.
  final String? author;

  VerdictResult? verdict;
  var isHidden = false;
  var isUnread = false;

  /// Where it stands now, null while it is hidden.
  Place? place;

  Set<String> get ids => {?mail.messageId, ...mail.links.references};
}

/// What conversations and lanes there have to be, by the rules as they are
/// written in the plan and in `Filing`, but without a database, without a memory
/// of what has changed, and without any care for time. It goes through all mails
/// again after every step.
final class TalkModel {
  final own = <String>{};
  final mails = <int, ModelLetter>{};

  /// The numbers of lanes that are with each mail.
  final numbers = <int, Set<int>>{};

  /// To which conversation a number belongs, wherever its mail is.
  final wheres = <int, Place>{};

  /// The mails that had a number before the one that has it now, while they are
  /// away. The first one first.
  final lenders = <int, List<int>>{};

  /// What the user calls the lane of a number, and a conversation.
  final names = <int, String>{};
  final _seen = <int>{};

  /// Pairs of numbers whose lanes the user has joined.
  final joined = <(int, int)>{};

  /// The invented addresses have no capitals but these, and no other alphabets.
  static String same(String address) => address.toLowerCase();

  bool _isOwnAddress(String address) => own.contains(same(address));

  bool isOwn(ModelLetter mail) =>
      mail.author != null &&
      _isOwnAddress(mail.author!) &&
      mail.mail.links.listId == null &&
      mail.verdict != VerdictResult.failed;

  bool _isTrusted(ModelLetter mail) =>
      isOwn(mail) && mail.verdict != VerdictResult.unverified;

  List<String> _recipients(ModelLetter mail) => [
    for (final one in [...mail.mail.to, ...mail.mail.cc])
      if (!_isOwnAddress(one.address)) same(one.address),
  ];

  Place _placeOf(ModelLetter mail) {
    if (mail.author == null) return (ConversationKind.unclear, '');
    if (mail.mail.links.listId case final list?) {
      return (ConversationKind.list, list);
    }
    if (mail.verdict == VerdictResult.failed) {
      return (ConversationKind.unclear, '');
    }
    if (!isOwn(mail)) return (ConversationKind.person, same(mail.author!));
    final recipients = _recipients(mail);
    if (recipients.isEmpty) return (ConversationKind.self, '');
    final first = (ConversationKind.person, recipients.first);
    if (!_isTrusted(mail) || mail.isHidden) return first;

    // The mails of others with one Message-ID that this one names.
    List<ModelLetter> named(String id) {
      final all = [
        for (final other in mails.values)
          if (!isOwn(other) && other.place != null)
            if (other.mail.messageId == id) other,
      ];
      return all.length > 50
          ? const []
          : [
              for (final other in all)
                if (other.place!.$1 != ConversationKind.unclear) other,
            ];
    }

    final references = [
      for (final id in mail.mail.links.references)
        if (id != mail.mail.messageId) id,
    ];
    for (final id in references) {
      if (named(id).any((other) => other.place == first)) return first;
    }
    for (final id in references.reversed) {
      // Another one with the ID of a mail of the user is made to look like it.
      if (mails.values.any(
        (one) => one.mail.messageId == id && _isTrusted(one) && !one.isHidden,
      )) {
        continue;
      }
      final places = {
        for (final other in named(id))
          if (other.mail.links.answersTo.map(same).any(recipients.contains))
            other.place!,
      };
      // Of two that ask for the same answer nobody knows which one is meant.
      if (places.length == 1) return places.single;
    }
    return first;
  }

  bool _belong(ModelLetter a, ModelLetter b) {
    if (a.place == null || a.place != b.place) return false;
    if (a.place!.$1 != ConversationKind.unclear && a.ids.any(b.ids.contains)) {
      return true;
    }
    bool has(ModelLetter mail, int number) =>
        numbersIn([mail.id]).contains(number);
    return joined.any(
      (pair) =>
          has(a, pair.$1) && has(b, pair.$2) ||
          has(b, pair.$1) && has(a, pair.$2),
    );
  }

  /// Every lane with its mails, by their numbers.
  List<Set<int>> lanes() {
    final result = <Set<int>>[];
    final left = {
      for (final mail in mails.values)
        if (mail.place != null) mail.id,
    };
    while (left.isNotEmpty) {
      final lane = {left.first};
      while (true) {
        final more = {
          for (final id in left)
            if (!lane.contains(id) &&
                lane.any((one) => _belong(mails[one]!, mails[id]!)))
              id,
        };
        if (more.isEmpty) break;
        lane.addAll(more);
      }
      left.removeAll(lane);
      result.add(lane);
    }
    return result;
  }

  static int _first(Iterable<int> of) => of.reduce((a, b) => a < b ? a : b);

  /// Those that count for [lane].
  Set<int> numbersIn(Iterable<int> lane) => {
    for (final id in lane)
      for (final number in numbers[id] ?? const <int>{})
        if (wheres[number] == mails[id]!.place) number,
  };

  /// The user calls [lane] so, or nothing with null.
  void nameLane(Set<int> lane, String? name) {
    final all = numbersIn(lane);
    final own = all.where((number) => (lenders[number] ?? const []).isEmpty);
    all.forEach(names.remove);
    if (name != null) names[_first(own.isEmpty ? all : own)] = name;
  }

  String? nameOf(Set<int> lane) {
    final named = numbersIn(lane).where(names.containsKey);
    return named.isEmpty ? null : names[_first(named)];
  }

  /// Numbers go home where they can, unless a lane that shows would lose its
  /// last one to a mail that does not come into it.
  void _bringHome(Map<ModelLetter, Place?> places) {
    // Those that enter are in no lane yet.
    final there = lanes();
    int holderOf(int number) =>
        numbers.entries.firstWhere((one) => one.value.contains(number)).key;
    // To the first one of those that come back.
    final back = <int, int>{};
    for (final MapEntry(key: number, value: before) in lenders.entries) {
      for (final id in before) {
        final mail = mails[id];
        if (mail == null || mail.place != null) continue;
        if (places[mail] == null || places[mail] != wheres[number]) continue;
        back[number] = id;
        break;
      }
    }
    for (final lane in there) {
      final all = numbersIn(lane);
      if (all.isEmpty || !all.every(back.containsKey)) continue;
      final first = _first(all);
      // Whether its mail comes into this lane, also through others that come.
      final coming = {back[first]!};
      if (wheres[first]!.$1 != ConversationKind.unclear) {
        for (var before = 0; before < coming.length;) {
          before = coming.length;
          for (final MapEntry(key: mail, value: place) in places.entries) {
            if (mail.place != null || place != wheres[first]) continue;
            if (coming.any(
              (id) =>
                  mails[id]!.ids.any(mail.ids.contains) ||
                  joined.any(
                    (pair) =>
                        back[pair.$1] == id && back[pair.$2] == mail.id ||
                        back[pair.$2] == id && back[pair.$1] == mail.id,
                  ),
            )) {
              coming.add(mail.id);
            }
          }
        }
        if (lane.any(
          (id) =>
              coming.any((one) => mails[one]!.ids.any(mails[id]!.ids.contains)),
        )) {
          continue;
        }
      }
      lenders[first]!.remove(back.remove(first));
    }
    back.forEach((number, id) {
      numbers[holderOf(number)]!.remove(number);
      (numbers[id] ??= {}).add(number);
      final before = lenders[number]!;
      before.removeRange(before.indexOf(id), before.length);
    });
  }

  final _deletedFrom = <int, Place?>{};
  final _idsOfDeleted = <int, Set<String>>{};

  /// A mail is gone.
  void delete(int id) {
    final mail = mails.remove(id)!;
    _deletedFrom[id] = mail.place;
    _idsOfDeleted[id] = mail.ids;
  }

  Set<String> _idsOf(int id) => mails[id]?.ids ?? _idsOfDeleted[id]!;

  /// Who gets the numbers of [id]: the first one that hangs together with it, if
  /// need be over others that leave too, or else the first one of all.
  int _heirOf(int id, Set<int> leaving, Set<int> staying) {
    final ids = {..._idsOf(id)};
    for (var before = 0; before < ids.length;) {
      before = ids.length;
      for (final other in leaving) {
        if (_idsOf(other).any(ids.contains)) ids.addAll(_idsOf(other));
      }
    }
    final near = staying.where((one) => _idsOf(one).any(ids.contains));
    return _first(near.isEmpty ? staying : near);
  }

  /// Works everything out again after the mails were changed. [deleted] are gone
  /// from [mails] already.
  void settle({Set<int> deleted = const {}}) {
    // First what others wrote, then what the user did: an answer looks at them.
    for (final isOwnTurn in [false, true]) {
      final before = lanesBefore;
      final leaving = isOwnTurn ? <int>{} : {...deleted};
      final places = <ModelLetter, Place?>{
        for (final mail in mails.values)
          if (isOwn(mail) == isOwnTurn)
            mail: mail.isHidden ? null : _placeOf(mail),
      };
      for (final MapEntry(key: mail, value: place) in places.entries) {
        if (mail.place != null && mail.place != place) leaving.add(mail.id);
      }
      final wasIn = {
        for (final mail in mails.values) mail.id: mail.place,
        if (!isOwnTurn) ..._deletedFrom,
      };
      for (final lane in before) {
        final staying = lane.difference(leaving);
        if (staying.isEmpty) continue;
        for (final id in lane.intersection(leaving)) {
          final moved = {...?numbers[id]}
            ..removeWhere((one) => wheres[one] != wasIn[id]);
          numbers[id]?.removeAll(moved);
          final heir = _heirOf(id, lane.intersection(leaving), staying);
          (numbers[heir] ??= {}).addAll(moved);
          for (final number in moved) {
            (lenders[number] ??= []).add(id);
          }
        }
      }
      for (final id in leaving) {
        mails[id]?.place = null;
      }
      _bringHome(places);
      places.forEach((mail, place) => mail.place = place);
      for (final id in isOwnTurn ? const <int>{} : deleted) {
        for (final before in lenders.values) {
          before.remove(id);
        }
        final gone = numbers.remove(id) ?? <int>{};
        for (final number in {...gone}) {
          // It was only lent.
          final before = lenders[number] ?? [];
          before.removeWhere(deleted.contains);
          if (before.isEmpty) continue;
          gone.remove(number);
          (numbers[before.removeLast()] ??= {}).add(number);
        }
        gone.forEach(names.remove);
        joined.removeWhere(
          (pair) => gone.contains(pair.$1) || gone.contains(pair.$2),
        );
      }
      lanesBefore = lanes();
    }
  }

  List<Set<int>> lanesBefore = [];

  /// How often [wrongNumber] met a number that it could not know.
  var surprises = 0;

  /// Checks the number that a lane was given, and takes note of a new one, which
  /// can be with any mail of the lane: [heldBy] says with which. Returns what is
  /// wrong with it.
  String? wrongNumber(Set<int> lane, int number, int heldBy) {
    final known = numbersIn(lane);
    if (known.isNotEmpty) {
      if (number == _first(known)) return null;
      // Two halves of what one step has brought can have had numbers before the
      // rest of it came. Nobody has seen the second one, but it is there.
      if (number > _first(known) || _seen.contains(number)) {
        return 'has $number instead of the smallest of $known';
      }
      surprises++;
    }
    if (!_seen.add(number)) return 'has $number, which was another one';
    if (!lane.contains(heldBy)) return 'has $number, which is with $heldBy';
    (numbers[heldBy] ??= {}).add(number);
    wheres[number] = mails[heldBy]!.place!;
    return null;
  }

  /// The mails that are not shown because another copy of them is, each with the
  /// one that is.
  Map<int, int> copies() {
    final result = <int, int>{};
    final all = [
      for (final mail in mails.values)
        if (mail.place != null &&
            _isTrusted(mail) &&
            mail.mail.messageId != null)
          mail,
    ];
    for (final mail in all) {
      final sameId = [
        for (final other in all)
          if (other.place == mail.place &&
              other.mail.messageId == mail.mail.messageId)
            other,
      ];
      if (sameId.length > 10) continue;
      final alike = [
        for (final other in sameId)
          if (other.mail.from!.address == mail.mail.from!.address &&
              other.mail.written == mail.mail.written &&
              other.mail.subject == mail.mail.subject)
            other,
      ]..sort(byTime);
      if (alike.first != mail) result[mail.id] = alike.first.id;
    }
    return result;
  }

  static int byTime(ModelLetter a, ModelLetter b) {
    final byTime = a.mail.received.compareTo(b.mail.received);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  // Which addresses are one conversation. The names are those that the invented
  // mails have, so the rule is written down here in another way than in the app.

  /// What the user has joined, and what he has said of a bond.
  final sides = <Place, int>{};
  final hands = <String, int?>{};
  var nextSide = 1;

  static const _houses = {
    'example.net': 'example.net',
    'shop.example.net': 'example.net',
    'mail.example.net': 'example.net',
    'example.com': 'example.com',
    'mail.example.com': 'example.com',
  };
  static const _offices = {'noreply', 'help', 'news'};

  /// The bonds that were there after the step before.
  final bonds = <Place, String?>{};

  /// A bond of which the user has said something is not lost when it becomes
  /// another one. [rows] are all conversations by their numbers.
  void keepHands(Map<int, Place> rows) {
    for (final place in rows.values) {
      final bond = bondOf(place), before = bonds[place];
      if (before != bond && !sides.containsKey(place)) {
        if (hands.containsKey(before)) {
          sides[place] = hands[before] ?? nextSide++;
        }
      }
      bonds[place] = bond;
    }
    final there = rows.values.toSet();
    bonds.removeWhere((place, _) => !there.contains(place));
  }

  /// The house and the name that [place] has in common with others, or null.
  String? bondOf(Place place) {
    if (place.$1 != ConversationKind.person) return null;
    final [local, domain] = place.$2.split('@');
    final house = _houses[domain];
    if (house == null || own.any((one) => one.endsWith('@$house'))) return null;
    // That of the other house is only a name, and "Info" is none.
    String? caller(ModelLetter mail) =>
        switch (mail.mail.from!.name.trim().toLowerCase()) {
          '' || 'info' => null,
          'example' => '',
          final name when name == house => '',
          final name => name.replaceAll(RegExp(' +'), ' '),
        };
    String order(ModelLetter mail) =>
        '${mail.mail.received.millisecondsSinceEpoch}|'
        '${switch (caller(mail)) {
          null => '0',
          '' => '1=',
          final name => '1$name',
        }}|${mail.mail.links.isMachineMade ? 0 : 1}';
    final from = [
      for (final mail in mails.values)
        if (mail.place == place && !isOwn(mail)) mail,
    ]..sort((a, b) => order(a).compareTo(order(b)));
    final names = [for (final mail in from) ?caller(mail)];
    // The first one that is there for the second time, or the first of all.
    String? name = names.firstOrNull;
    for (var i = 1; i < names.length; i++) {
      if (!names.take(i).contains(names[i])) continue;
      name = names[i];
      break;
    }
    final isMade = [
      for (var i = 1; i <= from.length; i++)
        from.take(i).where((mail) => mail.mail.links.isMachineMade).length * 2 >
            i,
    ].contains(true);
    final isOffice = _offices.contains(local);
    if (!isOffice && !isMade) return name == null ? null : '$house\n$name';
    if (names.isEmpty ||
        names.any((one) => one.isEmpty || one.contains('example')) ||
        names.toSet().length > 2) {
      return '$house\n';
    }
    return '$house\n$name';
  }

  /// The same for all that are one conversation.
  Object groupOf(Place place) {
    final bond = bondOf(place);
    final side = sides[place] ?? hands[bond];
    if (side != null) return side;
    return bond == null || hands.containsKey(bond) ? place : bond;
  }

  /// Every conversation with the mails that it shows, the newest first, each
  /// with whether it counts as unread.
  Map<Place, List<(int, bool)>> conversations() {
    final copies = this.copies();
    bool isUnread(ModelLetter mail) =>
        mail.isUnread ||
        copies.entries.any(
          (pair) => pair.value == mail.id && mails[pair.key]!.isUnread,
        );
    final result = <Place, List<(int, bool)>>{};
    for (final mail in mails.values.toList()..sort((a, b) => byTime(b, a))) {
      if (mail.place == null || copies.containsKey(mail.id)) continue;
      (result[mail.place!] ??= []).add((mail.id, isUnread(mail)));
    }
    return result;
  }
}
