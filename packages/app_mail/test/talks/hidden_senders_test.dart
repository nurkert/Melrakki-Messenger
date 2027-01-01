// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

void main() {
  const random = '24abcdefgh1998', hex = '1dc45c31';
  for (final (address, local, domain) in [
    (
      'support_at_ballet-example_org_${random}_$hex@icloud.com',
      'support',
      'ballet-example.org',
    ),
    (
      'no_reply_at_mail_example_co_uk_${random}_$hex@iCloud.com',
      'no_reply',
      'mail.example.co.uk',
    ),
    // The top domain of Austria is no border.
    ('anna_at_example_at_${random}_$hex@icloud.com', 'anna', 'example.at'),
    (
      'look_at_me_at_example_org_${random}_$hex@icloud.com',
      'look_at_me',
      'example.org',
    ),
    (
      'noreply_at_tm_example_com_abc123def@privaterelay.appleid.com',
      'noreply',
      'tm.example.com',
    ),
    (
      'news_at_example_com_abc123def_$hex@privaterelay.appleid.com',
      'news',
      'example.com',
    ),
    // The last part has letters too.
    (
      'mail_at_example_org_z8jba119cabcd_51qx1998@icloud.com',
      'mail',
      'example.org',
    ),
    // Whoever writes from an address like this one is found, not what it holds.
    (
      'news_at_example_com_${random}_${hex}_at_example_net_${random}_$hex'
          '@icloud.com',
      'news_at_example_com_${random}_$hex',
      'example.net',
    ),
  ]) {
    test('finds who is behind $address', () {
      expect(hiddenSender(address), (local: local, domain: domain));
    });
  }

  for (final address in [
    'support_at_example_org_${random}_$hex@example.org',
    'support_at_example_org_${random}_$hex@icloud.com.example.org',
    'support_at_example_org_${random}_$hex@mail.icloud.com',
    // Without what Apple adds.
    'support_at_example_org@icloud.com',
    'support_at_example_org_$hex@icloud.com',
    'support_at_example_org_${random}_1dc45c3@icloud.com',
    'support_at_example_org_${random}_1dc45c315@icloud.com',
    'support_at_example_org@privaterelay.appleid.com',
    'abc123def@privaterelay.appleid.com',
    // Short enough for an alias that somebody has chosen.
    'a_at_b_example_abcde1@icloud.com',
    // Nothing that could be a sender.
    '_at_example_org_${random}_$hex@icloud.com',
    'support_example_org_${random}_$hex@icloud.com',
    'support_at_example_${random}_$hex@icloud.com',
    'support_at_co_uk_${random}_$hex@icloud.com',
    'support_at_-example_org_${random}_$hex@icloud.com',
    'support_at_example__org_${random}_$hex@icloud.com',
    'support_at_example_org\u202E_${random}_$hex@icloud.com',
    'hide my email',
    '@icloud.com',
    '',
  ]) {
    test('finds nobody behind "$address"', () {
      expect(hiddenSender(address), isNull);
    });
  }

  test('which addresses are of one house', () {
    const relay = '${random}_$hex@icloud.com';
    for (final (one, other, isSame) in [
      ('lea@example.org', 'help@mail.example.org', true),
      ('lea@example.org', 'lea@example.net', false),
      ('lea_at_example_org_$relay', 'help_at_example_org_$relay', true),
      ('lea_at_example_org_$relay', 'help@example.org', true),
      ('lea_at_example_org_$relay', 'help_at_example_net_$relay', false),
      // Strangers.
      ('lea@gmail.com', 'ben@gmail.com', false),
      ('lea@icloud.com', 'ben@icloud.com', false),
      ('Lea@gmail.com', 'lea@gmail.com', true),
      ('lea_at_gmail_com_$relay', 'ben_at_gmail_com_$relay', false),
      ('lea_at_example_org_$relay', 'ben@icloud.com', false),
      ('lea@one.github.io', 'ben@two.github.io', false),
      ('lea@co.uk', 'ben@co.uk', false),
    ]) {
      expect(isSameHouse(one, other), isSame, reason: '$one, $other');
      expect(isSameHouse(other, one), isSame, reason: '$other, $one');
    }
  });

  test('the hidden address of the user is the user', () {
    expect(isHiddenAddress('dune_0x@icloud.com', 'Hide My Email'), isTrue);
    expect(isHiddenAddress('dune_0x@iCloud.com', 'Hide My Email'), isTrue);
    expect(isHiddenAddress('dune_0x@icloud.com', 'Ben'), isFalse);
    expect(isHiddenAddress('ben@example.org', 'Hide My Email'), isFalse);
  });
}
