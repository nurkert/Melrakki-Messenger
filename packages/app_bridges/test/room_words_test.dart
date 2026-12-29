// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

final _bot = here('whatsappbot');
final _lena = here('whatsapp_4915550101');
final _mallory = here('mallory');
const _type = 'com.beeper.room_features';

/// As a bridge writes it.
const _said = <String, Object?>{
  'id': 'invented',
  'reaction': 2,
  'reaction_count': 1,
  'allowed_reactions': ['👍', '❤️'],
  'reply': 2,
  'thread': 1,
  'edit': 2,
  'edit_max_age': 900,
  'edit_max_count': 5,
  'delete': 2,
  'delete_max_age': 172800,
  'poll': 2,
  'poll_max_options': 12,
  'poll_option_max_length': 100,
  'poll_multiple_choice_only': true,
  'location_message': -1,
  'max_text_length': 4096,
  'typing_notifications': true,
  'formatting': {'bold': 2, 'headers': -1, 'user_link': 1},
  'disappearing_timer': {
    'types': ['after_send'],
    'timers': [86400000, -1, 'x', 604800000],
  },
  'state': {
    'm.room.name': {'level': 2},
    'm.room.topic': {'level': 0},
  },
  'member_actions': {'invite': 2, 'kick': -2},
  'file': {
    'm.image': {
      'mime_types': {'image/jpeg': 2, 'image/HEIC': -2},
      'caption': 2,
      'max_caption_length': 1024,
      'max_size': 10485760,
    },
    'org.matrix.msc3245.voice': {
      'mime_types': {'audio/ogg': 1},
      'max_duration': 60,
    },
  },
};

void main() {
  late InventedServer server;
  late BridgeRegistry registry;
  late ConfirmedBridge bridge;
  late RoomReader reader;

  Future<ConfirmedBridge> confirm(String name, ServiceId service) async {
    server.add(name);
    final one = await BridgeSearch(
      server,
      ProfileBook.read(bundledProfiles()),
      registry,
    ).typed(here(name), service);
    return registry.confirm(one!, accepted: one.warnings);
  }

  setUp(() async {
    server = InventedServer();
    registry = await BridgeRegistry.open(
      server,
      MemoryRecords(),
      ProfileBook.read(bundledProfiles()),
    );
    bridge = await confirm('whatsappbot', whatsapp);
    reader = RoomReader(registry);
  });

  RoomWord word(
    Map<Object?, Object?> content, {
    String? by,
    String? key = 'x',
    String type = _type,
  }) =>
      RoomWord(type: type, sender: by ?? _bot, content: content, stateKey: key);
  ChatAbilities read(List<RoomWord> words, {bool isDirect = true}) =>
      reader.abilitiesIn(bridge, words, isDirect: isDirect);

  group('how the user stands with somebody there', () {
    RoomWord mark(Map<String, Object?> channel, {String? by, String? key}) =>
        word(
          {'bridgebot': _bot, 'channel': channel},
          by: by,
          key: key ?? 'x',
          type: 'm.bridge',
        );
    const blocked = {'com.beeper.user_blocked': true};
    const asks = {'com.beeper.message_request': true};
    const features = {
      'block_user': true,
      'message_request': {'accept_with_button': 2},
    };

    test('is what the bridge says of this chat', () {
      expect(
        read([mark(const {}), word(features)]).standing,
        const StandingThere(canBlock: true, canUnblock: true),
      );
      expect(
        read([
          mark(blocked),
          word({...features, 'no_unblock': true}),
        ]).standing,
        const StandingThere(canBlock: true, isBlocked: true),
      );
      expect(
        read([mark(asks), word(features)]).standing,
        const StandingThere(
          canBlock: true,
          canUnblock: true,
          isRequest: true,
          canAccept: true,
        ),
      );
      expect(
        read([
          mark(asks),
          word({
            'message_request': {'accept_with_message': 2},
          }),
        ]).standing,
        const StandingThere(isRequest: true),
      );
    });

    test('nobody is blocked in a group', () {
      expect(
        read([mark(blocked), word(features)], isDirect: false).standing,
        StandingThere.unsaid,
      );
    });

    test('nobody but the bot says any of it', () {
      const other = '@whatsapp_1:example.test';
      expect(
        read([
          mark({...blocked, ...asks}, by: other),
          word(features, by: other),
        ]).standing,
        StandingThere.unsaid,
      );
      // Not of another chat that the same bridge once made of this room.
      expect(
        read([mark(const {}), word(features, key: 'y')]).standing,
        StandingThere.unsaid,
      );
      expect(read([word(features)]).standing, StandingThere.unsaid);
      expect(read([mark(const {})]).standing, StandingThere.unsaid);
    });
  });

  test('all that a bridge states is understood', () {
    final abilities = read([word(_said)]);
    expect(abilities.source, AbilitySource.bridge);
    expect(abilities.service, 'WhatsApp');
    expect(abilities.note, isNull);
    expect(abilities.mostReactions, 1);
    expect(abilities.takesReaction('❤'), isTrue);
    expect(abilities.takesReaction('👍'), isTrue);
    expect(abilities.takesReaction('🎉'), isFalse);
    expect(abilities.thread, Support.partly);
    expect(abilities.editsFor, const Duration(minutes: 15));
    expect(abilities.mostEdits, 5);
    expect(abilities.deletesFor, const Duration(days: 2));
    expect(abilities.poll.start, Support.fully);
    expect(abilities.poll.end, Support.replaced, reason: 'left out is 0');
    expect(abilities.poll.most, 12);
    expect(abilities.poll.longest, 100);
    expect(abilities.poll.isAlwaysSeveral, isTrue);
    expect(abilities.place, Support.lost);
    expect(abilities.longestText, 4096);
    expect(abilities.formatting, {
      'bold': Support.fully,
      'headers': Support.lost,
      'user_link': Support.partly,
    });
    expect(abilities.mention, Support.partly);
    expect(abilities.showsTyping, isTrue);
    expect(abilities.showsReading, isFalse);
    expect(abilities.timers, const [Duration(days: 1), Duration(days: 7)]);
    expect(abilities.changes, {GroupChange.name, GroupChange.invite});
    final picture = abilities.files![FileUse.picture]!;
    expect(picture.supportOf('image/heic'), Support.refused);
    expect(picture.supportOf('image/gif'), Support.refused);
    expect(picture.largest, 10485760);
    expect(picture.longestCaption, 1024);
    expect(
      abilities.files![FileUse.voice]!.longest,
      const Duration(minutes: 1),
    );
    expect(abilities.files, isNot(contains(FileUse.file)));
  });

  test('every name of a voice message means the same', () {
    for (final name in [
      'm.voice',
      'org.matrix.msc3245.voice',
      'org.matrix.msc3245.voice.v2',
    ]) {
      final abilities = read([
        word({
          'file': {
            name: {
              'mime_types': {'audio/ogg': 2},
            },
          },
        }),
      ]);
      expect(abilities.files!.keys, [FileUse.voice], reason: name);
    }
  });

  group('nobody else is believed', () {
    test('neither a stranger nor a person of the bridge', () async {
      final signal = await confirm('signalbot', const ServiceId('signal'));
      final silent = read([]);
      for (final by in [_mallory, _lena, signal.bot, server.account, '']) {
        expect(read([word(_said, by: by)]), silent, reason: by);
      }
      // Beside the real one, in any order.
      const lie = {'reaction': -2, 'edit': -2, 'max_text_length': 100};
      final real = read([word(_said)]);
      expect(read([word(lie, by: _mallory), word(_said)]), real);
      expect(read([word(_said), word(lie, by: _mallory)]), real);
      expect(
        read([
          word(lie, by: _mallory, key: 'y'),
          word(const {'bridgebot': 'x'}, by: _mallory, type: 'm.bridge'),
          word(_said),
        ]),
        real,
      );
    });

    test('nor a message that has the type of a state', () {
      expect(read([word(_said, key: null)]), read([]));
    });

    test('nor a bridge that has stopped', () async {
      await registry.remove(bridge.id);
      expect(reader.said(bridge, word(_said), (_) => true), isNull);
    });
  });

  test('the word beside the mark counts, not one of an older bridge', () {
    final mark = word(const {'bridgebot': 'x'}, type: 'm.bridge', key: 'new');
    final old = word(const {'edit': 0, 'poll': 0}, key: 'old');
    final now = word(_said, key: 'new');
    final wanted = read([now]);
    expect(read([mark, old, now]), wanted);
    expect(read([mark, now, old]), wanted);
    expect(read([now, old, mark]), wanted);
  });

  group('where the bridge says nothing', () {
    test('the table of the service counts, and says that it is ours', () {
      for (final silent in <List<RoomWord>>[
        [],
        [word(const {})],
        [
          word(const {'id': 'x', 'other': 2}),
        ],
        [
          word(const {'edit': null}),
        ],
      ]) {
        final abilities = read(silent);
        expect(abilities.source, AbilitySource.known);
        expect(abilities.note, contains('2026-12-28'));
        expect(abilities.editsFor, const Duration(minutes: 15));
        expect(abilities.poll.works, isTrue);
        expect(abilities.poll.end.works, isFalse);
        expect(abilities.thread.works, isFalse);
        expect(abilities.changes, isEmpty);
      }
      expect(read([], isDirect: false).changes, {
        GroupChange.name,
        GroupChange.picture,
        GroupChange.topic,
        GroupChange.invite,
        GroupChange.remove,
      });
    });

    test('nothing is known of any other service: only threads go', () async {
      final book = ProfileBook.read({
        'x.json': jsonEncode({
          'schema': 1,
          'id': 'x',
          'service': {'id': 'whatsapp', 'name': 'WhatsApp'},
          'prefix': {'default': '!x'},
        }),
      });
      final other = await BridgeRegistry.open(server, MemoryRecords(), book);
      final one = await BridgeSearch(server, book, other).typed(_bot, whatsapp);
      final bridge = await other.confirm(one!, accepted: {...one.warnings});
      expect(
        RoomReader(other).abilitiesIn(bridge, [], isDirect: true),
        const ChatAbilities(
          source: AbilitySource.unsaid,
          service: 'WhatsApp',
          thread: Support.refused,
        ),
      );
    });
  });

  test('a word that makes no sense leaves what is known', () {
    final abilities = read([
      word({
        'edit': '2',
        'edit_max_age': -5,
        'delete': true,
        'delete_max_age': 1.5,
        'reaction': 2,
        'reaction_count': 'one',
        'allowed_reactions': 'none',
        'max_text_length': 1,
        'poll': double.nan,
        'poll_max_options': 1,
        'location_message': double.infinity,
        'file': 7,
        'formatting': [1],
        'disappearing_timer': 'soon',
        'state': 1,
        'member_actions': false,
      }),
    ]);
    final known = read([]);
    expect(abilities.source, AbilitySource.bridge);
    expect(abilities.edit, known.edit);
    expect(abilities.editsFor, known.editsFor);
    expect(abilities.delete, known.delete);
    expect(abilities.deletesFor, known.deletesFor);
    expect(abilities.mostReactions, known.mostReactions);
    expect(abilities.symbols, isNull);
    expect(abilities.longestText, known.longestText);
    expect(abilities.poll.start, known.poll.start);
    expect(abilities.poll.mostOptions, known.poll.mostOptions);
    expect(abilities.place, known.place);
    expect(abilities.files, known.files);
    expect(abilities.formatting, known.formatting);
    expect(abilities.changes, known.changes);
  });

  test('absurd limits are none', () {
    final abilities = read([
      word({
        'edit': 9000,
        'edit_max_age': 9000000000000000000,
        'edit_max_count': 0,
        'max_text_length': 1 << 60,
        'poll': -9000,
        'poll_max_options': 0,
        'file': {
          'm.file': {
            'mime_types': {'*/*': 2},
            'max_size': 1,
            'max_caption_length': 0,
            'max_duration': -1,
          },
        },
      }),
    ]);
    expect(abilities.edit, Support.fully, reason: 'as known');
    expect(abilities.editsFor, const Duration(minutes: 15), reason: 'as known');
    expect(abilities.mostEdits, isNull);
    expect(abilities.longestText, 65536, reason: 'as known');
    expect(abilities.poll.start, Support.fully, reason: 'as known');
    expect(abilities.poll.mostOptions, isNull);
    final file = abilities.files![FileUse.file]!;
    expect(
      file,
      const FileRule(types: {'*/*': Support.fully}, caption: Support.replaced),
    );
  });

  test('thousands of entries are cut', () {
    final many = {for (var i = 0; i < 20000; i++) 'x-y/$i': 2, 'x' * 5000: 2};
    final watch = Stopwatch()..start();
    final abilities = read([
      for (var i = 0; i < 1000; i++) word(_said, by: _mallory, key: '$i'),
      word({
        'reaction': 2,
        'allowed_reactions': [for (var i = 0; i < 20000; i++) '👍$i', 7, null],
        'formatting': many,
        'file': {
          for (final kind in ['m.image', 'm.file', 'm.video'])
            kind: {'mime_types': many},
        },
        'disappearing_timer': {
          'timers': [for (var i = 1; i < 20000; i++) i],
        },
      }),
    ]);
    expect(abilities.formatting.length, lessThanOrEqualTo(200));
    expect(abilities.symbols!.length, lessThanOrEqualTo(500));
    expect(abilities.timers!.length, lessThanOrEqualTo(100));
    for (final rule in abilities.files!.values) {
      expect(rule.types.length, lessThanOrEqualTo(200));
    }
    printOnFailure('${watch.elapsed}');
  });

  test('nothing that anybody writes ends in an error', () {
    final random = Random(1);
    Object? junk(int depth) => switch (random.nextInt(depth > 3 ? 8 : 10)) {
      0 => null,
      1 => random.nextBool(),
      2 => random.nextInt(1 << 32) - (1 << 31),
      3 => random.nextDouble() * 1e300,
      4 => double.nan,
      5 => '\u202Ex' * random.nextInt(4),
      6 => -1,
      7 => 2,
      8 => [for (var i = random.nextInt(4); i > 0; i--) junk(depth + 1)],
      _ => {
        for (var i = random.nextInt(4); i > 0; i--)
          [..._said.keys, 'm.image', 'mime_types', 'max_size', 3][random
              .nextInt(_said.length + 4)]: junk(
            depth + 1,
          ),
      },
    };
    for (var round = 0; round < 5000; round++) {
      final content = <Object?, Object?>{
        for (final key in _said.keys)
          if (random.nextBool())
            key: random.nextInt(4) == 0 ? _said[key] : junk(0),
      };
      final abilities = read([word(content)], isDirect: random.nextBool());
      final now = DateTime(2026, 12, 28);
      abilities
        ..planFor(FileUse.voice, type: 'audio/ogg', size: 1, caption: 'x')
        ..excessOf('x' * 99);
      expect(abilities.excessOf('x' * 99), 0, reason: 'nobody is muted');
      expect(now, isNotNull);
      expect(RoomReader.unconfirmedIn([word(content)]), isNull);
    }
  });

  group('without a confirmed bridge', () {
    RoomWord mark(String by, {String type = 'm.bridge'}) =>
        word({'bridgebot': by}, by: by, type: type);

    test('a chat without a mark is a chat like any other', () {
      expect(RoomReader.unconfirmedIn([]), isNull);
      expect(RoomReader.unconfirmedIn([word(_said, by: _mallory)]), isNull);
      expect(
        RoomReader.unconfirmedIn([word(const {}, type: 'm.bridge')]),
        isNull,
        reason: 'taken off',
      );
    });

    test('nothing is believed but that threads arrive', () {
      for (final type in BridgeMark.types) {
        final bare = RoomReader.unconfirmedIn([mark(_mallory, type: type)])!;
        expect(
          bare,
          const ChatAbilities(
            source: AbilitySource.unsaid,
            thread: Support.refused,
          ),
        );
        final said = RoomReader.unconfirmedIn([
          mark(_mallory, type: type),
          word(_said, by: _mallory),
        ])!;
        expect(said, const ChatAbilities(source: AbilitySource.unsaid));
        expect(
          RoomReader.unconfirmedIn([
            mark(_mallory, type: type),
            word(_said, by: _lena),
          ]),
          bare,
          reason: 'somebody else than whoever wrote the mark',
        );
      }
    });
  });

  test('every service of the app has a table with its source', () {
    final book = ProfileBook.read(bundledProfiles());
    expect(book.problems, isEmpty);
    for (final profile in book.profiles) {
      if (profile.service == null) continue;
      final chats = profile.chats!;
      expect(chats.source, startsWith('github.com/mautrix/'));
      for (final isDirect in [true, false]) {
        final abilities = chats.abilitiesOf('X', isDirect: isDirect);
        expect(abilities.source, AbilitySource.known);
        expect(abilities.reaction.works, isTrue);
        expect(abilities.reaction, isNot(Support.unknown));
        expect(abilities.longestText, isNotNull);
        expect(abilities.changes, isNotNull);
        expect(
          abilities.planFor(FileUse.picture, type: 'image/jpeg').use,
          FileUse.picture,
          reason: profile.id,
        );
        expect(
          abilities.planFor(FileUse.voice, type: 'audio/ogg').barrier,
          isNull,
          reason: profile.id,
        );
      }
    }
  });

  test('a table keeps back nothing that works in some chats of a service', () {
    final book = ProfileBook.read(bundledProfiles());
    ChatAbilities of(String id, {required bool isDirect}) => book.profiles
        .firstWhere((profile) => profile.id == id)
        .chats!
        .abilitiesOf('X', isDirect: isDirect);
    // Only some ways to sign in to Instagram take these.
    final group = of('mautrix-instagram', isDirect: false);
    expect(group.poll.works, isTrue);
    expect(group.poll.isAlwaysSeveral, isTrue);
    for (final isDirect in [true, false]) {
      final plan = of(
        'mautrix-instagram',
        isDirect: isDirect,
      ).planFor(FileUse.file, type: 'application/pdf', caption: 'Look');
      expect(plan.barrier, isNull);
      expect(plan.isCaptionApart, isTrue);
    }
    // Small and large groups of Telegram differ.
    final telegram = of('mautrix-telegram', isDirect: false);
    expect(telegram.editsFor, isNull);
    expect(telegram.allows(GroupChange.remove), isTrue);
    expect(telegram.allows(GroupChange.ban), isTrue);
    expect(
      of('mautrix-telegram', isDirect: true).editsFor,
      const Duration(hours: 48),
    );
  });

  group('a table is refused', () {
    ProfileException? problem(Object? chats) => ProfileBook.read({
      'x.json': jsonEncode({
        'schema': 1,
        'id': 'x',
        'prefix': {'default': '!x'},
        'chats': chats,
      }),
    }).problems['x.json'];
    const about = {'source': 'us', 'readOn': '2026-12-28'};

    test('without a source or a day, or with words nobody knows', () {
      expect(problem({...about, 'all': <String, Object?>{}}), isNull);
      for (final bad in <Object?>[
        1,
        {'all': <String, Object?>{}},
        {'source': 'us'},
        {...about, 'readOn': 'today'},
        {...about, 'more': 1},
        for (final part in <Map<String, Object?>>[
          {'dance': 2},
          {'edit': 3},
          {'edit': '2'},
          {'edit_max_age': 0},
          {'read_receipts': 1},
          {'formatting': 2},
          {
            'formatting': {'bold': true},
          },
          {
            'file': {'m.image': 2},
          },
          {
            'file': {
              'm.image': {'max_size': 5},
            },
          },
          {
            'state': {'m.room.name': 2},
          },
          {
            'allowed_reactions': [1],
          },
        ])
          {...about, 'all': part},
      ]) {
        expect(problem(bad), isNotNull, reason: '$bad');
      }
    });
  });
}
