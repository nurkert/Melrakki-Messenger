// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('says why a name cannot be one', () {
    expect(
      {
        for (final name in [
          '',
          'anna',
          'anna.berg-2_x',
          '7anna',
          'Anna',
          'jörg',
          'an na',
          '@anna:example.org',
          'anna\u200b',
          'аnna', // begins with a Cyrillic letter
          '_anna',
          '.anna',
          '-',
          '2026',
          'a' * 64,
          'a' * 65,
        ])
          name: nameProblem(name),
      },
      {
        '': null,
        'anna': null,
        'anna.berg-2_x': null,
        '7anna': null,
        'Anna': NameProblem.letters,
        'jörg': NameProblem.letters,
        'an na': NameProblem.letters,
        '@anna:example.org': NameProblem.letters,
        'anna\u200b': NameProblem.letters,
        'аnna': NameProblem.letters,
        '_anna': NameProblem.start,
        '.anna': NameProblem.start,
        '-': NameProblem.start,
        '2026': NameProblem.onlyDigits,
        'a' * 64: null,
        'a' * 65: NameProblem.tooLong,
      },
    );
  });

  test('finds the server in a whole ID only', () {
    expect(serverOfId(' @anna:example.org '), 'example.org');
    expect(serverOfId('@anna:example.org:8448'), 'example.org:8448');
    // No name and no address has a colon, so nothing else can be meant.
    expect(serverOfId('anna:example.org'), 'example.org');
    for (final other in [
      'anna',
      'anna@example.org',
      '@anna',
      '@:example.org',
      '@anna:',
      '@anna:example.org/x',
      '@anna:exa mple.org',
      '@anna:evil.example@example.org',
    ]) {
      expect(serverOfId(other), isNull, reason: other);
    }
  });

  test('knows when a server answers somewhere else', () {
    ServerInfo at(String name, String address) =>
        ServerInfo(Uri.parse(address), const {}, name: name);
    for (final (name, address, isElsewhere) in [
      ('example.org', 'https://example.org', false),
      ('example.org', 'https://matrix.example.org', false),
      ('example.org:8448', 'https://example.org:8448', false),
      ('example.org', 'https://example.com', true),
      ('example.org', 'https://notexample.org', true),
      ('example.org', 'https://example.org.evil.example', true),
    ]) {
      expect(at(name, address).answersElsewhere, isElsewhere, reason: address);
    }
    expect(
      ServerInfo(Uri.parse('https://example.org'), {}).name,
      'example.org',
    );
  });

  test('an error says how long to wait, and nothing else', () {
    const error = AccountException(
      AccountFailure.tooManyAttempts,
      null,
      Duration(minutes: 2),
    );
    expect('$error', 'AccountException(tooManyAttempts)');
  });
}
