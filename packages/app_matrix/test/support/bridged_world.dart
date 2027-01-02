// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';

import 'fake_server.dart';
import 'storage.dart';

const bot = '@whatsappbot:example.test';
const lena = '@whatsapp_lid-1:example.test';
const ben = '@whatsapp_lid-2:example.test';

/// The user, at the service.
const self = '@whatsapp_lid-9:example.test';
const mallory = '@mallory:example.test';

/// Looks like one of the bridge, but is from another server.
const abroad = '@whatsapp_lid-1:elsewhere.test';
const whatsapp = ServiceId('whatsapp');

const names = {
  bot: 'WhatsApp bridge bot',
  lena: 'Lena',
  ben: 'Ben',
  self: 'Alice (WA)',
  mallory: 'Mallory',
  abroad: 'Lena',
};

String _profile(String id, String name) => jsonEncode({
  'schema': 1,
  'id': id,
  'service': {'id': id, 'name': name},
  'identify': {
    'bots': ['${id}bot'],
    'protocols': [id],
    'ghosts': '${id}_.+',
  },
  'prefix': {'default': '!x'},
  'actions': {
    'logout': {
      'send': 'logout {account}',
      'params': {
        'account': {'kind': 'account'},
      },
      'replies': [
        {'when': 'Logged out', 'then': 'done'},
      ],
    },
  },
  'replies': [
    {'when': 'Successfully logged in as (?P<name>.+)', 'then': 'done'},
    {'when': 'Login `.*` not found', 'then': 'fail', 'reason': 'notSignedIn'},
  ],
  'calls': [
    {
      'when': r'Incoming call\. Use the WhatsApp app to answer\.',
      'is': 'incoming',
      'plain': true,
    },
  ],
  'delivery': {
    'refused': '⚠️ Your message was not bridged: (?P<why>.*)',
    'unsure': '⚠️ Your message may not have been bridged: (?P<why>.*)',
    'trying': r'.*\. The bridge will retry for [0-9]+ seconds',
    'reasons': [
      {'when': 'no keys.*', 'is': 'noKeys'},
      {'when': 'too large', 'is': 'tooLarge'},
      {'when': 'not there', 'is': 'notThere'},
    ],
    'codes': {
      'com.beeper.undecryptable_event': 'noKeys',
      'com.beeper.unsupported_event': 'notSupported',
    },
  },
  'states': {
    'BAD_CREDENTIALS': 'signInAgain',
    'CONNECTED': 'connected',
    'TRANSIENT_DISCONNECT': 'interrupted',
  },
});

final book = ProfileBook.read({
  'whatsapp.json': _profile('whatsapp', 'WhatsApp'),
  'signal.json': _profile('signal', 'Signal'),
});

Future<ProfileBook> loadBook() async => book;

/// What a bridge writes into a room, or somebody who wants to be one.
Map<String, Object?> markBy(
  String sender, {
  String names = bot,
  String protocol = 'whatsapp',
  Object? type = 'dm',
  Object? older,
  String event_ = 'm.bridge',
  String key = 'example.test/whatsapp',
  String? account,
}) => event(
  event_,
  {
    'bridgebot': names,
    'protocol': {'id': protocol, 'displayname': 'WhatsApp'},
    'com.beeper.room_type.v2': ?type,
    'com.beeper.room_type': ?older,
    'channel': {'id': 'x', 'fi.mau.receiver': ?account},
  },
  sender: sender,
  stateKey: key,
);

/// Whom a room calls its service members.
Map<String, Object?> serviceBy(String sender, List<Object?> users) => event(
  'io.element.functional_members',
  {'service_members': users},
  sender: sender,
  stateKey: '',
);

Map<String, Object?> being(
  String id, [
  String membership = 'join',
  String? name,
]) => event(
  'm.room.member',
  {'membership': membership, 'displayname': ?name ?? names[id]},
  sender: id,
  stateKey: id,
);

/// Rooms as a server keeps them, which loads members late: in a sync it names
/// only those who write.
final class BridgedWorld {
  BridgedWorld(this.server) {
    server.overrides['/rooms/'] = membersOf;
    server.overrides['/user/'] = (call) {
      if (!call.path.endsWith('/filter')) return null;
      final room = call.body['room'] as Map<String, Object?>?;
      // A workplace device names its chats in every filter.
      final state = room?['state'] as Map?;
      // Whoever has written last is a question of its own.
      if (state?['types'] == null || state?['senders'] != null) return null;
      _asked = (room!['rooms']! as List).cast();
      return (200, {'filter_id': 'people'});
    };
    server.overrides['/sync'] = (call) async {
      if (call.url.queryParameters['filter'] != 'people') return null;
      questions.add(call);
      asked.add(_asked);
      if (!answers) return (500, {'errcode': 'M_UNKNOWN'});
      final ids = _asked;
      await holdsMany;
      return (
        200,
        {
          'next_batch': 'aside',
          'rooms': {
            'join': {
              for (final id in ids)
                id: {
                  'state': {'events': _members(id)},
                  'timeline': {'events': <Object?>[], 'limited': true},
                },
            },
          },
        },
      );
    };
  }

  /// Answers who is in a room, and nothing else.
  Future<(int, Object)?> membersOf(Call call) async {
    if (!call.path.endsWith('/members')) return null;
    questions.add(call);
    if (!answers) return (500, {'errcode': 'M_UNKNOWN'});
    // As it is at the time of the question.
    final now = _members(Uri.decodeComponent(call.path.split('/')[2]));
    await holds;
    return (200, {'chunk': now});
  }

  final FakeServer server;
  final people = <String, Map<String, String>>{};
  var _asked = const <String>[];

  /// The questions about who is in a room.
  final questions = <Call>[];

  /// The answers about single rooms are held back until then.
  Future<void>? holds;

  /// The same for the answers about many rooms.
  Future<void>? holdsMany;

  /// Of which rooms it was asked at once.
  final asked = <List<String>>[];

  /// Whether it answers them.
  var answers = true;

  List<Map<String, Object?>> _members(String id) => [
    for (final MapEntry(key: user, value: membership) in people[id]!.entries)
      being(user, membership, called[user]),
  ];

  /// How people are called now, where that is not in [names].
  final called = <String, String>{};

  Map<String, Object?> _summary(String id, {required bool isNamed}) {
    int count(String membership) =>
        people[id]!.values.where((value) => value == membership).length;
    return {
      'm.joined_member_count': count('join'),
      'm.invited_member_count': count('invite'),
      if (!isNamed)
        'm.heroes': [
          for (final MapEntry(key: user, value: membership)
              in people[id]!.entries)
            if (user != userId && const {'join', 'invite'}.contains(membership))
              user,
        ].take(5).toList(),
    };
  }

  /// What the first sync says of a room with [others].
  Map<String, Object?> room(
    String id, {
    List<String> others = const [bot, lena],
    List<String> former = const [],
    List<Map<String, Object?>>? marks,
    List<Map<String, Object?>> timeline = const [],
    String? name = 'Lena',
    String creator = bot,
    bool isEncrypted = false,
  }) {
    people[id] = {
      userId: 'join',
      for (final other in others) other: 'join',
      for (final other in former) other: 'leave',
    };
    return {
      'summary': _summary(id, isNamed: name != null),
      'state': {
        'events': [
          event(
            'm.room.create',
            {'room_version': '10'},
            sender: creator,
            stateKey: '',
          ),
          being(userId),
          if (name != null)
            event('m.room.name', {'name': name}, sender: bot, stateKey: ''),
          if (isEncrypted) encryption(),
          ...marks ?? [markBy(bot)],
        ],
      },
      'timeline': {'events': timeline, 'limited': true, 'prev_batch': 'before'},
    };
  }

  void push(Map<String, Map<String, Object?>> rooms) => server.push({
    'rooms': {'join': rooms},
  });

  /// Something happens in [id]. With [hasGap] the sync says nothing of who
  /// came and went meanwhile, as [changes] did.
  void happens(
    String id, {
    Map<String, String> changes = const {},
    List<Map<String, Object?>> events = const [],
    bool hasGap = false,
    bool isNamed = true,
  }) {
    people[id]!.addAll(changes);
    push({
      id: {
        if (changes.isNotEmpty) 'summary': _summary(id, isNamed: isNamed),
        'timeline': {
          'events': [
            if (!hasGap)
              for (final MapEntry(key: user, value: membership)
                  in changes.entries)
                being(user, membership),
            ...events,
          ],
          'limited': hasGap,
          'prev_batch': 'gap',
        },
      },
    });
  }
}

extension BridgedAccount on MatrixAccount {
  Chat? chat(String id) => chats.where((chat) => chat.id == id).firstOrNull;

  Chat? botChat(String id) =>
      chatsWithBots.where((chat) => chat.id == id).firstOrNull;

  /// Waits until the chat [id] of the list is as [test] wants it.
  Future<Chat> looks(String id, bool Function(Chat chat) test) async =>
      (await until<Object?>(
            chatUpdates.map((_) => chat(id)),
            () => chat(id),
            (chat) => chat is Chat && test(chat),
          ))!
          as Chat;

  /// The bridge of [bot], as if the user had said yes to it.
  Future<ConfirmedBridge> confirm({
    String bot = bot,
    ServiceId service = whatsapp,
  }) async {
    final registry = await bridgeRegistry();
    final one = await BridgeSearch(bridges, book, registry).typed(bot, service);
    return registry.confirm(one!, accepted: one.warnings);
  }
}
