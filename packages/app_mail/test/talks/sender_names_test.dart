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

  /// A private mailbox. Each part is at a house of its own, and the letter in
  /// front says what is one conversation there. A `*` stands for a mail that says
  /// that a program has sent it, a number for how many there are of one kind.
  const mailbox = <String, List<(String, String, List<String>)>>{
    'a shop': [
      ('a', 'order-update@example.com', ['Example*', 'Example']),
      ('a', 'versand@example.com', ['Example Versand']),
      ('a', 'rechnung@example.com', ['']),
      ('a', 'newsletter@mail.example.com', ['Example News*', 'Example*']),
      ('a', 'store+48213377@example.com', ['The Example Shop*']),
      // Somebody who works there writes about a complaint.
      ('b', 'm.hartmann@example.com', ['Mona Hartmann']),
    ],
    'a bank': [
      ('a', 'info@example.de.com', ['Example Bank']),
      ('a', 'sicherheit@example.de.com', ['Example Sicherheit']),
      ('a', 'noreply@postfach.example.de.com', ['EXAMPLE']),
      ('b', 'petra.klein@example.de.com', ['Petra Klein']),
      ('c', 'uwe.gross@example.de.com', ['Uwe Gross']),
    ],
    'a social network, through relays too': [
      ('a', 'notification@service.example.com', ['Example*']),
      ('a', 'register@account.example.com', ['Example']),
      ('a', 'no-reply@example.com', ['Example', 'Example Security']),
      ('a', 'noreply_at_account_example_com_$_relay', ['Example']),
      ('a', 'news_at_service_example_com_$_relay', ['Example News']),
      ('a', 'hey_at_example_com_$_relay', ['Example*', 'Example']),
      ('a', 'no-reply-9f8e7d6c5b_at_mail_example_com_$_relay', ['']),
    ],
    'a large service with products': [
      ('a', 'calendar-notification@example.com', ['Example Calendar*']),
      ('a', 'no-reply@accounts.example.com', ['Example']),
      (
        'a',
        'drive-shares-dm-noreply@example.com',
        ['Lea Berg (via Example Docs)*', 'Ben Tal (via Example Docs)*'],
      ),
      ('a', 'payments-noreply@example.com', ['Example Payments']),
      // Its name says nothing of the house.
      ('b', 'noreply@lantern.example.com', ['Lantern*']),
      ('b', 'updates@lantern.example.com', ['Lantern*']),
    ],
    'a tracker in which people write': [
      ('a', 'tracker@example.com', ['Lea (Tracker)*', 'Ben (Tracker)', 'Uwe']),
      ('a', 'notifications@example.com', ['Example']),
      // Two that are at work there.
      ('b', 'lea.berg@example.com', ['Lea Berg']),
      ('c', 'ben.tal@example.com', ['Ben Tal']),
    ],
    'a platform of newsletters': [
      ('a', 'garden-letters@example.com', ['Garden Letters*']),
      ('b', 'lantern@example.com', ['The Lantern*']),
      // The same author, once from another address.
      ('b', 'lantern+daily@example.com', ['The Lantern*']),
      ('c', 'lea@example.com', ['Lea Berg via Example*']),
      ('d', 'no-reply@example.com', ['Example']),
    ],
    'a market where people sell': [
      ('-', 'msg-82371102@reply.example.com', ['Max']),
      ('-', 'msg-55102938@reply.example.com', ['Max']),
      ('a', 'noreply@example.com', ['Example Kleinanzeigen']),
      ('a', 'info@example.com', ['Info']),
    ],
    'a system of tickets for many firms': [
      ('a', 'support@hut.example.com', ['Hut Support']),
      ('b', 'support@lantern.example.com', ['Lantern Help']),
      ('c', 'support+id48213@example.com', ['Example']),
    ],
    'a university': [
      ('a', 'noreply@campus.example.edu', ['Campus Example']),
      ('a', 'bibliothek-service@example.edu', ['Example Bibliothek']),
      ('b', 'k.sommer@example.edu', ['Prof. Dr. Karla Sommer']),
      // She has two addresses there.
      ('b', 'sommer@physik.example.edu', ['Prof. Dr. Karla Sommer']),
      ('c', 'jan.sommer@example.edu', ['Jan Sommer']),
    ],
    'a landlord': [
      ('a', 'info@example.net', ['Hausverwaltung Example']),
      ('a', 'buchhaltung@example.net', ['Example GmbH']),
      ('b', 'i.vogt@example.net', ['Ines Vogt']),
    ],
    'a club': [
      // Who writes changes, and nothing says that it is a program.
      ('a', 'vorstand@example.net', ['Ruderclub', 'Ruderclub', 'Jan']),
      ('a', 'jugend@example.net', ['Ruderclub']),
      ('b', 'kasse@example.net', ['Jan Sommer']),
    ],
    'a small firm where everybody writes as the firm': [
      ('a', 'lea@example.net', ['Example']),
      ('a', 'office@example.net', ['Example']),
      ('b', 'ben@example.net', ['Ben Tal', 'Example']),
    ],
    'what has only changed its name': [
      ('a', 'team@example.net', ['Lantern', 'Lantern', 'Lantern Pro']),
      ('a', 'hello@example.net', ['Lantern']),
    ],
    'people at a provider': [
      ('-', 'info@gmail.com', ['Hut']),
      ('-', 'support@gmail.com', ['Hut']),
      ('-', 'lea.berg@gmail.com', ['Lea Berg']),
      ('-', 'lea.berg2@gmail.com', ['Lea Berg']),
    ],
    'colleagues': [
      ('-', 'it@example.org', ['Example IT']),
      ('-', 'lea@example.org', ['Lea Berg']),
      ('-', 'noreply@example.org', ['Example']),
    ],
  };

  String? bondFor(String address, List<String> mails) => bondOf(
    address,
    [
      for (final mail in mails)
        (
          caller: callerOf(mail.replaceAll('*', ''), address),
          isPlain: !mail.endsWith('*'),
        ),
    ],
    own: const {'example.org'},
  );

  group('in a private mailbox:', () {
    for (final MapEntry(key: title, value: senders) in mailbox.entries) {
      test(title, () {
        final byLetter = <String, Set<Object>>{};
        for (final (i, (letter, address, mails)) in senders.indexed) {
          final bond = bondFor(address, mails);
          if (letter == '-') {
            expect(bond, isNull, reason: address);
          } else {
            (byLetter[letter] ??= {}).add(bond ?? i);
          }
        }
        for (final MapEntry(key: letter, value: bonds) in byLetter.entries) {
          expect(bonds, hasLength(1), reason: letter);
        }
        final all = byLetter.values.expand((bonds) => bonds).toList();
        expect(all.toSet(), hasLength(all.length));
      });
    }

    test('it has enough in it', () {
      expect(mailbox.values.expand((some) => some).length, greaterThan(50));
    });
  });

  group('a mail that comes later changes nothing:', () {
    for (final (title, address, before, after) in [
      ('without a sign of a program', 'x@example.net', ['Example Shop*'], ['']),
      ('with another name', 'x@example.net', ['Lea', 'Lea'], ['Ben', 'Ben']),
      ('with the sign', 'lea@example.net', ['Lea', 'Lea', 'Lea'], ['Lea*']),
      (
        'many of them',
        'x@example.net',
        ['Hut*', 'Hut'],
        List.filled(300, 'Ben'),
      ),
    ]) {
      test(title, () {
        expect(bondFor(address, before), isNotNull);
        expect(
          bondFor(address, [...before, ...after].take(mailsForBond).toList()),
          bondFor(address, before),
        );
      });
    }
  });

  test('two houses never have the same bond', () {
    final all = [
      for (final address in [
        'info@example.net', 'info@example.com', 'info@one.github.io', //
        'info@two.github.io', 'info@example-net.com', 'info@example.de.com',
        'info_at_example_edu_$_relay',
      ])
        bondFor(address, ['Example']),
      bondFor('info@example.net', ['Lantern']),
      bondFor('info@example.net', ['L\u0430ntern']),
    ];
    expect(all.nonNulls.toSet(), hasLength(all.length));
    // Where nobody has a domain of his own.
    expect(bondFor('info@co.uk', ['Info']), isNull);
    expect(bondFor('noreply_at_example_net@icloud.com', ['Example']), isNull);
  });
}
