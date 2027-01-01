// SPDX-License-Identifier: AGPL-3.0-or-later
import 'chat.dart';
import 'given_names.dart';
import 'names.dart';

/// One person whom the user reaches in several ways.
final class JoinedPerson {
  JoinedPerson(this.id, Iterable<String> contacts)
    : contacts = List.unmodifiable({...contacts});

  /// Made once for them. It says nothing about the person.
  final String id;

  /// Who that is in each way, see [Chat.contactId], in the order in which the
  /// user has joined them. The first one gives the name and the picture, unless
  /// another is called more as people are, see [nameRank].
  final List<String> contacts;
}

/// Whom the user has joined. Nothing is joined by itself: a name proves nothing,
/// and whoever takes the name of a friend must not end up in their chat.
///
/// It names people and no chats, so it holds when a bridge replaces a chat.
final class JoinedPeople {
  const JoinedPeople._(this.all, this._byContact, this.names, this._apart);

  /// From what is stored for each of them, by their ID. Two devices that were
  /// apart can have joined somebody in two ways. Then the first ID counts on
  /// every device, and nothing is joined that the user has not.
  factory JoinedPeople(
    Map<String, Map<String, Object?>> values, {
    GivenNames names = GivenNames.none,
  }) {
    final all = <JoinedPerson>[];
    final byContact = <String, JoinedPerson>{};
    for (final id in [...values.keys]..sort()) {
      final contacts = [
        if (values[id]![_field] case final List<Object?> list)
          for (final contact in list)
            if (contact is String && !byContact.containsKey(contact)) contact,
      ];
      final person = JoinedPerson(id, contacts);
      if (person.contacts.length < 2) continue;
      all.add(person);
      for (final contact in person.contacts) {
        byContact[contact] = person;
      }
    }
    return JoinedPeople._(List.unmodifiable(all), byContact, names, {
      for (final value in values.values)
        if (value case {
          _apartField: final String contact,
          _fromField: final List<Object?> others,
        })
          for (final other in others)
            if (other is String) ...{(contact, other), (other, contact)},
    });
  }

  static const none = JoinedPeople._([], {}, GivenNames.none, {});
  static const _field = 'contacts';
  static const _apartField = 'apart';
  static const _fromField = 'from';

  /// That the user has taken [contact] apart from [others]. Who reads it joins
  /// nobody: it only keeps them from being proposed again.
  static Map<String, Object?> apartOf(
    String contact,
    Iterable<String> others,
  ) => {
    _apartField: contact,
    _fromField: [...others],
  };

  /// Whether [value] says that two of [contacts] are apart, who are one person
  /// now.
  static bool isOver(Map<String, Object?> value, Set<String> contacts) =>
      contacts.contains(value[_apartField]) &&
      ((value[_fromField] as List?)?.any(contacts.contains) ?? false);

  final Set<(String, String)> _apart;

  /// Whether the user has said of two that they are not one person, by taking
  /// them apart.
  bool areApart(String a, String b) => _apart.contains((a, b));

  static Map<String, Object?> valueOf(Iterable<String> contacts) => {
    _field: [
      ...{...contacts},
    ],
  };

  final List<JoinedPerson> all;
  final Map<String, JoinedPerson> _byContact;

  /// What the user calls people and groups.
  final GivenNames names;

  /// On whom a name of [chat] hangs: its person in all ways, or the group.
  Set<String> namedBy(Chat chat) => switch (chat.personId) {
    final person? when chat.looksDirect => {person, ...?of(person)?.contacts},
    _ => {chat.id},
  };

  /// [chats] as the user calls them.
  List<Chat> called(List<Chat> chats) {
    if (names.isEmpty) return chats;
    return [
      for (final chat in chats)
        switch (_nameOf(chat)) {
          null => chat,
          final name => chat.called(name),
        },
    ];
  }

  /// Of a joined person the name in the order in which they were joined.
  String? _nameOf(Chat chat) => switch (chat.personId) {
    final person? when chat.looksDirect => names.ofAny([
      ...of(person)?.contacts ?? [person],
      // The bridge had another user for them.
      ...chat.formerIds,
    ]),
    _ => names[chat.id],
  };

  /// What has to be named so that everybody is called the same when a bridge has
  /// replaced the chat of a group, or the user that stands for a person: the new
  /// ones, by the ones before.
  Map<String, String> carriedIn(List<Chat> chats) => {
    if (!names.isEmpty)
      for (final chat in chats) ...{
        if ((chat.goesOnIn, names[chat.id]) case (final next?, final name?)
            when names[next] == null)
          next: name,
        if ((chat.contactId, names.ofAny(chat.formerIds))
            case (final person?, final name?) when names[person] == null)
          person: name,
      },
  };

  /// Null for somebody who is joined with nobody.
  JoinedPerson? of(String? contactId) => _byContact[contactId];

  /// The chats with the person of [chat], which is one of them, in the order of
  /// [JoinedPerson.contacts]. Only those with one person: in a group are others
  /// too, and one that a stranger has come to is such a group at once.
  List<Chat> chatsWith(Chat chat, Iterable<Chat> chats) {
    final person = _personOf(chat);
    if (person == null) return [chat];
    final found = [
      for (final contact in person.contacts)
        for (final other in chats)
          if (other.personId == contact && identical(_personOf(other), person))
            other,
    ];
    return found.any((other) => other.id == chat.id) ? found : [chat];
  }

  JoinedPerson? _personOf(Chat chat) =>
      chat.looksDirect && !chat.isWithBot && chat.goesOnIn == null
      ? of(chat.personId)
      : null;

  /// [chats] with one line for each person, at the place of their first chat in
  /// which something was written. The newest activity comes first there, so that
  /// is the newest one. A bridge can have made an empty chat only now: it must
  /// not speak for the others, or the line would be folded away with them.
  List<Chat> join(List<Chat> chats) {
    if (all.isEmpty) return chats;
    final byPerson = <JoinedPerson, List<Chat>>{};
    for (final chat in chats) {
      if (_personOf(chat) case final person?) {
        (byPerson[person] ??= []).add(chat);
      }
    }
    for (final MapEntry(key: person, value: group) in byPerson.entries) {
      byPerson[person] = [
        ...group.where((chat) => !chat.isBlank),
        ...group.where((chat) => chat.isBlank),
      ];
    }
    final result = <Chat>[];
    for (final chat in chats) {
      final person = _personOf(chat);
      final group = byPerson[person];
      if (person == null || group == null || group.length < 2) {
        result.add(chat);
      } else if (identical(group.first, chat)) {
        int placeOf(Chat chat) => person.contacts.indexOf(chat.personId!);
        int rankOf(Chat chat) =>
            nameRank(chat.name ?? chat.people.firstOrNull ?? '');
        bool leads(Chat a, Chat b) => switch (rankOf(a) - rankOf(b)) {
          0 => placeOf(a) < placeOf(b),
          final by => by < 0,
        };
        result.add(
          Chat.joined(group, lead: group.reduce((a, b) => leads(b, a) ? b : a)),
        );
      }
    }
    return result;
  }
}

/// What the user says about who is the same person. In the vault of this device,
/// and with everything else that the devices of an account share.
abstract interface class PeopleJoins {
  JoinedPeople get now;
  Stream<JoinedPeople> get changes;

  /// Says that all of [contacts] are one person, together with everybody who was
  /// joined with one of them. They have the name that the user has given the
  /// first one, or else the only one among them. Returns what takes that back.
  Future<Future<void> Function()> join(List<String> contacts);

  /// Says that [contact] is somebody else than those they were joined with.
  /// Returns what takes that back.
  Future<Future<void> Function()> separate(String contact);

  /// Calls all of [ids], see [JoinedPeople.namedBy], by [name], or with null as
  /// before. Returns what takes that back.
  Future<Future<void> Function()> rename(Set<String> ids, String? name);
}

/// Which name a person has from now on who was joined of [contacts], see
/// [PeopleJoins.join].
String? nameOfJoined(JoinedPeople people, List<String> contacts) {
  String? nameOf(String contact) =>
      people.names.ofAny(people.of(contact)?.contacts ?? [contact]);
  final first = nameOf(contacts.first);
  if (first != null) return first;
  final others = {for (final contact in contacts.skip(1)) ?nameOf(contact)};
  return others.length == 1 ? others.single : null;
}
