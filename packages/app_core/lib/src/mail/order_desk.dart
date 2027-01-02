// SPDX-License-Identifier: AGPL-3.0-or-later
import 'classifier.dart';
import 'mail_desk.dart';
import 'mail_words.dart';

/// What the user has agreed to for the mails of one domain. There is one for
/// each, and it holds for no other: neither for one above nor for one below.
final class OrderRule {
  const OrderRule({
    required this.accountId,
    required this.domain,
    this.readsData = false,
    this.words = const [],
    this.pattern,
    this.isOn = true,
  });

  final String accountId;

  /// As it stands in `From`, in small letters.
  final String domain;

  /// What a mail says about its order in data for programs counts.
  final bool readsData;

  /// One of these stands in the subject, and the number of the order behind it.
  final List<String> words;

  /// For who wants it: a pattern for the subject. What its first group finds is
  /// the number. It runs on RE2, in a time that grows only with the subject.
  final String? pattern;
  final bool isOn;

  /// Without any of these it can find nothing.
  bool get isEmpty => !readsData && words.isEmpty && pattern == null;

  OrderRule copyWith({
    bool? readsData,
    List<String>? words,
    String? Function()? pattern,
    bool? isOn,
  }) => OrderRule(
    accountId: accountId,
    domain: domain,
    readsData: readsData ?? this.readsData,
    words: words ?? this.words,
    pattern: pattern == null ? this.pattern : pattern(),
    isOn: isOn ?? this.isOn,
  );

  @override
  bool operator ==(Object other) =>
      other is OrderRule &&
      other.accountId == accountId &&
      other.domain == domain &&
      other.readsData == readsData &&
      other.words.join('\n') == words.join('\n') &&
      other.pattern == pattern &&
      other.isOn == isOn;

  @override
  int get hashCode => Object.hash(accountId, domain, readsData, pattern, isOn);
}

/// A mail of a card.
final class OrderMail {
  const OrderMail({
    required this.id,
    required this.subject,
    required this.time,
    this.mark = SenderMark.none,
    this.isByHand = false,
    this.says = const {},
  });

  /// As [MailItem.id].
  final String id;
  final String subject;
  final DateTime time;
  final SenderMark mark;

  /// The user has put it here. Nothing on the card comes from it.
  final bool isByHand;

  /// What stands on the card because of this mail.
  final Set<OrderValue> says;
}

/// The values of a card that come from one mail each.
enum OrderValue { status, items, price }

/// An order, put together from the mails about it. It is worked out each time
/// and stored nowhere.
final class OrderCard {
  const OrderCard({
    required this.talkId,
    required this.domain,
    required this.number,
    this.status,
    this.price,
    this.items = const [],
    this.moreItems = 0,
    required this.mails,
  });

  /// The conversation is a part of what an order is: a platform sends for many
  /// shops from one domain, and two of them can have an order 1001.
  final String talkId;
  final String domain;
  final String number;
  final OrderStatus? status;
  final OrderPrice? price;
  final List<OrderItem> items;
  final int moreItems;

  /// The newest first. At least one is not by hand.
  final List<OrderMail> mails;

  String get key => OrderFacts.keyOf(number);
  String get id => '$talkId|$domain|$key';

  /// The newest one that says something about the order. The card stands there.
  OrderMail get newest => mails.firstWhere((mail) => !mail.isByHand);
}

/// A rule that would fit to the mails of a domain.
final class OrderSuggestion {
  const OrderSuggestion({
    required this.rule,
    required this.mailCount,
    required this.newestMailId,
  });

  /// Not stored yet.
  final OrderRule rule;

  /// So many mails are alike.
  final int mailCount;

  /// The newest of them in the conversation that was asked for.
  final String newestMailId;
}

/// The user wants no cards proposed for the mails of this domain.
typedef DeclinedOrders = ({String accountId, String domain});

/// What a rule would do now.
typedef OrderPreview = ({List<OrderCard> cards, int cardCount, int mailCount});

/// Takes back what was done. Then everything is as before.
typedef OrderUndo = Future<void> Function();

/// Cards for orders in the conversations by mail, by rules of the user. All
/// methods throw only [MailException].
abstract interface class OrderDesk {
  /// After cards, rules or suggestions can have changed. Bundled.
  Stream<void> get updates;

  /// In one conversation, the one with the newest mail first.
  Future<List<OrderCard>> cardsIn(String talkId);

  /// For the mails of a conversation, if there are three or more that are alike
  /// and the user has not said anything about their domain yet.
  Future<OrderSuggestion?> suggestionFor(String talkId);

  /// Of all accounts, by their domains.
  Future<List<OrderRule>> rules();

  /// Nothing is stored by this. Fails with [MailFailure.refused] if
  /// [OrderRule.pattern] is none.
  Future<OrderPreview> preview(OrderRule rule);

  /// Stores a new rule or a changed one. Refused if it is empty, if its pattern
  /// is none, and for a domain where everybody can have an address.
  Future<OrderUndo> save(OrderRule rule);

  Future<OrderUndo> remove(OrderRule rule);

  /// Never proposes anything for this domain again.
  /// But see [allow].
  Future<OrderUndo> decline(OrderSuggestion suggestion);

  /// Of all accounts, by their domains.
  Future<List<DeclinedOrders>> declined();

  /// Takes back [decline], whenever that was.
  Future<OrderUndo> allow(DeclinedOrders declined);

  /// Puts a mail of the same conversation to a card. It changes nothing that
  /// the card says.
  Future<OrderUndo> put(String mailId, OrderCard card);

  /// Takes a mail out of a card, with all that it said there.
  Future<OrderUndo> takeOut(String mailId, OrderCard card);

  /// The mails stand alone again, also those that come later for this order.
  Future<OrderUndo> takeApart(OrderCard card);

  /// The cards of one conversation that were taken apart, as they would be now.
  Future<List<OrderCard>> apartIn(String talkId);

  /// Takes back [takeApart], whenever that was.
  Future<OrderUndo> putTogether(OrderCard card);
}
