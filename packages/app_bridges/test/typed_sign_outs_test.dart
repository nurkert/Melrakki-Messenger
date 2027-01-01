// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final book = ProfileBook.read(bundledProfiles());
  final start = DateTime.utc(2026, 12, 27, 12);

  /// What is read of [lines], each with `> ` before what the user has typed.
  List<String> read(String service, List<String> lines) {
    final profile = book.profiles.firstWhere(
      (one) => one.service?.value == service,
    );
    return [
      for (final word
          in TypedSignOuts(ReplyReader(profile, server: 'example.test')).read([
            for (final (i, line) in lines.indexed)
              (
                isBot: !line.startsWith('> '),
                message: BotMessage.fromContent({
                  'msgtype': 'm.text',
                  'body': line.startsWith('> ') ? line.substring(2) : line,
                }),
                time: start.add(Duration(minutes: i)),
              ),
          ]))
        switch (word) {
          TypedSignOut(:final login, :final time) =>
            '${time.minute} out $login',
          TypedSignIn(:final name, :final time) => '${time.minute} in $name',
        },
    ];
  }

  test('the command names the account, the bot says that it worked', () {
    for (final command in [
      'logout one',
      '!signal  logout one',
      ' Logout one ',
    ]) {
      expect(read('signal', ['> $command', 'Logged out']), ['1 out one']);
    }
    expect(read('signal', ['> logout one']), isEmpty);
    expect(read('signal', ['Logged out']), isEmpty);
    expect(read('signal', ['> please logout one', 'Logged out']), isEmpty);
    expect(
      read('signal', ['> logout', 'Usage: `logout`', 'Logged out']),
      isEmpty,
    );
  });

  test('several are answered in their order, a refused one by none', () {
    expect(
      read('signal', [
        '> logout one',
        '> logout two',
        '> logout three',
        'Logged out',
        'Login `two` not found',
        'some remark',
        'Logged out',
        'Successfully logged in as Anna',
      ]),
      ['3 out one', '6 out three', '7 in Anna'],
    );
  });

  test('a bot with one account needs no name for it', () {
    expect(read('discord', ['> !discord logout', 'Logged out successfully.']), [
      '1 out null',
    ]);
  });
}
