// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';

import '../orders/data_reader.dart';
import '../orders/order_cards.dart';
import '../orders/order_limits.dart';
import '../orders/order_pattern.dart';
import '../orders/order_subjects.dart';
import '../orders/slices.dart';
import '../store/mail_box.dart';
import '../store/mail_news.dart';
import '../store/mail_orders.dart';
import 'failures.dart';
import 'talk_items.dart';

/// What is known of the mails of one account as long as it is open, so that each
/// is read and judged once. Only for what somebody has looked at.
final class _Known {
  _Known(this.accountId, this.box);

  final String accountId;
  final MailBox box;
  final mails = <int, OrderSource>{};
  final said = <int, Classification?>{};
  final domains = <String, String?>{};

  /// Of the conversations that were looked at last.
  final piles = <int, OrderPile>{};

  /// Mails of which anything may be different since they were read.
  final stale = <int>{};

  /// Mails that were read before anybody looked for orders, and the bytes of
  /// which are not here.
  final notHere = <int>{};
  var isLookingAtOlder = false;

  Future<void> _last = Future.value();

  /// One after the other: all work on the same piles.
  Future<T> inTurn<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }
}

/// Orders in the accounts of an open vault. Nothing here asks anybody in the
/// network, and no card is stored.
///
/// The screen is on the same isolate. So what has not changed is not worked out
/// again, and what has to be done for many mails is cut into [Slices].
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
  final _known = <String, _Known>{};
  Timer? _soon;

  @visibleForTesting
  final work = OrderWork();

  /// While the texts of many mails are loaded, all of them are looked at once.
  static const _bundle = Duration(milliseconds: 300);

  /// So many conversations stay put together, and so many mails at most.
  static const _mostPiles = 4;
  static const _mostMails = 3 * OrderLimits.mails;

  /// Mails that are read in one go.
  static const _portion = 50;

  @override
  Stream<void> get updates => _updates.stream;

  void hear(MailChange change) {
    if (_isClosed()) return;
    _known[change.accountId]?.stale.addAll(change.mails);
    if (change.mails.isEmpty &&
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
    for (final known in _known.values) {
      for (final pile in known.piles.values) {
        pile.close();
      }
    }
    _known.clear();
    return _updates.close();
  }

  Future<T> _guard<T>(Future<T> Function() work) => asMailFailure(() {
    if (_isClosed()) throw const MailException(MailFailure.closed);
    return work();
  }, isClosed: _isClosed);

  MailBox _box(String accountId) =>
      _boxes()[accountId] ?? (throw const MailException(MailFailure.gone));

  _Known _of(String accountId) {
    final box = _box(accountId);
    final known = _known[accountId];
    return known != null && known.box == box
        ? known
        : _known[accountId] = _Known(accountId, box);
  }

  /// Reads those of [ids] that are not known, or not any more.
  Future<void> _read(_Known known, Map<int, int> ids, Slices slices) async {
    // What changes from here on is read the next time.
    for (final id in known.stale) {
      known.mails.remove(id);
      known.said.remove(id);
    }
    known.stale.clear();
    if (known.mails.length > _mostMails) {
      bool isOld(int id, _) => !ids.containsKey(id);
      known.mails.removeWhere(isOld);
      known.said.removeWhere(isOld);
    }
    final missing = [
      for (final id in ids.keys)
        if (!known.mails.containsKey(id)) id,
    ];
    for (var at = 0; at < missing.length; at += _portion) {
      if (_isClosed()) throw const MailException(MailFailure.closed);
      final some = await known.box.orders.mails(
        missing.skip(at).take(_portion),
        known.domains,
      );
      slices.begin();
      work.read += some.length;
      for (final mail in some) {
        known.mails[mail.mailId] = mail;
      }
      if (slices.rest() case final Future<void> pause) await pause;
    }
  }

  /// Makes [pile] hold exactly [ids] under [rules].
  Future<List<OrderCard>> _cards(
    _Known known,
    OrderPile pile,
    Map<int, int> ids,
    List<OrderRule> rules,
    Slices slices,
  ) async {
    Future<void>? rest() => switch (slices.rest()) {
      final Future<void> pause => pause,
      _ => null,
    };
    for (final (:mail, :talkId) in pile.setRules(rules)) {
      pile.put(mail, talkId);
      if (rest() case final pause?) await pause;
    }
    for (final id in [...pile.mailIds]) {
      if (!ids.containsKey(id)) pile.remove(id);
    }
    if (rest() case final pause?) await pause;
    for (final MapEntry(key: id, value: talk) in ids.entries) {
      final mail = known.mails[id];
      // It can have gone while the others were read.
      if (mail == null) {
        pile.remove(id);
      } else if (!pile.has(mail, talk)) {
        pile.put(mail, talk);
      }
      if (rest() case final pause?) await pause;
    }
    return pile.cards(slices);
  }

  /// The number of a conversation, and the mails that it shows. Null if it is
  /// gone.
  Future<(int, Map<int, int>)?> _talk(_Known known, int number) async {
    final talk = await known.box.orders.talkOf(number);
    return talk == null ? null : (talk, await known.box.orders.idsIn(talk));
  }

  Future<T> _inTalk<T>(
    String talkId,
    T otherwise,
    Future<T> Function(_Known known, int talk, Map<int, int> ids, Slices slices)
    work,
  ) => _guard(() async {
    final parts = TalkItems.partsOf(talkId);
    if (parts == null) return otherwise;
    final known = _of(parts.$1);
    return known.inTurn(() async {
      final talk = await _talk(known, parts.$2);
      if (talk == null) return otherwise;
      final slices = Slices();
      await _read(known, talk.$2, slices);
      unawaited(_lookAtOlder(known, talk.$1));
      return work(known, talk.$1, talk.$2, slices);
    });
  });

  @override
  Future<List<OrderCard>> cardsIn(String talkId) =>
      _pileIn(talkId, (cards, _) => cards);

  @override
  Future<List<OrderCard>> apartIn(String talkId) =>
      _pileIn(talkId, (_, apart) => apart);

  Future<List<OrderCard>> _pileIn(
    String talkId,
    List<OrderCard> Function(List<OrderCard> cards, List<OrderCard> apart)
    choose,
  ) => _inTalk(talkId, const [], (known, talk, ids, slices) async {
    final rules = await _rulesIn(known.box);
    slices.begin();
    final pile =
        known.piles.remove(talk) ??
        OrderPile((id) => TalkItems.talkId(known.accountId, id), work);
    // The one that was looked at last goes last.
    known.piles[talk] = pile;
    while (known.piles.length > _mostPiles) {
      known.piles.remove(known.piles.keys.first)!.close();
    }
    final cards = await _cards(known, pile, ids, rules, slices);
    return choose(cards, pile.apart);
  });

  /// Without those for a domain from which the user writes meanwhile.
  Future<List<OrderRule>> _rulesIn(MailBox box) async => [
    for (final rule in await box.orders.rules())
      if (box.orders.takesRule(rule.domain)) rule,
  ];

  @override
  Future<OrderSuggestion?> suggestionFor(String talkId) =>
      _inTalk(talkId, null, (known, _, ids, slices) async {
        final orders = known.box.orders;
        final settled = {
          for (final rule in await orders.rules()) rule.domain,
          ...await orders.declined(),
        };
        slices.begin();
        final byDomain = <String, List<OrderSource>>{};
        for (final id in ids.keys) {
          final mail = known.mails[id];
          if (mail?.domain case final domain? when mail!.isConfirmed) {
            if (!settled.contains(domain)) (byDomain[domain] ??= []).add(mail);
          }
          if (slices.rest() case final Future<void> pause) await pause;
        }
        for (final MapEntry(key: domain, value: some) in byDomain.entries) {
          if (some.length < OrderLimits.alike || !orders.takesRule(domain)) {
            continue;
          }
          final found = await _alike(known, some, slices);
          if (found != null) {
            final (:readsData, :words, :alike) = found;
            return OrderSuggestion(
              rule: OrderRule(
                accountId: known.accountId,
                domain: domain,
                readsData: readsData,
                words: words,
              ),
              mailCount: alike.length,
              newestMailId: '${alike.reduce(_newer).mailId}',
            );
          }
        }
        return null;
      });

  static OrderSource _newer(OrderSource a, OrderSource b) =>
      b.received.isAfter(a.received) ? b : a;

  /// By what enough of [some] are alike.
  Future<({bool readsData, List<String> words, Set<OrderSource> alike})?>
  _alike(_Known known, List<OrderSource> some, Slices slices) async {
    final withData = <OrderSource>[];
    final byWord = <String, List<OrderSource>>{};
    for (final mail in some) {
      if (!known.said.containsKey(mail.mailId)) {
        known.said[mail.mailId] = await _classifier.classify(
          MailToClassify(subject: mail.subject, orders: mail.facts),
        );
        if (slices.rest() case final Future<void> pause) await pause;
      }
      final said = known.said[mail.mailId];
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
    if (!readsData && words.isEmpty) return null;
    final few = words.take(OrderLimits.words).toList();
    return (
      readsData: readsData,
      words: few,
      alike: {
        if (readsData) ...withData,
        for (final word in few) ...byWord[word]!,
      },
    );
  }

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
    final known = _of(rule.accountId);
    return known.inTurn(() async {
      final ids = await known.box.orders.idsFrom(rule.domain);
      final slices = Slices();
      await _read(known, ids, slices);
      final pile = OrderPile(
        (id) => TalkItems.talkId(known.accountId, id),
        work,
      );
      try {
        final cards = await _cards(known, pile, ids, [checked], slices);
        return (
          cards: cards.take(OrderLimits.preview).toList(),
          cardCount: cards.length,
          mailCount: {
            for (final card in cards)
              for (final mail in card.mails) mail.id,
          }.length,
        );
      } finally {
        pile.close();
      }
    });
  });

  Future<OrderUndo> _change(
    String accountId,
    Future<OrdersBefore> Function(MailOrders orders) work,
  ) => _guard(() async {
    final before = await work(_box(accountId).orders);
    _known[accountId]?.stale.addAll(before.mails);
    _tell();
    return () => _guard(() async {
      await _box(accountId).orders.restore(before);
      _known[accountId]?.stale.addAll(before.mails);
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

  @override
  Future<List<DeclinedOrders>> declined() => _guard(() async {
    final all = [
      for (final MapEntry(key: account, value: box) in {..._boxes()}.entries)
        for (final domain in await box.orders.declined())
          // A rule that was made since then says more.
          if (!(await box.orders.rules()).any((rule) => rule.domain == domain))
            (accountId: account, domain: domain),
    ];
    return all..sort((a, b) => a.domain.compareTo(b.domain));
  });

  @override
  Future<OrderUndo> allow(DeclinedOrders declined) =>
      _change(declined.accountId, (orders) => orders.allow(declined.domain));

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
    final (accountId, number) =
        TalkItems.partsOf(card.talkId) ??
        (throw const MailException(MailFailure.gone));
    final talk = await _talk(_of(accountId), number);
    if (!(talk?.$2.containsKey(int.tryParse(mailId)) ?? false)) {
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

  @override
  Future<OrderUndo> putTogether(OrderCard card) => _guard(() {
    final accountId = TalkItems.partsOf(card.talkId)?.$1;
    if (accountId == null) throw const MailException(MailFailure.gone);
    return _change(
      accountId,
      (orders) => orders.putTogether(
        [for (final mail in card.mails) ?int.tryParse(mail.id)],
        (domain: card.domain, key: card.key),
      ),
    );
  });

  // Mails that were read before anybody looked for orders

  /// Of those the bytes of which are still here. The others follow when
  /// somebody opens them.
  Future<void> _lookAtOlder(_Known known, int talk) async {
    if (known.isLookingAtOlder) return;
    known.isLookingAtOlder = true;
    final box = known.box;
    var hasNews = false;
    try {
      for (final id in await box.orders.notLookedAt(talk)) {
        if (_isClosed()) return;
        if (known.notHere.contains(id)) continue;
        final raw = await box.raw(id);
        if (raw == null) {
          known.notHere.add(id);
          continue;
        }
        final facts = await readOrders(await raw.read(0, raw.length));
        await box.orders.noteOlder(id, facts);
        known.stale.add(id);
        hasNews |= facts.isNotEmpty;
      }
    } on AccountException {
      // The vault closes, or the bytes went to make room.
    } finally {
      known.isLookingAtOlder = false;
    }
    if (hasNews) _tell();
  }
}
