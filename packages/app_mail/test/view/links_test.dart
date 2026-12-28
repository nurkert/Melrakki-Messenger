// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/links.dart';
import 'package:test/test.dart';

void main() {
  final links = LinkReader(known: ['bank.com', 'lantern.example']);
  ShownLink? read(String address, String text) => links.read(address, text);
  Set<LinkDoubt> doubts(String address, String text) =>
      read(address, text)!.doubts;

  test('only links that a system may open', () {
    for (final address in [
      'javascript:alert(1)',
      'java\nscript:alert(1)',
      ' JavaScript:alert(1)',
      'data:text/html,x',
      'file:///etc/passwd',
      'cid:a',
      'vbscript:x',
      'intent://x#Intent;end',
      'ms-word:ofe|u|https://evil.example/',
      '/only/a/path',
      '#top',
      'https://',
      'http:///x',
      'https://[broken',
      'https://lantern.example/${'a' * 9000}',
    ]) {
      expect(read(address, 'x'), isNull, reason: address);
    }
    expect(links.read(null, 'x'), isNull);
    expect(read('https://lantern.example/a', 'x')!.place, 'lantern.example');
    expect(read('ht\ntps://lantern.example/a', 'x')!.target.path, '/a');
    expect(read('matrix:r/lamp:example.org', 'x')!.place, 'r/lamp:example.org');
  });

  test('a text that names another place', () {
    const other = {LinkDoubt.otherPlace};
    expect(doubts('https://evil.com/login', 'www.bank.com'), other);
    expect(doubts('https://evil.com/', 'Go to https://bank.com/now!'), other);
    expect(doubts('https://evil.com/', 'BANK.com'), other);
    expect(doubts('https://bank.com.evil.com/', 'bank.com'), other);
    expect(doubts('https://evil.example/', 'www.bank.example'), other);
    // Neither many spaces nor another name in front can hide it.
    expect(doubts('https://evil.com/', '${' \n' * 400}www.bank.com'), other);
    expect(doubts('https://evil.com/', 'evil.com www.bank.com'), other);
    expect(doubts('https://bank.com/', 'www.bank.com'), isEmpty);
    expect(doubts('https://login.bank.com/a', 'bank.com'), isEmpty);
    expect(doubts('https://bank.com/', 'Your bank'), isEmpty);
    expect(doubts('https://bank.com/', 'Offer.pdf'), isEmpty);
    expect(doubts('https://bank.com/', 'Write to ada@example.org'), isEmpty);
    // Two people under one suffix have nothing to do with each other.
    expect(doubts('https://a.github.io/', 'b.github.io'), other);
  });

  test('a domain that imitates another one', () {
    final link = read('https://b\u0430nk.com/', 'Sign in')!;
    expect(link.doubts, {LinkDoubt.imitation});
    // The letters that cheat are not shown as they look.
    expect(link.place, 'xn--bnk-6cd.com');
    expect(doubts('https://xn--bnk-6cd.com/', 'Sign in'), {
      LinkDoubt.imitation,
    });
    expect(
      doubts('https://bank.com/', 'b\u0430nk.com'),
      contains(LinkDoubt.otherPlace),
    );
    expect(doubts('https://xn--mnchen-3ya.de/', 'x'), isEmpty);
    expect(read('https://xn--mnchen-3ya.de/', 'x')!.place, 'münchen.de');
  });

  test('signs in front of the domain', () {
    final link = read('https://bank.com@evil.com/', 'Sign in')!;
    expect(link.doubts, contains(LinkDoubt.hiddenPlace));
    expect(link.place, 'evil.com');
  });

  test('a mail to somebody', () {
    final link = read(
      'mailto:ada@example.org?subject=Hi%20you&attach=/etc/passwd&bcc=spy@evil.com&cc=a@evil.com',
      'Write',
    )!;
    expect('${link.target}', 'mailto:ada@example.org?subject=Hi%20you');
    expect(link.place, 'ada@example.org');
    expect(link.doubts, isEmpty);
    expect(doubts('mailto:spy@evil.com', 'ada@example.org'), {
      LinkDoubt.otherPlace,
    });
    expect(doubts('mailto:ada@example.org', 'Ada@Example.org'), isEmpty);
    expect(read('mailto:a@example.org?subject=%FF', 'x'), isNull);
    // Somebody who gets it without being named.
    for (final (address, text, isOdd) in [
      ('mailto:ada@example.org,spy@evil.com', 'ada@example.org', true),
      ('mailto:ada@example.org;spy@evil.com', 'Write', true),
      ('mailto:xada@example.org', 'ada@example.org', true),
      ('mailto:ada@example.org', 'ada@example.org or bob@example.org', true),
      (
        'mailto:a@example.org,b@example.org',
        'a@example.org b@example.org',
        false,
      ),
    ]) {
      expect(
        doubts(address, text),
        isOdd ? {LinkDoubt.otherPlace} : isEmpty,
        reason: address,
      );
    }
    // A line of the head is not to be had.
    expect(read('mailto:a@example.org%0D%0ABcc:spy@evil.com', 'x'), isNull);
    expect(
      '${read('mailto:a@example.org?subject=1+1%0ABcc:%20x', 'x')!.target}',
      'mailto:a@example.org?subject=1%2B1%20Bcc%3A%20x',
    );
    expect(read('mailto:%E2%80%AEa@example.org', 'x')!.place, 'a@example.org');
  });

  test('a number', () {
    expect(doubts('tel:+4930123456', '030 / 123 456'), isEmpty);
    expect(doubts('tel:+4930123456', '0900 555 777'), {LinkDoubt.otherPlace});
    expect(doubts('tel:+4930123456', 'Call us'), isEmpty);
    expect('${read('tel:+49-30/12(34)', 'x')!.target}', 'tel:+49301234');
    // Commands for the network, and numbers that go on dialling.
    for (final number in [
      '*21*0900555777%23', '%2A%2A21%2A1%23', '*%2306%23', '0301,,900', //
      '030p1', '%FF', '', '+', '1;x=1,2,3#',
    ]) {
      final link = read('tel:$number', 'x');
      expect(
        link == null || '${link.target}' == 'tel:1',
        isTrue,
        reason: number,
      );
    }
  });
}
