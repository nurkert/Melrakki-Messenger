// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:app_mail/src/sync/account_line.dart';

import '../corpus/corpus.dart' show wrapped;
import '../support/invented.dart';

/// Data for programs as shops put it into their mails.
String jsonLd(Object? data) =>
    '<script type="application/ld+json">${data is String ? data : jsonEncode(data)}</script>';

String page(String inside, {String head = ''}) =>
    '<!doctype html><html><head><meta charset="utf-8">$head</head>'
    '<body>$inside</body></html>';

Map<String, Object?> order(
  Object? number, {
  Object? status,
  Object? price,
  Object? currency = 'EUR',
  Object? offers,
}) => {
  '@context': 'http://schema.org',
  '@type': 'Order',
  'merchant': {'@type': 'Organization', 'name': 'Lantern Shop'},
  'orderNumber': number,
  'orderStatus': ?status,
  'price': ?price,
  'priceCurrency': ?currency,
  'acceptedOffer': ?offers,
};

Map<String, Object?> offer(Object? name, {Object? count, Object? image}) => {
  '@type': 'Offer',
  'itemOffered': {'@type': 'Product', 'name': name, 'image': ?image},
  if (count != null)
    'eligibleQuantity': {'@type': 'QuantitativeValue', 'value': count},
};

/// An invented mail of a shop, as its server would hand it in.
final class ShopMail {
  const ShopMail(
    this.subject, {
    this.from = 'Lantern Shop <orders@lantern.example.com>',
    this.html = '<p>Thank you</p>',
    this.minute = 0,
    this.verdict = VerdictResult.verified,
    this.id,
  });

  final String subject;
  final String from;
  final String html;

  /// When the server got it.
  final int minute;

  /// Null if nobody has looked.
  final VerdictResult? verdict;
  final String? id;

  DateTime get received => start.add(Duration(minutes: minute));

  Uint8List get head => utf8.encode(
    [
      'Received: from mail.lantern.example.com by mx.example.org id $minute',
      'From: $from',
      'To: Anna <anna@example.org>',
      'Subject: =?utf-8?B?${base64.encode(utf8.encode(subject))}?=',
      'Message-ID: <${id ?? '$minute.${subject.hashCode}'}@lantern.example.com>',
      'MIME-Version: 1.0',
      'Content-Type: text/html; charset=utf-8',
      'Content-Transfer-Encoding: base64',
      '',
      '',
    ].join('\r\n'),
  );

  Uint8List get raw => Uint8List.fromList([
    ...head,
    ...utf8.encode(wrapped(utf8.encode(html)).replaceAll('\n', '\r\n')),
  ]);
}

/// The inbox of an account in which mails arrive, are read and are checked as
/// the app does it.
final class ShopBox {
  ShopBox(this.box, this.inbox);

  static Future<ShopBox> of(MailBox box) async =>
      ShopBox(box, await box.folder('INBOX', role: FolderRole.inbox));

  final MailBox box;
  final int inbox;
  var _uid = 0;

  /// Returns the number of the mail.
  Future<int> arrive(ShopMail mail, {bool isRead = true}) async {
    final ShopMail(:raw, :head, :received) = mail;
    await box.arrive(inbox, {
      ++_uid: readHeadOnly(head)!
          .toNewMail(head: head, size: raw.length, received: received),
    });
    final id = (await box.storedAfter(inbox, 0)).last;
    await box.saveRaw(id, Stream.value(raw));
    if (isRead) await AccountLine.readContent(box, id, raw);
    await check(id, mail.verdict);
    return id;
  }

  Future<void> check(int id, VerdictResult? result) async {
    if (result == null) return;
    await box.saveVerdict(
      id,
      SenderVerdict(
        result,
        basis: VerdictBasis.ownCheck,
        domain: 'lantern.example.com',
        checked: start,
      ),
    );
  }
}

/// A card in one line, without anything that only this device knows.
String cardText(OrderCard card) => [
  '${card.domain} ${card.number}',
  '${card.status?.name}',
  '${card.price}',
  card.items.join(' + '),
  for (final mail in card.mails)
    '${mail.subject}${mail.isByHand ? ' (by hand)' : ''}',
].join(' | ');

/// So many mails of one shop at once, [each] of them about one order. They are
/// confirmed and were read.
Future<void> fillShop(ShopBox shop, int count, {int each = 3}) async {
  await shop.box.arrive(shop.inbox, {
    for (var i = 0; i < count; i++)
      100000 + i: readHeadOnly(_inOrder(i, each).head)!.toNewMail(
        head: _inOrder(i, each).head,
        size: 2000,
        received: _inOrder(i, each).received,
      ),
  });
}

ShopMail _inOrder(int i, int each) =>
    ShopMail('Your order ${10000 + i ~/ each} part ${i % each}', minute: i);
