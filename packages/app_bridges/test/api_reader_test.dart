// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/src/api_reader.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final book = testBook();
  ApiReader reader(String profile, {bool hasPasskeys = true}) => ApiReader(
    book[profile]!,
    server: 'matrix.test',
    clean: (text) => text.replaceAll('hunter22', '•••'),
    cleanName: (text) => text,
    hasPasskeys: hasPasskeys,
  );
  final known = reader('example');
  final unknown = reader('mautrix-bridgev2');

  Json stepOf(String type, Object? part, [Json more = const {}]) => {
    'login_id': 'process',
    'step_id': 'step',
    'txn_id': 'turn',
    'type': type,
    'instructions': 'Do it',
    type: part,
    ...more,
  };

  ApiStepContent? read(ApiReader reader, String type, Object? part) =>
      reader.step(stepOf(type, part))?.content;

  Matcher cannot(FailReason reason) =>
      isA<ApiCannot>().having((step) => step.reason, 'reason', reason);

  group('a page', () {
    Json page({
      String url = 'https://example.com/login',
      List<Json>? fields,
      Json more = const {},
    }) => {
      'url': url,
      'fields':
          fields ??
          [
            {
              'id': 'session',
              'required': true,
              'sources': [
                {
                  'type': 'cookie',
                  'name': 'session',
                  'cookie_domain': '.example.com',
                },
              ],
            },
          ],
      ...more,
    };

    WebPage pageOf(ApiReader reader, Json part) =>
        (read(reader, 'cookies', part)! as ApiWeb).page;

    test('without a profile has to be shown first, with all it names', () {
      final read = pageOf(
        unknown,
        page(
          url: 'https://www.shop.example/login',
          more: {
            'initial_cookies': [
              {'name': 'a', 'value': 'b', 'domain': 'id.shop.example'},
            ],
          },
        ),
      );
      expect(read.needsReview, isTrue);
      expect(read.domains, {
        'www.shop.example',
        'example.com',
        'id.shop.example',
      });
      expect(read.allows('https://www.shop.example/next'), isTrue);
      expect(read.allows('https://pay.example/next'), isFalse);
    });

    test('stays within the domains of the profile', () {
      expect(pageOf(known, page()).needsReview, isFalse);
      expect(pageOf(known, page()).domains, {'example.com'});
      for (final part in [
        page(url: 'https://evil.test/login'),
        page(url: 'https://example.com.evil.test/login'),
        page(url: 'http://example.com/login'),
        page(url: 'https://example.com@evil.test/'),
        page(url: 'javascript:alert(1)'),
        page(
          more: {
            'initial_cookies': [
              {'name': 'a', 'value': 'b', 'domain': 'evil.test'},
            ],
          },
        ),
        page(
          fields: [
            {
              'id': 'session',
              'required': true,
              'sources': [
                {
                  'type': 'cookie',
                  'name': 'session',
                  'cookie_domain': 'bank.test',
                },
              ],
            },
          ],
        ),
      ]) {
        expect(
          read(known, 'cookies', part),
          cannot(FailReason.notSupported),
          reason: '$part',
        );
      }
      // This service has a profile, and no page in it.
      expect(
        read(reader('mautrix-signal'), 'cookies', page()),
        cannot(FailReason.notSupported),
      );
    });

    test('brings cookies and scripts', () {
      final read = pageOf(
        known,
        page(
          more: {
            'initial_cookies': [
              {
                'name': 'sid',
                'value': 'invented',
                'domain': '.example.com',
                'path': '/a',
                'http_only': true,
              },
            ],
            'init_js': 'start()',
            'extract_js': 'collect()',
            'js_required': true,
            'hidden': true,
            'user_agent': 'Invented/1.0',
            'user_agent_hints': ['desktop', 'unheard-of'],
            'wait_for_url_pattern': '^https://example.com/home',
          },
        ),
      );
      final cookie = read.cookies.single;
      expect(cookie.domain, 'example.com');
      expect(cookie.path, '/a');
      expect(cookie.isHttpOnly, isTrue);
      expect(cookie.value.use((value) => value), 'invented');
      expect(read.scripts?.atStart, 'start()');
      expect(read.scripts?.collect, 'collect()');
      expect(read.scripts?.isNeeded, isTrue);
      expect(read.isBackground, isTrue);
      expect(read.userAgent, 'Invented/1.0');
      expect(read.asDesktop, isTrue);
      expect(read.asItself, isFalse);
      // Bridges look for it anywhere in the address.
      expect(read.isFinishedAt('https://example.com/home?x=1'), isTrue);
      expect(read.isFinishedAt('https://example.com/other'), isFalse);
    });

    test('has none by itself', () {
      final read = pageOf(known, page());
      expect(read.cookies, isEmpty);
      expect(read.scripts, isNull);
      expect(read.finishedAt, isNull);
    });

    test('is refused if a part of it cannot be used', () {
      for (final more in <Json>[
        {'js_required': true},
        {'extract_js': 'x' * 300000},
        {'wait_for_url_pattern': '('},
      ]) {
        expect(
          read(known, 'cookies', page(more: more)),
          cannot(FailReason.notSupported),
          reason: '${more.keys}',
        );
      }
      for (final cookie in <Object>[
        {'name': 'a;b', 'value': '', 'domain': 'example.com'},
        {'name': 'a', 'value': 'b\r\nX: y', 'domain': 'example.com'},
        {'name': 'a', 'value': 'b;c', 'domain': 'example.com'},
        {'name': 'a', 'value': 'b', 'domain': 'com'},
        {'name': 'a', 'value': 'b'},
        {'name': 'a', 'value': 'b', 'domain': 'example.com', 'path': 'x'},
        'a=b',
      ]) {
        final part = page(
          more: {
            'initial_cookies': [cookie],
          },
        );
        expect(read(known, 'cookies', part), isNull, reason: '$cookie');
      }
    });

    test('names places of every kind', () {
      Json place(String type, [String name = 'x', Json more = const {}]) => {
        'type': type,
        'name': name,
        ...more,
      };
      final read = pageOf(
        known,
        page(
          fields: [
            {
              'id': 'all',
              'required': true,
              'pattern': r'^\d+',
              'sources': [
                place('cookie', 'x', {'cookie_domain': 'example.com'}),
                place('local_storage'),
                place('request_header', 'Cookie'),
                place('request_header', 'User-Agent'),
                place('request_header', 'X-Token', {
                  'request_url_regex': r'example\.com/api',
                }),
                place('request_body'),
                place('redirect_url', ''),
                place('special'),
                // Not understood, or not allowed.
                place('unheard-of'),
                place('request_header', 'x', {'request_url_regex': '('}),
                place('cookie', 'x', {'cookie_domain': 'evil.test'}),
                place('cookie', ''),
              ],
            },
            {'id': 'other'},
          ],
        ),
      );
      final value = read.values.first;
      expect(value.places.map((place) => place.source), [
        WebSource.cookie,
        WebSource.storage,
        WebSource.cookieHeader,
        WebSource.userAgent,
        WebSource.header,
        WebSource.requestBody,
        WebSource.redirectUrl,
        WebSource.special,
      ]);
      expect(value.accepts('12 and more'), isTrue);
      expect(value.accepts('none'), isFalse);
      final header = value.places[4];
      expect(read.mayRead(header, 'https://example.com/api/1'), isTrue);
      expect(
        read.mayRead(header, 'https://evil.test/example.com/api'),
        isFalse,
      );
      expect(read.values.last.isOptional, isTrue);
    });

    test('needs a way to get what it asks for', () {
      final fields = [
        {'id': 'session', 'required': true},
      ];
      expect(
        read(known, 'cookies', page(fields: fields)),
        cannot(FailReason.notSupported),
      );
      final scripted = page(fields: fields, more: {'extract_js': 'collect()'});
      expect(pageOf(known, scripted).values.single.places, isEmpty);
      expect(
        read(
          known,
          'cookies',
          page(fields: [...fields, ...fields], more: {'extract_js': 'x()'}),
        ),
        isNull,
      );
    });
  });

  group('a passkey', () {
    Json part(String url, [Object? party]) => {
      'url': url,
      'publicKey': {'challenge': 'x', 'rpId': ?party},
    };

    test('belongs to its page', () {
      final step =
          read(
                known,
                'webauthn',
                part('https://login.example.com', 'example.com'),
              )!
              as ApiPasskey;
      expect(step.relyingParty, 'example.com');
      expect(step.needsReview, isFalse);
      final open =
          read(unknown, 'webauthn', part('https://shop.example'))!
              as ApiPasskey;
      expect(open.relyingParty, 'shop.example');
      expect(open.needsReview, isTrue);
    });

    test('without a bottom is not understood', () {
      final deep = '${'[' * 1000000}${']' * 1000000}';
      final options = jsonDecode('{"challenge": $deep}');
      expect(
        read(known, 'webauthn', {
          'url': 'https://example.com',
          'publicKey': options,
        }),
        isNull,
      );
    });

    test('of another page is refused', () {
      for (final (from, one) in [
        (known, part('https://evil.test')),
        (known, part('https://example.com', 'evil.test')),
        (unknown, part('https://shop.example', 'bank.test')),
        (unknown, part('https://shop.example', 'example')),
        (unknown, part('https://shop.example', 7)),
        (reader('example', hasPasskeys: false), part('https://example.com')),
      ]) {
        expect(read(from, 'webauthn', one), cannot(FailReason.notSupported));
      }
      expect(read(known, 'webauthn', part('http://example.com')), isNull);
      expect(read(known, 'webauthn', {'url': 'https://example.com'}), isNull);
    });
  });

  group('a question', () {
    Json field(Json more) => {'id': 'a', 'type': 'token', 'name': 'A', ...more};
    ApiStepContent? ask(List<Object?> fields, [Json more = const {}]) =>
        read(known, 'user_input', {'fields': fields, ...more});

    test('has fields of every kind', () {
      for (final (type, kind) in [
        ('username', FieldKind.username),
        ('password', FieldKind.password),
        ('phone_number', FieldKind.phone),
        ('email', FieldKind.email),
        ('2fa_code', FieldKind.code),
        ('token', FieldKind.token),
        ('url', FieldKind.text),
        ('domain', FieldKind.text),
        ('captcha_code', FieldKind.text),
        ('unheard-of', FieldKind.unknown),
      ]) {
        final asked = ask([
          field({'type': type}),
        ])!;
        expect((asked as ApiAsks).fields.single.kind, kind, reason: type);
      }
      final named = ask([
        field({'type': 'unheard-of', 'name': 'Password'}),
      ])!;
      expect((named as ApiAsks).fields.single.kind, FieldKind.password);
    });

    test('has a pattern that is looked for anywhere, if it can run', () {
      SafePattern? patternOf(Object? source) =>
          (ask([
                    field({'pattern': source}),
                  ])!
                  as ApiAsks)
              .fields
              .single
              .pattern;
      expect(patternOf('[0-9]{3}')!.matches('ab123cd'), isTrue);
      expect(patternOf(r'^[0-9]{3}$')!.matches('ab123cd'), isFalse);
      for (final broken in [
        '(',
        ')|(?:',
        r'(a)\1',
        '(?=a)',
        'a{1000}{1000}',
        'x' * 700,
        7,
        '',
      ]) {
        expect(patternOf(broken), isNull, reason: '$broken');
      }
    });

    test('is not understood if a part of it is not', () {
      for (final fields in <List<Object?>>[
        [],
        ['a'],
        [field(const {}), field(const {})],
        [
          field({'id': 'two words'}),
        ],
        [
          field({'type': 'select'}),
        ],
        [
          field({
            'type': 'select',
            'options': ['a', 7],
          }),
        ],
        [
          for (var i = 0; i < 40; i++) field({'id': '$i'}),
        ],
      ]) {
        expect(ask(fields), isNull, reason: '$fields');
      }
    });

    test('shows its pictures or gives up', () {
      Json picture(String type, String content) => {
        'type': 'm.image',
        'content': content,
        'info': {'mimetype': type},
      };
      final shown =
          ask(
                [field(const {})],
                {
                  'attachments': [
                    picture('image/png', base64Encode([1, 2, 3])),
                  ],
                },
              )!
              as ApiAsks;
      expect(shown.pictures.single.bytes, [1, 2, 3]);
      expect(shown.pictures.single.type, 'image/png');
      for (final attached in <Object?>[
        picture('image/svg+xml', 'AAAA'),
        picture('audio/mpeg', 'AAAA'),
        picture('image/png', 'no base64!'),
        picture('image/png', ''),
        picture('image/png', base64Encode(List.filled(1100000, 0))),
        'x',
      ]) {
        expect(
          ask(
            [field(const {})],
            {
              'attachments': [attached],
            },
          ),
          cannot(FailReason.captcha),
        );
      }
    });
  });

  test('something to show is limited', () {
    Json part(String type, Object? data) => {'type': type, 'data': data};
    expect(read(known, 'display_and_wait', part('qr', 'x')), isA<ApiShows>());
    expect(
      read(known, 'display_and_wait', part('emoji', '👩‍🚀')),
      isA<ApiShows>(),
    );
    expect(
      read(known, 'display_and_wait', part('hologram', 'x')),
      cannot(FailReason.notSupported),
    );
    for (final (type, data) in [
      ('qr', null),
      ('qr', ''),
      ('qr', 'x' * 5000),
      ('code', 'AB\nCD'),
      ('code', 'AB\u202ECD'),
    ]) {
      expect(read(known, 'display_and_wait', part(type, data)), isNull);
    }
  });

  test('a step of an unheard-of kind is one that the app cannot do', () {
    for (final type in ['client_http', 'hologram']) {
      expect(
        read(known, type, <String, Object?>{}),
        cannot(FailReason.notSupported),
      );
    }
  });

  test('a text is covered, cut and without tricks, in both versions', () {
    for (final text in <Object>[
      'No \u202Ehunter22',
      {'text': 'No \u202Ehunter22', 'key': 'a:b'},
    ]) {
      final step = known.step(
        stepOf('complete', null, {'instructions': text}),
      )!;
      expect(step.instructions?.value, 'No •••');
    }
    expect(
      known
          .step(stepOf('complete', null, {'instructions': 'x' * 9000}))!
          .instructions
          ?.value,
      hasLength(2000),
    );
  });

  test('every refusal has a reason', () {
    for (final (status, json, reason) in <(int, Json?, FailReason)>[
      (500, null, FailReason.bridgeError),
      (429, null, FailReason.limitedByService),
      (403, null, FailReason.notAllowed),
      (404, {'errcode': 'M_NOT_FOUND'}, FailReason.notFound),
      (400, {'errcode': 'M_INVALID_PARAM'}, FailReason.wrongInput),
      (400, {'errcode': 'M_BAD_STATE'}, FailReason.notUnderstood),
      (400, {'errcode': 'FI.MAU.NOT_LOGGED_IN'}, FailReason.notSignedIn),
      (
        403,
        {'errcode': 'FI.MAU.BRIDGE.TOO_MANY_LOGINS'},
        FailReason.tooManyAccounts,
      ),
      (410, {'errcode': 'FI.MAU.BRIDGE.LOGIN_CANCELLED'}, FailReason.cancelled),
      (410, {'errcode': 'FI.MAU.BRIDGE.LOGIN_TIMED_OUT'}, FailReason.expired),
      (410, {'errcode': 'FI.MAU.BRIDGE.LOGIN_LOST'}, FailReason.lost),
      (
        400,
        {'errcode': 'FI.MAU.BRIDGE.MISSING_CLIENT_CAPABILITY'},
        FailReason.notSupported,
      ),
      (
        403,
        {'errcode': 'FI.MAU.BRIDGE.CANNOT_MESSAGE_USER'},
        FailReason.declined,
      ),
      for (final (kind, reason) in [
        ('user_input', FailReason.wrongInput),
        ('user_account', FailReason.finishInApp),
        ('abandoned', FailReason.expired),
        ('remote_limit', FailReason.limitedByService),
        ('unsupported', FailReason.notSupported),
        ('internal', FailReason.bridgeError),
        ('unheard-of', FailReason.bridgeError),
      ])
        (
          400,
          {'errcode': 'COM.EXAMPLE.ANY', 'com.beeper.login_error_kind': kind},
          reason,
        ),
    ]) {
      final refusal = known.refusal(status, json);
      expect(refusal.reason, reason, reason: '$json');
      expect('$refusal', 'ApiRefusal($status)');
    }
  });

  test('the pinned bridges are who their profiles say', () {
    final answers = jsonDecode(fileText('test/data/api.json')) as Json;
    for (final (service, profile) in [
      ('whatsapp', 'mautrix-whatsapp'),
      ('telegram', 'mautrix-telegram'),
      ('signal', 'mautrix-signal'),
      ('linkedin', 'mautrix-linkedin'),
      ('instagram', 'mautrix-instagram'),
      ('meta', 'mautrix-messenger'),
      ('simulated', 'example'),
    ]) {
      final by = reader(profile);
      final answer = answers[service]! as Json;
      final self = by.self(answer['whoami']! as Json)!;
      final signs = by.profile.signs;
      final name = self.bot.substring(1, self.bot.indexOf(':'));
      expect(signs.bots, contains(name), reason: service);
      expect(
        signs.protocols.isEmpty ||
            signs.protocols.intersection(self.networks).isNotEmpty,
        isTrue,
        reason: service,
      );
      expect(self.accounts.isComplete, isTrue);
      expect(self.accounts.logins, isEmpty);
      // The profile knows ways that the bridge has.
      expect(
        self.flows.keys,
        containsAll([for (final login in by.profile.logins) login.flow]),
        reason: service,
      );
      final offer = by.offer(answer['capabilities']! as Json);
      expect(offer.actions, contains(BridgeAbility.createDm));
      expect(offer.groupType, 'group', reason: service);
    }
    ApiOffer offerOf(String service) =>
        known.offer((answers[service]! as Json)['capabilities']! as Json);
    expect(offerOf('linkedin').actions, {
      BridgeAbility.search,
      BridgeAbility.createDm,
      BridgeAbility.createGroup,
    });
    expect(offerOf('instagram').groupNeeds?.name, GroupName.none);
    expect(offerOf('signal').groupNeeds?.maxName, 32);
  });

  test('a list of accounts with something unclear is not complete', () {
    AccountList accounts(List<Object?> logins) => known.self({
      'bridge_bot': '@b:matrix.test',
      'logins': logins,
    })!.accounts;
    final many = [
      for (var i = 0; i < 201; i++) {'id': '$i'},
    ];
    expect(accounts(many.sublist(1)).isComplete, isTrue);
    expect(accounts(many).isComplete, isFalse);
    expect(accounts([many.first, many.first]).isComplete, isFalse);
    expect(accounts([many.first, 'a word']).isComplete, isFalse);
  });

  test('a text is covered before it is cut', () {
    final step = known.step(
      stepOf('complete', null, {'instructions': '${'x' * 1995} hunter22'}),
    )!;
    expect(step.instructions?.value, isNot(contains('hun')));
  });

  test('people of another server are nobody, whatever they are called', () {
    for (final (id, isKnown) in [
      ('@anybody:matrix.test', true),
      ('@anybody:example.org', false),
      ('@anybody:evil-matrix.test', false),
    ]) {
      final person = unknown.person({'id': '1', 'mxid': id});
      expect(person?.user, isKnown ? id : isNull);
    }
  });

  test('people have an ID of this bridge or none', () {
    BridgePerson? person(String mxid, {ApiReader? by}) =>
        (by ?? known).person({'id': '1', 'mxid': mxid});
    expect(person('@example_1:matrix.test')?.user, isNotNull);
    expect(person('@admin:matrix.test')?.user, isNull);
    expect(person('@example_1:evil.test')?.user, isNull);
    expect(person('example_1:matrix.test')?.user, isNull);
    // Nobody knows their form here.
    expect(person('@other_1:matrix.test', by: unknown)?.user, isNotNull);
    expect(known.person({'id': 7}), isNull);
    expect(known.person({'id': '1'})?.name.value, '1');
    expect(
      known
          .person({
            'id': '1',
            'identifiers': ['tel:+1'],
          })
          ?.name
          .value,
      'tel:+1',
    );
  });

  test('only whole telephone numbers are taken from what a bridge says', () {
    List<String> numbers(Object? identifiers) =>
        known.person({'id': '1', 'identifiers': identifiers})!.numbers;
    expect(numbers(['tel:+4915550100200']), ['+4915550100200']);
    // As people write them, which no bridge known to us does.
    expect(numbers(['tel:+49 1555 0100-200']), ['+4915550100200']);
    for (final none in <Object?>[
      null,
      7,
      'tel:+4915550100200',
      {'0': 'tel:+4915550100200'},
      <Object?>[],
      [null, 7, <Object?>[], <String, Object?>{}],
      ['+4915550100200', '4915550100200', 'TEL:+4915550100200'],
      ['tel:4915550100200', 'tel:015550100200', 'tel:004915550100200'],
      ['mailto:lena@example.org', 'signal:lena.01', 'https://example.org/+491'],
      ['tel:', 'tel:+', 'tel:+1', 'tel:+0155501002', 'tel:+12345678901234567'],
      // A zero too many, an extension, and digits of another script.
      ['tel:+49015550100200', 'tel:+4915550100200;ext=1'],
      ['tel:+49155501002\u0660\u0660'],
      // Much too long.
      ['tel:+4915550100200${' ' * 100}', 'tel:+${'1' * 1000000}'],
    ]) {
      expect(numbers(none), isEmpty);
    }
  });

  test('of many numbers a few are taken, each once', () {
    List<String> numbers(List<Object?> identifiers) =>
        known.person({'id': '1', 'identifiers': identifiers})!.numbers;
    expect(
      numbers(['tel:+4915550100200', 'tel:+49 1555 0100200', 'tel:+15550100']),
      ['+4915550100200', '+15550100'],
    );
    final many = [for (var i = 0; i < 100000; i++) 'tel:+49155501${i + 1000}'];
    expect(numbers(many), hasLength(3));
    // What comes late is not looked at.
    expect(
      numbers([for (var i = 0; i < 20; i++) 'lid:$i', 'tel:+4915550100200']),
      isEmpty,
    );
  });

  test('anything at all is read without an exception', () {
    final random = Random(1);
    Object? anything(int depth) => switch (random.nextInt(depth > 3 ? 6 : 9)) {
      0 => null,
      1 => random.nextInt(100) - 50,
      2 => random.nextBool(),
      3 => '',
      4 => 'https://example.com',
      5 => '\u0000\u202E${random.nextInt(9)}',
      6 => [for (var i = random.nextInt(3); i > 0; i--) anything(depth + 1)],
      _ => {
        for (final key in _words)
          if (random.nextInt(3) == 0) key: anything(depth + 1),
      },
    };
    for (var i = 0; i < 20000; i++) {
      final part = anything(1);
      final json = <String, Object?>{
        for (final key in _words)
          if (random.nextBool()) key: anything(1),
      };
      known
        ..self(json)
        ..offer(json)
        ..person(json)
        ..people(part)
        ..group(json)
        ..refusal(400, json);
      for (final type in [
        'user_input',
        'display_and_wait',
        'cookies',
        'webauthn',
        'complete',
      ]) {
        for (final by in [known, unknown]) {
          by
            ..step({...json, 'type': type})
            ..step(stepOf(type, part));
        }
      }
    }
  });
}

const _words = [
  'type',
  'id',
  'identifiers',
  'name',
  'text',
  'login_id',
  'step_id',
  'txn_id',
  'instructions',
  'fields',
  'sources',
  'url',
  'pattern',
  'options',
  'value',
  'label',
  'attachments',
  'content',
  'info',
  'mimetype',
  'data',
  'initial_cookies',
  'domain',
  'cookie_domain',
  'path',
  'publicKey',
  'rpId',
  'extract_js',
  'wait_for_url_pattern',
  'request_url_regex',
  'user_agent',
  'user_agent_hints',
  'bridge_bot',
  'network',
  'network_id',
  'login_flows',
  'logins',
  'state',
  'state_event',
  'required_client_capabilities',
  'management_room',
  'resolve_identifier',
  'group_creation',
  'group',
  'participants',
  'min_length',
  'max_length',
  'identifiers',
  'mxid',
  'dm_room_mxid',
  'failed_participants',
  'errcode',
  'error',
];
