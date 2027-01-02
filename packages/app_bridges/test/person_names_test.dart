// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

/// The forms of an ID that the seven programs make. All numbers of telephones
/// are from ranges that are kept for invented ones.
const _forms = {
  'whatsapp': ['whatsapp_lid-91827364550012', 'whatsapp_bot-718584497008509'],
  'signal': [
    'signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9',
    'signal_pni__0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9',
  ],
  'telegram': ['telegram_4917139200', 'telegram_channel-1234567890'],
  'linkedin': ['linkedin__a_co_a_a_bcdefg_hij123_klmn-op456_qrst'],
  'messenger': ['facebook_100004917139200', 'meta_100004917139200'],
  'instagram': ['instagram_17841400004917', 'ig_17841400004917'],
  'discord': ['discord_491713920012345678'],
};

const _bots = {
  'whatsapp': 'whatsappbot',
  'signal': 'signalbot',
  'telegram': 'telegrambot',
  'linkedin': 'linkedinbot',
  'messenger': 'facebookbot',
  'instagram': 'instagrambot',
  'discord': 'discordbot',
};

const _phone = 'whatsapp_491713920012';

void main() {
  late InventedServer server;
  late BridgeRegistry registry;
  late PersonNames names;
  final bridges = <String, ConfirmedBridge>{};

  Future<ConfirmedBridge> confirm(String id) async {
    final bot = _bots[id]!;
    server.add(bot);
    final one = await BridgeSearch(
      server,
      ProfileBook.read(bundledProfiles()),
      registry,
    ).typed(here(bot), ServiceId(id));
    return bridges[id] = await registry.confirm(one!, accepted: one.warnings);
  }

  setUp(() async {
    server = InventedServer();
    bridges.clear();
    registry = await BridgeRegistry.open(
      server,
      MemoryRecords(),
      ProfileBook.read(bundledProfiles()),
    );
    names = PersonNames(registry);
  });
  tearDown(() => registry.close());

  String? nameOf(String first, [Object? said, String? madeBy]) => names
      .of(
        first.startsWith('@') ? first : here(first),
        said: [said],
        madeBy: bridges[madeBy],
      )
      ?.name;

  group('the forms of all seven services', () {
    for (final MapEntry(key: id, value: forms) in _forms.entries) {
      test(id, () async {
        await confirm(id);
        final service = registry[bridges[id]!.id]!.shown.serviceName.value;
        for (final first in forms) {
          final user = here(first);
          for (final said in [
            null,
            '',
            first,
            user,
            '\u200B',
            first.toUpperCase(),
          ]) {
            final name = names.of(user, said: [said]);
            expect(name, isNotNull, reason: first);
            expect(name!.service, service);
            expect(name.name, isEmpty, reason: '$first says $said');
          }
          expect(nameOf(first, 'Lena'), 'Lena');
          // No number of a program passes for one of a telephone.
          final digits = first.replaceAll(RegExp('[^0-9]'), '');
          expect(nameOf(first, digits), isEmpty);
          expect(nameOf(first, '+$digits'), anyOf(isEmpty, startsWith('“')));
        }
      });
    }

    test('the raw ID of somebody else is no name either', () async {
      await confirm('whatsapp');
      expect(nameOf(_phone, 'whatsapp_lid-91827364550012'), startsWith('+49'));
      expect(nameOf('whatsapp_lid-1', _phone), isEmpty);
    });
  });

  group('a number that the bridge itself knows', () {
    const signal = 'signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9';
    const topic = 'Signal private chat with +4915550100200';

    test('is the ID at WhatsApp, and no internal number', () async {
      await confirm('whatsapp');
      expect(names.numberOf(here(_phone)), '+491713920012');
      for (final none in [
        'whatsapp_lid-91827364550012',
        'whatsapp_bot-718584497008509',
        'mira',
      ]) {
        expect(names.numberOf(here(none)), isNull, reason: none);
      }
      expect(names.numberOf('@$_phone:elsewhere.test'), isNull);
    });

    test('is in the topic at Signal, if the bot has said it', () async {
      final bridge = await confirm('signal');
      String? by(String sender, Object? text) =>
          names.numberOf(here(signal), topic: (sender: sender, text: text));
      expect(by(bridge.bot, topic), '+4915550100200');
      expect(names.numberOf(here(signal)), isNull);
      // Anybody in the chat may change it.
      expect(by(here(signal), topic), isNull);
      expect(by(here('me'), topic), isNull);
      for (final other in [
        'Signal private chat',
        'Call +4915550100200',
        '$topic or so',
        'Signal private chat with 015550100200',
        null,
        5,
      ]) {
        expect(by(bridge.bot, other), isNull, reason: '$other');
      }
      expect(
        names.numberOf(here('mira'), topic: (sender: bridge.bot, text: topic)),
        isNull,
      );
    });

    test('is what its API has told, after the ID and the topic', () async {
      const told = '+4915550100300';
      const lid = 'whatsapp_lid-91827364550012';
      expect(names.numberOf(here(lid), told: told), isNull, reason: 'no yes');
      await confirm('whatsapp');
      final bridge = await confirm('signal');
      expect(names.numberOf(here(lid), told: told), told);
      expect(names.numberOf(here(_phone), told: told), '+491713920012');
      expect(names.numberOf(here(signal), told: told), told);
      expect(
        names.numberOf(
          here(signal),
          topic: (sender: bridge.bot, text: topic),
          told: told,
        ),
        '+4915550100200',
      );
      // Nobody else, and nothing else.
      expect(names.numberOf(here('mira'), told: told), isNull);
      expect(names.numberOf('@$lid:elsewhere.test', told: told), isNull);
      expect(names.numberOf(here(lid), told: '015550100300'), isNull);
      expect(names.numberOf(here(lid), told: 'Lena'), isNull);
    });

    test('is no number without a yes to the bridge', () {
      expect(names.numberOf(here(_phone)), isNull);
    });

    test('is never one of a service that names none', () async {
      for (final id in ['telegram', 'instagram', 'discord', 'linkedin']) {
        final bridge = await confirm(id);
        for (final first in _forms[id]!) {
          expect(
            names.numberOf(
              here(first),
              topic: (sender: bridge.bot, text: topic),
            ),
            isNull,
            reason: first,
          );
        }
      }
    });
  });

  group('the name that the bridge reports', () {
    setUp(() => confirm('whatsapp'));

    test('loses the ending of the program, once', () {
      expect(nameOf(_phone, 'Lena (WA)'), 'Lena');
      expect(nameOf(_phone, 'Lena (WA) (WA)'), 'Lena (WA)');
      expect(nameOf(_phone, 'Lena (Work)'), 'Lena (Work)');
      expect(nameOf(_phone, 'Lena (LinkedIn)'), 'Lena (LinkedIn)');
      expect(nameOf(_phone, 'Lena\u00A0(W\u200BA)'), 'Lena');
      expect(nameOf(_phone, 'Lena(WA)'), 'Lena(WA)', reason: 'their own');
    });

    test('is none if nothing is left, and for the words of the program', () {
      for (final said in [
        '(WA)',
        ' (WA)',
        '\u200B (WA)',
        '\u3164 (WA)',
        'Unknown user (WA)',
        'Unknown user',
        '\u202E(WA)',
        'Unknown user\u3164 (WA)',
        'Unknown\u200D user',
        'whatsapp_lid-918\u200D27',
        7,
        null,
      ]) {
        expect(nameOf('whatsapp_lid-1', said), isEmpty, reason: '$said');
      }
    });

    test('is none if it is an ID', () {
      for (final said in [
        '@lena:example.org',
        'Lena (@lena:example.org) (WA)',
        here('whatsapp_lid-1'),
      ]) {
        expect(nameOf('whatsapp_lid-1', said), isEmpty, reason: said);
      }
    });

    test('is none if it is a number that the ID does not say', () {
      for (final said in [
        '(0171) 39 200-12',
        '491713920012 (WA)',
        '+0171 3920012',
        '+49 171 3920012 / 13 / 14',
        '+49∙∙∙∙∙∙∙∙12 (WA)',
        '\uFF0B\uFF14\uFF19\uFF11\uFF17\uFF11\uFF13\uFF19',
      ]) {
        expect(nameOf('whatsapp_lid-1', said), isEmpty, reason: said);
      }
      // With it the number is that of the ID, whatever was said.
      expect(nameOf(_phone, '+44 20 7946 0018 (WA)'), '+49 171 392 0012');
      // One that a program puts there for a missing name is said to be stated.
      for (final said in [
        '+491713920012 (WA)',
        '+49 171 3920012',
        '+49 (171) 392-0012',
        '+49.171.392.0012',
        '+49 171 3920012\u3164',
        '+49\u200D171\u200D3920012 (WA)',
      ]) {
        expect(nameOf('whatsapp_lid-1', said), '“+49 171 392 0012”');
      }
      for (final said in ['007', 'Lena 2', 'Agent 1234567', '2 Fast 4 U']) {
        expect(nameOf('whatsapp_lid-1', said), said);
      }
    });

    test('is short and hides nothing', () {
      expect(nameOf(_phone, '${'n' * 5000} (WA)')!.runes.length, 101);
      expect(nameOf(_phone, '\u202EaneL\u202C (WA)'), 'aneL');
    });

    test('comes from the next place if the first has none', () {
      final name = names.of(
        here('whatsapp_lid-1'),
        said: [null, 'Unknown user (WA)', 'Lena (WA)', 'Ben'],
      );
      expect(name!.name, 'Lena');
      final late = names.of(
        here('whatsapp_lid-1'),
        said: ['+491713920012 (WA)', 'Lena (WA)'],
      );
      expect(late!.name, 'Lena', reason: 'a name says more than a number');
    });
  });

  group('nobody else gets anything of it:', () {
    test('an ID without a confirmed bridge', () {
      expect(nameOf(_phone, 'Lena (WA)'), isNull);
    });

    test('somebody on another server, the bot, and any other person', () async {
      await confirm('whatsapp');
      expect(nameOf('@$_phone:elsewhere.test', 'Lena (WA)'), isNull);
      expect(nameOf('whatsappbot', 'WhatsApp bridge bot'), isNull);
      expect(nameOf('mallory', 'Lena (WA)'), isNull);
      expect(nameOf('signal_1', 'Lena'), isNull);
      // Somebody of the server who only begins like one of the bridge.
      for (final own in [
        'whatsapp_fan',
        'whatsapp_support',
        'whatsapp_0',
        'whatsapp_lid-',
      ]) {
        expect(nameOf(own, 'Lena (WA)'), isNull, reason: own);
      }
      expect(nameOf('nonsense', null), isNull);
    });

    test('a person of a bridge that has stopped or is gone', () async {
      final bridge = await confirm('whatsapp');
      expect(nameOf(_phone, 'Lena (WA)'), 'Lena');
      server.newsOf.add(BridgeNews([mark(here('whatsappbot'), 'signal')]));
      await pumpEventQueue();
      expect(registry.holds(bridge), isFalse);
      expect(nameOf(_phone, 'Lena (WA)'), isNull);
      await registry.remove(bridge.id);
      expect(nameOf(_phone, 'Lena (WA)'), isNull);
    });

    test('an ID that two bridges could have made, without a room', () async {
      await confirm('messenger');
      await confirm('instagram');
      expect(nameOf('meta_100000000000001', 'Lena'), isNull);
      final name = names.of(
        here('meta_100000000000001'),
        said: ['Lena'],
        madeBy: bridges['instagram'],
      );
      expect((name!.name, name.service), ('Lena', 'Instagram'));
      expect(nameOf('ig_100000000000001', 'Lena'), 'Lena');
    });
  });

  test('a telephone number can be read and claims nothing more', () {
    expect(readableNumber('491713920012'), '+49 171 392 0012');
    expect(readableNumber('442079460018'), '+44 207 946 0018');
    expect(readableNumber('12025550143'), '+1 202 555 0143');
    expect(readableNumber('3531234567'), '+353 123 4567');
    expect(readableNumber('2101234567'), '+210 123 4567', reason: 'no country');
    for (final no in [
      '',
      '1234',
      '0171392001',
      '1234567890123456',
      '49x1234567',
    ]) {
      expect(readableNumber(no), isNull, reason: no);
    }
    final random = Random(7);
    for (var i = 0; i < 5000; i++) {
      final digits =
          '${1 + random.nextInt(9)}'
          '${[for (var n = 6 + random.nextInt(9); n > 0; n--) random.nextInt(10)].join()}';
      final shown = readableNumber(digits)!;
      expect(shown.replaceAll(RegExp('[+ ]'), ''), digits);
      expect(shown, matches(RegExp(r'^\+[0-9]{1,3}( [0-9]{2,4})+$')));
    }
  });

  test(
    'no mixture of names shows an ID, a false number or nothing at all',
    () async {
      for (final id in _forms.keys) {
        await confirm(id);
      }
      final random = Random(11);
      const parts = [
        'Lena', ' ', '(WA)', ' (WA)', '(LinkedIn)', 'Unknown user', '+49', //
        '1713920012', 'whatsapp_', 'lid-', '@', ':', 'example.org', '\u200B',
        '\u202E', '\uD800', '\n', '·', '1234', 'Deleted account 42', '\u3164',
      ];
      for (var i = 0; i < 4000; i++) {
        final said = [
          for (var n = random.nextInt(6); n > 0; n--)
            parts[random.nextInt(parts.length)],
        ].join();
        for (final MapEntry(key: id, value: forms) in _forms.entries) {
          final first = forms[random.nextInt(forms.length)];
          final name = names.of(here(first), said: [said], madeBy: bridges[id]);
          final shown = name!.name;
          expect(shown, cleanName(shown), reason: said);
          expect(shown, isNot(contains(first)), reason: said);
          expect(posesAsId(shown), isFalse, reason: said);
          expect(
            isNumberLike(shown) && !isStatedNumber(shown),
            isFalse,
            reason: '$first: $said',
          );
        }
      }
    },
  );

  test('a user name comes only from a profile that names it', () async {
    final book = ProfileBook.read(
      bundledProfiles(),
      added: {
        'x.json': '''{"schema": 1, "id": "x-bridge",
          "service": {"id": "x", "name": "Exchange"},
          "identify": {"bots": ["xbot"], "ghosts": "x_.+"},
          "people": {"ids": "x_(?P<username>[a-z0-9.]+)"},
          "prefix": {"default": "!x"}}''',
      },
    );
    registry.close();
    registry = await BridgeRegistry.open(server, MemoryRecords(), book);
    names = PersonNames(registry);
    server.add('xbot');
    final one = await BridgeSearch(
      server,
      book,
      registry,
    ).typed(here('xbot'), const ServiceId('x'));
    await registry.confirm(one!, accepted: one.warnings);
    expect(nameOf('x_lena.b'), '@lena.b');
    expect(nameOf('x_lena.b', 'Lena'), 'Lena');
    expect(nameOf('x_=40lena'), isNull, reason: 'no such ID');
  });
}
