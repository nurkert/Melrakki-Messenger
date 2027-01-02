// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import '../orders/data_reader.dart';
import '../orders/order_cards.dart';
import '../orders/order_limits.dart';
import '../orders/order_pattern.dart';
import '../orders/order_subjects.dart';
import '../store/mail_box.dart';
import '../store/mail_news.dart';
import '../store/mail_orders.dart';
import 'failures.dart';
import 'talk_items.dart';

/// Orders in the accounts of an open vault. Nothing here asks anybody in the
/// network, and nothing is kept: each answer is worked out from what is stored.
final class VaultOrderDesk implements OrderDesk {
  VaultOrderDesk(
    this._boxes, {
    required this._isClosed,
    this._classifier = const PatternClassifier(),
  });

  /// By the IDs of their accounts.
  final Map<String, MailBox> Function() _boxes;
  final bool Function() _isClosed;
  final Classifier _classifier;
  final _updates = StreamController<void>.broadcast();
  Timer? _soon;

  /// While the texts of many mails are loaded, all of them are looked at once.
  static const _bundle = Duration(milliseconds: 300);

  @override
  Stream<void> get updates => _updates.stream;

  void hear(MailChange change) {
    if (_isClosed() ||
        change.mails.isEmpty &&
            change.conversations.isEmpty &&
            !change.hasNewSettings) {
      return;
    }
    _soon ??= Timer(_bundle, _tell);
  }

  void _tell() {
    _soon?.cancel();
    _soon = null;
    if (!_updates.isClosed) _updates.add(null);
  }

  Future<void> close() {
    _soon?.cancel();
    return _updates.close();
  }

  Future<T> _guard<T>(Future<T> Function() work) => asMailFailure(() {
    if (_isClosed()) throw const MailException(MailFailure.closed);
    return work();
  }, isClosed: _isClosed);

  MailBox _box(String accountId) =>
      _boxes()[accountId] ?? (throw const MailException(MailFailure.gone));

  /// The mails of a conversation. Null if it is gone.
  Future<({MailBox box, String accountId, List<OrderSource> mails})?> _talk(
    String talkId,
  ) async {
    final parts = TalkItems.partsOf(talkId);
    if (parts == null) return null;
    final (accountId, number) = parts;
    final box = _box(accountId);
    final talk = await box.conversations.conversation(number);
    if (talk == null || talk.kind != ConversationKind.person) return null;
    unawaited(_lookAtOlder(box, talk.id));
    return (
      box: box,
      accountId: accountId,
      mails: await box.orders.inTalk(talk.id),
    );
  }

  static OrderCard _shown(String accountId, PlacedCard card) => OrderCard(
    talkId: TalkItems.talkId(accountId, card.talkId),
    domain: card.domain,
    number: card.number,
    status: card.status,
    price: card.price,
    items: card.items,
    moreItems: card.moreItems,
    mails: [
      for (final (:mail, :isByHand) in card.mails)
        OrderMail(
          id: '${mail.mailId}',
          subject: mail.subject,
          time: mail.received,
          mark: mail.mark,
          isByHand: isByHand,
        ),
    ],
  );

  @override
  Future<List<OrderCard>> cardsIn(String talkId) => _guard(() async {
    final talk = await _talk(talkId);
    if (talk == null) return const [];
    final (:box, :accountId, :mails) = talk;
    return [
      for (final card in orderCards(await _rulesIn(box), mails))
        _shown(accountId, card),
    ];
  });

  /// Without those for a domain from which the user writes meanwhile.
  Future<List<OrderRule>> _rulesIn(MailBox box) async => [
    for (final rule in await box.orders.rules())
      if (box.orders.takesRule(rule.domain)) rule,
  ];

  @override
  Future<OrderSuggestion?> suggestionFor(String talkId) => _guard(() async {
    final talk = await _talk(talkId);
    if (talk == null) return null;
    final (:box, :accountId, :mails) = talk;
    final settled = {
      for (final rule in await box.orders.rules()) rule.domain,
      ...await box.orders.declined(),
    };
    final byDomain = <String, List<OrderSource>>{};
    for (final mail in mails) {
      if (mail.domain case final domain? when mail.isConfirmed) {
        if (!settled.contains(domain)) (byDomain[domain] ??= []).add(mail);
      }
    }
    // The newest first, as the mails are.
    for (final MapEntry(key: domain, value: some) in byDomain.entries) {
      if (some.length < OrderLimits.alike || !box.orders.takesRule(domain)) {
        continue;
      }
      final withData = <OrderSource>[];
      final byWord = <String, List<OrderSource>>{};
      for (final mail in some) {
        final said = await _classifier.classify(
          MailToClassify(subject: mail.subject, orders: mail.facts),
        );
        if (said?.topic != MailTopic.order) continue;
        switch (said!.reason) {
          case DataReason():
            withData.add(mail);
          case SubjectReason(:final word):
            (byWord[word] ??= []).add(mail);
        }
      }
      final words = [
        for (final MapEntry(:key, :value) in byWord.entries)
          if (value.length >= OrderLimits.alike) key,
      ]..sort();
      final readsData = withData.length >= OrderLimits.alike;
      if (!readsData && words.isEmpty) continue;
      final alike = {
        if (readsData) ...withData,
        for (final word in words) ...byWord[word]!,
      };
      return OrderSuggestion(
        rule: OrderRule(
          accountId: accountId,
          domain: domain,
          readsData: readsData,
          words: words.take(OrderLimits.words).toList(),
        ),
        mailCount: alike.length,
        newestMailId: '${some.firstWhere(alike.contains).mailId}',
      );
    }
    return null;
  });

  @override
  Future<List<OrderRule>> rules() => _guard(() async {
    final all = [
      for (final box in [..._boxes().values]) ...await box.orders.rules(),
    ];
    return all..sort((a, b) => a.domain.compareTo(b.domain));
  });

  /// Cleaned as it is stored. Refused if it could never find anything.
  OrderRule _checked(OrderRule rule) {
    final words = {
      for (final word in rule.words)
        if (cleanName(word, longest: OrderLimits.word).toLowerCase()
            case final clean when clean.isNotEmpty)
          clean,
    }.take(OrderLimits.words).toList();
    final source = rule.pattern?.trim();
    final hasPattern = source != null && source.isNotEmpty;
    if (hasPattern) {
      final pattern = OrderPattern.of(source);
      if (pattern == null) throw const MailException(MailFailure.refused);
      pattern.dispose();
    }
    final checked = rule.copyWith(
      words: words,
      pattern: () => hasPattern ? source : null,
    );
    if (checked.isEmpty ||
        !_box(rule.accountId).orders.takesRule(rule.domain)) {
      throw const MailException(MailFailure.refused);
    }
    return checked;
  }

  @override
  Future<OrderPreview> preview(OrderRule rule) => _guard(() async {
    final checked = _checked(rule).copyWith(isOn: true);
    final mails = await _box(rule.accountId).orders.from(rule.domain);
    final cards = orderCards([checked], mails);
    return (
      cards: [
        for (final card in cards.take(OrderLimits.preview))
          _shown(rule.accountId, card),
      ],
      cardCount: cards.length,
      mailCount: {
        for (final card in cards)
          for (final (:mail, isByHand: _) in card.mails) mail.mailId,
      }.length,
    );
  });

  Future<OrderUndo> _change(
    String accountId,
    Future<OrdersBefore> Function(MailOrders orders) work,
  ) => _guard(() async {
    final before = await work(_box(accountId).orders);
    _tell();
    return () => _guard(() async {
      await _box(accountId).orders.restore(before);
      _tell();
    });
  });

  @override
  Future<OrderUndo> save(OrderRule rule) => _change(
    rule.accountId,
    (orders) async => orders.saveRule(_checked(rule)),
  );

  @override
  Future<OrderUndo> remove(OrderRule rule) =>
      _change(rule.accountId, (orders) => orders.removeRule(rule.domain));

  @override
  Future<OrderUndo> decline(OrderSuggestion suggestion) => _change(
    suggestion.rule.accountId,
    (orders) => orders.decline(suggestion.rule.domain),
  );

  Future<OrderUndo> _setHand(
    OrderCard card,
    Iterable<String> mailIds,
    OrderHand hand,
  ) {
    final accountId = TalkItems.partsOf(card.talkId)?.$1;
    if (accountId == null) throw const MailException(MailFailure.gone);
    return _change(
      accountId,
      (orders) => orders.setHand(mailIds.map(int.tryParse).nonNulls, (
        domain: card.domain,
        key: card.key,
      ), hand),
    );
  }

  @override
  Future<OrderUndo> put(String mailId, OrderCard card) => _guard(() async {
    final talk = await _talk(card.talkId);
    if (!(talk?.mails.any((mail) => '${mail.mailId}' == mailId) ?? false)) {
      throw const MailException(MailFailure.gone);
    }
    return _setHand(card, [mailId], OrderHand.into);
  });

  @override
  Future<OrderUndo> takeOut(String mailId, OrderCard card) =>
      _guard(() => _setHand(card, [mailId], OrderHand.out));

  @override
  Future<OrderUndo> takeApart(OrderCard card) => _guard(
    () => _setHand(card, [
      for (final mail in card.mails)
        if (!mail.isByHand) mail.id,
    ], OrderHand.apart),
  );

  // Mails that were read before anybody looked for orders

  final _looking = <MailBox>{};
  final _notHere = <(MailBox, int)>{};

  /// Of those the bytes of which are still here. The others follow when
  /// somebody opens them.
  Future<void> _lookAtOlder(MailBox box, int talk) async {
    if (!_looking.add(box)) return;
    var hasNews = false;
    try {
      for (final id in await box.orders.notLookedAt(talk)) {
        if (_isClosed()) return;
        if (_notHere.contains((box, id))) continue;
        final raw = await box.raw(id);
        if (raw == null) {
          _notHere.add((box, id));
          continue;
        }
        final facts = await readOrders(await raw.read(0, raw.length));
        await box.orders.noteOlder(id, facts);
        hasNews |= facts.isNotEmpty;
      }
    } on AccountException {
      // The vault closes, or the bytes went to make room.
    } finally {
      _looking.remove(box);
    }
    if (hasNews) _tell();
  }
}
