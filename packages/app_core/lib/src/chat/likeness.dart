// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import '../mail/mail_desk.dart';
import '../mail/mail_words.dart';
import '../search/search_text.dart';
import 'address_book.dart';
import 'chat.dart';
import 'joined_people.dart';
import 'names.dart';

/// Why two are perhaps one person, the strongest first.
enum LikeReason {
  /// One entry of the address book stands for both.
  contact,
  number,
  name,

  /// As [name], but written otherwise, such as "Müller" and "Mueller".
  spelling,

  /// The same words in another order.
  order,

  /// A handle that holds the name, such as "lena.brandt_92".
  handle,

  /// One name is a part of the other, such as "Lena B." and "Lena Brandt".
  part,

  /// One letter is another one.
  slip,
}

/// How likely two are one person. A name proves nothing, so this only puts
/// somebody first where the user looks for them. Nothing is ever joined by it.
final class Likeness {
  const Likeness(this.score, this.reason);

  /// Up to 100.
  final int score;
  final LikeReason reason;

  /// Whether it is worth to be shown before all others.
  bool get isLikely => score >= 30;

  Likeness _less(int by) => Likeness(max(0, score - by), reason);
}

/// A name, or a handle, as it is compared.
final class _Name {
  _Name(String said)
    : plain = _fold(cleanName(said)),
      isHandle =
          !cleanName(said).contains(' ') &&
          RegExp(r'^@|[_\d]|\p{L}\.\p{L}', unicode: true).hasMatch(said);

  /// Small letters without accents, and nothing but letters and spaces.
  final String plain;
  final bool isHandle;

  late final List<String> words = [
    for (final word in plain.split(' '))
      if (word.isNotEmpty) word,
  ];
  late final String joined = words.join();

  static final _other = RegExp(r'[^\p{L}\p{M}]+', unicode: true);

  /// Digits only tell two people of one name apart.
  static String _fold(String name) =>
      SearchText.fold(name).replaceAll(_other, ' ').trim();

  /// The umlauts of German and their two letters are one.
  static String _spelled(String text) => text
      .replaceAll('ß', 'ss')
      .replaceAll('ae', 'a')
      .replaceAll('oe', 'o')
      .replaceAll('ue', 'u');

  late final List<String> spelled = [for (final word in words) _spelled(word)];
}

/// How alike the names [a] and [b] are. Null if not at all. [howMany] says in
/// how many whole names a word is: a common first name says little.
Likeness? _ofNames(_Name a, _Name b, int Function(String word) howMany) {
  if (a.words.isEmpty || b.words.isEmpty) return null;
  Likeness weakFor(String word, Likeness likeness) =>
      howMany(word) > 1 ? likeness._less(15) : likeness;

  final isWhole = a.words.length > 1 && b.words.length > 1;
  if (!a.isHandle && !b.isHandle) {
    bool same(List<String> x, List<String> y) =>
        x.length == y.length && x.indexed.every((one) => y[one.$1] == one.$2);
    final sortedA = [...a.spelled]..sort();
    final sortedB = [...b.spelled]..sort();
    if (same(a.words, b.words)) {
      return isWhole
          ? const Likeness(80, LikeReason.name)
          : weakFor(a.words.single, const Likeness(50, LikeReason.name));
    }
    if (same(a.spelled, b.spelled)) {
      return isWhole
          ? const Likeness(75, LikeReason.spelling)
          : weakFor(a.words.single, const Likeness(45, LikeReason.spelling));
    }
    if (isWhole && same(sortedA, sortedB)) {
      return const Likeness(70, LikeReason.order);
    }
  }
  return _inHandle(a, b, weakFor) ??
      _inHandle(b, a, weakFor) ??
      _asPart(a, b, weakFor) ??
      _asSlip(a, b);
}

/// Whether the one word of [handle] is made of the words of [name].
Likeness? _inHandle(
  _Name handle,
  _Name name,
  Likeness Function(String word, Likeness likeness) weakFor,
) {
  if (!handle.isHandle && handle.words.length != 1) return null;
  final text = _Name._spelled(handle.joined);
  final words = name.spelled;
  if (words.length > 1) {
    final (first, last) = (words.first, words.last);
    bool begins(String both) =>
        text.startsWith(both) ||
        // "the.lena.brandt"
        handle.spelled.indexed.any(
          (one) => handle.spelled.skip(one.$1).join().startsWith(both),
        );
    if (begins(words.join()) || begins('$last$first')) {
      return const Likeness(65, LikeReason.handle);
    }
    // "lenab" and "lbrandt"
    if (first.length >= 3 && text == '$first${last[0]}' ||
        last.length >= 4 && text == '${first[0]}$last') {
      return const Likeness(50, LikeReason.handle);
    }
  }
  if (!handle.isHandle) return null;
  final first = words.first;
  return first.length >= 4 && text.startsWith(first)
      ? weakFor(name.words.first, const Likeness(35, LikeReason.handle))
      : null;
}

/// Whether every word of the shorter name is in the longer one, or is the
/// beginning of one of it, such as "B." for "Brandt".
Likeness? _asPart(
  _Name a,
  _Name b,
  Likeness Function(String word, Likeness likeness) weakFor,
) {
  final (short, long) = a.words.length <= b.words.length ? (a, b) : (b, a);
  final rest = [...long.spelled];
  var whole = 0;
  for (final word in short.spelled) {
    if (rest.remove(word)) {
      whole++;
      continue;
    }
    final at = rest.indexWhere(
      (other) =>
          word.length == 1 && other.startsWith(word) ||
          other.length == 1 && word.startsWith(other),
    );
    if (at < 0) return null;
    rest.removeAt(at);
  }
  // Two letters alone are nobody.
  if (whole == 0) return null;
  if (short.words.length > 1) return const Likeness(60, LikeReason.part);
  final word = short.words.single;
  return word.length < 3
      ? null
      : weakFor(word, const Likeness(40, LikeReason.part));
}

/// Whether the names differ in one letter of one word with five or more.
Likeness? _asSlip(_Name a, _Name b) {
  if (a.words.length != b.words.length) return null;
  var slips = 0;
  for (final (i, word) in a.spelled.indexed) {
    final other = b.spelled[i];
    if (word == other) continue;
    if (min(word.length, other.length) < 5 || !_isOneSlip(word, other)) {
      return null;
    }
    slips++;
  }
  return slips != 1
      ? null
      : Likeness(a.words.length > 1 ? 50 : 30, LikeReason.slip);
}

/// One letter is another one, is missing, or stands beside its place.
bool _isOneSlip(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var start = 0;
  while (start < min(a.length, b.length) && a[start] == b[start]) {
    start++;
  }
  var end = 0;
  while (end < min(a.length, b.length) - start &&
      a[a.length - 1 - end] == b[b.length - 1 - end]) {
    end++;
  }
  final restA = a.substring(start, a.length - end);
  final restB = b.substring(start, b.length - end);
  return restA.length <= 1 && restB.length <= 1 ||
      restA.length == 2 &&
          restB.length == 2 &&
          restA[0] == restB[1] &&
          restA[1] == restB[0];
}

/// Everything that the person of [chat] is called.
List<_Name> _namesOf(Chat chat) => [
  for (final name in {
    ?chat.givenName,
    ?chat.entry?.name,
    ?chat.name,
    ...chat.people,
  })
    if (!isNumberLike(name)) _Name(name),
  // At no service people choose their ID themselves.
  if (chat.contactId case final id?
      when chat.bridge == null && isReadableId(id))
    _Name('@${id.substring(1).split(':').first}'),
];

/// Everything that somebody is called who writes mails. What stands before the @
/// is a handle that they have chosen, or that somebody has given them.
List<_Name> _namesOfMail(MailTalk talk) => [
  for (final name in {
    ?talk.ownName,
    ?talk.entry?.name,
    // Of a mail that is not confirmed the name says nothing.
    if (talk.newest.isOwn || talk.newest.mark != SenderMark.notConfirmed)
      ?talk.claimedName ?? talk.name,
  })
    if (!isNumberLike(name)) _Name(name),
  if (talk.address.split('@').first case final local when local.isNotEmpty)
    _Name('@$local'),
];

Likeness? _best(Iterable<Likeness?> all) => all.nonNulls.fold(
  null,
  (best, one) => best == null || one.score > best.score ? one : best,
);

/// Somebody who can be the same person as another one. [likeness] is null where
/// nothing speaks for it.
typedef Candidate = ({Chat chat, Likeness? likeness});

/// The same for a conversation by mail.
typedef MailCandidate = ({MailTalk talk, Likeness? likeness});

/// Finds out who of the chats is probably the same person.
final class LikelyPeople {
  LikelyPeople(List<Chat> chats, this._people, {required this._now})
    : _chats = [
        for (final chat in chats)
          if (_canBe(chat)) chat,
      ] {
    final whole = {
      for (final chat in _chats)
        for (final name in _namesOf(chat))
          if (!name.isHandle && name.words.length > 1)
            ([...name.spelled]..sort()).join(' '): {...name.words},
    };
    for (final word in whole.values.expand((words) => words)) {
      _counts.update(word, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  final List<Chat> _chats;
  final JoinedPeople _people;
  final DateTime _now;

  /// In how many different whole names a word is.
  final _counts = <String, int>{};

  int _howMany(String word) => _counts[word] ?? 0;

  /// No group, no bot, and nothing that goes on elsewhere.
  static bool _canBe(Chat chat) =>
      chat.isDirect &&
      chat.contactId != null &&
      !chat.isWithBot &&
      chat.goesOnIn == null;

  /// Everybody who can be the person of [chat], with one chat each: first who is
  /// likely, then the one with the newest message. Whoever the user has taken
  /// apart from them before is not among them, unless [withApart].
  ///
  /// The chats have to come by their newest message.
  List<Candidate> forPersonOf(Chat chat, {bool withApart = false}) {
    final own = _people.chatsWith(chat, _chats);
    final ids = {
      for (final way in own) ?way.contactId,
      ...?_people.of(chat.personId)?.contacts,
    };
    final seen = {...ids};
    final names = [for (final way in own) ..._namesOf(way)];
    final all = <Candidate>[];
    for (final other in _chats) {
      final id = other.contactId!;
      if (!seen.add(id)) continue;
      if (!withApart && ids.any((one) => _people.areApart(one, id))) continue;
      all.add((chat: other, likeness: _between(own, names, other)));
    }
    return _sorted(all, (one) => one.likeness);
  }

  static List<T> _sorted<T>(
    Iterable<T> all,
    Likeness? Function(T one) likenessOf,
  ) {
    int scoreOf(T one) {
      final likeness = likenessOf(one);
      return likeness != null && likeness.isLikely ? likeness.score : 0;
    }

    final found = [...all.indexed]
      ..sort((a, b) {
        final byScore = scoreOf(b.$2).compareTo(scoreOf(a.$2));
        return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
      });
    return [for (final (_, one) in found) one];
  }

  /// Which of [talks] can be with the person of [chat], as [forPersonOf]. Whoever
  /// calls it leaves out those with nobody in particular.
  List<MailCandidate> mailsForPersonOf(
    Chat chat,
    Iterable<MailTalk> talks, {
    bool withApart = false,
  }) {
    final own = _people.chatsWith(chat, _chats);
    final person = _people.of(chat.personId);
    final ids = {for (final way in own) ?way.contactId, ...?person?.contacts};
    final names = [for (final way in own) ..._namesOf(way)];
    return _sorted([
      for (final talk in talks)
        if (contactsOfMail(talk) case final contacts
            when contacts.isNotEmpty &&
                !contacts.any(ids.contains) &&
                (withApart || !_areApart(ids, contacts)))
          (talk: talk, likeness: _byMail(own, names, talk)),
    ], (one) => one.likeness);
  }

  /// The chats with somebody who can be the person of [talk], one for each.
  List<Candidate> forMail(MailTalk talk, {bool withApart = false}) {
    final contacts = contactsOfMail(talk);
    final person = _people.ofMail(talk);
    final seen = <String>{};
    return _sorted([
      for (final chat in _chats)
        if (!(person?.contacts.contains(chat.contactId) ?? false) &&
            seen.add(_people.of(chat.contactId)?.id ?? chat.contactId!) &&
            (withApart || !_areApart([chat.contactId!], contacts)))
          (chat: chat, likeness: _byMail([chat], _namesOf(chat), talk)),
    ], (one) => one.likeness);
  }

  bool _areApart(Iterable<String> ids, Iterable<String> contacts) =>
      ids.any((id) => contacts.any((one) => _people.areApart(id, one)));

  Likeness? _byMail(List<Chat> own, List<_Name> names, MailTalk talk) {
    if (own.any(
      (way) => way.entry != null && way.entry!.id == talk.entry?.id,
    )) {
      return const Likeness(100, LikeReason.contact);
    }
    return _best([
      for (final name in names)
        for (final said in _namesOfMail(talk)) _ofNames(name, said, _howMany),
    ]);
  }

  Likeness? _between(List<Chat> own, List<_Name> names, Chat other) {
    final hasNumber = own.any(
      (way) => way.number != null && way.number == other.number,
    );
    var likeness =
        own.any((way) => way.entry != null && way.entry!.id == other.entry?.id)
        ? const Likeness(100, LikeReason.contact)
        : hasNumber
        ? const Likeness(95, LikeReason.number)
        : _best([
            for (final name in names)
              for (final said in _namesOf(other))
                _ofNames(name, said, _howMany),
          ]);
    if (likeness == null) return null;
    final isSure = likeness.score >= 95;
    // Two people at one service are mostly two, unless it knows both by one
    // number: then it has made a new user for the same person.
    if (!hasNumber && own.any((way) => _isSameAccount(way, other))) {
      likeness = likeness._less(isSure ? 10 : 45);
    }
    if (_people.of(other.contactId) != null) likeness = likeness._less(15);
    final last = other.lastMessage?.time;
    if (last == null || _now.difference(last) > _long) {
      likeness = likeness._less(5);
    }
    return likeness;
  }

  static const _long = Duration(days: 365);

  static bool _isSameAccount(Chat a, Chat b) => switch ((a.bridge, b.bridge)) {
    (null, null) => true,
    (final a?, final b?) =>
      a.id == b.id &&
          a.service == b.service &&
          (a.account == null || b.account == null || a.account == b.account),
    _ => false,
  };
}

/// How likely [entry] is the person of [ways], by their names.
Likeness? entryLikeness(List<Chat> ways, BookEntry entry) {
  final name = _Name(entry.name);
  return _best([
    for (final way in ways)
      for (final said in _namesOf(way)) _ofNames(said, name, (_) => 0),
  ]);
}
