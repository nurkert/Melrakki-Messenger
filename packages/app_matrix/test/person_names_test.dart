// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bridge_book.dart';
import 'support/bridged_world.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _dm = '!dm:example.test';
const _group = '!group:example.test';

/// Nobody has a name for these at first. Two of them end in the same.
const _lid = '@whatsapp_lid-91827364551234:example.test';
const _lidToo = '@whatsapp_lid-55500061234:example.test';
const _phone = '@whatsapp_491713920012:example.test';
const _abroadLid = '@whatsapp_lid-91827364551234:elsewhere.test';
const _raw = ['lid-', '91827364551234', '55500061234', 'whatsapp_'];

/// Where names of people come from in a chat and out of one. What the profiles
/// say is tested in `app_bridges`; these are the ones that the app brings.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;

  final profiles = appBook();

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    account = await storage.openAccount(
      httpClient: server,
      loadProfiles: () async => profiles,
    );
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Map<String, Object?> called(String id, String? name) => event(
    'm.room.member',
    {'membership': 'join', 'displayname': ?name},
    sender: id,
    stateKey: id,
  );

  Future<void> start(
    Map<String, Map<String, Object?>> rooms, {
    bool isConfirmed = true,
  }) async {
    server.push({
      'rooms': {'join': rooms},
    });
    await account.signInTo(server);
    if (isConfirmed) await account.confirm();
  }

  /// Everything that a list, a title and a notice could show of [chat].
  void expectClean(Chat chat) {
    final shown = [
      chat.name,
      ...chat.people,
      for (final mark in chat.nameless) mark.tail,
      chat.lastMessage?.senderName,
    ].nonNulls;
    for (final text in shown) {
      for (final raw in _raw) {
        expect(text, isNot(contains(raw)));
      }
    }
  }

  test(
    'a private chat is called after the person, who gets a name late',
    () async {
      final hello = text('Hello', sender: _lid);
      await start({
        _dm: world.room(
          _dm,
          others: [bot, _lid],
          name: null,
          timeline: [hello],
        ),
      });
      final before = await account.looks(_dm, (chat) => chat.isDirect);
      expectClean(before);
      expect(before.people, isEmpty);
      expect(before.nameless, [const PersonMark('1234', service: 'WhatsApp')]);
      expect(before.contactMark, before.nameless.single);

      final timeline = await account.openTimeline(_dm);
      final answer = reply(hello['event_id']! as String, 'Me too');
      world.happens(
        _dm,
        events: [
          answer,
          reaction(hello['event_id']! as String, '👍', sender: _lid),
        ],
      );
      await timeline.shows(
        (s) =>
            s.messages.any((m) => m.reactions.isNotEmpty) &&
            s.messages.length == 2,
      );
      final asked = server.calls.length;

      world.happens(_dm, events: [called(_lid, 'Lena (WA)')]);
      final after = await account.looks(_dm, (chat) => chat.people.isNotEmpty);
      expect(after.people, ['Lena']);
      expect(after.nameless, isEmpty);
      final state = await timeline.shows(
        (s) => s.messages.every((m) => m.senderName != ''),
      );
      final first = state.messages.last;
      expect(first.sender.name, 'Lena');
      expect(first.reactions.single.people.single.name, 'Lena');
      expect(state.messages.first.replyTo!.message!.senderName, 'Lena');
      await account.looks(_dm, (chat) => chat.people.single == 'Lena');
      expect(
        server.calls
            .skip(asked)
            .where((c) => c.path != '/sync' && !c.path.startsWith('/keys/')),
        isEmpty,
        reason: 'nobody was asked for',
      );
      await timeline.close();
    },
  );

  test('a notice that is still shown takes the name too', () async {
    await start({
      _dm: {
        ...world.room(
          _dm,
          others: [bot, _lid],
          name: null,
          timeline: [text('Hello', sender: _lid)],
        ),
        'unread_notifications': {'notification_count': 1, 'highlight_count': 0},
      },
    });
    await account.looks(_dm, (chat) => chat.isDirect && chat.unread == 1);
    final told = <ChatNews>[];
    final listening = account.news.listen((all) => told.addAll(all.chats));
    addTearDown(listening.cancel);
    world.happens(_dm, events: [called(_lid, 'Lena (WA)')]);
    await until(
      account.news,
      () => told,
      (_) => told.any(
        (one) =>
            one.chat.people.firstOrNull == 'Lena' &&
            one.unread.singleOrNull?.senderName == 'Lena',
      ),
    );
  });

  test('the name that a bridge gives the room is that of the person', () async {
    await start({
      _dm: world.room(_dm, others: [bot, _lid], name: 'Lena (WA)'),
      _group: world.room(
        _group,
        others: [bot, _phone, _lid],
        marks: [markBy(bot, type: 'default')],
        name: 'Climbing (WA)',
      ),
    });
    final chat = await account.looks(_dm, (chat) => chat.isDirect);
    expect(chat.name, isNull);
    expect(chat.people, ['Lena']);
    // A group is called as somebody has called it.
    final group = await account.looks(
      _group,
      (chat) => chat.bridge?.people.isNotEmpty ?? false,
    );
    expect(group.name, 'Climbing (WA)');
    expect(group.people, ['+49 171 392 0012']);
    expect(group.nameless.single.tail, '1234');
    expect(group.count, 3, reason: 'the user and two others');

    // What the user calls it themself stays.
    world.happens(
      _dm,
      events: [
        event('m.room.name', {'name': 'My sister'}, stateKey: ''),
      ],
    );
    await account.looks(_dm, (chat) => chat.name == 'My sister');
  });

  test(
    'two without a name can be told apart, also in the list of members',
    () async {
      await start({
        _group: world.room(
          _group,
          others: [bot, _lid, _lidToo, _phone],
          marks: [markBy(bot, type: 'default')],
          name: null,
          timeline: [
            text('one', sender: _lid),
            text('two', sender: _lidToo),
          ],
        ),
      });
      await account.looks(
        _group,
        (chat) => chat.bridge?.people.isNotEmpty ?? false,
      );
      final timeline = await account.openTimeline(_group);
      final state = await timeline.shows((s) => s.messages.length == 2);
      final marks = {for (final m in state.messages) m.sender.mark!.tail};
      expect(marks, {'551234', '061234'});
      expect(state.messages.map((m) => m.isNameShared), [false, false]);
      await timeline.close();

      final settings = await account.openSettings(_group);
      await settings.loadMembers();
      final members = {
        for (final m in settings.state.members) m.person.id: m.person,
      };
      expect(members[_lid]!.mark!.tail, '551234');
      expect(members[_phone]!.name, '+49 171 392 0012');
      expect(members[_phone]!.mark!.service, 'WhatsApp');
      expect(members[bot]!.mark, isNull);
      await settings.close();
    },
  );

  test('nothing of it for a bridge that is not confirmed, or gone', () async {
    await start({
      _group: world.room(
        _group,
        others: [bot, _lid, _phone],
        marks: [markBy(bot, type: 'default')],
        name: null,
      ),
    }, isConfirmed: false);
    final chat = await account.looks(_group, (_) => true);
    expect(chat.people, ['whatsappbot'], reason: 'somebody has chosen that');
    expect(chat.nameless, [const PersonMark('1234'), const PersonMark('0012')]);
    expectClean(chat);

    final bridge = await account.confirm();
    await account.looks(_group, (c) => c.people.first.startsWith('+49'));
    await (await account.bridgeRegistry()).remove(bridge.id);
    final again = await account.looks(_group, (c) => c.bridge == null);
    expect(again.nameless.map((mark) => mark.service), everyElement(isNull));
  });

  test('a stranger gets nothing of it, whatever they are called', () async {
    world.called.addAll({
      _lid: 'Lena (WA)',
      _abroadLid: 'Lena (WA)',
      mallory: '+49 171 3920012',
    });
    await start({
      _group: world.room(
        _group,
        others: [bot, _lid, _abroadLid, mallory],
        marks: [markBy(bot, type: 'default')],
        timeline: [
          called(_abroadLid, 'Lena (WA)'),
          text('Hi', sender: _abroadLid),
          called(mallory, '+49 171 3920012'),
          text('Hi', sender: mallory),
          called(_lid, 'Lena (WA)'),
          text('Hi', sender: _lid),
        ],
      ),
    });
    await account.looks(_group, (chat) => chat.bridge != null);
    final timeline = await account.openTimeline(_group);
    final state = await timeline.shows((s) => s.messages.length == 3);
    final by = {for (final m in state.messages) m.senderId: m.sender};
    expect((by[_lid]!.name, by[_lid]!.mark!.service), ('Lena', 'WhatsApp'));
    expect(by[_abroadLid]!.name, 'Lena (WA)');
    expect(by[_abroadLid]!.mark, const PersonMark('1234'));
    expect(by[mallory]!.name, '“+49 171 3920012”');
    expect(by[mallory]!.mark, isNull);
    await timeline.close();
  });

  test('the user is not told apart from themself at the service', () async {
    await start({
      _group: world.room(
        _group,
        others: [bot, self, lena],
        marks: [markBy(bot, type: 'default')],
        timeline: [
          called(userId, 'Alice'),
          called(self, 'Alice (WA)'),
          text('from the phone', sender: self),
          text('from here'),
        ],
      ),
    });
    await account.looks(
      _group,
      (chat) => chat.bridge?.people.isNotEmpty ?? false,
    );
    final timeline = await account.openTimeline(_group);
    Message ofSelf(TimelineState s) =>
        s.messages.firstWhere((m) => m.senderId == self);
    var state = await timeline.shows((s) => s.messages.length == 2);
    expect(ofSelf(state).isNameShared, isTrue, reason: 'nobody has said so');
    await account.setOwnAtService(_group, self, isOwn: true);
    state = await timeline.shows((s) => !ofSelf(s).isNameShared);
    expect(ofSelf(state).senderName, 'Alice');
    await timeline.close();
  });

  /// Who is told apart by more than the name, of those who have written.
  Future<Set<String>> toldApart(
    List<Map<String, Object?>> people, {
    bool isConfirmed = true,
  }) async {
    final ids = [for (final one in people) one['state_key']! as String];
    final left = <String>[];
    for (final one in people) {
      final content = one['content']! as Map<String, Object?>;
      final id = one['state_key']! as String;
      world.called[id] = content['displayname']! as String;
      if (content['membership'] == 'leave') left.add(id);
    }
    await start({
      _group: world.room(
        _group,
        others: [bot, ...ids.where((id) => !left.contains(id))],
        former: left,
        marks: [markBy(bot, type: 'default')],
        timeline: [
          ...people,
          for (final id in ids) text('from $id', sender: id),
        ],
      ),
    }, isConfirmed: isConfirmed);
    if (isConfirmed) {
      await account.looks(
        _group,
        (chat) => chat.bridge?.people.isNotEmpty ?? false,
      );
    }
    final timeline = await account.openTimeline(_group);
    final state = await timeline.shows((s) => s.messages.length == ids.length);
    await timeline.close();
    return {
      for (final message in state.messages)
        if (message.isNameShared) message.senderId,
    };
  }

  Map<String, Object?> gone(String id, String name) => event(
    'm.room.member',
    {'membership': 'leave', 'displayname': name},
    sender: id,
    stateKey: id,
  );

  test('the number that somebody had before is not another person', () async {
    expect(
      await toldApart([gone(_phone, 'Lena (WA)'), called(_lid, 'Lena (WA)')]),
      isEmpty,
    );
  });

  test('two who are there are told apart, whatever their IDs', () async {
    expect(
      await toldApart([
        gone(_phone, 'Lena (WA)'),
        called(_lid, 'Lena (WA)'),
        called(_lidToo, 'Lena (WA)'),
      ]),
      {_phone, _lid, _lidToo},
    );
  });

  test('a number that is still there is another person', () async {
    expect(
      await toldApart([called(_phone, 'Lena (WA)'), called(_lid, 'Lena (WA)')]),
      {_phone, _lid},
    );
  });

  test('two numbers that have left are two people', () async {
    const other = '@whatsapp_491713920013:example.test';
    expect(
      await toldApart([
        gone(_phone, 'Lena (WA)'),
        gone(other, 'Lena (WA)'),
        called(_lid, 'Mia (WA)'),
      ]),
      {_phone, other},
    );
  });

  test('without a yes to the bridge whoever has left counts', () async {
    expect(
      await toldApart([
        gone(_phone, 'Lena (WA)'),
        called(_lid, 'Lena (WA)'),
      ], isConfirmed: false),
      {_phone, _lid},
    );
  });

  test('who has written last is asked for with one question for all', () async {
    final rooms = [for (var i = 0; i < 12; i++) '!$i:example.test'];
    await start({
      for (final (i, id) in rooms.indexed)
        id: world.room(
          id,
          others: ['@writer$i:example.test', _lid],
          marks: const [],
          name: 'Room $i',
          timeline: [
            text('Hi', sender: i.isEven ? _lid : '@writer$i:example.test'),
          ],
        ),
    }, isConfirmed: false);
    for (final (i, id) in rooms.indexed) {
      server.latecomers[id] = [
        called(_lid, 'Lena'),
        called('@writer$i:example.test', 'Writer $i'),
      ];
    }
    for (final (i, id) in rooms.indexed) {
      final chat = await account.looks(
        id,
        (c) => c.lastMessage?.senderName == (i.isEven ? 'Lena' : 'Writer $i'),
      );
      expectClean(chat);
    }
    expect(server.writersAsked, hasLength(1));
    expect(server.writersAsked.single.rooms, unorderedEquals(rooms));
    // Of somebody known nobody asks again.
    world.happens(rooms.first, events: [text('Again', sender: _lid)]);
    await account.looks(
      rooms.first,
      (c) => (c.lastMessage?.content as TextContent?)?.text == 'Again',
    );
    expect(server.writersAsked, hasLength(1));
  });

  test(
    'a search, a found person and an invitation say the same name',
    () async {
      server.overrides['/user_directory/search'] = (_) => (
        200,
        {
          'results': [
            {'user_id': _lid, 'display_name': 'Lena (WA)'},
            {'user_id': _lidToo, 'display_name': 'whatsapp_lid-55500061234'},
            {'user_id': _abroadLid, 'display_name': 'Lena (WA)'},
          ],
        },
      );
      await start({
        _dm: world.room(
          _dm,
          others: [bot, _lid],
          timeline: [
            called(_lid, 'Lena (WA)'),
            text('needle', sender: _lid),
          ],
        ),
      });
      await account.looks(_dm, (chat) => chat.isDirect);
      final found = await account.directory.findPeople('Lena');
      expect(found.map((f) => f.person.name), ['Lena', '', 'Lena (WA)']);
      expect(found.map((f) => f.person.mark!.service), [
        'WhatsApp',
        'WhatsApp',
        null,
      ]);

      await storage.isIndexed(account);
      final page = await account.search.find(SearchQuery('needle'));
      expect(page.hits.single.sender.name, 'Lena');
      expect(page.hits.single.sender.mark!.service, 'WhatsApp');
    },
  );

  test('whom a text names is called as everywhere', () async {
    world.called[_lid] = 'Lena (WA)';
    Map<String, Object?> naming(String body, List<Object?> ids) =>
        event('m.room.message', {
          'msgtype': 'm.text',
          'body': body,
          'm.mentions': {'user_ids': ids},
        }, sender: _lid);
    await start({
      _group: world.room(
        _group,
        others: [bot, _lid, _lidToo],
        marks: [markBy(bot, type: 'default')],
        timeline: [
          naming('Ask Lena (WA) or $_lidToo', [_lid, _lidToo, 7]),
          naming('Lena (WA) is not named here', const []),
        ],
      ),
    });
    await account.looks(
      _group,
      (chat) => chat.bridge?.people.isNotEmpty ?? false,
    );
    final timeline = await account.openTimeline(_group);
    final state = await timeline.shows((s) => s.messages.length == 2);
    expect(
      [for (final m in state.messages) (m.content as TextContent).text],
      ['Lena (WA) is not named here', 'Ask Lena or @…1234'],
    );
    await timeline.close();
  });

  test('also in a caption, a poll and a place, and never in a link', () async {
    world.called[_lid] = 'Lena (WA)';
    final named = {
      'm.mentions': {
        'user_ids': [_lid],
      },
    };
    const text = 'org.matrix.msc1767.text';
    const point = 'geo:52.5,13.4';
    await start({
      _group: world.room(
        _group,
        others: [bot, _lid, _lidToo],
        marks: [markBy(bot, type: 'default')],
        timeline: [
          event('m.room.message', {
            'msgtype': 'm.image',
            'filename': 'a.png',
            'body': 'With Lena (WA)',
            'url': 'mxc://example.test/a',
            ...named,
          }, sender: _lidToo),
          event('org.matrix.msc3381.poll.start', {
            'org.matrix.msc3381.poll.start': {
              'question': {text: 'Does Lena (WA) come?'},
              'answers': [
                {'id': 'a', text: 'Only Lena (WA)'},
              ],
            },
            ...named,
          }, sender: _lidToo),
          event('m.room.message', {
            'msgtype': 'm.location',
            'body': 'Location',
            'geo_uri': point,
            'org.matrix.msc3488.location': {
              'uri': point,
              'description': 'At Lena (WA)',
            },
            ...named,
          }, sender: _lidToo),
          event('m.room.message', {
            'msgtype': 'm.text',
            'body': 'https://matrix.to/#/$_lid is $_lid',
            ...named,
          }, sender: _lidToo),
        ],
      ),
    });
    await account.looks(
      _group,
      (chat) => chat.bridge?.people.isNotEmpty ?? false,
    );
    final timeline = await account.openTimeline(_group);
    final state = await timeline.shows((s) => s.messages.length == 4);
    final [link, place, poll, picture] = [
      for (final message in state.messages) message.content,
    ];
    expect((picture as AttachmentContent).caption, 'With Lena');
    expect((poll as PollContent).question, 'Does Lena come?');
    expect(poll.options.single.text, 'Only Lena');
    expect((place as PlaceContent).description, 'At Lena');
    expect((link as TextContent).text, 'https://matrix.to/#/$_lid is Lena');
    await timeline.close();
  });

  test('a stranger with a number for a name does not look like one', () async {
    const stranger = '!stranger:example.test';
    const named = '!named:example.test';
    world.called[mallory] = '+49 171 3920012';
    await start({
      stranger: world.room(
        stranger,
        others: [mallory],
        marks: const [],
        name: null,
        creator: mallory,
        timeline: [called(mallory, '+49 171 3920012')],
      ),
      named: world.room(
        named,
        others: [mallory],
        marks: const [],
        name: '+49 171 3920012',
        creator: mallory,
      ),
    });
    server.push({
      'account_data': {
        'events': [
          {
            'type': 'm.direct',
            'content': {
              mallory: [stranger, named],
            },
          },
        ],
      },
    });
    final one = await account.looks(stranger, (chat) => chat.isDirect);
    expect(one.people, ['“+49 171 3920012”']);
    final other = await account.looks(named, (chat) => chat.isDirect);
    expect(other.name, '“+49 171 3920012”');
  });

  test('a server that refuses is not asked for writers all the time', () async {
    var asked = 0;
    server.overrides['/user/'] = (call) {
      if (!'${call.body}'.contains('senders')) return null;
      asked++;
      return (400, {'errcode': 'M_UNKNOWN'});
    };
    await start({
      _group: world.room(
        _group,
        others: [_lid],
        marks: const [],
        timeline: [text('0', sender: _lid)],
      ),
    }, isConfirmed: false);
    for (var i = 1; i < 12; i++) {
      world.happens(_group, events: [text('$i', sender: _lid)]);
      await account.looks(
        _group,
        (c) => (c.lastMessage?.content as TextContent?)?.text == '$i',
      );
    }
    expect(asked, inInclusiveRange(1, 2));
  });

  test('a yes to a bridge reads only its own chats again, in parts', () async {
    String own(int i) => '!own$i:example.test';
    String other(int i) => '!other$i:example.test';
    String ghost(int i) => '@whatsapp_lid-9182736455$i:example.test';
    Map<String, Object?> chatWith(String id, String who, {bool isOwn = true}) {
      world.called[who] = 'Lena (WA)';
      return world.room(
        id,
        others: [if (isOwn) bot, who],
        marks: isOwn ? null : const [],
        isEncrypted: true,
        timeline: [
          called(who, 'Lena (WA)'),
          text('Hello', sender: who),
        ],
      );
    }

    final told = <List<String>>[];
    final listening = account.news.listen(
      (all) => told.add([for (final one in all.chats) one.chat.id]),
    );
    addTearDown(listening.cancel);
    await start({
      for (var i = 10; i < 60; i++) own(i): chatWith(own(i), ghost(i)),
      for (var i = 10; i < 20; i++)
        other(i): chatWith(other(i), '@p$i:example.test', isOwn: false),
    }, isConfirmed: false);
    await account.looks(other(19), (chat) => chat.lastMessage != null);
    await account.looks(own(59), (chat) => chat.lastMessage != null);
    // All of them are read once after the first sync, however long that takes.
    await comes(
      'the first look at all chats',
      () => told.any((ids) => ids.contains(other(19))),
    );
    await comesToRest(() => told.length);
    told.clear();
    await account.confirm();
    for (var i = 10; i < 60; i++) {
      await account.looks(
        own(i),
        (chat) => chat.lastMessage?.senderName == 'Lena',
      );
    }
    expect(told.expand((ids) => ids), isNot(contains(startsWith('!other'))));
    expect(told.map((ids) => ids.length), everyElement(lessThanOrEqualTo(20)));
  });

  test(
    'a yes to a bridge changes what was read before, beside another',
    () async {
      world.called[_lid] = 'Lena (WA)';
      await start({
        _dm: world.room(
          _dm,
          others: [bot, _lid],
          name: null,
          // The list has looked into it, because the server cannot count there.
          isEncrypted: true,
          timeline: [
            called(_lid, 'Lena (WA)'),
            text('Hello', sender: _lid),
          ],
        ),
      }, isConfirmed: false);
      await account.confirm(
        bot: '@signalbot:example.test',
        service: const ServiceId('signal'),
      );
      Future<void> isCalled(String name) =>
          account.looks(_dm, (chat) => chat.lastMessage?.senderName == name);
      server.overrides['/user_directory/search'] = (_) => (
        200,
        {
          'results': [
            {'user_id': _lid, 'display_name': 'Lena (WA)'},
          ],
        },
      );
      Future<String> found() async =>
          (await account.directory.findPeople('Lena')).single.person.name;
      await isCalled('Lena (WA)');
      expect(await found(), 'Lena (WA)');
      final bridge = await account.confirm();
      expect(await found(), 'Lena');
      await isCalled('Lena');
      await (await account.bridgeRegistry()).remove(bridge.id);
      await isCalled('Lena (WA)');
      expect(await found(), 'Lena (WA)');
    },
  );

  test('a number is known from the bridge alone, also after a start', () async {
    const signalBot = '@signalbot:example.test';
    const person = '@signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9:example.test';
    Map<String, Object?> topic(String sender, String number) => event(
      'm.room.topic',
      {'topic': 'Signal private chat with $number'},
      sender: sender,
      stateKey: '',
    );
    List<Map<String, Object?>> marks(String by, String number) => [
      markBy(signalBot, names: signalBot, protocol: 'signal', key: 's'),
      topic(by, number),
    ];
    const forged = '!forged:example.test';
    const lid = '!lid:example.test';
    await start({
      _dm: world.room(_dm, others: [bot, _phone], name: null),
      lid: world.room(lid, others: [bot, _lid], name: null),
      _group: world.room(
        _group,
        others: [signalBot, person],
        creator: signalBot,
        marks: marks(signalBot, '+4915550100200'),
      ),
      forged: world.room(
        forged,
        others: [signalBot, person.replaceFirst('0a', '0b')],
        creator: signalBot,
        marks: marks(person, '+4915550100200'),
      ),
    });
    expect(account.chat(_group)!.number, isNull, reason: 'no yes yet');
    await account.confirm(bot: signalBot, service: const ServiceId('signal'));
    Future<void> check() async {
      await account.looks(_group, (chat) => chat.number == '+4915550100200');
      final whatsApp = await account.looks(_dm, (chat) => chat.number != null);
      expect(whatsApp.number, '+491713920012');
      expect(account.chat(forged)!.isDirect, isTrue);
      expect(account.chat(forged)!.number, isNull);
      expect(account.chat(lid)!.isDirect, isTrue);
      expect(account.chat(lid)!.number, isNull);
    }

    await check();
    await account.close();
    account = await storage.openAccount(
      httpClient: server,
      loadProfiles: () async => profiles,
    );
    await check();
  });

  test('the own number at a service is known from the bridge too', () async {
    const own = '@whatsapp_4915550100900:example.test';
    await start({
      _dm: world.room(_dm, others: [bot, _phone, own], name: null),
    });
    await account.looks(_dm, (chat) => chat.bridge != null);
    expect(account.chat(_dm)!.bridge!.ownNumber, isNull);
    await account.setOwnAtService(_dm, own, isOwn: true);
    final chat = await account.looks(_dm, (chat) => chat.isDirect);
    expect(chat.bridge!.ownNumber, '+4915550100900');
    expect(chat.number, '+491713920012');
  });

  test('the number of a friend is never the own one', () async {
    const signalBot = '@signalbot:example.test';
    const person = '@signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9:example.test';
    const own = '@signal_1a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9:example.test';
    await start({
      _dm: world.room(
        _dm,
        others: [signalBot, person, own],
        creator: signalBot,
        marks: [
          markBy(signalBot, names: signalBot, protocol: 'signal', key: 's'),
          event(
            'm.room.topic',
            {'topic': 'Signal private chat with +4915550100200'},
            sender: signalBot,
            stateKey: '',
          ),
        ],
      ),
    });
    await account.confirm(bot: signalBot, service: const ServiceId('signal'));
    await account.looks(_dm, (chat) => chat.bridge != null);
    await account.setOwnAtService(_dm, own, isOwn: true);
    final chat = await account.looks(_dm, (chat) => chat.isDirect);
    // The bridge names the number of the friend in the topic, and none of ours.
    expect((chat.contactId, chat.number), (person, '+4915550100200'));
    expect(chat.bridge!.own, {own});
    expect(chat.bridge!.ownNumber, isNull);
  });
}
