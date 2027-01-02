// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

const _number = '+4915550100200';
const _other = '+4915550100300';

Chat _chat(
  String id, {
  String? number,
  String name = 'Len 🌊',
  bool isDirect = true,
  bool isWithBot = false,
  String? goesOnIn,
  String? service,
}) => Chat(
  id: id,
  name: null,
  people: [name],
  isDirect: isDirect,
  contactId: '@$id:example.org',
  number: number,
  isWithBot: isWithBot,
  isEncrypted: true,
  unread: 3,
  mentions: 2,
  lastMessage: null,
  goesOnIn: goesOnIn,
  bridge: service == null
      ? null
      : ChatBridge(
          id: service,
          service: service,
          name: service,
          bot: const Person('@bot:example.org', 'Bot'),
        ),
  pictureId: 'theirs',
);

final _lena = BookEntry(
  id: 'E/1',
  name: 'Lena Brandt',
  numbers: const [_number, _other],
  addresses: const ['Lena@Example.org'],
  picture: '7-1',
);

BookedPeople _people(
  List<BookEntry> entries, {
  Map<String, String> chosen = const {},
  List<List<String>> joined = const [],
}) => BookedPeople(
  AddressBook(entries),
  chosen: chosen,
  joined: JoinedPeople({
    for (final (i, ids) in joined.indexed)
      '$i': JoinedPeople.valueOf([for (final id in ids) '@$id:example.org']),
  }),
);

void main() {
  test('a known number gives name and picture', () {
    final chat = _chat('wa', number: _number);
    final named = _people([_lena]).nameIn([chat]).single;
    expect(named.entry, _lena);
    expect(named.pictureId, _lena.pictureId);
    expect(BookEntry.entryOfPicture(named.pictureId!), 'E/1');
    expect(BookEntry.entryOfPicture('mxc://example.org/a'), isNull);
    // What the service says stays, and everything else too.
    expect(named.people, chat.people);
    expect((named.unread, named.mentions, named.number), (3, 2, _number));
  });

  test('a chat in the book forgets nothing that it knew', () {
    final before = Chat(
      id: 'c',
      name: 'n',
      people: const ['p'],
      isDirect: false,
      likelyId: '@likely:example.org',
      isEncrypted: true,
      unread: 1,
      lastMessage: null,
      isLastUnknown: true,
      endOrder: 4,
    );
    final after = before.inBook(BookEntry(id: 'e', name: 'Lena'));
    expect(after.likelyId, before.likelyId);
    expect(after.looksDirect, isTrue);
    expect(after.isDirect, isFalse);
    expect((after.endOrder, after.isLastUnknown, after.name), (4, true, 'n'));
  });

  test('nothing else does by itself', () {
    for (final chat in [
      _chat('none'),
      _chat('stranger', number: '+4915550100999'),
      _chat('alike', name: 'Lena Brandt'),
      _chat('said', name: '“+49 155 501 002 00”'),
      _chat('group', number: _number, isDirect: false),
      _chat('bot', number: _number, isWithBot: true),
    ]) {
      final named = _people([_lena]).nameIn([chat]);
      expect(named.single.entry, isNull, reason: chat.id);
    }
  });

  test('a chat that only looks like one with one person is called so too', () {
    final sure = _chat('wa', number: _number);
    final likely = Chat(
      id: 'wa',
      name: null,
      people: const ['Len 🌊'],
      isDirect: false,
      likelyId: sure.contactId,
      number: _number,
      isEncrypted: true,
      unread: 0,
      lastMessage: null,
    );
    final people = _people([_lena]);
    final named = people.nameIn([likely]).single;
    expect(named.entry, _lena);
    expect(named.pictureId, people.nameIn([sure]).single.pictureId);
    expect((named.isDirect, named.likelyId), (false, sure.contactId));
    final chosen = _people([_lena], chosen: {sure.contactId!: 'E/1'});
    expect(chosen.ownOf(likely), _lena);
    // To join somebody it has to be sure.
    final other = _chat('signal', number: _other);
    expect(people.proposalsIn([likely, other]), isEmpty);
  });

  test('a number in two entries is nobody', () {
    final family = BookEntry(id: '2', name: 'Ben', numbers: const [_number]);
    final people = _people([_lena, family]);
    expect(people.ownOf(_chat('a', number: _number)), isNull);
    expect(people.ownOf(_chat('b', number: _other)), _lena);
    final office = BookEntry(
      id: '3',
      name: 'Office',
      addresses: const ['lena@example.org'],
    );
    expect(people.book.withAddress('LENA@example.org'), _lena);
    expect(
      AddressBook([_lena, office]).withAddress('lena@example.org'),
      isNull,
    );
  });

  test('an entry without a name says nothing', () {
    final nameless = BookEntry(id: '4', name: '', numbers: const [_number]);
    expect(AddressBook([nameless]).isEmpty, isTrue);
  });

  test('the same name only says whom to look at first', () {
    final book = AddressBook([_lena]);
    expect(book.namedAs(_chat('a', name: 'lena brandt')), _lena);
    expect(book.namedAs(_chat('a')), isNull);
    final twin = BookEntry(id: '5', name: 'Lena  Brandt');
    final chat = _chat('a', name: 'Lena Brandt');
    expect(AddressBook([_lena, twin]).namedAs(chat), isNull);
  });

  test('what the user says counts more than a number', () {
    final ben = BookEntry(id: '2', name: 'Ben');
    BookEntry? own(String chosen) => _people(
      [_lena, ben],
      chosen: {'@a:example.org': chosen},
    ).ownOf(_chat('a', number: _number));
    expect(own('2'), ben);
    expect(own(''), isNull);
    // The entry was deleted.
    expect(own('gone'), _lena);
  });

  test('a service without numbers gets the entry through another way', () {
    final chats = [_chat('insta'), _chat('wa', number: _number)];
    final joined = [
      ['insta', 'wa'],
    ];
    final people = _people([_lena], joined: joined);
    final named = people.nameIn(chats);
    expect(named.map((chat) => chat.entry), [_lena, _lena]);
    final line = people.joined.join(named).single;
    expect(line.entry, _lena);
    expect(line.pictureId, _lena.pictureId);
    expect(people.ownOf(chats.first), isNull);
    // Not where the user says no.
    final no = _people(
      [_lena],
      joined: joined,
      chosen: {'@insta:example.org': ''},
    );
    expect(no.nameIn(chats).map((chat) => chat.entry), [null, _lena]);
  });

  test('of a person with two entries the word of the user comes first', () {
    final ben = BookEntry(id: '2', name: 'Ben', numbers: const ['+15550100']);
    final chats = [_chat('a', number: '+15550100'), _chat('b')];
    final people = _people(
      [_lena, ben],
      joined: [
        ['a', 'b'],
      ],
      chosen: {'@b:example.org': 'E/1'},
    );
    expect(people.nameIn(chats).map((chat) => chat.entry), [_lena, _lena]);
  });

  test('several chats of one entry are proposed until they are joined', () {
    final chats = [
      _chat('wa', number: _number),
      _chat('signal', number: _other),
      _chat('ben', number: '+4915550100999'),
      _chat('old', number: _number, goesOnIn: 'wa'),
    ];
    final found = _people([_lena]).proposalsIn(chats).single;
    expect(found.entry, _lena);
    expect(found.ways.map((way) => way.id), ['wa', 'signal']);
    final done = _people(
      [_lena],
      joined: [
        ['wa', 'signal'],
      ],
    );
    expect(done.proposalsIn(chats), isEmpty);
    expect(_people(const []).proposalsIn(chats), isEmpty);
  });

  test('nobody is proposed with somebody from whom they were taken apart', () {
    final chats = [
      _chat('wa', number: _number),
      _chat('signal', number: _other),
    ];
    BookedPeople apart(List<Chat> chats, {List<String>? joined}) =>
        BookedPeople(
          AddressBook([_lena]),
          chosen: {
            for (final chat in chats)
              if (chat.number == null) chat.contactId!: 'E/1',
          },
          joined: JoinedPeople({
            '1': JoinedPeople.apartOf('@wa:example.org', [
              '@signal:example.org',
            ], at: 5),
            if (joined != null)
              '0': JoinedPeople.valueOf([
                for (final id in joined) '@$id:example.org',
              ], at: 3),
          }),
        );
    List<List<String>> proposed(BookedPeople people, List<Chat> chats) => [
      for (final one in people.proposalsIn(chats))
        [for (final way in one.ways) way.id],
    ];
    expect(proposed(apart(chats), chats), isEmpty);
    // Everybody else of the entry is.
    final more = [...chats, _chat('insta'), _chat('work')];
    expect(proposed(apart(more), more), [
      ['wa', 'insta', 'work'],
    ]);
    // Whoever is one with them is apart too.
    expect(proposed(apart(more, joined: ['signal', 'insta']), more), [
      ['wa', 'work'],
    ]);
    Iterable<String> besides(Chat chat) =>
        apart(more).besides(chat, _lena, more).map((way) => way.id);
    expect(besides(more[1]), ['insta', 'work']);
    expect(besides(more[2]), ['wa', 'work']);
  });

  test('a letter of another alphabet makes another address', () {
    final book = AddressBook([
      BookEntry(id: '1', name: 'Karl', addresses: const ['Karl@example.org']),
    ]);
    // The sign for kelvin, of which the small letter is our k.
    expect(book.withAddress('\u212Aarl@example.org'), isNull);
    expect(book.withAddress(' KARL@example.org'), isNotNull);
  });

  group('of the same name', () {
    Chat alike(String id, {String? service = 'whatsapp', String? number}) =>
        _chat(id, name: 'Lena Brandt', service: service, number: number);
    List<String> found(BookedPeople people, List<Chat> chats) => [
      for (final one in people.alikeIn(people.nameIn(chats))) one.chat.id,
    ];

    test('somebody is offered, and gets nothing before a yes', () {
      final people = _people([_lena]);
      expect(found(people, [alike('a'), alike('b', service: 'signal')]), [
        'a',
        'b',
      ]);
      expect(people.nameIn([alike('a')]).single.entry, isNull);
    });

    test('nobody is who is there twice, on either side', () {
      final twin = BookEntry(id: '5', name: 'Lena Brandt');
      expect(found(_people([_lena, twin]), [alike('a')]), isEmpty);
      expect(found(_people([_lena]), [alike('a'), alike('b')]), isEmpty);
      // One of them is known by the number, so the other is a stranger.
      expect(
        found(_people([_lena]), [alike('a', number: _number), alike('b')]),
        isEmpty,
      );
    });

    test('nobody is outside of a confirmed bridge, or after an answer', () {
      expect(found(_people([_lena]), [alike('a', service: null)]), isEmpty);
      expect(found(_people([_lena]), [alike('a', number: _number)]), isEmpty);
      for (final said in ['', 'E/1']) {
        final people = _people([_lena], chosen: {'@a:example.org': said});
        expect(found(people, [alike('a')]), isEmpty);
      }
    });
  });

  group('a mail', () {
    MailTalk talk({
      String address = 'lena@example.org',
      SenderMark mark = SenderMark.none,
      bool isOwn = false,
      ConversationKind kind = ConversationKind.person,
      String? ownName,
    }) => MailTalk(
      id: 'mail:1',
      accountId: 'one',
      kind: kind,
      address: address,
      name: 'L. B.',
      ownName: ownName,
      claimedName: 'L. B. from work',
      count: 1,
      unread: 1,
      // The only mail.
      hasReceived: !isOwn,
      newest: MailItem(
        id: '1',
        laneId: '1',
        subject: 'Hut',
        time: DateTime.utc(2027),
        size: 1,
        peopleCount: 1,
        mark: mark,
        isOwn: isOwn,
      ),
    );
    final book = AddressBook([_lena]);

    test('of a known address has the name from there', () {
      final named = talk(address: 'LENA@example.org').inBook(book);
      expect(named.entry, _lena);
      expect(named.shownName, 'Lena Brandt');
      // What is stored with the mails has none of it.
      expect((named.name, named.claimedName), ('L. B.', 'L. B. from work'));
      expect(talk(ownName: 'Lenchen').inBook(book).shownName, 'Lenchen');
      expect(named.keptAt(KeptPlace.top, 3).entry, _lena);
    });

    test('that is not confirmed gets nothing, and stays marked', () {
      for (final mark in [
        SenderMark.notChecked,
        SenderMark.notConfirmed,
        SenderMark.isFalse,
      ]) {
        final forged = talk(mark: mark).inBook(book);
        expect(forged.entry, isNull);
        // Where there is a reason for doubt its own name would look like her.
        expect(
          forged.shownName,
          mark == SenderMark.notChecked ? 'L. B.' : isNull,
        );
        expect(forged.newest.mark, mark);
      }
      expect(talk(isOwn: true).inBook(book).entry, _lena);
      expect(talk(kind: ConversationKind.list).inBook(book).entry, isNull);
    });

    test('kept at a place is called as before', () {
      final kept = talk(ownName: 'Lenchen').keptAt(KeptPlace.top, 1);
      expect((kept.ownName, kept.claimedName), ('Lenchen', 'L. B. from work'));
    });
  });

  test('what was said holds when the bridge has another user for them', () {
    final chat = Chat(
      id: 'wa',
      name: null,
      people: const ['Len'],
      isDirect: true,
      contactId: '@new:example.org',
      formerIds: const ['@old:example.org'],
      isEncrypted: true,
      unread: 0,
      lastMessage: null,
    );
    BookEntry? entry(Map<String, String> chosen) =>
        _people([_lena], chosen: chosen).nameIn([chat]).single.entry;
    expect(entry({'@old:example.org': 'E/1'}), _lena);
    // What was said later of the new one counts.
    expect(entry({'@old:example.org': 'E/1', '@new:example.org': ''}), isNull);
    expect(entry({'@else:example.org': 'E/1'}), isNull);
  });
}
