// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

Chat _chat(
  String id, {
  String? person,
  String? likely,
  String? goesOnIn,
  List<String> formerIds = const [],
  String name = 'lenab',
}) => Chat(
  id: id,
  name: person == null && likely == null ? name : null,
  people: [name],
  isDirect: person != null,
  contactId: person,
  likelyId: likely,
  goesOnIn: goesOnIn,
  formerIds: formerIds,
  isEncrypted: true,
  unread: 0,
  lastMessage: null,
);

GivenNames _names(Map<String, GivenName> all) => GivenNames({
  for (final MapEntry(:key, :value) in all.entries)
    key: GivenNames.valueOf(value),
});

void main() {
  test('a name hangs on the person, and of a group on the chat', () {
    final people = JoinedPeople(
      const {},
      names: _names({
        '1': (name: 'Lena', of: {'@a:x'}),
        '2': (name: 'Hut', of: {'!group'}),
      }),
    );
    final called = people.called([
      _chat('!1', person: '@a:x'),
      // Before its people are known, and in another room.
      _chat('!2', likely: '@a:x'),
      _chat('!group'),
      _chat('!3', person: '@b:x'),
    ]);
    expect(called.map((chat) => chat.givenName), ['Lena', 'Lena', 'Hut', null]);
    // What the service says stays.
    expect(called.first.people, ['lenab']);
    expect(people.namedBy(_chat('!group')), {'!group'});
  });

  test('a joined person has it in all ways, and in their one line', () {
    final people = JoinedPeople(
      {
        'p': JoinedPeople.valueOf(['@a:x', '@b:x']),
      },
      names: _names({
        '1': (name: 'Lena', of: {'@b:x'}),
      }),
    );
    final chats = people.called([
      _chat('!1', person: '@a:x'),
      _chat('!2', person: '@b:x'),
    ]);
    expect(chats.map((chat) => chat.givenName), ['Lena', 'Lena']);
    expect(people.join(chats).single.givenName, 'Lena');
    expect(people.namedBy(chats.first), {'@a:x', '@b:x'});
  });

  test('a new name takes its people out of every other', () {
    var made = 0;
    final names = _names({
      '1': (name: 'Lena', of: {'a', 'b'}),
      '2': (name: 'Ben', of: {'c'}),
    });
    Map<String, GivenName?> changed(Set<String> ids, String? name) =>
        names.changed(ids, name, newId: () => 'new${made++}');
    final next = changed({'a', 'c'}, ' Mira ');
    expect(next['1']!.of, {'b'});
    expect(next['2'], isNull);
    expect(next.containsKey('2'), isTrue);
    expect(next['new0']!.name, 'Mira');
    expect(next['new0']!.of, {'a', 'c'});
    // Empty, or only what nobody sees, is by itself again.
    for (final empty in [null, '', ' \u200B ']) {
      expect(changed({'c'}, empty), {'2': null});
    }
  });

  test('two devices that named somebody apart agree', () {
    final a = {
      '2': (name: 'Lenchen', of: {'a'}),
      '1': (name: 'Lena', of: {'a'}),
    };
    final b = Map.fromEntries(a.entries.toList().reversed);
    expect(_names(a)['a'], 'Lena');
    expect(_names(b)['a'], 'Lena');
  });

  test('what cannot be read names nobody', () {
    final names = GivenNames({
      '1': const {'name': 5, 'of': <Object?>[]},
      '2': const {'name': 'Lena'},
      '3': const {
        'name': 'Lena',
        'of': [7],
      },
    });
    expect(names.isEmpty, isTrue);
  });

  test('a group keeps it when a bridge replaces its chat', () {
    final people = JoinedPeople(
      const {},
      names: _names({
        '1': (name: 'Hut', of: {'!old'}),
      }),
    );
    final chats = [_chat('!old', goesOnIn: '!new'), _chat('!new')];
    expect(people.carriedIn(chats), {'!new': 'Hut'});
    expect(JoinedPeople.none.carriedIn(chats), isEmpty);
  });

  test('a person keeps it when a bridge gives them another user', () {
    final people = JoinedPeople(
      const {},
      names: _names({
        '1': (name: 'Lena', of: {'@old:x'}),
      }),
    );
    final chat = _chat('!1', person: '@new:x', formerIds: ['@old:x']);
    expect(people.called([chat]).single.givenName, 'Lena');
    expect(people.called([chat]).single.formerIds, ['@old:x']);
    // Whoever keeps the names moves this one; a copy would come back once it
    // was taken away.
    expect(people.carriedIn([chat]), isEmpty);
  });

  test('it can be taken away while an older chat has the former user', () {
    final stored = {
      '1': (name: 'Lena', of: {'@old:x'}),
    };
    JoinedPeople people() => JoinedPeople(const {}, names: _names(stored));
    final chats = [
      _chat('!1', person: '@new:x', formerIds: ['@old:x']),
      _chat('!2', person: '@old:x'),
    ];
    void name(String? name) {
      for (final MapEntry(:key, :value)
          in people().names
              .changed(people().namedBy(chats.first), name, newId: () => '2')
              .entries) {
        value == null ? stored.remove(key) : stored[key] = value;
      }
    }

    List<String?> shown() => [
      for (final one in people().called(chats)) one.givenName,
    ];
    expect(shown(), ['Lena', 'Lena']);
    name('Mira');
    expect(shown(), ['Mira', 'Mira']);
    name(null);
    expect(shown(), [null, null]);
  });

  test('which name a joined person has', () {
    JoinedPeople people(Map<String, GivenName> names) => JoinedPeople({
      'p': JoinedPeople.valueOf(['a', 'x']),
    }, names: _names(names));
    final one = (name: 'Lena', of: {'b'});
    expect(nameOfJoined(people({}), ['a', 'b']), isNull);
    expect(nameOfJoined(people({'1': one}), ['a', 'b']), 'Lena');
    expect(
      nameOfJoined(
        people({
          '1': one,
          '2': (name: 'Mira', of: {'x'}),
        }),
        ['a', 'b'],
      ),
      'Mira',
    );
    expect(
      nameOfJoined(
        people({
          '1': one,
          '2': (name: 'Ben', of: {'c'}),
        }),
        ['a', 'b', 'c'],
      ),
      isNull,
    );
  });
}
