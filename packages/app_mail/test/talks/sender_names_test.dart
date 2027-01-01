// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/src/talks/sender_names.dart';
import 'package:test/test.dart';

const _relay = '24abcdefgh1998_1dc45c31@icloud.com';

void main() {
  test('the name of a conversation', () {
    for (final (names, address, name) in <(List<String>, String, String)>[
      // A service with a name, and one without.
      (['Example'], 'noreply@mail.example.net', 'Example'),
      ([''], 'noreply@mail.example.net', 'example.net'),
      ([], 'info@example.net', 'example.net'),
      ([], 'do-not-reply@example.net', 'example.net'),
      ([], 'example-news2@example.net', 'example.net'),
      ([], 'kundenservice@example.net', 'example.net'),
      // Somebody in particular.
      ([], 'isabella@example.net', 'isabella@example.net'),
      ([], 'isabella.news@example.net', 'isabella.news@example.net'),
      // The number of a case is no office.
      ([], 'reply+8f3a2c@example.net', 'reply+8f3a2c@example.net'),
      // Nobody reads what comes there.
      ([], 'no-reply-8f3a2cabcdef@example.net', 'example.net'),
      // At a provider or a host an office is whoever has taken the name.
      ([], 'info@gmail.com', 'info@gmail.com'),
      ([], 'info@co.uk', 'info@co.uk'),
      // Through a relay.
      (['Isabella'], 'isabella_at_example_net_$_relay', 'Isabella'),
      ([], 'isabella_at_mail_example_net_$_relay', 'isabella@mail.example.net'),
      ([], 'no-reply_at_mail_example_net_$_relay', 'example.net'),
      ([], 'no_reply_at_example_net_$_relay', 'example.net'),
      // What is no name. The next one counts.
      (['0', 'Hut News'], 'x@example.net', 'Hut News'),
      (['"x@example.net"', "'Lea'"], 'x@example.net', 'Lea'),
      (['x@example.net'], 'x@example.net', 'x@example.net'),
      (['bank@example.com'], 'x@example.net', 'x@example.net'),
      (['Bank (bank@example.com)'], 'x@example.net', 'x@example.net'),
      (
        ['noreply_at_tm_example_net...'],
        'noreply_at_tm_example_net_$_relay',
        'example.net',
      ),
      (['no-reply'], 'x@example.net', 'x@example.net'),
      (['12 / 34'], 'x@example.net', 'x@example.net'),
      // These are some.
      (['Lea @ Hut'], 'x@example.net', 'Lea @ Hut'),
      (['Lea via Example'], 'x@example.net', 'Lea via Example'),
      (['山小屋'], 'x@example.net', '山小屋'),
      (['example.net'], 'x@example.net', 'example.net'),
    ]) {
      expect(
        talkName(names: names, address: address),
        name,
        reason: '$names $address',
      );
    }
    expect(talkName(chosen: 'Mine', names: ['x'], address: 'a@b.de'), 'Mine');
    expect(talkName(chosen: ' ', names: ['x'], address: 'a@b.de'), 'x');
  });

  test('the name of a list', () {
    for (final (name, real) in [
      ('Lantern Talk', 'Lantern Talk'),
      ('dev', 'dev'),
      ('Studio54', 'Studio54'),
      ('0', null),
      ('a', null),
      ('', null),
      ('8f3a2c1d77e', null),
      ('list-20270101-17', null),
      ('dev@example.net', null),
    ]) {
      expect(realListName(name), real, reason: name);
    }
  });

  test('who calls himself the same', () {
    String? of(String name) => callerOf(name, 'x@mail.example.net');
    expect(of('Lea  Berg'), of(' lea berg'));
    // Signs for the direction, and some that have no width.
    expect(of('\u202ELea\u202C Be\u200Brg\uFEFF'), of('Lea Berg'));
    // Letters that only look alike are others.
    expect(of('L\u0435a Berg'), isNot(of('Lea Berg')));
    expect(of('Lea Berg'), isNot(of('LeaBerg')));
    for (final house in ['Example', 'EX-AMPLE', 'example.net', 'Example!']) {
      expect(of(house), houseCaller, reason: house);
    }
    expect(of('Example Calendar'), 'example calendar');
    expect(of('Ex\u0430mple'), isNot(houseCaller));
    // At a provider there is no house.
    expect(callerOf('Gmail', 'x@gmail.com'), 'gmail');
    for (final nobody in ['', ' ', '0', '\u200B', '\u3164', 'x@example.net']) {
      expect(of(nobody), isNull, reason: nobody);
    }
  });

  group('what is one conversation', () {
    String? bond(
      String address,
      String name, {
      bool isMade = false,
      String? other,
    }) {
      final callers = [
        ?callerOf(name, address),
        if (other != null) ?callerOf(other, address),
      ]..sort();
      return bondOf(
        address,
        first: callers.firstOrNull,
        last: callers.lastOrNull,
        isAllMachineMade: isMade,
        own: const {'example.org'},
      );
    }

    for (final (title, all) in <(String, List<String?>)>[
      (
        'a service at several parts of one domain, through relays too',
        [
          bond('no-reply@example.net', 'Example'),
          bond('news@service.example.net', 'EXAMPLE'),
          bond('register@account.example.net', 'Example.net'),
          bond('noreply@example.net', ''),
          bond('hey@example.net', 'Example', isMade: true),
          bond('example@example.net', 'Example'),
          bond('no-reply-7f3a9cabcdef@mail.example.net', 'Example'),
          bond('noreply+7f3a9c_at_example_net_$_relay', ''),
          bond('noreply_at_account_example_net_$_relay', 'Example'),
          bond('news_at_service_example_net_$_relay', ''),
        ],
      ),
      (
        'a part of it with a name of its own',
        [
          bond('info@example.net', 'Team Hut'),
          bond('support@mail.example.net', 'team  hut'),
        ],
      ),
      (
        'programs that write for it',
        [
          bond('a1@example.net', 'Example Shop', isMade: true),
          bond('b2@example.net', 'Example shop', isMade: true),
        ],
      ),
    ]) {
      test(title, () {
        expect(all.toSet(), hasLength(1));
        expect(all.first, isNotNull);
      });
    }

    for (final (title, bond) in <(String, String?)>[
      ('a person', bond('lea.berg@example.net', 'Lea Berg')),
      // Two with the same full name are two people, so neither joins.
      (
        'somebody with the same name',
        bond('lea.berg2@example.net', 'Lea Berg'),
      ),
      (
        'a person with a newsletter',
        bond('lea@x.example.net', 'Lea Berg', isMade: true),
      ),
      (
        'somebody who uses the name of the house',
        bond('lea@example.net', 'Example'),
      ),
      ('somebody without a name', bond('lea@example.net', '')),
      (
        'an office with names of people',
        bond('info@example.net', 'Lea', other: 'Ben'),
      ),
      (
        'a user of a platform',
        bond('u8f3a@example.net', 'Lea Berg', isMade: true),
      ),
      ('a case', bond('reply+8f3a@example.net', 'Example')),
      ('a user that nobody answers', bond('no-reply-8f3a@example.net', 'Lea')),
      ('an office at a provider', bond('info@gmail.com', 'Info')),
      ('one behind a relay', bond('info_at_gmail_com_$_relay', 'Info')),
      ('a part of a public suffix', bond('info@co.uk', 'Info')),
      ('a colleague', bond('it@example.org', 'Example')),
      ('an office of the own house', bond('info@example.org', 'Info')),
      (
        'a relay that is none',
        bond('noreply_at_example_net@icloud.com', 'Example'),
      ),
    ]) {
      test('$title stands alone', () => expect(bond, isNull));
    }

    test('two houses never have the same bond', () {
      final all = [
        bond('info@example.net', 'Example'),
        bond('info@example.com', 'Example'),
        bond('info@one.github.io', 'Example'),
        bond('info@two.github.io', 'Example'),
        bond('info@example-net.com', 'Example'),
        bond('info_at_example_edu_$_relay', 'Example'),
        // Nor two names of one.
        bond('info@example.net', 'Lantern'),
        bond('info@example.net', 'L\u0430ntern'),
      ];
      expect(all.nonNulls.toSet(), hasLength(all.length));
    });
  });
}
