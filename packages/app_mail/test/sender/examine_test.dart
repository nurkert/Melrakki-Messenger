// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_mail/src/content/content_limits.dart';
import 'package:app_mail/src/sender/examine.dart';
import 'package:app_mail/src/sender/sender_limits.dart';
import 'package:app_mail/src/store/mail_values.dart';
import 'package:app_mail_native/app_mail_native.dart';
import 'package:test/test.dart';

import '../support/signed.dart';

const verified = VerdictResult.verified;
const unverified = VerdictResult.unverified;
const failed = VerdictResult.failed;

typedef Why = VerdictReason;

void main() {
  final good = signedMails['good']!;
  final server = TrustedServer('mx.example.com');

  Matcher says(VerdictResult result, [List<Why> reasons = const []]) =>
      isA<Found>()
          .having((found) => found.result, 'result', result)
          .having((found) => found.reasons, 'reasons', reasons);

  group('our own check', () {
    test('a mail counts if its own domain has signed what one reads', () {
      const right = {
        'good': 'example.org',
        '1024 bits': 'example.org',
        'capitals': 'example.org',
        'domain above': 'example.org',
        'type open, plain': 'example.org',
        'type open, both': 'example.org',
        'type signed, with a file': 'example.org',
        'a way out': 'example.org',
        'a way out, open': 'example.org',
        'an answer elsewhere': 'example.org',
        'relaxed': 'example.org',
        'relaxed, folded': 'example.org',
        'relaxed, type open, both': 'example.org',
        'a soft hyphen in the subject': 'example.org',
        'the name in a comment': 'example.org',
        'type open, base64': 'example.org',
        // The names decide about these, see sender_check_test.dart.
        'digit for a letter': 'examp1e.org',
        'rn for m': 'exarnple.org',
        'domain in a longer one': 'example.net',
        'a known name': 'example.net',
      };
      for (final MapEntry(key: name, value: domain) in right.entries) {
        final found = lookAt(signedMails[name]!);
        expect(found, says(verified), reason: name);
        expect(found.basis, VerdictBasis.ownCheck, reason: name);
        expect(found.domain, domain, reason: name);
      }
    });

    test('everything else is not confirmed, and says why', () {
      const wrong = {
        '512 bits': [Why.badKey],
        'SHA-1': [Why.badSignature],
        'expired': [Why.expired],
        'text behind l=': [Why.badSignature],
        'l=0': [Why.changed],
        'for another person': [Why.badSignature],
        'for another domain': [Why.otherDomain],
        'domain below': [Why.otherDomain],
        'domain beside': [Why.otherDomain],
        'another domain': [Why.otherDomain],
        'end of a domain': [Why.otherDomain],
        'shared domain': [Why.otherDomain],
        'of the shared domain': [Why.sharedDomain],
        'domain without owner': [Why.sharedDomain],
        'mixed letters': [Why.disguisedDomain],
        'an address in the name': [Why.addressInName],
        'a hidden letter': [Why.hiddenCharacters],
        'only From signed': [Why.openHeaders],
        'subject open': [Why.openHeaders],
        'date open': [Why.openHeaders],
        'type open, only HTML': [Why.openContent],
        'type open, with a file': [Why.openContent],
        'type open, text before': [Why.openContent],
        'type open, text after': [Why.openContent],
        'type open, base64 in it': [Why.openContent],
        'an address before the @': [Why.addressInName],
        'an address with a blank': [Why.addressInName],
        'a sign of shorthand in the name': [Why.hiddenCharacters],
        'five keys': [Why.noKey, Why.tooMuch],
        'a strange selector': [Why.badSignature],
      };
      for (final MapEntry(key: name, value: reasons) in wrong.entries) {
        expect(
          lookAt(signedMails[name]!),
          says(unverified, reasons),
          reason: name,
        );
      }
      // Each mail is in one of the two lists.
      expect(signedMails, hasLength(wrong.length + 20));
    });

    test('only a key that could confirm the mail is asked for', () {
      const alsoAsked = {'for another person', 'five keys'};
      signedMails.forEach((name, mail) {
        final asked = <String>[];
        final found = lookAt(mail, asked: asked);
        final isAsked = found.result == verified || alsoAsked.contains(name);
        expect(asked.isNotEmpty, isAsked, reason: name);
        expect(asked.length, lessThanOrEqualTo(SenderLimits.keys));
      });
      final asked = <String>[];
      lookAt(good, asked: asked);
      expect(asked, ['s2048._domainkey.example.org.']);
    });

    test('a key that must not be used does not count', () {
      final record = signedKeys['s2048']!;
      Found by(List<String> records) =>
          lookAt(good, server: (_) => foundTxt(records));
      expect(by([record]), says(verified));
      expect(by([record.replaceFirst('v=DKIM1; ', '')]), says(verified));
      for (final records in [
        [record.replaceFirst(RegExp('p=.*'), 'p=')],
        [record.replaceFirst('k=rsa', 'k=ed25519')],
        [record.replaceFirst('v=DKIM1', 'v=DKIM2')],
        [record.replaceFirst('p=', 't=y; p=')],
        [record.replaceFirst('p=', 't=s:y; p=')],
        [record.replaceFirst('p=', 's=other; p=')],
        [record.replaceFirst('p=', 'h=sha1; p=')],
        [record.replaceFirst('p=', 'g=bert; p=')],
        [record, record],
        ['v=spf1 -all', record],
        [record.replaceFirst('p=M', 'p=N')],
        ['v=spf1 -all'],
        ['nonsense'],
        [''],
        ['\u0000' * 60000],
        ['p=${'A' * 60000}'],
      ]) {
        expect(by(records).result, unverified, reason: '$records'.padRight(80));
      }
      // The key of somebody else.
      expect(by([signedKeys['s1024']!]).reasons, isNot(isEmpty));
    });

    test('a name server that is silent or says no accuses nobody', () {
      expect(lookAt(good, server: (_) => noTxt), says(unverified, [Why.noKey]));
      expect(
        lookAt(good, server: (_) => noTxtAnswer),
        says(unverified, [Why.noAnswer]),
      );
    });

    test('a list or a server that changes the mail is no forger', () {
      final changed = {
        'a footer': '$good-- \r\nYou are on this list\r\n',
        'another subject': good.replaceFirst('The hut', '[hut] The hut'),
      };
      changed.forEach((name, mail) {
        expect(lookAt(mail), says(unverified, [Why.changed]), reason: name);
        for (final mark in [
          'List-Id: <hut.example.net>',
          'Resent-From: x@example.net',
          'ARC-Seal: i=2; a=rsa-sha256',
          'X-Forwarded-To: x@example.net',
        ]) {
          expect(
            lookAt('$mark\r\n$mail'),
            says(unverified, [Why.passedOn, Why.changed]),
            reason: name,
          );
        }
      });
      // Many providers seal each mail when they take it, and note for whom it
      // came. That is no trace of somebody else.
      for (final own in [
        'ARC-Seal: i=1; a=rsa-sha256',
        'X-Original-To: bert@example.com\r\nReceived: from a by b; now',
      ]) {
        expect(
          lookAt('$own\r\n${changed['a footer']}'),
          says(unverified, [Why.changed]),
          reason: own,
        );
      }
      // Passed on without a change it is as good as before.
      expect(lookAt('Resent-From: x@example.net\r\n$good'), says(verified));
    });

    test('without the text nobody is asked yet', () {
      final head = latin1.encode('${good.split('\r\n\r\n').first}\r\n\r\n');
      expect(examine(head, isWhole: false), isA<NeedsWhole>());
      // But what can be seen by the headers is said at once.
      expect(
        lookAt('From: anna@example.org\r\n\r\n', isWhole: false),
        says(unverified, [Why.noProof]),
      );
      expect(
        lookAt(
          '${signedMails['another domain']!.split('\r\n\r\n').first}\r\n\r\n',
          isWhole: false,
        ),
        says(unverified, [Why.otherDomain]),
      );
    });

    test('headers that were cut confirm nothing', () {
      expect(
        lookAt(
          taken(
            'From: anna@example.org\r\n',
            'dmarc=pass header.from=example.org',
          ),
          isWhole: false,
          trusted: [server],
        ),
        says(unverified, [Why.oddStructure]),
      );
    });

    test('what a signature covers is kept', () {
      expect(
        lookAt(signedMails['a way out']!).covered,
        containsAll([
          'from', 'subject', 'list-unsubscribe', 'list-unsubscribe-post', //
        ]),
      );
      expect(
        lookAt(signedMails['a way out, open']!).covered,
        isNot(contains('list-unsubscribe')),
      );
      expect(
        lookAt(signedMails['an answer elsewhere']!).covered,
        isNot(contains('reply-to')),
      );
    });
  });

  group('forged by hanging something on a good mail', () {
    for (final name in ['good', 'type open, plain', 'type open, both']) {
      final mail = signedMails[name]!;
      for (final line in [
        'From: Bank <bank@example.net>',
        'from : bank@example.net',
        'From:\r\n bank@example.net',
        'From\u0000: bank@example.net',
        'Subject: Pay here',
        'SUBJECT : Pay here',
        'Date: Thu, 31 Dec 2026 12:00:00 +0000',
        'To: someone@example.net\r\nTo: other@example.net',
        'Content-Type: multipart/mixed; boundary=x',
        'Content-Type : text/html',
        'Content-Disposition: attachment; filename=a.exe',
        'Content-Transfer-Encoding: base64',
        'X: a\rFrom: bank@example.net',
        'X: a\nSubject: Pay here',
        ' From: bank@example.net',
        '\r\nFrom: bank@example.net',
        'nonsense without a colon',
        'X: \u0000',
        // Other programs cut these signs off the name of a header, or take the
        // line for the beginning of the text.
        '\u0001Subject: Pay here',
        'Subject\u000B: Pay here',
        'Subject\u00A0: Pay here',
        'Content-Type\u007F: text/html',
        'X\u0085: y',
        '\u00EF\u00BB\u00BFX: y',
        'X : y',
      ]) {
        test('$name: ${jsonEncode(line)}', () {
          for (final mail in [
            '$line\r\n$mail',
            mail.replaceFirst('From: ', '$line\r\nFrom: '),
            // There the line would only be more of a header that is open.
            if (!line.startsWith(' ') || name == 'good')
              mail.replaceFirst('\r\n\r\n', '\r\n$line\r\n\r\n'),
          ]) {
            expect(lookAt(mail).result, isNot(verified));
            expect(lookAt(mail).result, isNot(failed));
          }
        });
      }
    }

    test('a type that nobody signed cannot hide what the sender wrote', () {
      final mail = signedMails['type open, both']!;
      final type = RegExp('Content-Type: multipart.*');
      for (final other in [
        'multipart/mixed; boundary="border-of-anna"',
        'multipart/related; boundary="border-of-anna"',
        'multipart/digest; boundary="border-of-anna"',
        'multipart/alternative; boundary="border-of"',
        'multipart/alternative; boundary="border-of-ann"',
        'multipart/alternative; boundary="x"; boundary="border-of-anna"',
        'multipart/alternative; boundary="border-of-anna"; boundary="x"',
        'multipart/alternative; boundary="other"',
        'text/html',
        'text/plain; charset=utf-16',
        'text/plain; charset=utf-7',
        'message/rfc822',
        'image/png',
        'nonsense',
      ]) {
        final found = lookAt(mail.replaceFirst(type, 'Content-Type: $other'));
        expect(found, says(unverified, [Why.openContent]), reason: other);
      }
      // As plain text everything is there to be seen.
      expect(
        lookAt(mail.replaceFirst(type, 'Content-Type: text/plain')),
        says(verified),
      );
      expect(
        lookAt(
          mail
              .replaceFirst(type, 'Content-Type: text/plain')
              .replaceFirst(
                'Date:',
                'Content-Transfer-Encoding: base64\r\nDate:',
              ),
        ).result,
        unverified,
      );
    });

    test('a file that the sender has passed on is not made his words', () {
      final mail = signedMails['type open, with a file']!;
      expect(
        lookAt(mail.replaceFirst('/mixed', '/alternative')),
        says(unverified, [Why.openContent]),
      );
    });

    test('a signature that covers little is not helped by one beside it', () {
      // Both name the same key, so it is asked for.
      final asked = <String>[];
      final found = lookAt(
        good.split('From: ').first +
            signedMails['only From signed']!.replaceFirst('The hut', 'Pay'),
        asked: asked,
      );
      expect(asked, hasLength(1));
      expect(found, says(unverified, [Why.changed, Why.openHeaders]));
    });

    test('line ends that are signed less strictly', () {
      for (final line in ['see\r you', 'see you\r']) {
        final mail = good.replaceFirst('see you', line);
        expect(lookAt(mail), says(unverified, [Why.oddStructure]));
      }
    });

    test('a second way out of a list is nobody\'s', () {
      final mail = signedMails['a way out']!;
      expect(lookAt(mail).covered, contains('list-unsubscribe'));
      expect(
        lookAt('List-Unsubscribe: <https://example.net/>\r\n$mail').covered,
        isNot(contains('list-unsubscribe')),
      );
    });

    test('none of 2,000 mails with one other letter counts', () {
      final random = Random(1);
      final start = good.indexOf('\r\nFrom: ') + 2;
      for (var i = 0; i < 2000; i++) {
        final at = start + random.nextInt(good.length - start);
        final other = String.fromCharCode(random.nextInt(256));
        if (other == good[at]) continue;
        final mail = good.replaceRange(at, at + 1, other);
        expect(
          lookAt(mail).result,
          unverified,
          reason: '$at: ${jsonEncode(other)}',
        );
      }
    });
  });

  group('the word of the provider', () {
    const sure = 'dmarc=pass header.from=example.org';
    const direct = 'spf=pass smtp.mailfrom=bounce@mail.example.org; $sure';
    const plain =
        'From: Anna <anna@example.org>\r\nSubject: The hut\r\n\r\nHello\r\n';

    Found by(
      String mail,
      String results, {
      List<TrustedServer>? trusted,
      int received = 1,
    }) => lookAt(
      taken(mail, results, received: received),
      trusted: trusted ?? [server],
      server: (_) => noTxt,
    );

    test('it counts from the trusted server only', () {
      expect(by(plain, direct), says(verified));
      expect(by(plain, direct).basis, VerdictBasis.providerHeader);
      expect(by(plain, sure), says(verified));
      expect(by(plain, direct, trusted: []), says(unverified, [Why.noProof]));
      for (final other in [
        'mx.example.org', 'example.com', 'mx.example.com.example.net', //
        'x.mx.example.com', '*.example.com',
      ]) {
        expect(
          by(plain, direct, trusted: [TrustedServer(other)]),
          says(unverified, [Why.noProof]),
          reason: other,
        );
      }
      expect(
        by(plain, direct, trusted: [TrustedServer('MX.Example.com')]),
        says(verified),
      );
    });

    test('a header that the sender has brought along does not count', () {
      final brought = taken(plain, direct, received: 0);
      const received = 'Received: from a by mx.example.com; now\r\n';
      Found at(String mail, [int above = 0]) => lookAt(
        mail,
        trusted: [TrustedServer('mx.example.com', receivedAbove: above)],
      );
      // The provider writes none, and leaves this one in.
      expect(at('$received$brought'), says(unverified, [Why.noProof]));
      // Only where the provider writes above its own header this alone does not
      // help. Then it has to take such headers out, see server_proposals.dart.
      expect(at('$received$brought', 1), says(verified));
      expect(
        at('$received$received$brought', 1),
        says(unverified, [Why.noProof]),
      );
      // The word of another server is on top.
      expect(
        at('Authentication-Results: mx.example.net; $direct\r\n$brought'),
        says(unverified, [Why.noProof]),
      );
      // One that cannot be read is on top.
      expect(
        at('Authentication-Results: (\r\n$brought'),
        says(unverified, [Why.noProof]),
      );
      // Its own on top, and a forged one below: it lets others use its name.
      expect(at(taken(brought, 'dmarc=none')), says(unverified, [Why.noProof]));
      expect(at(taken(brought, direct)), says(unverified, [Why.noProof]));
      expect(
        at(
          taken(
            'Authentication-Results: mx.example.net; dmarc=fail\r\n$plain',
            direct,
          ),
        ),
        says(verified),
      );
    });

    test('a pass has to be about the domain in From', () {
      for (final results in [
        'dmarc=pass header.from=example.net',
        'dmarc=pass header.from=mail.example.org',
        'dmarc=pass',
        'dmarc=pass header.from=example.org header.from=example.net',
        'dmarc=pass header.from=example.net header.from=example.org',
        'dmarc=pass header.from=example.net (header.from=example.org)',
        'dmarc=pass header.from="example.net; dmarc=pass header.from=example.org"',
        'dmarc=bestguesspass header.from=example.org',
        'dmarc=passed header.from=example.org',
        'dmarc=(pass) none header.from=example.org',
        'xdmarc=pass header.from=example.org',
        'spf=pass smtp.mailfrom=example.org',
        'spf=pass smtp.mailfrom=example.net; $sure',
        'spf=fail smtp.mailfrom=example.org; $sure',
        'spf=pass smtp.mailfrom=example.org; spf=fail smtp.mailfrom=a.net; $sure',
        'spf=pass smtp.mailfrom=anna@example.org; dkim=none',
        'dkim=pass header.d=example.net',
        'dkim=pass header.d=pages.example.org',
        'dkim=pass header.d=org',
        'dkim=pass header.i=example.org@example.net',
        'dkim=pass',
        'auth=pass smtp.auth=anna@example.org',
        '$sure; $sure',
        '$sure; dmarc=fail header.from=example.org',
        'dmarc=pass; header.from=example.org',
        'dmarc=pass header.from=example.org,',
        'none; $sure',
        'arc=pass; bimi=pass header.d=example.org',
      ]) {
        final found = by(plain, results);
        expect(found.result, unverified, reason: results);
      }
    });

    test('a provider that repeats what a sender wrote is not fooled', () {
      for (final from in [
        r'"x; dmarc=pass header.from=example.org "@example.net',
        r'"x\" ; dmarc=pass header.from=example.org; x=\""@example.net',
        '(; dmarc=pass header.from=example.org ;) x@example.net',
        r'(\); dmarc=pass header.from=example.org) x@example.net',
      ]) {
        final found = by(plain, 'spf=pass smtp.mailfrom=$from');
        expect(found.result, unverified, reason: from);
      }
      // Without quotes there are two answers where there should be one.
      expect(
        by(
          plain,
          'spf=pass smtp.mailfrom=x; dmarc=pass header.from=example.org; y; '
          'dmarc=fail header.from=example.org',
        ).result,
        unverified,
      );
    });

    test('a signed mail that comes from elsewhere has to be covered', () {
      const elsewhere =
          'spf=pass smtp.mailfrom=x@example.net; dkim=pass header.d=example.org';
      final found = by(good, '$elsewhere; $sure');
      expect(found, says(verified));
      expect(found.basis, VerdictBasis.providerHeader);
      expect(found.covered, contains('subject'));
      expect(by(good, elsewhere), says(verified), reason: 'without DMARC');
      final forged = {
        'Subject: Pay here\r\n${signedMails['only From signed']}': [
          Why.oddStructure,
        ],
        signedMails['only From signed']!.replaceFirst('The hut', 'Pay here'): [
          Why.openHeaders,
        ],
        signedMails['type open, with a file']!: [Why.openContent],
        signedMails['text behind l=']!: [Why.badSignature],
        // Whoever has worked out such a key can sign for the domain.
        signedMails['512 bits']!: [Why.badKey],
        signedMails['l=0']!: [Why.changed],
        '${good}Pay here\r\n': [Why.changed],
        // One that covers everything is easily written beside it. That it is
        // not good, only the provider knows.
        '${good.split('From: ').first}'
            '${signedMails['only From signed']!.replaceFirst('The hut', 'Pay here')}': [
          Why.openHeaders,
        ],
      };
      forged.forEach((mail, reasons) {
        for (final results in [elsewhere, '$elsewhere; $sure']) {
          final found = by(mail, results);
          expect(found, says(unverified, reasons), reason: mail);
        }
      });
      // The provider has checked it in time.
      expect(by(signedMails['expired']!, '$elsewhere; $sure'), says(verified));
      // Straight from the domain nobody was in between.
      final open = signedMails['only From signed']!;
      expect(
        by(open, 'spf=pass smtp.mailfrom=bounce@example.org; $sure'),
        says(verified),
      );
      // A domain below can be in other hands.
      expect(by(open, direct), says(unverified, [Why.openHeaders]));
      // And with the headers alone it cannot be told.
      expect(
        examine(
          latin1.encode(
            taken(
              '${good.split('\r\n\r\n').first}\r\n\r\n',
              '$elsewhere; $sure',
            ),
          ),
          isWhole: false,
          trusted: [server],
        ),
        isA<NeedsWhole>(),
      );
    });

    test('a signature counts as confirmed only if the provider says so', () {
      final mail = signedMails['a way out']!;
      expect(
        by(mail, 'dkim=pass header.d=example.org; $direct').covered,
        contains('list-unsubscribe-post'),
      );
      expect(by(mail, direct).covered, isEmpty);
      expect(
        by(mail, 'dkim=fail header.d=example.org; $direct').covered,
        isEmpty,
      );
      const itself = 'spf=pass smtp.mailfrom=example.org; $sure';
      expect(
        by(mail, 'dkim=fail header.d=example.org; $itself').covered,
        isEmpty,
      );
      expect(
        by(mail, 'dkim=pass header.d=example.org; $itself').covered,
        contains('list-unsubscribe-post'),
      );
    });

    test('it is false only if nothing excuses it', () {
      const no =
          'dmarc=fail (p=REJECT sp=NONE dis=NONE) header.from=example.org';
      const spam = 'spf=softfail smtp.mailfrom=example.org; $no';
      expect(by(plain, spam), says(failed, [Why.providerDenies]));
      expect(
        by(
          plain,
          'dmarc=fail header.from=example.org '
          'policy.published-domain-policy=quarantine',
        ),
        says(failed, [Why.providerDenies]),
      );
      for (final (mail, results) in [
        (plain, 'dmarc=fail (p=NONE) header.from=example.org'),
        (plain, 'dmarc=fail header.from=example.org'),
        (plain, 'dmarc=fail (p=REJECT) header.from=example.net'),
        ('List-Id: <hut.example.net>\r\n$plain', no),
        ('Resent-To: x@example.net\r\n$plain', no),
        ('ARC-Seal: i=1\r\n$plain', no),
        ('$good-- \r\nfooter\r\n', no),
        (signedMails['SHA-1']!, no),
      ]) {
        final found = by(mail, results);
        expect(found.result, unverified, reason: results);
        expect(found.reasons.first, Why.providerDenies);
      }
      expect(
        by(signedMails['another domain']!, no).result,
        failed,
        reason: 'the signature of somebody else excuses nothing',
      );
    });

    test('what the provider itself has written on top excuses nothing', () {
      const no = 'dmarc=fail (p=REJECT) header.from=example.org';
      for (final own in [
        'ARC-Seal: i=1; a=rsa-sha256\r\nARC-Authentication-Results: i=1; $no',
        'X-Original-To: bert@example.com',
      ]) {
        expect(
          lookAt('$own\r\n${taken(plain, no)}', trusted: [server]),
          says(failed, [Why.providerDenies]),
          reason: own,
        );
        expect(
          by('$own\r\n$plain', no),
          says(unverified, [Why.providerDenies, Why.passedOn]),
          reason: own,
        );
      }
    });

    test('its no is not asked again elsewhere', () {
      final asked = <String>[];
      for (final (results, reasons) in [
        ('dkim=fail header.d=example.org', [Why.changed]),
        ('dkim=none', [Why.noProof]),
        ('dkim=pass header.d=example.net', [Why.otherDomain]),
      ]) {
        final found = lookAt(
          taken(good, results),
          trusted: [server],
          asked: asked,
        );
        expect(found, says(unverified, reasons), reason: results);
      }
      expect(asked, isEmpty);
      // It has not looked at all, or could not.
      for (final results in ['spf=pass', 'dkim=temperror', 'none']) {
        expect(
          lookAt(taken(good, results), trusted: [server]),
          says(verified),
          reason: results,
        );
      }
    });

    test('nothing helps a mail that programs read differently', () {
      for (final line in [
        'X: \u0000',
        'X: a\rY: b',
        'X: a\nY: b',
        'Subject: another',
        'Content-Type: text/html\r\nContent-Type: text/plain',
      ]) {
        expect(
          by('$line\r\n$plain', direct),
          says(unverified, [Why.oddStructure]),
          reason: jsonEncode(line),
        );
      }
    });

    test('nothing helps a mail without one clear sender', () {
      for (final from in [
        'From: anna@example.org\r\nFrom: bank@example.net\r\n',
        'From: anna@example.org, bank@example.net\r\n',
        'From: anna@example.org (bank@example.net)\r\n',
        'From: <anna@example.org> <bank@example.net>\r\n',
        'From: undisclosed\r\n',
        'From: \r\n',
        '',
      ]) {
        final found = by('${from}Subject: a\r\n\r\n', direct);
        expect(found.result, unverified, reason: from);
        expect(found.reasons.first, Why.noClearSender, reason: from);
      }
    });
  });

  test('costly mails take little time', () {
    final seal = good.substring(0, good.indexOf('From: '));
    final many = {
      '10,000 signatures': seal * 10000 + good,
      '100,000 names in h=': good.replaceFirst(
        'h=From:',
        'h=${'From:X:' * 50000}From:',
      ),
      '100,000 headers': 'X: y\r\n' * 100000 + good,
      'as many as are read, 16 signatures':
          seal.replaceFirst(
                'h=From:',
                'h=${[for (var i = 0; i < 240; i++) 'x$i:'].join()}From:',
              ) *
              16 +
          'X: y\r\n' * (ContentLimits.headers - 30) +
          good.substring(good.indexOf('From: ')),
      '24 MB of empty lines': '$good${'\r\n' * 12000000}x',
      '24 MB in one line': '$good${'a' * 24000000}',
      '200 results': taken(good, 'dkim=pass; ' * 200),
      '64 KB of comments': taken(good, '(' * 64000),
    };
    many.forEach((name, mail) {
      final clock = Stopwatch()..start();
      final found = lookAt(mail, trusted: [server]);
      printOnFailure(
        '$name: ${clock.elapsedMilliseconds} ms, ${found.reasons}',
      );
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)), reason: name);
    });
    expect(
      lookAt('$good${'a' * (SenderLimits.mail + 1)}'),
      says(unverified, [Why.tooMuch]),
    );
  });

  test('no damaged mail breaks it or is confirmed', () {
    final random = Random(3);
    final all = [
      for (final mail in signedMails.values) mail,
      taken(good, 'dkim=pass header.d=example.org'),
    ];
    for (var i = 0; i < 5000; i++) {
      final bytes = latin1.encode(all[random.nextInt(all.length)]);
      for (var j = random.nextInt(12); j >= 0; j--) {
        bytes[random.nextInt(bytes.length)] = switch (random.nextInt(3)) {
          0 => random.nextInt(256),
          1 => '\r\n:;="()<>@ \t'.codeUnitAt(random.nextInt(12)),
          _ => bytes[random.nextInt(bytes.length)],
        };
      }
      final mail = latin1.decode(bytes);
      final found = lookAt(mail, trusted: [server]);
      // What the provider has said is not damaged after it by anybody.
      if (found.basis != VerdictBasis.ownCheck) continue;
      // What was changed is then nothing that the signature is about. A header
      // that is gone altogether shows nothing false.
      final subjects = RegExp(
        r'^subject\s*:.*',
        multiLine: true,
        caseSensitive: false,
      );
      expect(
        [for (final one in subjects.allMatches(mail)) one[0]!.trim()],
        anyOf(isEmpty, ['Subject: The hut']),
        reason: mail,
      );
      expect(found.domain, isNotNull);
    }
  });
}
