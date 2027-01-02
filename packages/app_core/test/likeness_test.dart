// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2027, 1, 2);
final _lena = BookEntry(id: 'lena', name: 'Lena Brandt');

Chat _chat(
  String id, {
  List<String> names = const [],
  String service = 'Signal',
  String? account,
  String? number,
  BookEntry? entry,
  bool isDirect = true,
  bool isWithBot = false,
  String? goesOnIn,
  int daysAgo = 1,
}) => Chat(
  id: id,
  name: null,
  people: names,
  isDirect: isDirect,
  contactId: isDirect ? '@$id:example.org' : null,
  number: number,
  entry: entry,
  isWithBot: isWithBot,
  goesOnIn: goesOnIn,
  isEncrypted: true,
  unread: 0,
  bridge: service.isEmpty
      ? null
      : ChatBridge(
          id: service,
          account: account,
          service: service.toLowerCase(),
          name: service,
          bot: const Person('@bot:example.org', 'Bot'),
        ),
  lastMessage: Message(
    id: 'm$id',
    senderId: '@$id:example.org',
    senderName: '',
    time: _now.subtract(Duration(days: daysAgo)),
    content: const TextContent('Hi'),
    protection: Protection.confirmed,
  ),
);

List<Candidate> _ranked(
  Chat chat,
  List<Chat> others, {
  JoinedPeople? people,
  bool withApart = false,
}) => LikelyPeople(
  [chat, ...others],
  people ?? JoinedPeople.none,
  now: _now,
).forPersonOf(chat, withApart: withApart);

Likeness? _between(String a, String b) =>
    _ranked(_chat('a', names: [a], service: 'WhatsApp'), [
      _chat('b', names: [b]),
    ]).single.likeness;

void main() {
  test('names, from alike to not', () {
    for (final (a, b, reason) in [
      ('Lena Brandt', 'Lena Brandt', LikeReason.name),
      ('Lena Brandt', 'LENA  brandt 🌊', LikeReason.name),
      ('Lena', 'Lena 🌸', LikeReason.name),
      ('René Dubois', 'Rene Dubois', LikeReason.name),
      ('Jörg Müller', 'Joerg Mueller', LikeReason.spelling),
      ('Jörg Müller', 'Jorg Muller', LikeReason.name),
      ('Lena Brandt', 'Brandt, Lena', LikeReason.order),
      ('Lena Brandt', 'lena.brandt_92', LikeReason.handle),
      ('Lena Brandt', 'lenabrandt', LikeReason.handle),
      ('Lena Brandt', 'brandt_lena', LikeReason.handle),
      ('Jörg Müller', 'joergmueller', LikeReason.handle),
      ('Lena Brandt', 'lenab', LikeReason.handle),
      ('Lena Brandt', 'lbrandt', LikeReason.handle),
      ('Lena Brandt', 'lena_on_tour', LikeReason.handle),
      ('Lena B.', 'Lena Brandt', LikeReason.part),
      ('Lena', 'Lena Brandt', LikeReason.part),
      ('Lena Marie Brandt', 'Lena Brandt', LikeReason.part),
      ('Lena Brandt', 'Lena Brand', LikeReason.slip),
      ('Lena Brandt', 'Lena Barndt', LikeReason.slip),
      ('Martina', 'Martins', LikeReason.slip),
    ]) {
      for (final (one, other) in [(a, b), (b, a)]) {
        final likeness = _between(one, other);
        expect(likeness?.reason, reason, reason: '$one and $other');
        expect(likeness!.isLikely, isTrue, reason: '$one and $other');
      }
    }
  });

  test('others are not alike', () {
    for (final (a, b) in [
      ('Lena Brandt', 'Mira Vogt'),
      ('Lena Brandt', 'Lena Vogt'),
      ('Lena', 'Lene'),
      ('Ben', 'Benjamin Ahrens'),
      ('Lena Brandt', 'Brandts Backstube'),
      ('Lena Brandt', 'L'),
      ('Lena Brandt', ''),
      ('Lena Brandt', '🌊'),
      ('Lena Brandt', '“+49 155 501 002 00”'),
      ('Anna Ost', 'hannaost'),
      ('李娜', '王伟'),
    ]) {
      for (final (one, other) in [(a, b), (b, a)]) {
        expect(
          _between(one, other)?.isLikely ?? false,
          isFalse,
          reason: '$one and $other',
        );
      }
    }
    expect(_between('李娜', '李娜')!.isLikely, isTrue);
  });

  test('the stronger comes first', () {
    final lena = _chat(
      'me',
      names: ['Lena Brandt'],
      service: 'WhatsApp',
      number: '+4915550100200',
      entry: _lena,
    );
    final ranked = _ranked(lena, [
      _chat('nobody', names: ['Mira Vogt']),
      _chat('first', names: ['Lena']),
      _chat('handle', names: ['lena.brandt_92'], service: 'Instagram'),
      _chat('name', names: ['Lena Brandt']),
      _chat('number', names: ['L'], number: '+4915550100200'),
      _chat('entry', names: ['x'], entry: _lena),
      _chat('last', names: ['Omar Said'], daysAgo: 9),
    ]);
    expect(ranked.map((one) => one.chat.id), [
      'entry',
      'number',
      'name',
      'handle',
      'first',
      'nobody',
      'last',
    ]);
    expect(ranked.take(3).map((one) => one.likeness!.reason), [
      LikeReason.contact,
      LikeReason.number,
      LikeReason.name,
    ]);
    expect(ranked.last.likeness, isNull);
  });

  test('two at one account of a service are mostly two', () {
    final lena = _chat('a', names: ['Lena'], service: 'WhatsApp');
    Likeness? of(Chat other) => _ranked(lena, [other]).single.likeness;
    expect(of(_chat('b', names: ['Lena']))!.isLikely, isTrue);
    expect(
      of(_chat('b', names: ['Lena'], service: 'WhatsApp'))!.isLikely,
      isFalse,
    );
    // Somebody with two numbers in one entry stays likely.
    final known = _chat('a', service: 'WhatsApp', entry: _lena);
    final other = _chat('b', service: 'WhatsApp', entry: _lena);
    expect(_ranked(known, [other]).single.likeness!.isLikely, isTrue);
  });

  test('two users of one number at one service are one person', () {
    // The bridge has made another user for the same person.
    Chat at(String id, String name, String number) => _chat(
      id,
      names: [name],
      service: 'WhatsApp',
      account: '1',
      number: number,
    );
    final ranked = _ranked(at('a', 'Lena', '+4915550100200'), [
      _chat('name', names: ['Lena']),
      at('other', 'Lena', '+4915550100300'),
      at('same', 'x', '+4915550100200'),
    ]);
    expect(ranked.map((one) => one.chat.id), ['same', 'name', 'other']);
    expect(ranked.first.likeness!.reason, LikeReason.number);
    expect(ranked.first.likeness!.score, 95);
    expect(ranked.last.likeness!.isLikely, isFalse);
  });

  test('a first name that several have says less', () {
    final lena = _chat('a', names: ['Lena Brandt'], service: 'WhatsApp');
    Likeness? first(List<Chat> others) =>
        _ranked(lena, others).firstWhere((one) => one.chat.id == 'b').likeness;
    final b = _chat('b', names: ['Lena']);
    final alone = first([b])!;
    final common = first([
      b,
      _chat('c', names: ['Lena Vogt'], service: 'Telegram'),
      _chat('d', names: ['Lena Ost'], service: 'Telegram'),
    ])!;
    expect(common.score, lessThan(alone.score));
    expect(common.isLikely, isFalse);
  });

  test('who is joined with others, or silent for long, comes later', () {
    final lena = _chat('a', names: ['Lena Brandt'], service: 'WhatsApp');
    final people = JoinedPeople({
      'p': JoinedPeople.valueOf(['@joined:example.org', '@x:example.org']),
    });
    final ranked = _ranked(lena, [
      _chat('joined', names: ['Lena Brandt']),
      _chat('old', names: ['Lena Brandt'], daysAgo: 900),
      _chat('new', names: ['Lena Brandt'], daysAgo: 30),
    ], people: people);
    expect(ranked.map((one) => one.chat.id), ['new', 'old', 'joined']);
  });

  test('nobody is there who cannot be the same person', () {
    final lena = _chat('a', names: ['Lena'], service: 'WhatsApp');
    final ranked = _ranked(lena, [
      _chat('group', names: ['Lena'], isDirect: false),
      _chat('bot', names: ['Lena'], isWithBot: true),
      _chat('gone', names: ['Lena'], goesOnIn: 'else'),
      _chat('fine', names: ['Lena']),
    ]);
    expect(ranked.map((one) => one.chat.id), ['fine']);
  });

  test('who was taken apart is not proposed again', () {
    final lena = _chat('a', names: ['Lena'], service: 'WhatsApp');
    final people = JoinedPeople({
      'p': JoinedPeople.apartOf('@a:example.org', ['@b:example.org']),
    });
    expect(people.all, isEmpty);
    final b = _chat('b', names: ['Lena']);
    expect(_ranked(lena, [b], people: people), isEmpty);
    expect(_ranked(b, [lena], people: people), isEmpty);
    // Whoever looks for them finds them.
    expect(_ranked(lena, [b], people: people, withApart: true), hasLength(1));
  });

  test('a joined person is compared by all names', () {
    final people = JoinedPeople({
      'p': JoinedPeople.valueOf(['@a:example.org', '@w:example.org']),
    });
    final ranked = _ranked(_chat('a', names: ['lo_92'], service: 'Instagram'), [
      _chat('w', names: ['Lena Brandt'], service: 'WhatsApp'),
      _chat('s', names: ['Lena Brandt']),
    ], people: people);
    expect(ranked.single.chat.id, 's');
    expect(ranked.single.likeness!.isLikely, isTrue);
  });

  test('a Matrix ID that somebody has chosen counts as a handle', () {
    final lena = _chat('lena.brandt', service: '');
    final other = _chat('b', names: ['Lena Brandt']);
    expect(_ranked(lena, [other]).single.likeness!.reason, LikeReason.handle);
  });

  test('an entry of the address book is compared the same way', () {
    final ways = [
      _chat('a', names: ['lenab'], service: 'Instagram'),
    ];
    expect(entryLikeness(ways, _lena)!.isLikely, isTrue);
    expect(entryLikeness(ways, BookEntry(id: 'm', name: 'Mira Vogt')), isNull);
  });

  test('no name ends it, however it is written', () {
    for (final name in ['', ' ', '.', '@', '_', '9', 'a' * 5000, '\u{1F3F4}']) {
      _between(name, 'Lena Brandt');
      _between(name, name);
    }
  });
}
