// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'data_reader.dart' show orderNumberOf;
import 'order_limits.dart';

/// Beginnings of words for an order, in the languages of most shops here. What
/// a shop calls it otherwise the user can type in.
const _stems = {
  'order', 'bestell', 'auftrag', 'commande', 'pedido', 'encomenda', //
  'ordine', 'bestelling', 'zamówieni', 'objednáv', 'objednav', 'beställning',
  'bestilling', 'ordre', 'tilaus', 'rendelés', 'sipariş', 'comand', 'заказ',
  'замовлення', 'παραγγελ',
};

/// They begin like one of those and mean something else.
const _notOrders = {
  'ordering', 'ordered', 'orderly', 'bestelle', 'bestellen', 'bestellt', //
  'bestellte', 'bestellten', 'commander', 'commandez',
};

/// Written without blanks between words, where it stands beside the number.
const _unspaced = ['ご注文', '注文', '订单', '訂單', '주문'];

/// Signs around a word or a number. `#` is a part of the number.
final _rim = RegExp(
  r'''^[\s"'“”„«»‹›()\[\]<>{}:;,.!?|*–—-]+|[\s"'“”„«»‹›()\[\]<>{}:;,.!?|*–—-]+$''',
);
final _gaps = RegExp(r'\s+');

String _bare(String word) => word.replaceAll(_rim, '');

List<String> _wordsOf(String subject) => [
  for (final word in subject.split(_gaps))
    if (_bare(word) case final bare when bare.isNotEmpty) bare,
];

/// Days, times, prices and parts of a hundred.
final _noNumber = RegExp(
  r'^(?:\d{1,2}[./-]\d{1,2}[./-](?:\d{2}|\d{4})?|\d{4}-\d{1,2}-\d{1,2}|'
  r'\d{1,2}:\d{2}(?::\d{2})?|\d+[.,]\d{1,2}|\d+%|\d{1,3}(?:[.,]\d{3})+)$',
);
final _year = RegExp(r'^(?:19|20)\d\d$');
final _digits = RegExp(r'\d');

/// The number of an order that [word] can be, or null. [isNamed] if something
/// before it says that a number comes.
String? _numberIn(String word, {required bool isNamed}) {
  final isMarked = word.startsWith('#');
  final text = word.replaceFirst(RegExp('^#+'), '');
  if (_noNumber.hasMatch(text)) return null;
  final digits = _digits.allMatches(text).length;
  final isSure = isMarked || isNamed;
  if (digits < (isSure ? 2 : 4) || !isSure && _year.hasMatch(text)) return null;
  return text.contains(' ') ? null : orderNumberOf(text);
}

const _names = {
  'nr', 'no', 'number', 'nummer', 'num', 'nº', 'n°', 'nro', 'numéro', //
  'numero', 'número', 'id', 'numer', 'č', 'číslo',
};

/// A word for an order in [subject] with a number behind it, or null. The word
/// is in small letters.
({String word, String number})? orderInSubject(String subject) {
  final words = _wordsOf(subject);
  for (final (i, word) in words.indexed) {
    final small = word.toLowerCase();
    final isOne =
        small.length <= OrderLimits.word &&
        (_stems.any(small.startsWith) && !_notOrders.contains(small) ||
            _unspaced.any(small.startsWith));
    if (!isOne) continue;
    // `Order#4711` and `注文番号4711` are one word.
    if (_joined.firstMatch(word) case final match?) {
      if (_numberIn(match[2]!, isNamed: false) case final number?) {
        return (word: match[1]!.toLowerCase(), number: number);
      }
    }
    final number = _numberAfter(words, i);
    if (number != null) return (word: small, number: number);
  }
  return null;
}

/// A word with a number right behind it. What follows that is in letters that are
/// written without blanks.
final _joined = RegExp(
  r'^(\D*?[^\d\s#:-])[:-]*(#?\d[A-Za-z0-9._/-]*)(?![ -~])',
);

/// Within the four words behind the one at [at], such as "Order no. 4711" or
/// "Your order from the hut, 4711".
String? _numberAfter(List<String> words, int at) {
  var isNamed = _names.any(words[at].toLowerCase().endsWith);
  for (final word in words.skip(at + 1).take(4)) {
    final number = _numberIn(word, isNamed: isNamed);
    if (number != null) return number;
    isNamed = _names.contains(word.toLowerCase());
  }
  return null;
}

/// The number that stands in [subject] behind one of [words] of a rule. They can
/// be several words each.
String? numberBehind(String subject, Iterable<String> words) {
  final all = _wordsOf(subject);
  final small = [for (final word in all) word.toLowerCase()];
  for (final said in words) {
    final wanted = _wordsOf(said.toLowerCase());
    if (wanted.isEmpty) continue;
    for (var i = 0; i + wanted.length <= small.length; i++) {
      final last = small[i + wanted.length - 1];
      var fits = true;
      for (var k = 0; k < wanted.length - 1 && fits; k++) {
        fits = small[i + k] == wanted[k];
      }
      if (!fits || !last.startsWith(wanted.last)) continue;
      if (last == wanted.last) {
        if (_numberAfter(all, i + wanted.length - 1) case final number?) {
          return number;
        }
        continue;
      }
      // The number is joined to the word.
      final match = _joined.firstMatch(all[i + wanted.length - 1]);
      if (match == null || match[1]!.toLowerCase() != wanted.last) continue;
      if (_numberIn(match[2]!, isNamed: false) case final number?) {
        return number;
      }
    }
  }
  return null;
}

/// By patterns and by data for programs. It is always there, works on this
/// device only, and says the same of the same mail every time.
final class PatternClassifier implements Classifier {
  const PatternClassifier();

  @override
  Future<Classification?> classify(MailToClassify mail) async => say(mail);

  Classification? say(MailToClassify mail) {
    if (mail.orders.isNotEmpty) {
      return Classification(
        topic: MailTopic.order,
        reason: const DataReason(),
        orders: mail.orders,
      );
    }
    final found = orderInSubject(mail.subject);
    return found == null
        ? null
        : Classification(
            topic: MailTopic.order,
            reason: SubjectReason(found.word),
            orders: [OrderFacts(found.number, voice: OrderVoice.subject)],
          );
  }
}
