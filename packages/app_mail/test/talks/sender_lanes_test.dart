// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

void main() {
  test('mails stand together under the address that a reader sees', () {
    for (final (address, lane) in [
      ('News@Hut.Example.org', 'news@hut.example.org'),
      ('news+1@hut.example.org', 'news+1@hut.example.org'),
      ('no-reply-7f3a9c@hut.example.org', 'no-reply@hut.example.org'),
      ('noreply.2026.x9@hut.example.org', 'noreply@hut.example.org'),
      // What it says is no code.
      ('noreply-orders@hut.example.org', 'noreply-orders@hut.example.org'),
      // Nobody knows whether that is one person.
      ('lea-2@hut.example.org', 'lea-2@hut.example.org'),
      (
        'support_at_hut-example_org_24abcdefgh1998_1dc45c31@icloud.com',
        'support@hut-example.org',
      ),
      ('hut.lists', null),
      ('', null),
    ]) {
      expect(senderLane(address), lane, reason: address);
    }
  });

  test('an address is called by what it is for', () {
    for (final (local, kind) in [
      ('newsletter', SenderKind.newsletter),
      ('hut-news2', SenderKind.newsletter),
      ('Sicherheit', SenderKind.security),
      ('account-security', SenderKind.security),
      ('rechnungen', SenderKind.billing),
      ('no-reply-orders', SenderKind.orders),
      ('versand', SenderKind.delivery),
      ('no-reply', SenderKind.notices),
      ('noreply-7f3a9c', SenderKind.notices),
      ('notifications', SenderKind.notices),
      ('info', null),
      ('lea', null),
      ('newsroom', null),
    ]) {
      expect(senderKind('$local@hut.example.org'), kind, reason: local);
    }
  });
}
