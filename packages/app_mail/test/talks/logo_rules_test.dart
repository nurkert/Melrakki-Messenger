// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/talks/logo_rules.dart';
import 'package:test/test.dart';

LogoWitness _mail({
  String from = 'news@mail.example.net',
  String name = 'Lantern',
  VerdictResult? verdict,
  bool waits = false,
}) =>
    (from: MailAddress.of(from, name), verdict: verdict, isToBeChecked: waits);

String? _domain(
  List<LogoWitness> mails, [
  ConversationKind kind = ConversationKind.person,
]) => logoOwner(kind, mails)?.domain;

void main() {
  const verified = VerdictResult.verified;
  const unverified = VerdictResult.unverified;

  test('a logo needs a domain that has spoken', () {
    expect(_domain([_mail(verdict: verified)]), 'example.net');
    expect(
      _domain([_mail(verdict: unverified), _mail(verdict: verified)]),
      'example.net',
    );
    // Nobody could look at the old ones.
    expect(_domain([_mail(), _mail()]), 'example.net');
    expect(_domain([_mail(verdict: unverified)]), isNull);
    expect(_domain([_mail(verdict: unverified), _mail()]), isNull);
    expect(_domain([_mail(waits: true)]), isNull, reason: 'in a moment');
    expect(_domain([_mail(verdict: VerdictResult.failed)]), isNull);
    expect(_domain([]), isNull, reason: 'the user has only written there');
  });

  test('several addresses of one house have its logo', () {
    expect(
      _domain([
        _mail(from: 'no_reply@email.example.net', verdict: verified),
        _mail(from: 'news@inside.example.net'),
        _mail(from: 'shop@example.net', verdict: unverified),
      ]),
      'example.net',
    );
    // Joined by the user: the newest house, and only what it has sent counts.
    final joined = [
      _mail(from: 'a@example.com', verdict: unverified),
      _mail(from: 'b@example.net', verdict: verified),
    ];
    expect(_domain(joined), isNull);
    expect(_domain(joined.reversed.toList()), 'example.net');
  });

  test('unclear senders and the user have none', () {
    final mails = [_mail(verdict: verified)];
    expect(_domain(mails, ConversationKind.unclear), isNull);
    expect(_domain(mails, ConversationKind.self), isNull);
  });

  test('a letter to customers has one, a list of people has none', () {
    const list = ConversationKind.list;
    expect(_domain([_mail(), _mail()], list), 'example.net');
    expect(_domain([_mail(), _mail(from: 'ben@example.net')], list), isNull);
  });

  test('people at a provider have none, whoever they say they are', () {
    expect(
      _domain([_mail(from: 'lantern@gmail.com', verdict: verified)]),
      isNull,
    );
    expect(
      _domain([_mail(name: 'post@example.com', verdict: verified)]),
      isNull,
    );
  });

  test('behind Hide My Email stands the one who writes', () {
    const relayed =
        'post_at_mail_example_net_24abcdefgh1998_1dc45c31@icloud.com';
    final found = logoOwner(ConversationKind.person, [_mail(from: relayed)]);
    expect(found?.domain, 'example.net');
    expect(found?.from.address, 'post@mail.example.net');
  });
}
