// SPDX-License-Identifier: AGPL-3.0-or-later
import '../mail/mail_desk.dart';
import 'chat.dart';
import 'joined_people.dart';
import 'names.dart';

/// Somebody in the address book of this device. Nothing of it may leave the
/// device: not in a request, a notice, a log or what the devices of an account
/// share.
final class BookEntry {
  BookEntry({
    required this.id,
    required this.name,
    Iterable<String> numbers = const [],
    Iterable<String> addresses = const [],
    this.picture,
  }) : numbers = Set.unmodifiable(numbers),
       addresses = Set.unmodifiable({
         for (final address in addresses) comparableAddress(address),
       });

  /// What the system calls the entry on this device.
  final String id;

  /// On one line, see [cleanName]. Empty for one without a name.
  final String name;

  /// With their country, such as +4915550100. Those of which that is not sure
  /// are left out.
  final Set<String> numbers;

  /// As [comparableAddress] gives them.
  final Set<String> addresses;

  /// Changes with the picture. Null without one.
  final String? picture;

  BookEntry withPicture(String? picture) => picture == this.picture
      ? this
      : BookEntry(
          id: id,
          name: name,
          numbers: numbers,
          addresses: addresses,
          picture: picture,
        );

  /// What stands for the picture where that of a chat does. Only this device
  /// knows it, see [entryOfPicture].
  String? get pictureId =>
      picture == null ? null : '$_pictures$picture/${Uri.encodeComponent(id)}';

  static const _pictures = 'book:';

  /// Whether [pictureId] is one of an entry, which nobody else can have.
  static bool isPicture(String pictureId) => pictureId.startsWith(_pictures);

  /// The ID of the entry whose picture [pictureId] is. Null for every other.
  static String? entryOfPicture(String pictureId) {
    if (!isPicture(pictureId)) return null;
    final at = pictureId.indexOf('/');
    return at < 0 ? null : Uri.decodeComponent(pictureId.substring(at + 1));
  }

  /// As [mailContact]: a letter of another alphabet makes another address, also
  /// where a small one of ours belongs to it, such as the sign for kelvin.
  static String comparableAddress(String address) =>
      addressOfContact(mailContact(address))!;

  @override
  bool operator ==(Object other) =>
      other is BookEntry &&
      other.id == id &&
      other.name == name &&
      other.picture == picture &&
      other.numbers.length == numbers.length &&
      other.numbers.containsAll(numbers) &&
      other.addresses.length == addresses.length &&
      other.addresses.containsAll(addresses);

  @override
  int get hashCode => Object.hash(id, name, picture, numbers.length);
}

/// What this device knows of the address book of the system.
final class AddressBook {
  AddressBook(Iterable<BookEntry> entries) {
    for (final entry in entries) {
      if (entry.name.isEmpty || _byId.containsKey(entry.id)) continue;
      _byId[entry.id] = entry;
      for (final number in entry.numbers) {
        _note(_byNumber, number, entry);
      }
      for (final address in entry.addresses) {
        _note(_byAddress, address, entry);
      }
      _note(_byName, comparableName(entry.name), entry);
    }
  }

  static final none = AddressBook(const []);

  final _byId = <String, BookEntry>{};
  final _byNumber = <String, BookEntry?>{};
  final _byAddress = <String, BookEntry?>{};
  final _byName = <String, BookEntry?>{};

  /// Null stands for several: a landline of a family says nothing about who
  /// writes.
  static void _note(Map<String, BookEntry?> map, String key, BookEntry entry) =>
      map.update(key, (_) => null, ifAbsent: () => entry);

  Iterable<BookEntry> get entries => _byId.values;
  bool get isEmpty => _byId.isEmpty;

  BookEntry? operator [](String id) => _byId[id];

  /// The one entry that has [number], which is written with its country.
  BookEntry? withNumber(String? number) => _byNumber[number];

  /// The one entry that has this mail address.
  BookEntry? withAddress(String address) =>
      _byAddress[BookEntry.comparableAddress(address)];

  /// The one entry that is called like the person of [chat]. That proves
  /// nothing: it only puts the entry first where the user looks for them.
  BookEntry? namedAs(Chat chat) {
    final found = {
      for (final name in [?chat.name, ...chat.people])
        if (comparableName(name) case final same
            when same.isNotEmpty && _byName.containsKey(same))
          _byName[same],
    };
    return found.length == 1 ? found.single : null;
  }
}

/// Which entry stands for whom in the chats.
///
/// By itself only a telephone number says it that a confirmed bridge knows, see
/// [Chat.number], and only if one entry alone has it. Everything else the user
/// says.
final class BookedPeople {
  const BookedPeople(this.book, {this.chosen = const {}, required this.joined});

  final AddressBook book;

  /// What the user has said, by [Chat.personId]: the ID of an entry, or an
  /// empty text for nobody.
  final Map<String, String> chosen;
  final JoinedPeople joined;

  /// The entry of the person of [chat], whom the user reaches in this way.
  BookEntry? ownOf(Chat chat) {
    // Also while the chat only looks like one with one person: nobody may be
    // called otherwise a moment later.
    final contact = chat.personId;
    if (!chat.looksDirect || chat.isWithBot || contact == null) return null;
    return switch (_saidOf(chat)) {
      null => book.withNumber(chat.number),
      '' => null,
      // One that is gone says nothing any more.
      final id => book[id] ?? book.withNumber(chat.number),
    };
  }

  /// What the user has said of the person of [chat], also while the bridge had
  /// another user for them.
  String? _saidOf(Chat chat) =>
      chosen[chat.personId] ??
      chat.formerIds.map((id) => chosen[id]).nonNulls.firstOrNull;

  /// Who in [chats] is called like one entry, and only like it, and is not known
  /// by a number. A bridge that the user has confirmed must have made the chat,
  /// and at its service nobody else may have that name. That still proves
  /// nothing, so the user has to say yes to each.
  ///
  /// [chats] are those that [nameIn] has named.
  List<({BookEntry entry, Chat chat})> alikeIn(List<Chat> chats) {
    if (book.isEmpty) return const [];
    final found = <(String, String), Map<String, Chat>>{};
    for (final chat in chats) {
      final bridge = chat.bridge;
      if (bridge == null || !chat.isDirect || chat.isWithBot) continue;
      if (chat.goesOnIn != null || chat.contactId == null) continue;
      if (book.namedAs(chat) case final entry?) {
        (found[(entry.id, '${bridge.service} ${bridge.id}')] ??= {})
            .putIfAbsent(chat.contactId!, () => chat);
      }
    }
    final all = [
      for (final MapEntry(key: (id, _), value: ways) in found.entries)
        if (ways.length == 1)
          if (ways.values.single case final chat
              when chat.entry == null && _saidOf(chat) == null)
            (entry: book[id]!, chat: chat),
    ];
    // A whole name says more than a first one. Otherwise by the newest message.
    bool isWhole(({BookEntry entry, Chat chat}) one) =>
        one.entry.name.trim().contains(' ');
    return [...all.where(isWhole), ...all.where((one) => !isWhole(one))];
  }

  /// The entries that stand for several of [chats] which the user has not joined
  /// yet, each with one chat for each way. Only a proposal: nothing is joined by
  /// itself. Nobody is proposed with somebody from whom the user has taken them
  /// apart. Of an entry with such people the most who are not.
  List<({BookEntry entry, List<Chat> ways})> proposalsIn(List<Chat> chats) {
    final byEntry = <String, Map<String, Chat>>{};
    for (final chat in chats) {
      // To join somebody it has to be sure that the chat is with one person.
      if (chat.goesOnIn != null || !chat.isDirect) continue;
      if (chat.contactId == null) continue;
      if (ownOf(chat) case final entry?) {
        (byEntry[entry.id] ??= {}).putIfAbsent(chat.contactId!, () => chat);
      }
    }
    int personsIn(List<Chat> ways) =>
        {for (final way in ways) _contactsOf(way).first}.length;
    final result = <({BookEntry entry, List<Chat> ways})>[];
    for (final MapEntry(:key, value: ways) in byEntry.entries) {
      final groups = <List<Chat>>[];
      for (final way in ways.values) {
        final group = groups
            .where((group) => group.every((other) => mayBeOne(way, other)))
            .firstOrNull;
        group == null ? groups.add([way]) : group.add(way);
      }
      final most = groups.reduce((a, b) => personsIn(b) > personsIn(a) ? b : a);
      if (personsIn(most) > 1) result.add((entry: book[key]!, ways: most));
    }
    return result;
  }

  /// What stands for [entry] beside the person of [chat], with whom the user has
  /// neither joined it nor taken it apart.
  List<Chat> besides(Chat chat, BookEntry entry, List<Chat> chats) {
    final found = <String, Chat>{};
    for (final other in chats) {
      if (other.goesOnIn != null || !other.isDirect) continue;
      final contact = other.contactId;
      if (contact == null || _contactsOf(chat).contains(contact)) continue;
      if (ownOf(other)?.id != entry.id) continue;
      if ([chat, ...found.values].every((one) => mayBeOne(one, other))) {
        found.putIfAbsent(contact, () => other);
      }
    }
    return [...found.values];
  }

  List<String> _contactsOf(Chat chat) =>
      joined.of(chat.contactId)?.contacts ?? [?chat.contactId];

  /// Whether the user has not taken the people of two chats apart.
  bool mayBeOne(Chat a, Chat b) => _mayBeOne(_contactsOf(a), _contactsOf(b));

  /// The same for a conversation by mail.
  bool mayBeWith(Chat chat, MailTalk talk) => _mayBeOne(_contactsOf(chat), [
    ...contactsOfMail(talk),
    ...?joined.ofMail(talk)?.contacts,
  ]);

  bool _mayBeOne(List<String> some, List<String> others) =>
      !some.any((one) => others.any((other) => joined.areApart(one, other)));

  /// [chats] with the entries of their people. Whoever was joined has the entry
  /// in all ways that one of them leads to: first what the user has said, then
  /// by the order in which they were joined.
  List<Chat> nameIn(List<Chat> chats) {
    if (book.isEmpty) return chats;
    final own = <String, BookEntry>{};
    for (final chat in chats) {
      if (ownOf(chat) case final entry?) own[chat.personId!] = entry;
    }
    if (own.isEmpty) return chats;
    BookEntry? entryOf(Chat chat) {
      final person = joined.of(chat.personId);
      if (person == null) return own[chat.personId];
      if (_saidOf(chat) == '') return null;
      final known = person.contacts.where(own.containsKey);
      final said = known.where(
        (contact) => book[chosen[contact] ?? ''] != null,
      );
      return own[said.firstOrNull ?? known.firstOrNull];
    }

    return [
      for (final chat in chats)
        switch (chat.looksDirect && !chat.isWithBot ? entryOf(chat) : null) {
          null => chat,
          final entry => chat.inBook(entry),
        },
    ];
  }
}
