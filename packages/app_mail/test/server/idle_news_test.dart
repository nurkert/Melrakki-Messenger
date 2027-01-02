// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A mail that comes while the folder is being read. Needs
// sh tool/with_mail_server.sh.
@Timeout(Duration(minutes: 1))
library;

import 'package:test/test.dart';

import '../support/mail_servers.dart';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }

  test('what the server told before nobody waits for', () async {
    final user = someone('idle');
    await deliver(user, [inventedMail(to: user)]);
    final session = await imap(user);
    addTearDown(session.close);
    await session.select('INBOX');
    await deliver(user, [inventedMail(to: user, subject: 'Second')]);
    // The server tells of it with the next answer, and not once more.
    await session.ask();
    final clock = Stopwatch()..start();
    await session.idle(const Duration(seconds: 20));
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
    // Whoever has read the folder since waits again.
    await session.select('INBOX');
    await session.mailsAt(1, 2);
    clock.reset();
    await session.idle(const Duration(seconds: 1));
    expect(clock.elapsed, greaterThan(const Duration(milliseconds: 900)));
  });
}
