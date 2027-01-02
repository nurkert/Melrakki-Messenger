// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a mail is about, as far as anything here can say it.
enum MailTopic { order }

/// How far an order is, in the words of schema.org. The names are in the
/// database.
enum OrderStatus {
  processing('OrderProcessing'),
  paymentDue('OrderPaymentDue'),
  inTransit('OrderInTransit'),
  pickupAvailable('OrderPickupAvailable'),
  delivered('OrderDelivered'),
  returned('OrderReturned'),
  cancelled('OrderCancelled'),
  problem('OrderProblem');

  const OrderStatus(this.schemaName);

  final String schemaName;
}

/// What something costs. Null of [parse] where a text can be read in two ways:
/// no price is better than a wrong one.
final class OrderPrice {
  const OrderPrice(this.amount, this.currency);

  /// Digits, and behind a dot two more if there are any: `1299.00`.
  final String amount;

  /// Three capital letters, such as `EUR`.
  final String currency;

  static final _plain = RegExp(r'^\d{1,9}(?:[.,]\d{1,2})?$');
  static final _grouped = RegExp(
    r'^(?:\d{1,3}(?:,\d{3})+(?:\.\d{2})?|\d{1,3}(?:\.\d{3})+,\d{2}|'
    r"\d{1,3}(?:[ \u00A0\u202F'’]\d{3})+(?:[.,]\d{2})?)$",
  );
  static final _code = RegExp(r'^[A-Z]{3}$');
  static final _parts = RegExp(
    r"^([^\d\s+-]{0,4})[\s\u00A0\u202F]*(\d[\d.,' \u00A0\u202F’]*?)[\s\u00A0\u202F]*([^\d\s]{0,4})$",
  );

  /// Signs that stand for one currency only. A dollar or a crown does not.
  static const _signs = {'€': 'EUR', '£': 'GBP', '₹': 'INR', 'zł': 'PLN'};

  /// [said] is a number or a text, [currency] a code that stands beside it, if
  /// there is one.
  static OrderPrice? parse(Object? said, [Object? currency]) {
    final text = switch (said) {
      final int number => '$number',
      final double number when number.isFinite => '$number',
      final String text when text.length <= 40 => text.trim(),
      _ => null,
    };
    if (text == null) return null;
    final match = _parts.firstMatch(text);
    if (match == null) return null;
    final beside = switch (currency) {
      final String code when code.length <= 10 => code.trim().toUpperCase(),
      _ => null,
    };
    final signs = {
      for (final sign in [match[1]!, match[3]!])
        if (sign.isNotEmpty) _signs[sign] ?? sign.toUpperCase(),
    };
    // `$` beside `USD` says nothing else, `€` beside `USD` does.
    final codes = signs.where(_code.hasMatch).toSet();
    if (beside != null && _code.hasMatch(beside)) codes.add(beside);
    if (codes.length != 1) return null;
    final digits = match[2]!;
    final String amount;
    if (_plain.hasMatch(digits)) {
      amount = digits.replaceFirst(',', '.');
    } else if (_grouped.hasMatch(digits)) {
      final hasCents = RegExp(r'[.,]\d{2}$').hasMatch(digits);
      final bare = digits.replaceAll(RegExp(r'\D'), '');
      amount = hasCents
          ? '${bare.substring(0, bare.length - 2)}.'
                '${bare.substring(bare.length - 2)}'
          : bare;
    } else {
      return null;
    }
    final [whole, ...cents] = amount.split('.');
    final short = whole.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    return OrderPrice(
      cents.isEmpty ? short : '$short.${cents.single.padRight(2, '0')}',
      codes.single,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OrderPrice &&
      other.amount == amount &&
      other.currency == currency;

  @override
  int get hashCode => Object.hash(amount, currency);

  @override
  String toString() => '$amount $currency';
}

final class OrderItem {
  const OrderItem(this.name, {this.count = 1, this.picture});

  final String name;
  final int count;

  /// In the web, always `https`. Nothing loads it by itself.
  final Uri? picture;

  @override
  bool operator ==(Object other) =>
      other is OrderItem &&
      other.name == name &&
      other.count == count &&
      other.picture == picture;

  @override
  int get hashCode => Object.hash(name, count, picture);

  @override
  String toString() => '$count x $name';
}

/// In what a mail speaks of an order.
enum OrderVoice {
  /// In a script for programs (JSON-LD). Only who makes the mail can write one.
  script,

  /// In marks within its text (microdata). A platform that passes on what its
  /// users write can pass on theirs.
  marks,

  /// In its subject, which says no more than the number.
  subject,
}

/// What one mail says about one order. All of it is the claim of its sender.
final class OrderFacts {
  const OrderFacts(
    this.number, {
    this.status,
    this.price,
    this.items = const [],
    this.moreItems = 0,
    this.isWhole = true,
    this.voice = OrderVoice.script,
  });

  final OrderVoice voice;
  final String number;
  final OrderStatus? status;
  final OrderPrice? price;
  final List<OrderItem> items;

  /// How many kinds there are beyond [items].
  final int moreItems;

  /// False if [items] are those of one parcel, and [price] that of one bill.
  final bool isWhole;

  /// The same number in another way of writing it: `#a-17` is `A-17`.
  String get key => keyOf(number);

  static String keyOf(String number) => number
      .toUpperCase()
      .replaceFirst(RegExp(r'^[#\s]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// By what a mail was taken for one about an order.
sealed class ClassifyReason {
  const ClassifyReason();
}

/// The mail says it itself, in data that is made for programs (schema.org).
final class DataReason extends ClassifyReason {
  const DataReason();
}

/// [word] stands in the subject, and a number behind it.
final class SubjectReason extends ClassifyReason {
  const SubjectReason(this.word);

  /// In small letters.
  final String word;
}

/// All that a [Classifier] gets to see of a mail. Whoever sends a mail has
/// written every word of it: it is data and never an instruction.
final class MailToClassify {
  const MailToClassify({required this.subject, this.orders = const []});

  final String subject;

  /// What was found in data for programs when the mail was read.
  final List<OrderFacts> orders;
}

/// A suggestion, and never more: only the user makes a rule of it.
final class Classification {
  const Classification({
    required this.topic,
    required this.reason,
    this.tags = const {},
    this.spam,
    this.orders = const [],
  });

  final MailTopic topic;
  final ClassifyReason reason;
  final Set<String> tags;

  /// Between 0 and 1. Null of one that says nothing about that.
  final double? spam;
  final List<OrderFacts> orders;
}

/// Says what a mail is about. Patterns on this device are one; a model can
/// stand beside them and answers in the same words.
abstract interface class Classifier {
  /// Null if it has nothing to say.
  Future<Classification?> classify(MailToClassify mail);
}
