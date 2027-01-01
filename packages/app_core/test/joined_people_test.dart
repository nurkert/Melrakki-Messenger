// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

Chat _chat(
  String id, {
  String? contact,
  String name = 'Lena',
  int unread = 0,
  int? pinOrder,
  int? endOrder,
  ChatNotices notices = ChatNotices.all,
  bool isQuiet = false,
  String? goesOnIn,
  ChatBridge? bridge,
  Message? last,
}) => Chat(
  id: id,
  name: name,
  people: [name],
  isDirect: contact != null,
  contactId: contact,
  isEncrypted: true,
  unread: unread,
  bridge: bridge,
  lastMessage: last,
  pinOrder: pinOrder,
  endOrder: endOrder,
  notices: notices,
  isQuiet: isQuiet,
  goesOnIn: goesOnIn,
);

final _bridge = ChatBridge(
  service: 'whatsapp',
  name: 'WhatsApp',
  bot: const Person('@bot:example.org', 'Bot'),
);

final _message = Message(
  id: 'm',
  senderId: 'lena@w',
  senderName: 'Lena',
  time: DateTime(2026),
  content: const TextContent('Hi'),
  protection: Protection.confirmed,
);

JoinedPeople _people(Map<String, List<Object?>> values) => JoinedPeople({
  for (final MapEntry(:key, :value) in values.entries) key: {'contacts': value},
});

void main() {
  test('one line stands for all ways, at the place of the newest', () {
    final people = _people({
      'p': ['lena@w', 'lena@s'],
    });
    final chats = [
      _chat('other', contact: 'ben'),
      _chat('signal', contact: 'lena@s', name: 'L. B.', unread: 2),
      _chat('group'),
      _chat('whatsapp', contact: 'lena@w', unread: 1, pinOrder: 4),
    ];
    final lines = people.join(chats);
    expect(lines.map((line) => line.id), ['other', 'signal', 'group']);
    final lena = lines[1];
    // The first one that was joined gives the name.
    expect(lena.name, 'Lena');
    expect(lena.contactId, 'lena@s');
    expect(lena.unread, 3);
    expect(lena.pinOrder, 4);
    expect(lena.all.map((way) => way.id), ['signal', 'whatsapp']);
    expect(lena.holds('whatsapp'), isTrue);
    expect(lena.holds('other'), isFalse);
    expect(people.chatsWith(chats[1], chats).map((way) => way.id), [
      'whatsapp',
      'signal',
    ]);
    expect(people.chatsWith(chats[0], chats), [chats[0]]);
    expect(JoinedPeople.none.join(chats), same(chats));
  });

  group('whoever was joined is not folded away', () {
    Chat of(
      String id,
      String contact, {
      Message? last,
      bool isUnknown = false,
    }) => Chat(
      id: id,
      name: 'Lena',
      people: const ['Lena'],
      isDirect: true,
      contactId: contact,
      isEncrypted: true,
      unread: 0,
      lastMessage: last,
      isLastUnknown: isUnknown,
      bridge: ChatBridge(
        service: 'signal',
        name: 'Signal',
        bot: const Person('bot', 'Bot'),
      ),
    );
    Message said(int minute) => Message(
      id: 'm$minute',
      senderId: 'a',
      senderName: 'Lena',
      content: TextContent('$minute'),
      time: DateTime(2026, 1, 1, 12, minute),
      protection: Protection.bridged,
    );
    final people = _people({
      'p': ['a', 'b'],
    });
    for (final (what, chats, id) in [
      (
        'by a chat in which nobody has written',
        [of('blank', 'a'), of('lively', 'b', last: said(1))],
        'lively',
      ),
      (
        'by one of which nobody knows yet',
        [of('unknown', 'a', isUnknown: true), of('lively', 'b', last: said(1))],
        'lively',
      ),
      ('though nobody has written at all', [of('1', 'a'), of('2', 'b')], '1'),
    ]) {
      test(what, () {
        final line = people.join(chats).single;
        expect(line.isFolded, isFalse);
        expect(line.id, id);
        expect(
          line.lastMessage,
          chats.map((c) => c.lastMessage).nonNulls.firstOrNull,
        );
      });
    }

    test('unless the user has put all of them aside', () {
      final line = people.join([
        _chat('1', contact: 'a', isQuiet: true),
        _chat('2', contact: 'b', isQuiet: true),
      ]).single;
      expect(line.isFolded, isTrue);
    });
  });

  test('a way in which nobody has written does not hide the others', () {
    final people = _people({
      'p': ['lena@w', 'lena@i'],
    });
    // A bridge has just made the first one, so it stands before the other.
    final blank = _chat('instagram', contact: 'lena@i', bridge: _bridge);
    final written = _chat(
      'whatsapp',
      contact: 'lena@w',
      bridge: _bridge,
      last: _message,
    );
    expect(blank.isFolded, isTrue);
    for (final chats in [
      [blank, _chat('other'), written],
      [written, _chat('other'), blank],
    ]) {
      final lines = people.join(chats);
      final lena = lines.singleWhere((line) => line.holds('whatsapp'));
      expect(lena.holds('instagram'), isTrue);
      expect(lena.isFolded, isFalse);
      expect(lena.id, 'whatsapp');
      expect(lena.lastMessage, _message);
      // Its place is that of what was written.
      expect(lines.indexOf(lena), chats.first == written ? 0 : 1);
    }
    // Whoever has just joined two blank ones looks for them.
    final other = _chat('whatsapp', contact: 'lena@w', bridge: _bridge);
    expect(people.join([blank, other]).single.isFolded, isFalse);
  });

  test(
    'the name that people are called by goes before one that is made up',
    () {
      for (final (names, called) in [
        (['lena 🌸', 'Lena Brandt'], 'Lena Brandt'),
        (['Lena Brandt', 'lena 🌸'], 'Lena Brandt'),
        (['lena.b_92', 'Lena'], 'Lena'),
        (['+49 1555 0100', 'lena 🌸'], 'lena 🌸'),
        (['𝓛𝓮𝓷𝓪', 'Lena'], 'Lena'),
        // The whole name before a short one, in whatever order they were joined.
        (['lena', 'Lena Brandt'], 'Lena Brandt'),
        (['Lena', 'Lena Brandt'], 'Lena Brandt'),
        (['Lena B.', 'Lena Brandt'], 'Lena Brandt'),
        (['LB', 'Lena'], 'Lena'),
        (['lenab', 'Lena 🌸'], 'Lena 🌸'),
        (['Lena Brandt 🌸', 'Lena'], 'Lena'),
        (['Mum', 'lena'], 'Mum'),
        (['李娜 ✨', '李娜'], '李娜'),
        (["Anne-Marie O'Neill 🎈", 'Anne-Marie'], 'Anne-Marie'),
      ]) {
        final people = _people({
          'p': ['lena@i', 'lena@w'],
        });
        for (final chats in [
          [
            _chat('instagram', contact: 'lena@i', name: names[0]),
            _chat('whatsapp', contact: 'lena@w', name: names[1]),
          ],
          [
            _chat('whatsapp', contact: 'lena@w', name: names[1]),
            _chat('instagram', contact: 'lena@i', name: names[0]),
          ],
        ]) {
          expect(people.join(chats).single.name, called, reason: '$names');
        }
      }
    },
  );

  test('a line is quiet or muted only if all of its ways are', () {
    final people = _people({
      'p': ['a', 'b'],
    });
    Chat line(Chat a, Chat b) => people.join([a, b]).single;
    final muted = _chat('1', contact: 'a', notices: ChatNotices.none);
    expect(line(muted, _chat('2', contact: 'b')).notices, ChatNotices.all);
    expect(
      line(muted, _chat('2', contact: 'b', notices: ChatNotices.none)).notices,
      ChatNotices.none,
    );
    final quiet = _chat('1', contact: 'a', isQuiet: true);
    expect(line(quiet, _chat('2', contact: 'b')).isFolded, isFalse);
    expect(
      line(quiet, _chat('2', contact: 'b', isQuiet: true)).isFolded,
      isTrue,
    );
  });

  test('a line stands where one of its ways is kept, first at the top', () {
    final people = _people({
      'p': ['a', 'b'],
    });
    Chat line(Chat a, Chat b) => people.join([a, b]).single;
    final ordinary = _chat('1', contact: 'a', isQuiet: true);
    final end = _chat('2', contact: 'b', endOrder: 3, isQuiet: true);
    expect(line(ordinary, end).kept, KeptPlace.end);
    expect(line(ordinary, end).isFolded, isFalse);
    final top = _chat('1', contact: 'a', pinOrder: 9);
    expect(line(top, end).kept, KeptPlace.top);
    expect(line(top, end).isAtEnd, isFalse);
  });

  test('a group, a replaced chat and a stranger stay out of it', () {
    final people = _people({
      'p': ['a', 'b'],
    });
    final chats = [
      _chat('1', contact: 'a'),
      _chat('group', name: 'Lena'),
      _chat('old', contact: 'b', goesOnIn: 'x'),
      _chat('stranger', contact: 'c', name: 'Lena'),
    ];
    expect(people.join(chats), chats);
  });

  test('what two devices said apart is the same on both', () {
    final a = ['x', 'y'];
    final b = ['y', 'z'];
    for (final people in [
      _people({'1': a, '2': b}),
      _people({'2': b, '1': a}),
    ]) {
      expect(people.of('x')!.contacts, ['x', 'y']);
      expect(people.of('y')!.id, '1');
      expect(people.of('z'), isNull, reason: 'nobody said that x is z');
    }
  });

  test('what cannot be read joins nobody', () {
    expect(JoinedPeople({'p': const {}}).all, isEmpty);
    expect(
      JoinedPeople({
        'p': const {'contacts': 'a'},
      }).all,
      isEmpty,
    );
    expect(
      _people({
        'p': ['a', 3, null, 'a'],
      }).all,
      isEmpty,
    );
  });

  test('no chat is lost or doubled, however they are joined', () {
    final random = Random(20270101);
    for (var round = 0; round < 500; round++) {
      final chats = [
        for (var i = 0; i < 12; i++)
          _chat(
            '$i',
            contact: random.nextInt(4) == 0 ? null : 'c${random.nextInt(9)}',
          ),
      ];
      final people = _people({
        for (var i = 0; i < random.nextInt(5); i++)
          '$i': [
            for (var j = 0; j < random.nextInt(4); j++) 'c${random.nextInt(9)}',
          ],
      });
      final lines = people.join(chats);
      expect(
        [for (final line in lines) ...line.all.map((chat) => chat.id)]..sort(),
        [for (final chat in chats) chat.id]..sort(),
      );
      // In the order of the newest of each.
      final places = [
        for (final line in lines) chats.indexWhere((c) => c.id == line.id),
      ];
      expect(places, [...places]..sort());
    }
  });

  test('the same name only says that it is the same name', () {
    expect(
      areNamedAlike(
        _chat('1', name: 'Lena  Brandt'),
        _chat('2', name: 'lena brandt'),
      ),
      isTrue,
    );
    expect(areNamedAlike(_chat('1'), _chat('2', name: 'Ben')), isFalse);
    expect(areNamedAlike(_chat('1', name: ''), _chat('2', name: '')), isFalse);
  });
}
